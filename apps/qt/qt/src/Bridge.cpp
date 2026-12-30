#include "Bridge.h"
#include "FileOps.h"
#include "CloneSpaces.h"
#include <QLockFile>
#include <QCryptographicHash>

#include <cstdio>
#include <cstdlib>
#include "Language.h"

#include <QClipboard>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QSaveFile>
#include <QKeySequence>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QProcess>

#ifdef Q_OS_WIN
#define NOMINMAX
#include <windows.h>
#include <shellapi.h>
#endif
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QVariantMap>
#include <Qt>

#include <algorithm>

#include "quoin_bridge.h"

namespace {
using quoin::desktop::copyFileAtomically;
QString appDataRoot() {
    const QString override = qEnvironmentVariable("QUOIN_DATA_HOME");
    return override.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) : override;
}

// One binding is one physical key plus the modifiers it was pressed with. Text never enters this table:
// a label spelled differently, or a keyboard layout that types a different character, cannot invalidate
// a binding, and the file on disk stores the same numbers.
constexpr int kBindingModifierMask =
    Qt::ShiftModifier | Qt::ControlModifier | Qt::AltModifier | Qt::MetaModifier;

QString bindingOf(int key, int modifiers) {
    return QString::number(key) + QLatin1Char('/')
            + QString::number(modifiers & kBindingModifierMask);
}

// One table: `keys` is AVK -> {k, m} (or "—" for unbound), `combos` is a list of extra triggers.
void readBindings(const QJsonObject &object, QHash<QString, QString> &primary,
                  QHash<QString, QString> &combos) {
    const QJsonObject keys = object.value(QStringLiteral("keys")).toObject();
    for (auto it = keys.begin(); it != keys.end(); ++it) {
        const QJsonObject entry = it.value().toObject();
        const int key = entry.value(QStringLiteral("k")).toInt();
        if (key <= 0)
            continue;
        primary.insert(bindingOf(key, entry.value(QStringLiteral("m")).toInt()), it.key());
    }

    const QJsonArray list = object.value(QStringLiteral("combos")).toArray();
    for (const QJsonValue &value : list) {
        const QJsonObject combo = value.toObject();
        const QString avk = combo.value(QStringLiteral("avk")).toString();
        const int key = combo.value(QStringLiteral("k")).toInt();
        if (avk.isEmpty() || key <= 0)
            continue;
        combos.insert(bindingOf(key, combo.value(QStringLiteral("m")).toInt()), avk);
    }
}

// KB_* bits from the header: LSHIFT 0x1, LCTRL 0x4, LALT 0x10, EXTERNAL 0x80.
uint32_t brewModifiers(int qtModifiers, bool external) {
    uint32_t bits = 0;
    if (qtModifiers & Qt::ShiftModifier)
        bits |= 0x1;
    if (qtModifiers & Qt::ControlModifier)
        bits |= 0x4;
    if (qtModifiers & Qt::AltModifier)
        bits |= 0x10;
    if (external)
        bits |= 0x80;
    return bits;
}

} // namespace

// A pointer press and its release must not land in the same turn. The guest thread drains its inbox
// once per turn, so a tap collected between two turns — which a quick mouse click is — would arrive as
// "down and up at the same moment", and an app that reads which contacts are down at the instant it
// looks would see a tap that never happened. The command line makes the same demand of itself: `--tap`
// pumps between the two.
constexpr qint64 kMinimumPointerHold = 25;

// One pointer move per frame. A 125 Hz mouse over a 60 Hz handset screen would otherwise hand the guest
// twice the contacts it can draw, and every one of them is a guest call.
constexpr qint64 kPointerMoveInterval = 16;

// How many played games the library remembers. The page shows three of them; the rest are what keeps
// that row full after a player closes the games they just tried.
constexpr int kRecentLimit = 8;

Bridge::Bridge(QObject *parent) : QObject(parent) {
    m_instanceName = qEnvironmentVariable("QUOIN_INSTANCE_NAME");
    if (m_instanceName.isEmpty())
        m_instanceName = QStringLiteral("QuoinHLE");
    // The radio answers per the stored mode from the first question a title asks, not only after
    // the page's control is touched.
    m_wifi.setWifiMode(static_cast<WifiHost::Mode>(wifiMode()));
    m_wifi.setBtMode(static_cast<WifiHost::Mode>(btMode()));
    // The settings page compares this with the live setting: a difference means the choice is
    // saved but the window is still speaking the old language.
    m_startupLanguage = QSettings().value(QStringLiteral("language"), QStringLiteral("auto")).toString();
    m_timer.setInterval(16);
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer, &QTimer::timeout, this, &Bridge::tick);
    m_pointerUpTimer.setSingleShot(true);
    connect(&m_pointerUpTimer, &QTimer::timeout, this, &Bridge::flushPointerUp);
    m_pointerMoveTimer.setSingleShot(true);
    connect(&m_pointerMoveTimer, &QTimer::timeout, this, &Bridge::flushPointerMove);
    m_pointerClock.start();
    connect(&m_inputWatcher, &QFileSystemWatcher::fileChanged, this, &Bridge::reloadInputMap);
    // The load runs on its own thread; this is the door its answer comes back through.
    m_bootPoll.setInterval(16);
    connect(&m_bootPoll, &QTimer::timeout, this, &Bridge::pollBoot);
    // The library's reader fills a queue on its own thread; this is where those packs reach the window.
    m_scanPoll.setInterval(16);
    connect(&m_scanPoll, &QTimer::timeout, this, &Bridge::pollScan);
    // A font import rasterizes on its own thread; this is where its tally reaches the window.
    m_fontPoll.setInterval(50);
    connect(&m_fontPoll, &QTimer::timeout, this, &Bridge::pollFontImport);
}

Bridge::~Bridge() { shutdown(); }

QString Bridge::releaseNoticeSource() const {
    QFile file(QStringLiteral(":/release/release-notice.json"));
    if (!file.open(QIODevice::ReadOnly) || file.size() > 16384) return {};
    return QString::fromUtf8(file.readAll());
}

QString Bridge::readReleaseNoticeState() const {
    QSettings settings;
    settings.sync();
    return settings.value(QStringLiteral("releaseNotice/state")).toString();
}

bool Bridge::claimReleaseNoticeState(const QString &expected, const QString &state) {
    if (state.toUtf8().size() > 512 || !QJsonDocument::fromJson(state.toUtf8()).isObject()) return false;
    if (!QDir().mkpath(appDataRoot())) return false;
    QLockFile lock(QDir(appDataRoot()).filePath(QStringLiteral("release-notice.lock")));
    if (!lock.tryLock(0)) return false;
    QSettings settings;
    settings.sync();
    if (settings.value(QStringLiteral("releaseNotice/state")).toString() != expected) return false;
    settings.setValue(QStringLiteral("releaseNotice/state"), state);
    settings.sync();
    return settings.status() == QSettings::NoError;
}

bool Bridge::setReleaseNoticeDisabled(bool disabled) {
    if (!QDir().mkpath(appDataRoot())) return false;
    QLockFile lock(QDir(appDataRoot()).filePath(QStringLiteral("release-notice.lock")));
    if (!lock.tryLock(0)) return false;
    QSettings settings;
    settings.sync();
    const auto saved = settings.value(QStringLiteral("releaseNotice/state")).toString();
    if (saved.toUtf8().size() > 512) return false;
    auto state = QJsonDocument::fromJson(saved.toUtf8()).object();
    if (!state.contains(QStringLiteral("sequence"))) state.insert(QStringLiteral("sequence"), 0);
    if (!state.contains(QStringLiteral("lastShown"))) state.insert(QStringLiteral("lastShown"), 0);
    state.insert(QStringLiteral("disabled"), disabled);
    settings.setValue(QStringLiteral("releaseNotice/state"), QString::fromUtf8(QJsonDocument(state).toJson(QJsonDocument::Compact)));
    settings.sync();
    return settings.status() == QSettings::NoError;
}

QString Bridge::version() const {
    return QString::fromLatin1(quoin_bridge_version());
}

QString Bridge::dataDir() const {
    return QCoreApplication::applicationDirPath();
}

QString Bridge::libraryRoot() const {
    if (QSettings().value(QStringLiteral("library/mode")).toString() == QStringLiteral("builtin"))
        return defaultLibraryRoot();
    return QSettings().value(QStringLiteral("libraryRoot")).toString();
}

void Bridge::setLibraryRoot(const QString &path) {
    configureLibrary(path.isEmpty() ? defaultLibraryRoot() : path, path.isEmpty());
}

bool Bridge::librarySetupComplete() const {
    QSettings settings;
    return settings.value(QStringLiteral("library/setupComplete"), false).toBool()
        || !settings.value(QStringLiteral("libraryRoot")).toString().isEmpty();
}

bool Bridge::logPrivacy() const { return QSettings().value("privacy/logFilter", true).toBool(); }
void Bridge::setLogPrivacy(bool enabled) {
    if (logPrivacy() == enabled) return;
    QSettings settings; settings.setValue("privacy/logFilter", enabled); settings.sync();
    emit logPrivacyChanged();
}
QString Bridge::filterLogText(const QString &text) const {
    if (!logPrivacy()) return text.left(16384);
    static const QRegularExpression fault(QStringLiteral("instruction fetch from (0x[0-9a-fA-F]{1,8}) at (0x[0-9a-fA-F]{1,8}) \\((ARM|Thumb)\\)"));
    const auto match = fault.match(text);
    if (match.hasMatch()) return QStringLiteral("Guest instruction fault: address=%1 pc=%2 mode=%3").arg(match.captured(1), match.captured(2), match.captured(3));
    if (text.startsWith("Starting ")) return QStringLiteral("Session starting");
    if (text.startsWith("Guest session started:") || text.startsWith("HLE core took over:")) return QStringLiteral("Guest session started");
    if (text.startsWith("Game exited:") || text == "The game has ended" || text == "Game exited") return QStringLiteral("Guest session ended");
    if (text == "Simulation paused" || text == "Simulation resumed") return text;
    if (text.contains("guest fault", Qt::CaseInsensitive)) return QStringLiteral("Guest fault (details filtered)");
    if (text.contains("Screenshot", Qt::CaseInsensitive)) return QStringLiteral("Screenshot event (details filtered)");
    return QStringLiteral("Runtime event (details filtered)");
}

QString Bridge::libraryFolderError(const QString &path, bool builtin) const {
    const QString folder = builtin ? defaultLibraryRoot() : path.trimmed();
    if (folder.isEmpty()) return tr("Choose a library folder first.");
    const QFileInfo info(folder);
    if (!info.exists() && builtin) return QString();
    if (!info.isDir() || !QDir(info.absoluteFilePath()).isReadable())
        return tr("This folder is unavailable. Reconnect the drive or choose an existing folder.");
    return QString();
}

QString Bridge::configureLibrary(const QString &path, bool builtin) {
    const QString error = libraryFolderError(path, builtin);
    if (!error.isEmpty()) return error;
    const QString folder = builtin ? defaultLibraryRoot() : QFileInfo(path.trimmed()).canonicalFilePath();
    if (builtin && !QDir().mkpath(folder))
        return tr("The built-in folder could not be created. Choose a folder you can write to.");
    QSettings settings;
    if (builtin)
        settings.remove(QStringLiteral("libraryRoot"));
    else
        settings.setValue(QStringLiteral("libraryRoot"), QDir::cleanPath(folder));
    settings.setValue(QStringLiteral("library/mode"), builtin ? "builtin" : "custom");
    settings.setValue(QStringLiteral("library/setupComplete"), true);
    settings.sync();
    if (settings.status() != QSettings::NoError)
        return tr("Could not save the library settings. Check your settings directory permissions.");
    emit settingsChanged();
    return QString();
}

QVariantMap Bridge::appearance() const {
    QSettings settings;
    QString theme = settings.value("appearance/theme", "modern").toString();
    QString decoration = settings.value("appearance/decoration", "auto").toString();
    QString accent = settings.value("appearance/accent", "").toString();
    if (!QStringList{"modern", "retro", "christmas"}.contains(theme)) theme = "modern";
    if (!QStringList{"auto", "none", "grid", "snow"}.contains(decoration)) decoration = "auto";
    if (!QRegularExpression(QStringLiteral("^#[0-9a-fA-F]{6}$")).match(accent).hasMatch()) accent.clear();
    return {{"theme", theme}, {"decoration", decoration}, {"accent", accent},
            {"intensity", qBound(0, settings.value("appearance/intensity", 35).toInt(), 100)},
            {"motion", settings.value("appearance/motion", false).toBool()}};
}

void Bridge::resetPreferences(bool appearanceOnly) {
    QSettings settings;
    for (const auto &key : settings.allKeys()) {
        if (appearanceOnly ? key.startsWith("appearance/") :
            !(key == "libraryRoot" || key.startsWith("library/") || key.startsWith("releaseNotice/")))
            settings.remove(key);
    }
    settings.sync();
    emit appearanceChanged();
    emit settingsChanged();
    emit languageChanged();
    if (!appearanceOnly) emit logPrivacyChanged();
}

void Bridge::setAppearance(const QVariantMap &value) {
    const QString theme = value.value("theme").toString();
    const QString decoration = value.value("decoration").toString();
    const QString accent = value.value("accent").toString();
    if (!QStringList{"modern", "retro", "christmas"}.contains(theme)
        || !QStringList{"auto", "none", "grid", "snow"}.contains(decoration)
        || (!accent.isEmpty() && (!QRegularExpression(QStringLiteral("^#[0-9a-fA-F]{6}$")).match(accent).hasMatch()))) return;
    QSettings settings;
    settings.setValue("appearance/theme", theme);
    settings.setValue("appearance/decoration", decoration);
    settings.setValue("appearance/intensity", qBound(0, value.value("intensity", 35).toInt(), 100));
    settings.setValue("appearance/motion", value.value("motion", false).toBool());
    settings.setValue("appearance/accent", accent);
    settings.sync();
    emit appearanceChanged();
}

QString Bridge::defaultLibraryRoot() const {
    // `data/` is the layout this build ships: one folder beside the executable that holds what the
    // host reads, so a copy of the application is self-contained and the working directory — which
    // is wherever a shell happened to be — stops deciding what a person sees in the library.
    //
    // The `Game/` folder beside the executable was read before that layout and is not any more: it
    // was where a hand-placed corpus lived, and the library is the device tree now, which `--install`
    // fills. An empty window is the honest answer to an empty `data/`.
    return QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral("data"));
}

bool Bridge::soundEnabled() const {
    return QSettings().value(QStringLiteral("sound"), true).toBool();
}

void Bridge::setSoundEnabled(bool on) {
    QSettings().setValue(QStringLiteral("sound"), on);
    emit settingsChanged();
}

bool Bridge::scanOnStart() const {
    return QSettings().value(QStringLiteral("scanOnStart"), true).toBool();
}

void Bridge::setScanOnStart(bool on) {
    QSettings().setValue(QStringLiteral("scanOnStart"), on);
    emit settingsChanged();
}

QString Bridge::language() const {
    return QSettings().value(QStringLiteral("language"), QStringLiteral("auto")).toString();
}

void Bridge::setLanguage(const QString &code) {
    if (code == language())
        return;
    // Saved, not switched: the notice that explains the change has to be readable, and switching
    // underneath it would pull the sentence out from under the reader mid-flight.
    QSettings().setValue(QStringLiteral("language"), code);
    emit languageChanged();
    emit settingsChanged();
}

QString Bridge::decoder() const {
    return QSettings().value(QStringLiteral("decoder"), QStringLiteral("rust")).toString();
}

void Bridge::setDecoder(const QString &name) {
    QSettings().setValue(QStringLiteral("decoder"), name);
    emit settingsChanged();
}

QString Bridge::soundBank() const {
    return QSettings().value(QStringLiteral("soundBank")).toString();
}

void Bridge::setSoundBank(const QString &path) {
    QSettings().setValue(QStringLiteral("soundBank"), path);
    emit settingsChanged();
}

QString Bridge::font() const {
    return QSettings().value(QStringLiteral("font")).toString();
}

void Bridge::setFont(const QString &path) {
    QSettings().setValue(QStringLiteral("font"), path);
    emit settingsChanged();
}

namespace {

// The old switches were booleans (`wifi`/`bt`); they map onto the three-way setting so a machine
// that had the radio off keeps it off, and every other stored value becomes "follow the device".
int read_mode(const char *key, const char *legacy_key)
{
    QSettings settings;
    if (settings.contains(QString::fromLatin1(key)))
        return qBound(0, settings.value(QString::fromLatin1(key), 0).toInt(), 2);
    return settings.value(QString::fromLatin1(legacy_key), true).toBool() ? 0 : 2;
}

void write_mode(const char *key, int mode)
{
    QSettings().setValue(QString::fromLatin1(key), qBound(0, mode, 2));
}

} // namespace

int Bridge::wifiMode() const {
    return read_mode("wifiMode", "wifi");
}

void Bridge::setWifiMode(int mode) {
    write_mode("wifiMode", mode);
    m_wifi.setWifiMode(static_cast<WifiHost::Mode>(wifiMode()));
    emit settingsChanged();
}

int Bridge::btMode() const {
    return read_mode("btMode", "bt");
}

void Bridge::setBtMode(int mode) {
    write_mode("btMode", mode);
    m_wifi.setBtMode(static_cast<WifiHost::Mode>(btMode()));
    emit settingsChanged();
}

QString Bridge::wifiStatus() const {
    switch (wifiMode()) {
    case 1:
        return QStringLiteral("internal");
    case 2:
        return QStringLiteral("off");
    default:
        return m_wifi.available() && m_wifi.state() == QLatin1String("connected")
                   ? QStringLiteral("connected")
                   : QStringLiteral("disconnected");
    }
}

QString Bridge::wifiSsid() const {
    return wifiMode() == 0 ? m_wifi.currentSsid() : QString();
}

QString Bridge::btStatus() const {
    switch (btMode()) {
    case 1:
        return QStringLiteral("internal");
    case 2:
        return QStringLiteral("off");
    default:
        return m_wifi.btRadio() != 0 ? QStringLiteral("connected")
                                     : QStringLiteral("disconnected");
    }
}

QString Bridge::btName() const {
    return btMode() == 0 ? m_wifi.btName() : QString();
}

QString Bridge::instanceName() const {
    return m_instanceName;
}

void Bridge::setInstanceName(const QString &name) {
    const QString trimmed = name.trimmed().left(32);
    m_instanceName = trimmed.isEmpty() ? QStringLiteral("QuoinHLE") : trimmed;
    emit settingsChanged();
}

QString Bridge::windowTitle() const {
    return m_instanceName == QLatin1String("QuoinHLE")
               ? QStringLiteral("QuoinHLE")
               : QStringLiteral("QuoinHLE — %1").arg(m_instanceName);
}

void Bridge::openNewWindow() {
    // A second process, not a second session in this one: each window keeps its own timer, sound and
    // save path, and the two can meet through the internal network.
    const QString program = QCoreApplication::applicationFilePath();
    const QStringList arguments{QStringLiteral("--instance"),
                                QStringLiteral("%1 #2").arg(m_instanceName)};
    QProcess::startDetached(program, arguments);
}

void Bridge::shutdown() {
    if (m_shutdown)
        return;
    m_shutdown = true;
    if (m_gameImportWorker.joinable()) m_gameImportWorker.join();
    stop();
    stopScan();
    m_fontPoll.stop();
    m_fontCancel = true;
    if (m_fontWorker.joinable())
        m_fontWorker.join();
    m_bootPoll.stop();
    if (m_boot.joinable()) {
        m_bootCancel = true;
        m_boot.join();
    }
}

bool Bridge::importGames(const QVariantList &paths, const QString &root) {
    if (m_shutdown || m_importingGames || paths.isEmpty()) return false;
    if (m_gameImportWorker.joinable()) m_gameImportWorker.join();
    QJsonArray files;
    for (const auto &path : paths) files.append(path.toString());
    const QByteArray json = QJsonDocument(files).toJson(QJsonDocument::Compact);
    const QByteArray destination = QFileInfo(root).absoluteFilePath().toUtf8();
    m_importingGames = true;
    m_gameImportWorker = std::thread([this, json, destination]() {
        char *raw = quoin_install_games(json.constData(), destination.constData());
        const QString report = QString::fromUtf8(raw ? raw : "{}");
        if (raw) quoin_string_free(raw);
        QMetaObject::invokeMethod(this, [this, report]() {
            m_importingGames = false;
            if (!m_shutdown) emit gameImportFinished(report);
        }, Qt::QueuedConnection);
    });
    return true;
}

void Bridge::hardExit() {
    shutdown();
    QSettings().sync();
    QCoreApplication::quit();
}

void Bridge::quitApp() {
    hardExit();
}

void Bridge::restartApp() {
    stop();
    const QString program = QCoreApplication::applicationFilePath();
    QProcess::startDetached(program, {});
    QCoreApplication::quit();
}

namespace {

// Identity includes the canonical module path, so equal basenames do not share saves.
QString space_root(const QString &dataDir, const QString &packPath)
{
    Q_UNUSED(dataDir);
    return quoin::desktop::cloneRoot(appDataRoot() + "/spaces", packPath);
}

QString next_space_name(const QString &root, const QString &requested)
{
    if (!requested.isEmpty())
        return quoin::desktop::validCloneName(requested) ? requested : QString();
    for (int n = 1; n < 1000; ++n) {
        const QString candidate = QStringLiteral("clone-%1").arg(n);
        if (!QDir(root).exists(candidate))
            return candidate;
    }
    return QStringLiteral("clone-%1").arg(QDateTime::currentSecsSinceEpoch());
}

} // namespace

void Bridge::startClone(const QString &path, int width, int height) {
    startCloneIn(path, width, height, QString());
}

void Bridge::startCloneIn(const QString &path, int width, int height, const QString &space) {
    const QString root = space_root(dataDir(), path);
    if (QFileInfo(root).isSymLink()) return;
    QDir().mkpath(root);
    const QString name = next_space_name(root, space);
    if (name.isEmpty()) return;
    const QString dir = QDir(root).filePath(name);
    if (QFileInfo(dir).isSymLink() || !QDir().mkpath(dir)) return;
    const QStringList arguments{QStringLiteral("--instance"),
                                QStringLiteral("%1 #2").arg(m_instanceName),
                                QStringLiteral("--space"),
                                dir,
                                QStringLiteral("--play"),
                                path,
                                QStringLiteral("--size"),
                                QString::number(qBound(40, width, 1024)),
                                QString::number(qBound(40, height, 1024))};
    QProcess::startDetached(QCoreApplication::applicationFilePath(), arguments);
}

QVariantList Bridge::cloneSpaces(const QString &path) const {
    QVariantList out;
    const QString root = space_root(dataDir(), path);
    if (QFileInfo(root).isSymLink()) return out;
    QDir dir(root);
    const QFileInfoList entries = dir.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Time);
    for (const QFileInfo &entry : entries) {
        QVariantMap row;
        row.insert(QStringLiteral("name"), entry.fileName());
        row.insert(QStringLiteral("dir"), entry.absoluteFilePath());
        row.insert(QStringLiteral("updated"), entry.lastModified().toString(Qt::ISODate));
        out.append(row);
    }
    return out;
}

QString Bridge::legacyCloneDirectory(const QString &path) const {
    const QString old = QDir(dataDir()).filePath("spaces/" + QFileInfo(path).completeBaseName());
    return QFileInfo(old).isDir() && !QFileInfo(old).isSymLink() ? old : QString();
}

bool Bridge::deleteCloneSpace(const QString &path, const QString &space) {
    if (!quoin::desktop::validCloneName(space))
        return false;
    const QString root = space_root(dataDir(), path);
    if (QFileInfo(root).isSymLink()) return false;
    const QString dir = QDir(root).filePath(space);
    if (QFileInfo(dir).isSymLink() || !QFileInfo(dir).isDir()) return false;
    QLockFile lock(dir + ".lock");
    lock.setStaleLockTime(0);
    if (!lock.tryLock(0)) return false;
    const QString absolute = QDir(dir).absolutePath();
    if (!absolute.startsWith(QDir(root).absolutePath() + QLatin1Char('/')))
        return false;
    return QDir(dir).removeRecursively();
}

void Bridge::openNetworkSettings() {
#ifdef Q_OS_WIN
    SHELLEXECUTEINFOW info{};
    info.cbSize = sizeof(info);
    info.fMask = SEE_MASK_NOCLOSEPROCESS;
    info.lpVerb = L"open";
    info.lpFile = L"ms-settings:network-wifi";
    info.nShow = SW_SHOWNORMAL;
    ShellExecuteExW(&info);
    if (info.hProcess)
        CloseHandle(info.hProcess);
#endif
}

QString Bridge::wifiGuestReport() {
    return m_wifi.guestReport();
}

int Bridge::scaleFilter() const {
    const int stored = QSettings().value(QStringLiteral("scaleFilter"), 0).toInt();
    return (stored >= 0 && stored <= 3) ? stored : 0;
}

void Bridge::setScaleFilter(int filter) {
    const int chosen = (filter >= 0 && filter <= 3) ? filter : 0;
    QSettings().setValue(QStringLiteral("scaleFilter"), chosen);
    emit settingsChanged();
}

int Bridge::sharpen() const {
    return qBound(0, QSettings().value(QStringLiteral("sharpen"), 35).toInt(), 100);
}

void Bridge::setSharpen(int amount) {
    QSettings().setValue(QStringLiteral("sharpen"), qBound(0, amount, 100));
    emit settingsChanged();
}

bool Bridge::fpsOverlay() const {
    return QSettings().value(QStringLiteral("fpsOverlay"), true).toBool();
}

void Bridge::setFpsOverlay(bool on) {
    QSettings().setValue(QStringLiteral("fpsOverlay"), on);
    emit settingsChanged();
}

int Bridge::saturation() const {
    return qBound(0, QSettings().value(QStringLiteral("saturation"), 100).toInt(), 200);
}

void Bridge::setSaturation(int percent) {
    QSettings().setValue(QStringLiteral("saturation"), qBound(0, percent, 200));
    emit settingsChanged();
}

int Bridge::contrast() const {
    return qBound(50, QSettings().value(QStringLiteral("contrast"), 100).toInt(), 150);
}

void Bridge::setContrast(int percent) {
    QSettings().setValue(QStringLiteral("contrast"), qBound(50, percent, 150));
    emit settingsChanged();
}

int Bridge::gamma() const {
    return qBound(75, QSettings().value(QStringLiteral("gamma"), 100).toInt(), 130);
}

void Bridge::setGamma(int percent) {
    QSettings().setValue(QStringLiteral("gamma"), qBound(75, percent, 130));
    emit settingsChanged();
}

int Bridge::rotation() const {
    const int stored = QSettings().value(QStringLiteral("rotation"), 0).toInt();
    return (stored == 90 || stored == 180 || stored == 270) ? stored : 0;
}

void Bridge::setRotation(int degrees) {
    const int normalised = ((degrees % 360) + 360) % 360;
    const int chosen = (normalised / 90) * 90;
    if (rotation()!=chosen) releaseAllKeys();
    QSettings().setValue(QStringLiteral("rotation"), chosen);
    emit settingsChanged();
}

int Bridge::shortcutRotate() const {
    return QSettings().value(QStringLiteral("shortcutRotate"), int(Qt::Key_R)).toInt();
}

void Bridge::setShortcutRotate(int key) {
    QSettings().setValue(QStringLiteral("shortcutRotate"), key);
    emit settingsChanged();
}

int Bridge::shortcutPause() const {
    return QSettings().value(QStringLiteral("shortcutPause"), int(Qt::Key_F2)).toInt();
}

void Bridge::setShortcutPause(int key) {
    QSettings().setValue(QStringLiteral("shortcutPause"), key);
    emit settingsChanged();
}

int Bridge::shortcutScreenshot() const {
    return QSettings().value(QStringLiteral("shortcutScreenshot"), int(Qt::Key_F12)).toInt();
}

void Bridge::setShortcutScreenshot(int key) {
    QSettings().setValue(QStringLiteral("shortcutScreenshot"), key);
    emit settingsChanged();
}

int Bridge::shortcutExit() const {
    return QSettings().value(QStringLiteral("shortcutExit"), int(Qt::Key_Escape)).toInt();
}

void Bridge::setShortcutExit(int key) {
    QSettings().setValue(QStringLiteral("shortcutExit"), key);
    emit settingsChanged();
}

QString Bridge::shortcutName(int key) const {
    return QKeySequence(key).toString(QKeySequence::NativeText);
}

void Bridge::setShortcut(const QString &action, int key) {
    if (action == QLatin1String("rotate"))
        setShortcutRotate(key);
    else if (action == QLatin1String("pause"))
        setShortcutPause(key);
    else if (action == QLatin1String("screenshot"))
        setShortcutScreenshot(key);
    else if (action == QLatin1String("exit"))
        setShortcutExit(key);
}

bool Bridge::gpuFailed() const {
    return m_gpuFailed;
}

void Bridge::setGpuFailed(bool failed) {
    if (m_gpuFailed == failed)
        return;
    m_gpuFailed = failed;
    emit settingsChanged();
}

int Bridge::processing() const {
    // GPU by default: the item falls back to the CPU path on its own if the shader pipeline cannot
    // be built, so the faster path is the one a fresh profile gets.
    return QSettings().value(QStringLiteral("processing"), 1).toInt() == 1 ? 1 : 0;
}

void Bridge::setProcessing(int mode) {
    QSettings().setValue(QStringLiteral("processing"), qBound(0, mode, 1));
    emit settingsChanged();
}

bool Bridge::crtFilter() const {
    return QSettings().value(QStringLiteral("crtFilter"), false).toBool();
}

void Bridge::setCrtFilter(bool on) {
    QSettings().setValue(QStringLiteral("crtFilter"), on);
    emit settingsChanged();
}

int Bridge::crtStrength() const {
    return qBound(0, QSettings().value(QStringLiteral("crtStrength"), 50).toInt(), 100);
}

void Bridge::setCrtStrength(int percent) {
    QSettings().setValue(QStringLiteral("crtStrength"), qBound(0, percent, 100));
    emit settingsChanged();
}

bool Bridge::crtVignette() const {
    return QSettings().value(QStringLiteral("crtVignette"), true).toBool();
}

void Bridge::setCrtVignette(bool on) {
    QSettings().setValue(QStringLiteral("crtVignette"), on);
    emit settingsChanged();
}

int Bridge::colorDepth() const {
    // 32 is the answer that keeps a title from painting its transparent colour as art; the other two
    // are there for a pack that was built for a narrower screen and draws a different way for it.
    const int stored = QSettings().value(QStringLiteral("colorDepth"), 32).toInt();
    return (stored == 8 || stored == 16 || stored == 32) ? stored : 32;
}

void Bridge::setColorDepth(int depth) {
    const int chosen = (depth == 8 || depth == 16 || depth == 32) ? depth : 32;
    QSettings().setValue(QStringLiteral("colorDepth"), chosen);
    emit settingsChanged();
}

QString Bridge::languageInEffect() const {
    return quoin::languageInEffect();
}

QString Bridge::translateIn(const QString &code, const QString &context, const QString &source) {
    // "auto" is a question, not a language: the catalogue a person asked for is what they read.
    const QString language = code == QLatin1String("auto") ? quoin::systemLanguage() : code;
    return quoin::translateFor(language, context, source);
}

QVariantMap Bridge::audioInfo() const {
    QVariantMap info;
    char *raw = quoin_audio_info();
    if (!raw)
        return info;
    const QJsonDocument document = QJsonDocument::fromJson(QByteArray(raw));
    quoin_string_free(raw);
    if (document.isObject())
        info = document.object().toVariantMap();
    return info;
}

QString Bridge::soundBankDir() const {
    const QString own = appDataRoot()
                        + QStringLiteral("/soundbanks");
    QDir().mkpath(own);
    return own;
}

QVariantList Bridge::soundBanks() const {
    QVariantList list;

    // The built-in tables are a bank too — they are just not a file, so they have no size and cannot
    // be exported, which is exactly what the page says about them.
    QVariantMap builtin;
    builtin.insert(QStringLiteral("name"), tr("Built-in tone tables"));
    builtin.insert(QStringLiteral("path"), QString());
    builtin.insert(QStringLiteral("builtin"), true);
    builtin.insert(QStringLiteral("size"), 0);
    list.append(builtin);

    QDir directory(soundBankDir());
    const QStringList files =
        directory.entryList({QStringLiteral("*.sf2"), QStringLiteral("*.SF2")}, QDir::Files, QDir::Name);
    for (const QString &file : files) {
        QVariantMap entry;
        entry.insert(QStringLiteral("name"), QFileInfo(file).completeBaseName());
        entry.insert(QStringLiteral("path"), directory.filePath(file));
        entry.insert(QStringLiteral("builtin"), false);
        entry.insert(QStringLiteral("size"), QFileInfo(directory.filePath(file)).size());
        list.append(entry);
    }
    return list;
}

bool Bridge::importSoundBanks(const QVariantList &paths) {
    bool any = false;
    for (const QVariant &value : paths) {
        const QString source = value.toString();
        const QFileInfo info(source);
        if (!info.isFile())
            continue;
        const QString target = soundBankDir() + QLatin1Char('/') + info.fileName();
        any = copyFileAtomically(source, target) || any;
    }
    return any;
}

bool Bridge::deleteSoundBank(const QString &path) {
    // Only the player's own copies: a shipped file is not this page's to delete.
    if (!quoin::desktop::isManagedFile(path, soundBankDir()))
        return false;
    const bool removed = QFile::remove(path);
    if (removed && soundBank() == path)
        setSoundBank(QString());
    return removed;
}

bool Bridge::exportSoundBank(const QString &source, const QString &target) {
    if (source.isEmpty() || target.isEmpty())
        return false;
    const QByteArray data = [&source] {
        QFile file(source);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    }();
    if (data.isEmpty())
        return false;
    QSaveFile out(target);
    if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    out.write(data);
    return out.commit();
}

bool Bridge::exportSoundBanks(const QVariantList &paths, const QString &archive) {
    QJsonArray entries;
    for (const QVariant &value : paths) {
        const QString source = value.toString();
        if (source.isEmpty() || !QFileInfo::exists(source))
            continue;
        QJsonObject entry;
        entry.insert(QStringLiteral("name"), QFileInfo(source).fileName());
        entry.insert(QStringLiteral("source"), source);
        entries.append(entry);
    }
    if (entries.isEmpty())
        return false;
    const QByteArray json = QJsonDocument(entries).toJson(QJsonDocument::Compact);
    const QByteArray target = archive.toUtf8();
    return quoin_zip_pack(json.constData(), target.constData()) >= 0;
}

int Bridge::importSoundBankArchive(const QString &archive) {
    if (!QFileInfo::exists(archive))
        return -1;
    const QByteArray source = archive.toUtf8();
    const QByteArray destination = soundBankDir().toUtf8();
    return quoin_zip_unpack(source.constData(), destination.constData());
}

QString Bridge::fontsDir() const {
    // The player's own files, never the shipped assets: an import must not change the checkout.
    const QString own = appDataRoot()
                        + QStringLiteral("/fonts");
    QDir().mkpath(own);
    return own;
}

QVariantList Bridge::fonts() const {
    QVariantList list;

    // The embedded regional faces require no host font.
    // The machine's own face is a choice too: it is what every run drew with before this page
    // existed, and it is rasterized at the device profile's size rather than being a file.
    const QStringList labels{tr("Built-in: automatic"), tr("Built-in: English"),
                             tr("Built-in: Chinese"), tr("Built-in: Japanese"), tr("Built-in: Korean")};
    const QStringList paths{QString(), QStringLiteral("builtin:en"), QStringLiteral("builtin:zh"),
                            QStringLiteral("builtin:ja"), QStringLiteral("builtin:ko")};
    for (int i = 0; i < labels.size(); ++i) {
        list.append(QVariantMap{{"name", labels[i]}, {"path", paths[i]}, {"builtin", true},
                                {"cell", 0}, {"size", 0}, {"readable", true}});
    }

    QDir directory(fontsDir());
    const QStringList files =
        directory.entryList({QStringLiteral("*.bbf"), QStringLiteral("*.BBF")}, QDir::Files, QDir::Name);
    for (const QString &file : files) {
        const QString path = directory.filePath(file);
        QVariantMap entry;
        entry.insert(QStringLiteral("name"), QFileInfo(file).completeBaseName());
        entry.insert(QStringLiteral("path"), path);
        entry.insert(QStringLiteral("builtin"), false);
        entry.insert(QStringLiteral("size"), QFileInfo(path).size());

        // The cell height is the number that tells two faces apart, and a file that will not parse
        // is not a face: it is listed with its reason so the page can say why it cannot be picked.
        QVariantMap described;
        const QByteArray utf8 = path.toUtf8();
        char *raw = quoin_font_describe(utf8.constData());
        if (raw) {
            described = QJsonDocument::fromJson(QByteArray(raw)).object().toVariantMap();
            quoin_string_free(raw);
        }
        entry.insert(QStringLiteral("readable"), described.value(QStringLiteral("ok")).toBool());
        entry.insert(QStringLiteral("cell"), described.value(QStringLiteral("cell")).toInt());
        list.append(entry);
    }
    return list;
}

void Bridge::importFonts(const QVariantList &paths) {
    if (m_shutdown || paths.isEmpty() || m_fontBusy.load())
        return;
    QStringList sources;
    for (const QVariant &value : paths) {
        const QString path = value.toString();
        if (!path.isEmpty())
            sources.append(path);
    }
    if (sources.isEmpty())
        return;

    const QString directory = fontsDir();
    m_fontBusy = true;
    m_fontCancel = false;
    m_fontDone = false;
    {
        std::lock_guard<std::mutex> lock(m_fontMutex);
        m_fontImported = 0;
        m_fontFailed = 0;
    }
    emit fontImportStarted(sources.size());
    m_fontWorker = std::thread([this, sources, directory]() {
        int imported = 0;
        int failed = 0;
        for (const QString &source : sources) {
            if (m_fontCancel.load()) break;
            const QFileInfo info(source);
            if (!info.isFile()) {
                ++failed;
                continue;
            }
            const QString target =
                directory + QLatin1Char('/') + info.completeBaseName() + QStringLiteral(".bbf");
            const QString suffix = info.suffix().toLower();
            if (suffix == QLatin1String("bbf")) {
                // A bitmap face is taken as it is, but only if the reader can open it: a truncated
                // file imported as a font would fail at the next run instead of here.
                const QByteArray utf8 = source.toUtf8();
                char *raw = quoin_font_describe(utf8.constData());
                const bool readable =
                    raw && QJsonDocument::fromJson(QByteArray(raw))
                                   .object()
                                   .value(QStringLiteral("ok"))
                                   .toBool();
                if (raw)
                    quoin_string_free(raw);
                if (!readable) {
                    ++failed;
                    continue;
                }
                if (copyFileAtomically(source, target))
                    ++imported;
                else
                    ++failed;
            } else if (suffix == QLatin1String("ttf") || suffix == QLatin1String("otf")
                       || suffix == QLatin1String("ttc")) {
                // A TrueType face is rasterized into the same container the runtime reads, at the
                // cell every sample pack was laid out against.
                const QByteArray from = source.toUtf8();
                const QByteArray to = target.toUtf8();
                char *raw = quoin_font_convert(from.constData(), to.constData(), 16);
                const bool converted =
                    raw && QJsonDocument::fromJson(QByteArray(raw))
                                   .object()
                                   .value(QStringLiteral("ok"))
                                   .toBool();
                if (raw)
                    quoin_string_free(raw);
                if (converted) {
                    ++imported;
                    // A file that arrived inside a bundle is a leftover in the font directory; one
                    // the player picked from their own folder is theirs and stays where it is.
                    if (quoin::desktop::isManagedFile(source, directory))
                        QFile::remove(source);
                } else {
                    ++failed;
                }
            } else {
                ++failed;
            }
        }
        {
            std::lock_guard<std::mutex> lock(m_fontMutex);
            m_fontImported = imported;
            m_fontFailed = failed;
        }
        m_fontDone = true;
    });
    m_fontPoll.start();
}

void Bridge::pollFontImport() {
    if (!m_fontDone.load())
        return;
    m_fontPoll.stop();
    if (m_fontWorker.joinable())
        m_fontWorker.join();
    int imported = 0;
    int failed = 0;
    {
        std::lock_guard<std::mutex> lock(m_fontMutex);
        imported = m_fontImported;
        failed = m_fontFailed;
    }
    m_fontBusy = false;
    m_fontDone = false;
    emit fontsChanged();
    emit fontImportFinished(imported, failed);
}

bool Bridge::deleteFont(const QString &path) {
    // Only the player's own copies: a shipped file is not this page's to delete.
    if (!quoin::desktop::isManagedFile(path, fontsDir()))
        return false;
    const bool removed = QFile::remove(path);
    if (removed && font() == path) {
        setFont(QString());
        emit fontsChanged();
    } else if (removed) {
        emit fontsChanged();
    }
    return removed;
}

bool Bridge::exportFont(const QString &source, const QString &target) {
    if (source.isEmpty() || target.isEmpty())
        return false;
    QFile file(source);
    if (!file.open(QIODevice::ReadOnly))
        return false;
    const QByteArray data = file.readAll();
    QSaveFile out(target);
    if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    out.write(data);
    return out.commit();
}

bool Bridge::exportFonts(const QVariantList &paths, const QString &archive) {
    QJsonArray entries;
    for (const QVariant &value : paths) {
        const QString source = value.toString();
        if (source.isEmpty() || !QFileInfo::exists(source))
            continue;
        QJsonObject entry;
        entry.insert(QStringLiteral("name"), QFileInfo(source).fileName());
        entry.insert(QStringLiteral("source"), source);
        entries.append(entry);
    }
    if (entries.isEmpty())
        return false;
    const QByteArray json = QJsonDocument(entries).toJson(QJsonDocument::Compact);
    const QByteArray target = archive.toUtf8();
    return quoin_zip_pack(json.constData(), target.constData()) >= 0;
}

int Bridge::importFontArchive(const QString &archive) {
    if (m_shutdown || m_fontBusy.load()) return -1;
    if (!QFileInfo::exists(archive))
        return -1;
    const QByteArray source = archive.toUtf8();
    const QByteArray destination = fontsDir().toUtf8();
    const int count = quoin_zip_unpack(source.constData(), destination.constData());
    if (count <= 0)
        return count;

    // A bundle may carry faces and the TrueType files they were made from; the latter are
    // converted here rather than left for a run that cannot read them.
    QVariantList trueType;
    QDir directory(fontsDir());
    const QStringList files = directory.entryList(
        {QStringLiteral("*.ttf"), QStringLiteral("*.TTF"), QStringLiteral("*.otf"),
         QStringLiteral("*.OTF"), QStringLiteral("*.ttc"), QStringLiteral("*.TTC")},
        QDir::Files, QDir::Name);
    for (const QString &file : files)
        trueType.append(directory.filePath(file));
    if (!trueType.isEmpty())
        importFonts(trueType);
    else
        emit fontsChanged();
    return count;
}

QString Bridge::deviceFile() const {
    return QSettings().value(QStringLiteral("deviceFile")).toString();
}

void Bridge::applyDevicePreset(QSettings &settings, const QString &path) {
    const QString base = QFileInfo(path).fileName().toLower();
    QFile profile(path);
    QString model;
    if (profile.open(QIODevice::ReadOnly)) model = QJsonDocument::fromJson(profile.readAll()).object().value("identity").toObject().value("model_name").toString().toUpper();
    if (base.startsWith(QStringLiteral("kddi-")) || QStringList{"W42S", "W53S", "W61S"}.contains(model)) {
        settings.setValue(QStringLiteral("platformName"), QStringLiteral("classic-3.1.2"));
        settings.setValue(QStringLiteral("carrierName"), QStringLiteral("kddi"));
    } else if (base.startsWith(QStringLiteral("ktf-")) || model == "KP2100" || model == "LG-KP2100") {
        settings.setValue(QStringLiteral("platformName"), QStringLiteral("classic-1.2.3"));
        settings.setValue(QStringLiteral("carrierName"), QStringLiteral("ktf"));
    } else {
        settings.setValue(QStringLiteral("platformName"), QStringLiteral("auto"));
        settings.setValue(QStringLiteral("carrierName"), QStringLiteral("auto"));
    }
}

void Bridge::setDeviceFile(const QString &path) {
    if (!path.isEmpty() && !deviceCheck(deviceProfileText(path)).isEmpty()) {
        emit log(tr("Invalid device profile: %1").arg(path));
        return;
    }
    QSettings().setValue(QStringLiteral("deviceFile"), path);
    // A handset profile carries the firmware it came from: an au W53S is a 3.1.2 KDDI machine,
    // a KTF KP2100 a 1.2.3 one. Picking the device is picking the generation, so the preset here is
    // what a person would have had to spell with --platform/--carrier. Both remain overridable.
    QSettings settings;
    applyDevicePreset(settings, path);
    settings.sync();
    emit settingsChanged();
}

QString Bridge::platformName() const {
    return QSettings().value(QStringLiteral("platformName"), QStringLiteral("auto")).toString();
}

void Bridge::setPlatformName(const QString &name) {
    QSettings().setValue(QStringLiteral("platformName"), name);
    emit settingsChanged();
}

QString Bridge::carrierName() const {
    return QSettings().value(QStringLiteral("carrierName"), QStringLiteral("auto")).toString();
}

void Bridge::setCarrierName(const QString &name) {
    QSettings().setValue(QStringLiteral("carrierName"), name);
    emit settingsChanged();
}

QString Bridge::authProfile() const {
    return QSettings().value(QStringLiteral("authProfile")).toString();
}

void Bridge::setAuthProfile(const QString &path) {
    QSettings().setValue(QStringLiteral("authProfile"), path);
    emit settingsChanged();
}

QString Bridge::authDir() const {
    // `QUOIN_AUTH` points the listing and the save directory at one place, so a test or a support
    // session cannot leave files in the player's own folder.
    const QByteArray override = qgetenv("QUOIN_AUTH");
    const QString own = override.isEmpty()
                            ? appDataRoot()
                                  + QStringLiteral("/auth")
                            : QString::fromLocal8Bit(override);
    QDir().mkpath(own);
    return own;
}

QVariantMap Bridge::authProfileFacts(const QString &path) const {
    if (path.isEmpty())
        return {};
    const QByteArray utf8 = path.toUtf8();
    char *raw = quoin_auth_describe(utf8.constData());
    if (!raw)
        return {};
    const QJsonDocument document = QJsonDocument::fromJson(QByteArray(raw));
    quoin_string_free(raw);
    if (!document.isObject())
        return {};
    return document.object().toVariantMap();
}

QVariantList Bridge::authProfiles() const {
    QVariantList list;
    QStringList dirs;
    // Same two places as device profiles: the files that ship beside the source, then the player's
    // own. `QUOIN_AUTH` points both at one directory, for a test that must not see this machine's.
    const QByteArray override = qgetenv("QUOIN_AUTH");
    if (!override.isEmpty()) {
        dirs << QString::fromLocal8Bit(override);
    } else {
        QDir probe(QCoreApplication::applicationDirPath());
        for (int depth = 0; depth < 6; ++depth) {
            const QString candidate = probe.filePath(QStringLiteral("assets/auth"));
            if (QFileInfo(candidate).isDir()) {
                dirs << candidate;
                break;
            }
            if (!probe.cdUp())
                break;
        }
    }
    dirs << authDir();

    QStringList seen;
    for (const QString &dir : dirs) {
        QDir directory(dir);
        const QStringList files =
            directory.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
        for (const QString &file : files) {
            const QString path = directory.filePath(file);
            if (seen.contains(path))
                continue;
            seen << path;
            QVariantMap entry = authProfileFacts(path);
            entry.insert(QStringLiteral("name"), QFileInfo(file).completeBaseName());
            entry.insert(QStringLiteral("path"), path);
            entry.insert(QStringLiteral("own"), dir == authDir());
            list.append(entry);
        }
    }
    return list;
}

QString Bridge::authCheck(const QString &text) const {
    const QByteArray utf8 = text.toUtf8();
    char *raw = quoin_auth_check(utf8.constData());
    if (!raw)
        return QStringLiteral("the checker had nothing to say");
    const QString verdict = QString::fromUtf8(raw);
    quoin_string_free(raw);
    return verdict;
}

QString Bridge::authTemplate() const {
    // Deny by default and one entry the player has to fill in: a template that already authorized
    // something would be the silent bypass this format is written to avoid.
    return QStringLiteral("{\n"
                          "  \"subscriber_number\": \"09000000000\",\n"
                          "  \"default\": \"deny\",\n"
                          "  \"apps\": [\n"
                          "    { \"id\": \"pack-name\", \"mode\": \"authorized\" }\n"
                          "  ]\n"
                          "}\n");
}

QString Bridge::newAuthPath(const QString &stem) const {
    QString base = stem.trimmed();
    if (base.isEmpty())
        base = QStringLiteral("auth");
    base.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_-]")), QStringLiteral("-"));
    const QString dir = authDir();
    for (int n = 0;; ++n) {
        const QString name = n == 0 ? base : QStringLiteral("%1-%2").arg(base).arg(n + 1);
        const QString path = QDir(dir).filePath(name + QStringLiteral(".json"));
        if (!QFileInfo::exists(path))
            return path;
    }
}

bool Bridge::saveAuthProfile(const QString &path, const QString &text) {
    if (path.isEmpty())
        return false;
    if (!authCheck(text).isEmpty())
        return false;
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    const QByteArray bytes = text.toUtf8();
    if (file.write(bytes) != bytes.size()) return false;
    return file.commit();
}

bool Bridge::deleteAuthProfile(const QString &path) const {
    const QString own = QFileInfo(authDir()).canonicalFilePath();
    const QString file = QFileInfo(path).canonicalFilePath();
    if (file.isEmpty() || own.isEmpty() || !file.startsWith(own + QLatin1Char('/')))
        return false;
    // The setting is left alone: `reload` drops a selection whose file is gone, which is the same
    // rule the page uses when a profile disappears from the folder by other means.
    return QFile::remove(file);
}

QString Bridge::deviceProfileText(const QString &path) const {
    if (path.startsWith(QStringLiteral(":/"))) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString();
    }
    const QByteArray utf8 = path.toUtf8();
    char *raw = quoin_device_profile(path.isEmpty() ? nullptr : utf8.constData());
    if (!raw)
        return QString();
    const QString text = QString::fromUtf8(raw);
    quoin_string_free(raw);
    return text;
}

QString Bridge::deviceCheck(const QString &text) const {
    const QByteArray utf8 = text.toUtf8();
    char *raw = quoin_device_check(utf8.constData());
    if (!raw)
        return QStringLiteral("the checker had nothing to say");
    const QString verdict = QString::fromUtf8(raw);
    quoin_string_free(raw);
    return verdict;
}

QString Bridge::devicesDir() const {
    // The shipped files are the repository's, and a save must never land in them: a player who
    // edited a profile would otherwise change the checkout and every later run.
    const QString own = appDataRoot()
                        + QStringLiteral("/devices");
    QDir().mkpath(own);
    return own;
}

QVariantList Bridge::deviceProfiles() const {
    QVariantList list;
    QVariantMap builtin;
    builtin.insert(QStringLiteral("name"), tr("Built-in handset"));
    builtin.insert(QStringLiteral("path"), QString());
    builtin.insert(QStringLiteral("builtin"), true);
    const QVariantMap builtinInfo = describeDevice(QString());
    for (auto it = builtinInfo.constBegin(); it != builtinInfo.constEnd(); ++it)
        builtin.insert(it.key(), it.value());
    list.append(builtin);

    // Two places: the files that ship beside the source, and the player's own. Searching upward for
    // `assets/devices` is how the build tree and an installed copy are both found without a path
    // being written into the binary.
    QStringList dirs{QStringLiteral(":/devices")};
    const QByteArray override = qgetenv("QUOIN_DEVICES");
    if (!override.isEmpty()) {
        dirs << QString::fromLocal8Bit(override);
    } else {
        QDir probe(QCoreApplication::applicationDirPath());
        for (int depth = 0; depth < 6; ++depth) {
            const QString candidate = probe.filePath(QStringLiteral("assets/devices"));
            if (QFileInfo(candidate).isDir()) {
                dirs << candidate;
                break;
            }
            if (!probe.cdUp())
                break;
        }
    }
    dirs << devicesDir();

    QStringList seen;
    for (const QString &dir : dirs) {
        QDir directory(dir);
        const QStringList files = directory.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
        for (const QString &file : files) {
            const QString path = directory.filePath(file);
            if (seen.contains(path))
                continue;
            seen << path;
            QVariantMap entry;
            entry.insert(QStringLiteral("name"), QFileInfo(file).completeBaseName());
            entry.insert(QStringLiteral("path"), path);
            entry.insert(QStringLiteral("builtin"), false);
            entry.insert(QStringLiteral("own"), dir == devicesDir());
            const QVariantMap info = describeDevice(path);
            for (auto it = info.constBegin(); it != info.constEnd(); ++it)
                entry.insert(it.key(), it.value());
            list.append(entry);
        }
    }
    return list;
}

QString Bridge::deviceTitle(const QString &path) const {
    if (path.isEmpty())
        return tr("Built-in handset");
    const QVariantMap info = describeDevice(path);
    const QString model = info.value(QStringLiteral("model")).toString();
    if (!model.isEmpty())
        return model;
    return QFileInfo(path).completeBaseName();
}

QString Bridge::deviceSummary(const QString &path) const {
    const QVariantMap info = describeDevice(path);
    const int width = info.value(QStringLiteral("width")).toInt();
    const int height = info.value(QStringLiteral("height")).toInt();
    QString screen = (width > 0 && height > 0)
                         ? QStringLiteral("%1×%2").arg(width).arg(height)
                         : tr("device profile");
    if (path.isEmpty())
        return screen + QStringLiteral(" · ") + tr("built-in");
    const QString base = QFileInfo(path).fileName().toLower();
    if (base.startsWith(QStringLiteral("kddi-")))
        return screen + QStringLiteral(" · KDDI");
    if (base.startsWith(QStringLiteral("ktf-")))
        return screen + QStringLiteral(" · KTF");
    return screen;
}

QVariantMap Bridge::describeDevice(const QString &path) const {
    QVariantMap info;
    const QJsonDocument document = QJsonDocument::fromJson(deviceProfileText(path).toUtf8());
    if (!document.isObject())
        return info;
    const QJsonObject root = document.object();
    const QJsonObject identity = root.value(QStringLiteral("identity")).toObject();
    const QJsonObject screen = root.value(QStringLiteral("screen")).toObject();
    info.insert(QStringLiteral("model"), identity.value(QStringLiteral("model_name")).toString());
    info.insert(QStringLiteral("chip"), identity.value(QStringLiteral("chip_id")).toString());
    info.insert(QStringLiteral("width"), screen.value(QStringLiteral("width")).toInt());
    info.insert(QStringLiteral("height"), screen.value(QStringLiteral("height")).toInt());
    return info;
}

QString Bridge::newDevicePath(const QString &stem) const {
    QString base = stem.trimmed();
    if (base.isEmpty())
        base = QStringLiteral("device");
    base.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_-]")), QStringLiteral("-"));
    const QString dir = devicesDir();
    for (int n = 0;; ++n) {
        const QString name = n == 0 ? base : QStringLiteral("%1-%2").arg(base).arg(n + 1);
        const QString path = QDir(dir).filePath(name + QStringLiteral(".json"));
        if (!QFileInfo::exists(path))
            return path;
    }
}

bool Bridge::deleteDeviceFile(const QString &path) const {
    const QString own = QFileInfo(devicesDir()).canonicalFilePath();
    const QString file = QFileInfo(path).canonicalFilePath();
    if (file.isEmpty() || own.isEmpty() || !file.startsWith(own + QLatin1Char('/')))
        return false;
    return QFile::remove(file);
}

bool Bridge::saveDeviceFile(const QString &path, const QString &text) {
    if (!quoin::desktop::isManagedFile(path, devicesDir()))
        return false;
    const QString verdict = deviceCheck(text);
    if (!verdict.isEmpty())
        return false;
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    const QByteArray bytes = text.toUtf8();
    if (file.write(bytes) != bytes.size()) return false;
    return file.commit();
}

bool Bridge::openPath(const QString &path) const {
    if (path.isEmpty() || !QFileInfo::exists(path))
        return false;
    return QDesktopServices::openUrl(QUrl::fromLocalFile(path));
}

QString Bridge::inputMapPath() const {
    // Lets a test point this at a scratch file instead of the player's own mappings, which is the only
    // way to exercise the format migration without rewriting a real configuration.
    const QString override = qEnvironmentVariable("QUOIN_INPUT_MAP");
    if (!override.isEmpty())
        return override;
    QString dir = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation);
    if (dir.isEmpty())
        dir = QCoreApplication::applicationDirPath();
    return QDir(dir).filePath(QStringLiteral("input-map.json"));
}

QString Bridge::loadInputMap() const {
    QFile file(inputMapPath());
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(file.readAll());
}

bool Bridge::saveInputMap(const QString &json) {
    const QString path = inputMapPath();
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    file.write(json.toUtf8());
    if (!file.commit())
        return false;
    // The writer is the authority on what the file now says; re-reading it here keeps the cache from
    // depending on the watcher noticing its own atomic replace.
    reloadInputMap();
    return true;
}

void Bridge::reloadInputMap() {
    const QString path = inputMapPath();
    m_default.primary.clear();
    m_default.combos.clear();
    m_profiles.clear();
    m_inputLoaded = true;
    if (QFileInfo::exists(path) && !m_inputWatcher.files().contains(path))
        m_inputWatcher.addPath(path);

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return;
    const QJsonDocument document = QJsonDocument::fromJson(file.readAll());
    if (!document.isObject())
        return;
    const QJsonObject object = document.object();

    readBindings(object, m_default.primary, m_default.combos);
    const QJsonObject profiles = object.value(QStringLiteral("profiles")).toObject();
    for (auto it = profiles.begin(); it != profiles.end(); ++it) {
        Bindings bindings;
        readBindings(it.value().toObject(), bindings.primary, bindings.combos);
        m_profiles.insert(it.key(), bindings);
    }
}

void Bridge::selectPack(const QString &key) {
    m_packKey = key;
}

bool Bridge::inputMapOverridden() const {
    return !qEnvironmentVariable("QUOIN_INPUT_MAP").isEmpty();
}

void Bridge::copyText(const QString &text) {
    if (auto *clipboard = QGuiApplication::clipboard())
        clipboard->setText(text);
}

QString Bridge::clipboardText() const {
    auto *clipboard = QGuiApplication::clipboard();
    return clipboard ? clipboard->text() : QString();
}

QString Bridge::readTextFile(const QString &path) const {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(file.readAll());
}

bool Bridge::writeTextFile(const QString &path, const QString &text) {
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return false;
    const QByteArray bytes = text.toUtf8();
    if (file.write(bytes) != bytes.size()) return false;
    return file.commit();
}

bool Bridge::inputMapExists() const {
    return QFileInfo::exists(inputMapPath());
}

QString Bridge::iconCacheDir() const {
    const QString own = appDataRoot()
                        + QStringLiteral("/icons");
    QDir().mkpath(own);
    return own;
}

QVariantList Bridge::recentPacks() const {
    const QString raw = QSettings().value(QStringLiteral("library/recent")).toString();
    if (raw.isEmpty())
        return {};
    const QJsonDocument document = QJsonDocument::fromJson(raw.toUtf8());
    return document.array().toVariantList();
}

void Bridge::notePlayed(const QVariantMap &pack) {
    const QString path = pack.value(QStringLiteral("path")).toString();
    if (path.isEmpty())
        return;
    // Only what the row needs to find the game again: the library it is joined with is where the
    // title, the build and the icon of this run come from, and a saved path plus its icon path would
    // be a picture of a machine rather than a list of games.
    static const char *const keys[] = {"path", "title", "build", "width", "height"};
    QVariantMap remembered;
    for (const char *key : keys)
        remembered.insert(QString::fromLatin1(key), pack.value(QString::fromLatin1(key)));

    QVariantList next;
    next.append(remembered);
    for (const QVariant &value : recentPacks()) {
        const QVariantMap entry = value.toMap();
        if (entry.value(QStringLiteral("path")).toString() == path)
            continue;
        if (next.size() >= kRecentLimit)
            break;
        next.append(entry);
    }
    const QString stored = QString::fromUtf8(
        QJsonDocument(QJsonArray::fromVariantList(next)).toJson(QJsonDocument::Compact));
    QSettings().setValue(QStringLiteral("library/recent"), stored);
    emit recentChanged();
}

void Bridge::scan(const QString &root) {
    if (m_shutdown) return;
    // A second scan replaces the first, not races it: the window asked for another tree, and two
    // walkers appending to one list would paint two libraries at once.
    stopScan();
    m_packs.clear();
    {
        std::lock_guard<std::mutex> lock(m_scanMutex);
        m_scanQueue.clear();
        m_scanTotal = 0;
    }
    m_scanCount = 0;
    m_scanStarted = false;
    m_scanTotalKnown = false;
    m_scanDone = false;
    m_scanCancel = false;

    // One spelling of the folder, always absolute: the packs' icon files are named after their module
    // paths, and a scan started from another working directory must not rewrite the same pictures.
    const QString folder = QFileInfo(root).absoluteFilePath();
    if (!QFileInfo(folder).isDir()) {
        m_scanning = false;
        emit packsChanged();
        emit scanFailed(root);
        return;
    }

    m_scanning = true;
    // A generation marks results stale while stopScan cancels and joins the old worker.
    const int generation = ++m_scanGeneration;
    const QByteArray rootUtf8 = folder.toUtf8();
    const QByteArray iconsUtf8 = iconCacheDir().toUtf8();
    m_scanWorker = std::thread([this, rootUtf8, iconsUtf8, generation]() {
        const auto stale = [this, generation]() {
            return generation != m_scanGeneration.load();
        };
        quoin_scan_job *job = quoin_scan_begin(rootUtf8.constData(), iconsUtf8.constData());
        if (!job) {
            {
                std::lock_guard<std::mutex> lock(m_scanMutex);
                m_scanTotal = 0;
            }
            m_scanTotalKnown = true;
            if (!stale())
                m_scanDone = true;
            return;
        }
        {
            // The walk is done and no manifest has been opened yet: this is the count the progress
            // bar gets its denominator from.
            std::lock_guard<std::mutex> lock(m_scanMutex);
            m_scanTotal = static_cast<int>(quoin_scan_total(job));
        }
        m_scanTotalKnown = true;
        while (!m_scanCancel.load() && !stale()) {
            char *raw = quoin_scan_next(job);
            if (!raw)
                break;
            const QByteArray json(raw);
            quoin_string_free(raw);
            const QJsonDocument document = QJsonDocument::fromJson(json);
            if (!document.isObject())
                continue;
            QVariantMap pack = document.object().toVariantMap();
            // The scan names an icon file after the module path, so reading the same library again
            // rewrites the same name. The URL carries the moment the file was written; without it the
            // view keeps the picture it cached for the name before the rewrite.
            QVariantMap icon = pack.value(QStringLiteral("icon")).toMap();
            if (!icon.isEmpty()) {
                const QString file = icon.value(QStringLiteral("path")).toString();
                const qint64 written = QFileInfo(file).lastModified().toMSecsSinceEpoch();
                icon.insert(QStringLiteral("url"),
                            QUrl::fromLocalFile(file).toString()
                            + QStringLiteral("?v=%1").arg(written));
                pack.insert(QStringLiteral("icon"), icon);
            }
            std::lock_guard<std::mutex> lock(m_scanMutex);
            m_scanQueue.append(pack);
        }
        quoin_scan_free(job);
        if (!stale())
            m_scanDone = true;
    });
    m_scanPoll.start();
}

void Bridge::stopScan() {
    m_scanPoll.stop();
    ++m_scanGeneration;
    m_scanCancel = true;
    if (m_scanWorker.joinable()) {
        m_scanWorker.join();
    }
    m_scanning = false;
    std::lock_guard<std::mutex> lock(m_scanMutex);
    m_scanQueue.clear();
}

void Bridge::pollScan() {
    if (!m_scanStarted) {
        // The walk's count arrives before the first pack; nothing is handed over until it does, so the
        // page's "started" and its first card cannot cross in the post.
        const bool known = m_scanTotalKnown.load();
        if (!known && !m_scanDone.load())
            return;
        m_scanStarted = true;
        int total = 0;
        {
            std::lock_guard<std::mutex> lock(m_scanMutex);
            total = m_scanTotal;
        }
        emit scanStarted(total);
    }

    QVector<QVariantMap> batch;
    int total = 0;
    bool done = false;
    {
        std::lock_guard<std::mutex> lock(m_scanMutex);
        const int take = std::min<int>(4, m_scanQueue.size());
        batch = m_scanQueue.mid(0, take);
        m_scanQueue.remove(0, take);
        total = m_scanTotal;
        done = m_scanDone.load() && m_scanQueue.isEmpty();
    }

    for (const QVariantMap &pack : batch) {
        m_packs.append(pack);
        ++m_scanCount;
        emit scanPack(pack);
    }
    if (!batch.isEmpty())
        emit scanProgress(m_scanCount, total);

    if (done) {
        m_scanPoll.stop();
        m_scanning = false;
        emit packsChanged();
        emit scanFinished(m_scanCount);
    }
}

bool Bridge::startPack(const QString &path, int width, int height) {
    return startPackAt(path, width, height, deviceFile());
}

bool Bridge::startPackAt(const QString &path, int width, int height, const QString &chosenDevice) {
    if (m_shutdown) return false;
    if (path.isEmpty()) {
        emit log(QStringLiteral("No pack path was given."));
        return false;
    }
    QString handset = chosenDevice;
    if (!handset.isEmpty()) {
        const QByteArray document = deviceProfileText(handset).toUtf8();
        const QString problem = deviceCheck(QString::fromUtf8(document));
        if (!problem.isEmpty()) { emit sessionFailed(problem); return false; }
        if (handset.startsWith(QStringLiteral(":/"))) {
            const QString directory = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + "/devices";
            if (!QDir().mkpath(directory)) { emit sessionFailed(tr("Could not prepare device profile")); return false; }
            handset = directory + "/" + QString::fromLatin1(QCryptographicHash::hash(document, QCryptographicHash::Sha256).toHex()) + ".json";
            QSaveFile cached(handset);
            if (!cached.open(QIODevice::WriteOnly) || cached.write(document) != document.size() || !cached.commit()) {
                emit sessionFailed(tr("Could not prepare device profile")); return false;
            }
        }
    }
    stop();
    const uint32_t wide = static_cast<uint32_t>(qBound(40, width, 1024));
    const uint32_t high = static_cast<uint32_t>(qBound(40, height, 1024));
    m_bootWidth = wide;
    m_bootHeight = high;
    m_bootPath = path;
    // The player's answer, not the profile's: the depth switch is the one control that decides what
    // a title is told, and a pack that wants another has to be given it here.
    const int depth = colorDepth();
    // A new session starts from nothing: the frame the previous one left behind is not a picture of
    // this game, and a screenshot taken before the first new frame must not hand it back.
    m_lastFrame = QImage();
    m_last = 0;
    // Settle the previous load *before* the slot is cleared: a thread that is still running writes its
    // answer there, and clearing first would throw that answer away and then adopt it as this one's.
    if (m_boot.joinable())
        m_boot.join();
    m_bootCancel = false;
    m_bootFinished = false;
    {
        std::lock_guard<std::mutex> lock(m_bootMutex);
        if (m_bootSession) {
            quoin_session_free(m_bootSession);
            m_bootSession = nullptr;
        }
        m_bootError.clear();
    }
    m_booting = true;
    // The module's load phase is the guest's own code and can take seconds (a pack that inflates its
    // image into the heap, a pack whose constructor walks its resources). On this thread that was the
    // window answering nothing with the launch overlay frozen at 100%; here it is one thread that is
    // busy and a window that keeps drawing.
    const QString target = path;
    // The face and the radio switch are read here, not on the worker: both are settings, and a
    // setting belongs to the window's thread.
    const QString face = font();
    // Per-pack font sizes live in the drawer's own store, keyed by the pack path. Read them here
    // with the face and carry the finished JSON to the worker; a worker touching QSettings while
    // the window writes another key is the kind of race this file avoids everywhere else.
    QByteArray fonts;
    {
        QJsonObject selected;
        if (face.startsWith(QStringLiteral("builtin:")))
            selected.insert(QStringLiteral("locale"), face.mid(8));
        else if (!face.isEmpty())
            selected.insert(QStringLiteral("normal"), face);
        QSettings fontPrefs;
        fontPrefs.beginGroup(QStringLiteral("packFont"));
        const auto cell = [&](const QString &suffix) -> int {
            const QString text =
                fontPrefs.value(path + suffix, QString()).toString().trimmed();
            bool ok = false;
            const int px = text.toInt(&ok);
            return ok && px >= 4 && px <= 128 ? px : 0;
        };
        const int normalPx = cell(QStringLiteral("/normal"));
        const int largePx = cell(QStringLiteral("/large"));
        const int advancePx = cell(QStringLiteral("/advance"));
        if (normalPx)
            selected.insert(QStringLiteral("normal_px"), normalPx);
        if (largePx)
            selected.insert(QStringLiteral("large_px"), largePx);
        if (advancePx)
            selected.insert(QStringLiteral("advance_px"), advancePx);
        const QString brew =
            fontPrefs.value(path + QStringLiteral("/brewfonts"), QString()).toString();
        QJsonArray brewPx;
        for (const QString &part : brew.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
            bool ok = false;
            const int px = part.trimmed().toInt(&ok);
            if (ok && px >= 0 && px <= 128)
                brewPx.append(px);
        }
        if (!brewPx.isEmpty())
            selected.insert(QStringLiteral("brewfonts_px"), brewPx);
        fontPrefs.endGroup();
        fonts = QJsonDocument(selected).toJson(QJsonDocument::Compact);
    }
    const int wifi = wifiMode();
    const int bt = btMode();
    m_wifi.setWifiMode(static_cast<WifiHost::Mode>(wifi));
    m_wifi.setBtMode(static_cast<WifiHost::Mode>(bt));
    // Captured, not read on the worker: `deviceFile()` is the setting, and this launch may have been
    // asked for a handset that is not it. Reading the setting here instead would make the drawer's
    // choice a label that did nothing.

    // The firmware this title is launched as. The drawer writes a per-pack choice under
    // `packSize/platform/<path>` — `auto` follows the window's own setting, `ktf` and `ez` are the
    // two carrier presets, and a `classic-*` name is that generation with the window's carrier. Read
    // on this thread for the same reason the handset is: a setting belongs to the window.
    QString launchPlatform = platformName();
    QString launchCarrier = carrierName();
    // The drawer's "load iPremium" answer: `builtin` has the host serve the class itself, `file`
    // loads the middleware image a person picked, and anything else is the reference machine.
    QString premiumMode;
    QString premiumLib;
    {
        QSettings launchPrefs;
        launchPrefs.beginGroup(QStringLiteral("packSize"));
        const QString chosen =
            launchPrefs.value(QStringLiteral("platform/") + path, QStringLiteral("auto")).toString();
        const QString mode =
            launchPrefs.value(QStringLiteral("premium/") + path, QStringLiteral("none")).toString();
        premiumLib =
            launchPrefs.value(QStringLiteral("premiumPath/") + path, QString()).toString();
        launchPrefs.endGroup();
        if (chosen == QLatin1String("ktf")) {
            launchPlatform = QStringLiteral("classic-1.2.3");
            launchCarrier = QStringLiteral("ktf");
        } else if (chosen == QLatin1String("ez")) {
            launchPlatform = QStringLiteral("classic-4.0.2");
            launchCarrier = QStringLiteral("kddi");
        } else if (chosen.startsWith(QLatin1String("classic-"))) {
            launchPlatform = chosen;
        }
        // The middleware question belongs to EZ BREW alone: the drawer only offers it there, and a
        // stored answer left behind by another preset would be a setting nobody can see or change.
        if (chosen != QLatin1String("ez")) {
            premiumLib.clear();
        } else if (mode == QLatin1String("builtin")) {
            premiumMode = QStringLiteral("builtin");
            premiumLib.clear();
        } else if (mode != QLatin1String("file") || premiumLib.isEmpty()) {
            // `file` with no file chosen yet, or no choice at all: the reference machine.
            premiumLib.clear();
        }
    }
    const QByteArray auth = authProfile().toUtf8();
    const QByteArray bank = soundBank().toUtf8();
    const QByteArray decoderName = decoder().toUtf8();
    const uint32_t decoderId = decoderName == "ffmpeg" ? 1 : decoderName == "vgmstream" ? 2 : 0;
    const uint32_t soundOn = soundEnabled() ? 1 : 0;
    const quoin_radio_host radio = m_wifi.radioHost();
    m_boot = std::thread([this, target, wide, high, depth, wifi, bt, handset, fonts,
                          launchPlatform, launchCarrier, premiumMode, premiumLib, auth, bank, decoderId, soundOn, radio]() {
        const QByteArray utf8 = target.toUtf8();
        char *error = nullptr;
        const QByteArray device = handset.toUtf8();
        const QByteArray platform = launchPlatform.toUtf8();
        const QByteArray carrier = launchCarrier.toUtf8();
        // Empty is the reference machine: the class is not answered, and a title that asks for it is
        // refused exactly as on a handset without a subscription.
        const QByteArray premium = premiumMode.toUtf8();
        const QByteArray library = premiumLib.toUtf8();
        // The platform's WLAN, when the emulator's radio switch is on. The context is the bridge's
        // own `WifiHost`, which outlives the session; the struct is a stack copy the core reads
        // during the call.
        quoin_session *session = quoin_session_new(utf8.constData(), wide, high,
                                              soundOn,
                                              decoderId,
                                              device.isEmpty() ? nullptr : device.constData(),
                                              static_cast<uint32_t>(depth),
                                              &radio,
                                              bank.isEmpty() ? nullptr : bank.constData(),
                                              fonts.isEmpty() ? nullptr : fonts.constData(),
                                              platform.constData(),
                                              carrier.constData(),
                                              auth.isEmpty() ? nullptr : auth.constData(),
                                              premium.isEmpty() ? nullptr : premium.constData(),
                                              library.isEmpty() ? nullptr : library.constData(),
                                              &error);
        QString why = error ? QString::fromUtf8(error) : QString();
        if (error)
            quoin_string_free(error);
        {
            std::lock_guard<std::mutex> lock(m_bootMutex);
            m_bootSession = session;
            m_bootError = why;
        }
        m_bootFinished = true;
    });
    m_bootPoll.start();
    return true;
}

void Bridge::pollBoot() {
    if (!m_bootFinished.load())
        return;
    m_bootPoll.stop();
    if (m_boot.joinable())
        m_boot.join();
    quoin_session *session = nullptr;
    QString why;
    {
        std::lock_guard<std::mutex> lock(m_bootMutex);
        session = m_bootSession;
        m_bootSession = nullptr;
        why = m_bootError;
        m_bootError.clear();
    }
    m_booting = false;
    const bool cancelled = m_bootCancel;
    m_bootCancel = false;
    if (cancelled || !session) {
        // A cancel is the player leaving while the module loaded: the load still finishes (it is the
        // guest's own code, with no door to interrupt it), and what it produced is dropped here.
        if (session)
            quoin_session_free(session);
        if (!cancelled) {
            emit sessionFailed(why.isEmpty() ? QStringLiteral("The guest session could not start.") : why);
        }
        return;
    }
    m_session = session;
    m_paused=false;
    m_last = 0;
    m_paused=false;m_pointerActive=false;
    m_lastFrame = QImage();
    m_heldKeys.clear();
    m_directKeys.clear();
    m_buffer.assign(static_cast<size_t>(m_bootWidth) * m_bootHeight * 4, 0);
    m_timer.start();
    emit runningChanged();
    emit log(QStringLiteral("Guest session started: %1").arg(m_bootPath));
    emit sessionReady();
}

bool Bridge::startDemo(int width, int height) {
    if (m_shutdown) return false;
    stop();
    m_paused=false;
    m_demo = quoin_demo_new(static_cast<uint32_t>(qBound(1, width, 4096)),
                            static_cast<uint32_t>(qBound(1, height, 4096)));
    if (!m_demo) {
        emit log(QStringLiteral("Could not create the demo session."));
        return false;
    }
    m_last = 0;
    m_paused=false;m_pointerActive=false;
    m_lastFrame = QImage();
    m_heldKeys.clear();
    m_directKeys.clear();
    m_buffer.clear();
    m_timer.start();
    emit runningChanged();
    emit log(QStringLiteral("Demo session %1x%2.").arg(width).arg(height));
    return true;
}

void Bridge::stop() {
    const bool wasRunning = m_demo != nullptr || m_session != nullptr || m_booting;
    m_timer.stop();
    m_bootPoll.stop();
    if (m_booting) m_bootCancel = true;
    if (m_boot.joinable()) m_boot.join();
    {
        std::lock_guard<std::mutex> lock(m_bootMutex);
        if (m_bootSession) {
            quoin_session_free(m_bootSession);
            m_bootSession = nullptr;
        }
        m_bootError.clear();
    }
    m_booting = false;
    m_bootFinished = false;
    if (m_session) {
        quoin_session_stop(m_session);
        quoin_session_free(m_session);
        m_session = nullptr;
    }
    if (m_demo) {
        quoin_demo_free(m_demo);
        m_demo = nullptr;
    }
    m_last = 0;
    m_paused=false;m_pointerActive=false;
    m_lastFrame = QImage();
    m_heldKeys.clear();
    m_directKeys.clear();
    // The session is going away, so a release still waiting for its turn has nothing left to reach.
    m_pointerUpTimer.stop();
    m_pointerUpPending = false;
    m_pointerMoveTimer.stop();
    m_pointerMovePending = false;
    if (wasRunning)
        emit runningChanged();
}

void Bridge::finishSession() {
    QString why;
    if (m_session) {
        char *raw = quoin_session_error(m_session);
        if (raw) {
            why = QString::fromUtf8(raw).trimmed();
            quoin_string_free(raw);
        }
    }
    stop();
    emit sessionEnded(why);
}

void Bridge::pause(bool paused) {
    if (paused) {
        releaseAllKeys();
        flushPointerMove();
        flushPointerUp();
        if (m_pointerActive) sendPointer("up",m_lastPointerX,m_lastPointerY,true);
    }
    m_paused=paused;
    if (m_session) {
        quoin_session_pause(m_session, paused ? 1 : 0);
        return;
    }
    if (!m_demo)
        return;
    if (paused)
        m_timer.stop();
    else
        m_timer.start();
}

QString Bridge::saveScreenshot() {
    if (m_lastFrame.isNull())
        return QString();
    const QString name = QStringLiteral("quoin-%1.png").arg(
        QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")));
    const QString path = QDir(QCoreApplication::applicationDirPath()).filePath(name);
    return m_lastFrame.save(path, "PNG") ? path : QString();
}

bool Bridge::saveFrameTo(const QString &path) const {
    return !m_lastFrame.isNull() && m_lastFrame.save(path, "PNG");
}

bool Bridge::avkHeld(const QString &avk) const {
    if (m_directKeys.contains(avk)) return true;
    for (const auto &held : m_heldKeys) if (held.avk == avk) return true;
    return false;
}

void Bridge::keyEvent(int key, int modifiers, bool down, bool external, quint32 scanCode) {
    const QString identity=scanCode ? QStringLiteral("scan:%1").arg(scanCode) : QString::number(key);
    if (key <= 0 || (down && m_paused) || (!m_demo && !m_session))
        return;

    const uint32_t bits = brewModifiers(modifiers, external);

    if (down) {
        // One physical key is either down or up, whatever modifiers happen to be held when it goes
        // down: keying this by the binding would let a second press slip through with Shift down, and
        // its release would then look for a binding the press never stored.
        if (m_heldKeys.contains(identity))
            return;
        if (!m_inputLoaded)
            reloadInputMap();
        // A pack with a profile of its own resolves against that and nothing else; see the note on
        // `Bindings` in the header for why this is a replacement rather than a layer.
        const QString avk = avkFor(key, modifiers);
        if (avk.isEmpty())
            return;
        const QByteArray name = avk.toUtf8();
        const uint32_t code = quoin_avk_code(name.constData());
        if (code == 0)
            return;
        const bool alreadyHeld = avkHeld(avk);
        m_heldKeys.insert(identity, HeldKey{avk, key, modifiers});
        if (!alreadyHeld && m_session)
            quoin_session_press(m_session, code, bits, external ? 1 : 0);
        else if (!alreadyHeld && m_demo)
            quoin_demo_key(m_demo, code, bits, 1, external ? 1 : 0);
        emit keyInputEvent(avk, key, modifiers, true, external);
        return;
    }

    // The modifiers a release arrives with are not necessarily the ones the press went down with — the
    // player can let go of Ctrl first — so the binding that comes back up is the remembered one.
    const HeldKey held = m_heldKeys.take(identity);
    if (held.avk.isEmpty())
        return;
    const QByteArray name = held.avk.toUtf8();
    const uint32_t code = quoin_avk_code(name.constData());
    if (code == 0)
        return;
    if (!avkHeld(held.avk)) {
        if (m_session) quoin_session_release(m_session, code, bits, external ? 1 : 0);
        else if (m_demo) quoin_demo_key(m_demo, code, bits, 0, external ? 1 : 0);
    }
    emit keyInputEvent(held.avk, held.key, held.modifiers, false, external);
}

void Bridge::keyRepeat(int key, int /*modifiers*/, quint32 scanCode) {
    const QString identity=scanCode ? QStringLiteral("scan:%1").arg(scanCode) : QString::number(key);
    if (key <= 0 || !m_session || m_paused)
        return;
    const auto held = m_heldKeys.constFind(identity);
    if (held == m_heldKeys.constEnd())
        return;
    const QByteArray name = held->avk.toUtf8();
    const uint32_t code = quoin_avk_code(name.constData());
    if (code == 0)
        return;
    const uint32_t bits = brewModifiers(held->modifiers, true);
    quoin_session_repeat(m_session, code, bits, 1);
}

QString Bridge::rotatedAvk(const QString &avk,int degrees) {
    const QStringList directions={QStringLiteral("AVK_UP"),QStringLiteral("AVK_RIGHT"),QStringLiteral("AVK_DOWN"),QStringLiteral("AVK_LEFT")};
    const auto index=directions.indexOf(avk);
    return index<0 ? avk : directions[(index+4-(((degrees/90)%4+4)%4))%4];
}

QString Bridge::avkFor(int key, int modifiers) {
    if (!m_inputLoaded)
        reloadInputMap();
    // A pack with a profile of its own resolves against that and nothing else.
    const Bindings *table = &m_default;
    if (!m_packKey.isEmpty()) {
        const auto found = m_profiles.constFind(m_packKey);
        if (found != m_profiles.constEnd())
            table = &found.value();
    }
    const QString binding = bindingOf(key, modifiers);
    QString avk = table->combos.value(binding);
    if (avk.isEmpty())
        avk = table->primary.value(binding);
    return rotatedAvk(avk,rotation());
}

void Bridge::keyChar(int character, int modifiers, bool external) {
    if (m_paused || character <= 0 || character > 0xFFFF)
        return;
    const uint32_t bits = brewModifiers(modifiers, external);
    if (m_session)
        quoin_session_char(m_session, static_cast<uint32_t>(character), bits,
                           external ? 1 : 0);
    emit charInputEvent(QString(QChar(character)), static_cast<int>(bits), external);
}

void Bridge::keyUpdateChar(int character, int modifiers, bool external) {
    if (m_paused || character <= 0 || character > 0xFFFF)
        return;
    const uint32_t bits = brewModifiers(modifiers, external);
    if (m_session)
        quoin_session_update_char(m_session, static_cast<uint32_t>(character), bits,
                                  external ? 1 : 0);
    emit charUpdateEvent(QString(QChar(character)), static_cast<int>(bits), external);
}

void Bridge::keyAvk(const QString &avk, int modifiers, bool down) {
    if (avk.isEmpty() || (down && m_paused) || (!m_session && !m_demo))
        return;
    const QByteArray name = avk.toUtf8();
    const uint32_t code = quoin_avk_code(name.constData());
    if (code == 0)
        return;
    const bool wasHeld=avkHeld(avk);
    if (down) {
        if (m_directKeys.contains(avk)) return;
        m_directKeys.insert(avk);
    } else if (!m_directKeys.remove(avk)) return;
    const bool nowHeld=avkHeld(avk);
    const uint32_t bits=brewModifiers(modifiers,true);
    if (wasHeld != nowHeld) {
        if (m_session) {
            if (down) quoin_session_press(m_session,code,bits,1);
            else quoin_session_release(m_session,code,bits,1);
        } else if (m_demo) quoin_demo_key(m_demo,code,bits,down ? 1 : 0,1);
    }
    // No key behind this one: the caller asked for an AVK by name (the input method cancelling a
    // composition), so there is no keyboard key to report and the HUD shows the name alone.
    emit keyInputEvent(avk, 0, 0, down, true);
}

void Bridge::releaseAllKeys() {
    if (m_heldKeys.isEmpty() && m_directKeys.isEmpty())
        return;
    // Copy first: emitting keyInputEvent lets QML change the mapping page while this loop runs.
    const QHash<QString, HeldKey> held = m_heldKeys;
    const QSet<QString> direct=m_directKeys;
    QSet<QString> released=direct;
    for (const auto &key : held) released.insert(key.avk);
    m_heldKeys.clear();
    m_directKeys.clear();
    for (const auto &avk : released) {
        const uint32_t code=quoin_avk_code(avk.toUtf8().constData());
        if (m_session) quoin_session_release(m_session,code,0,1);
        else if (m_demo) quoin_demo_key(m_demo,code,0,0,1);
    }
    for (auto it = held.constBegin(); it != held.constEnd(); ++it) {
        const QByteArray name = it.value().avk.toUtf8();
        const uint32_t code = quoin_avk_code(name.constData());
        if (code == 0)
            continue;
        // No modifiers on these releases: the window has already lost the keyboard, so which modifiers
        // were down is unknowable. The code is what stops the guest repeating the key.
        emit keyInputEvent(it.value().avk, it.value().key, it.value().modifiers, false, true);
    }
    for (const auto &avk : direct) emit keyInputEvent(avk,0,0,false,true);
}

void Bridge::sendPointer(const char *name, int x, int y, bool up) {
    const uint32_t event = quoin_pointer_code(name);
    if (event == 0)
        return;
    m_pointerActive=!up;m_lastPointerX=x;m_lastPointerY=y;
    if (m_session)
        quoin_session_contact(m_session, event, x, y);
    emit pointerEvent(x, y, up);
}

void Bridge::flushPointerUp() {
    if (!m_pointerUpPending)
        return;
    m_pointerUpPending = false;
    sendPointer("up", m_pointerUpX, m_pointerUpY, true);
}

void Bridge::pointerDown(int x, int y) {
    if (m_paused) return;
    // Never let a new press overtake the previous release or the last move: the guest must see them in
    // the order the player made them.
    flushPointerUp();
    flushPointerMove();
    sendPointer("down", x, y, false);
    m_pointerDownAt = m_pointerClock.elapsed();
}

void Bridge::pointerMove(int x, int y) {
    if (m_paused || !m_pointerActive) return;
    const qint64 now = m_pointerClock.elapsed();
    if (m_pointerMovePending || now - m_lastPointerMoveAt < kPointerMoveInterval) {
        m_pointerMovePending = true;
        m_pointerMoveX = x;
        m_pointerMoveY = y;
        if (!m_pointerMoveTimer.isActive()) {
            const qint64 wait = std::max<qint64>(0, kPointerMoveInterval - (now - m_lastPointerMoveAt));
            m_pointerMoveTimer.start(static_cast<int>(wait) + 1);
        }
        return;
    }
    sendPointer("move", x, y, false);
    m_lastPointerMoveAt = now;
}

void Bridge::flushPointerMove() {
    if (!m_pointerMovePending)
        return;
    m_pointerMovePending = false;
    m_pointerMoveTimer.stop();
    sendPointer("move", m_pointerMoveX, m_pointerMoveY, false);
    m_lastPointerMoveAt = m_pointerClock.elapsed();
}

void Bridge::pointerUp(int x, int y) {
    // The last position the finger was at is part of the gesture: hand the guest the move it was waiting
    // for, then the release at the same place.
    flushPointerMove();
    const qint64 heldFor = m_pointerClock.elapsed() - m_pointerDownAt;
    if (heldFor >= kMinimumPointerHold) {
        sendPointer("up", x, y, true);
        return;
    }
    m_pointerUpPending = true;
    m_pointerUpX = x;
    m_pointerUpY = y;
    m_pointerUpTimer.start(static_cast<int>(kMinimumPointerHold - heldFor) + 1);
}

void Bridge::tick() {
    if (m_session) {
        quoin_frame_info info{};
        const size_t written =
            quoin_session_copy_frame(m_session, m_buffer.data(), m_buffer.size(), &info);
        if (written == 0) {
            if (!quoin_session_running(m_session))
                finishSession();
            return;
        }
        if (written > m_buffer.size()) {
            m_buffer.resize(written);
            return;
        }
        if (info.presentations == m_last)
            return;
        m_last = info.presentations;

        const QImage view(m_buffer.data(), static_cast<int>(info.width),
                          static_cast<int>(info.height),
                          static_cast<int>(info.width) * 4, QImage::Format_RGBA8888);
        m_lastFrame = view.copy();
        emit frameReady(m_lastFrame, info.presentations);
        return;
    }

    if (!m_demo)
        return;

    quoin_frame_info info{};
    size_t needed = quoin_demo_copy_frame(m_demo, nullptr, 0, &info);
    if (needed == 0)
        return;
    if (m_buffer.size() < needed)
        m_buffer.resize(needed);

    const size_t written =
        quoin_demo_copy_frame(m_demo, m_buffer.data(), m_buffer.size(), &info);
    if (written == 0 || written > m_buffer.size() || info.presentations == m_last)
        return;
    m_last = info.presentations;

    const QImage view(m_buffer.data(), static_cast<int>(info.width),
                      static_cast<int>(info.height), static_cast<int>(info.width) * 4,
                      QImage::Format_RGBA8888);
    m_lastFrame = view.copy();
    emit frameReady(m_lastFrame, info.presentations);
}
