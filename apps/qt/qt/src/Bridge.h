#pragma once
#include <QSet>
class QQuickWindow;
class QQuickItem;

#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <QHash>
#include <QImage>
#include <QObject>
#include <QSettings>
#include <QTimer>
#include <QUrl>
#include <QVariantList>
#include <QVector>
#include <atomic>
#include <mutex>
#include <thread>
#include <vector>

#include "WifiHost.h"

struct quoin_demo;
struct quoin_session;
struct quoin_log_filter;

class Bridge : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList packs READ packs NOTIFY packsChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QString releaseNoticeSource READ releaseNoticeSource CONSTANT)
    Q_PROPERTY(QString dataDir READ dataDir CONSTANT)
    /// The resolved saved library root. Built-in mode resolves data/ beside the executable;
    /// custom mode stores an absolute path. Old libraryRoot settings remain readable.
    Q_PROPERTY(QString libraryRoot READ libraryRoot WRITE setLibraryRoot NOTIFY settingsChanged)
    Q_PROPERTY(bool librarySetupComplete READ librarySetupComplete NOTIFY settingsChanged)
    Q_PROPERTY(bool logPrivacy READ logPrivacy WRITE setLogPrivacy NOTIFY logPrivacyChanged)
    Q_PROPERTY(QVariantMap appearance READ appearance WRITE setAppearance NOTIFY appearanceChanged)
    Q_PROPERTY(QString inputMapPath READ inputMapPath CONSTANT)
    // Settings the window writes and reads back on the next start. A run reads them when it boots, so
    // a change here is "next time" — the same contract the graphics page has.
    Q_PROPERTY(bool soundEnabled READ soundEnabled WRITE setSoundEnabled NOTIFY settingsChanged)
    Q_PROPERTY(bool scanOnStart READ scanOnStart WRITE setScanOnStart NOTIFY settingsChanged)
    // `auto` follows the machine; a code names a catalogue. Changing it takes effect immediately.
    Q_PROPERTY(QString language READ language WRITE setLanguage NOTIFY languageChanged)
    // The device file the next run boots on. Empty is the built-in handset.
    Q_PROPERTY(QString deviceFile READ deviceFile WRITE setDeviceFile NOTIFY settingsChanged)
    // The generation and operator a launch answers as. "auto" leaves it to the pack's own
    // declaration and the device profile; a named value overrides both, like --platform/--carrier.
    Q_PROPERTY(QString platformName READ platformName WRITE setPlatformName NOTIFY settingsChanged)
    Q_PROPERTY(QString carrierName READ carrierName WRITE setCarrierName NOTIFY settingsChanged)
    // The paid-content authorization profile the next run answers from. Empty is the reference
    // machine: no iPremium/collect class is answered at all, so a title that asks is refused.
    Q_PROPERTY(QString authProfile READ authProfile WRITE setAuthProfile NOTIFY settingsChanged)
    // Which decoder the next run uses: `rust` (the built-in one), `ffmpeg` or `vgmstream`. A
    // build without that feature keeps `rust` whatever this says.
    Q_PROPERTY(QString decoder READ decoder WRITE setDecoder NOTIFY settingsChanged)
    // The sound bank the next run plays through. Empty is the built-in tone tables.
    Q_PROPERTY(QString soundBank READ soundBank WRITE setSoundBank NOTIFY settingsChanged)
    // The bitmap face the next run draws the guest's body text with. Empty is the machine's own
    // font, rasterized at the device's size.
    Q_PROPERTY(QString font READ font WRITE setFont NOTIFY settingsChanged)
    // What every title is told the handset answers: 32 (the default), 16, or 8. A pack can draw a
    // different way for each, and this is the player's switch when one of them fits a title better.
    Q_PROPERTY(int colorDepth READ colorDepth WRITE setColorDepth NOTIFY settingsChanged)
    // How the upscaled picture is sampled: 0 nearest (keeps pixel art crisp), 1 linear, 2 enhanced
    // (a local-contrast pass at the game's own resolution before the upscale).
    Q_PROPERTY(int scaleFilter READ scaleFilter WRITE setScaleFilter NOTIFY settingsChanged)
    // 0..100: how much the enhanced mode sharpens.
    Q_PROPERTY(int sharpen READ sharpen WRITE setSharpen NOTIFY settingsChanged)
    // Colour controls, in percent: 100 is the game's own picture.
    Q_PROPERTY(int saturation READ saturation WRITE setSaturation NOTIFY settingsChanged)
    Q_PROPERTY(int contrast READ contrast WRITE setContrast NOTIFY settingsChanged)
    Q_PROPERTY(int gamma READ gamma WRITE setGamma NOTIFY settingsChanged)
    // A scanline overlay drawn by the run view, not by the guest frame.
    // 0 = host-side CPU passes, 1 = one GPU shader (QQuickRhiItem).
    Q_PROPERTY(int processing READ processing WRITE setProcessing NOTIFY settingsChanged)
    // 0/90/180/270: how far the handset's screen is turned in the run view.
    Q_PROPERTY(int rotation READ rotation WRITE setRotation NOTIFY settingsChanged)
    // Window shortcuts (Qt key codes), rebindable on the input page.
    Q_PROPERTY(int shortcutRotate READ shortcutRotate WRITE setShortcutRotate NOTIFY settingsChanged)
    Q_PROPERTY(int shortcutPause READ shortcutPause WRITE setShortcutPause NOTIFY settingsChanged)
    Q_PROPERTY(int shortcutScreenshot READ shortcutScreenshot WRITE setShortcutScreenshot NOTIFY settingsChanged)
    Q_PROPERTY(int shortcutExit READ shortcutExit WRITE setShortcutExit NOTIFY settingsChanged)
    // Set by the run view when the GPU item could not build its pipeline; the settings page says so.
    Q_PROPERTY(bool gpuFailed READ gpuFailed WRITE setGpuFailed NOTIFY settingsChanged)
    Q_PROPERTY(bool crtFilter READ crtFilter WRITE setCrtFilter NOTIFY settingsChanged)
    // 0..100: how strongly the scanlines darken the picture.
    Q_PROPERTY(int crtStrength READ crtStrength WRITE setCrtStrength NOTIFY settingsChanged)
    // A dark edge around the picture, the other half of the CRT look.
    Q_PROPERTY(bool crtVignette READ crtVignette WRITE setCrtVignette NOTIFY settingsChanged)
    // Whether a run draws the live frame-rate counter.
    Q_PROPERTY(bool fpsOverlay READ fpsOverlay WRITE setFpsOverlay NOTIFY settingsChanged)
    // How each radio answers a title: follow the machine's own adapter (0), live only inside
    // QuoinHLE (1), or report no radio at all (2). The machine's network is chosen in the operating
    // system; this window never picks a network or a device.
    Q_PROPERTY(int wifiMode READ wifiMode WRITE setWifiMode NOTIFY settingsChanged)
    Q_PROPERTY(int btMode READ btMode WRITE setBtMode NOTIFY settingsChanged)
    // What the row prints left of the three-way control: a connection state the page turns into a
    // sentence ("connected to <name>", "internal", "not connected").
    Q_PROPERTY(QString wifiStatus READ wifiStatus NOTIFY settingsChanged)
    Q_PROPERTY(QString wifiSsid READ wifiSsid NOTIFY settingsChanged)
    Q_PROPERTY(QString btStatus READ btStatus NOTIFY settingsChanged)
    Q_PROPERTY(QString btName READ btName NOTIFY settingsChanged)
    // The name this instance shows on the internal network. Kept short; it is what another instance
    // will see once discovery exists.
    Q_PROPERTY(QString instanceName READ instanceName WRITE setInstanceName NOTIFY settingsChanged)
    // The window title, with the instance name when this window is one of several.
    Q_PROPERTY(QString windowTitle READ windowTitle NOTIFY settingsChanged)
    // The language the window is actually showing, as opposed to the one that was asked for.
    Q_PROPERTY(QString languageInEffect READ languageInEffect CONSTANT)
    // What the setting said when this process started: the two differ until a restart.
    Q_PROPERTY(QString startupLanguage READ startupLanguage CONSTANT)

public:
    Q_INVOKABLE QString localFilePath(const QUrl &url) const { return url.toLocalFile(); }
    explicit Bridge(QObject *parent = nullptr);
    ~Bridge() override;

    QVariantList packs() const { return m_packs; }
    bool running() const { return m_demo != nullptr || m_session != nullptr; }
    QString version() const;
    QString releaseNoticeSource() const;
    Q_INVOKABLE QString readReleaseNoticeState() const;
    Q_INVOKABLE bool claimReleaseNoticeState(const QString &expected, const QString &state);
    Q_INVOKABLE bool setReleaseNoticeDisabled(bool disabled);
    QString dataDir() const;
    QString libraryRoot() const;
    void setLibraryRoot(const QString &path);
    bool librarySetupComplete() const;
    bool logPrivacy() const;
    void setLogPrivacy(bool enabled);
    Q_INVOKABLE QString filterLogText(const QString &text) const;
    Q_INVOKABLE void resetLogFilter();
    Q_INVOKABLE int logTextBytes(const QString &text) const { return int(text.toUtf8().size()); }
    Q_SIGNAL void logPrivacyChanged();
    Q_INVOKABLE QString configureLibrary(const QString &path, bool builtin);
    Q_INVOKABLE QString libraryFolderError(const QString &path, bool builtin) const;
    QVariantMap appearance() const;
    Q_INVOKABLE void resetPreferences(bool appearanceOnly);
    void setAppearance(const QVariantMap &value);
    /// Where the library looks when nobody has chosen: `data/` beside the executable, which is the
    /// layout this build ships. The `Game/` folder is no longer read.
    Q_INVOKABLE QString defaultLibraryRoot() const;
    QString inputMapPath() const;
    bool soundEnabled() const;
    void setSoundEnabled(bool on);
    bool scanOnStart() const;
    void setScanOnStart(bool on);
    QString language() const;
    void setLanguage(const QString &code);

    QString deviceFile() const;
    void setDeviceFile(const QString &path);
    /// The generation/operator a device profile implies, written into `settings` exactly as
    /// `setDeviceFile` writes them. `main` uses it for `--choose-device`, so the preset has one copy.
    static void applyDevicePreset(QSettings &settings, const QString &path);
    QString platformName() const;
    void setPlatformName(const QString &name);
    QString carrierName() const;
    void setCarrierName(const QString &name);
    QString authProfile() const;
    void setAuthProfile(const QString &path);
    QString decoder() const;
    void setDecoder(const QString &name);
    QString soundBank() const;
    void setSoundBank(const QString &path);
    QString font() const;
    void setFont(const QString &path);
    int colorDepth() const;
    void setColorDepth(int depth);
    int scaleFilter() const;
    void setScaleFilter(int filter);
    int sharpen() const;
    void setSharpen(int amount);
    int saturation() const;
    void setSaturation(int percent);
    int contrast() const;
    void setContrast(int percent);
    int gamma() const;
    void setGamma(int percent);
    int processing() const;
    void setProcessing(int mode);
    int rotation() const;
    void setRotation(int degrees);
    int shortcutRotate() const;
    void setShortcutRotate(int key);
    int shortcutPause() const;
    void setShortcutPause(int key);
    int shortcutScreenshot() const;
    void setShortcutScreenshot(int key);
    int shortcutExit() const;
    void setShortcutExit(int key);
    /// The key's label in the platform's own spelling ("R", "F2", "Esc").
    Q_INVOKABLE QString shortcutName(int key) const;
    /// One entry point for the input page's key capture.
    Q_INVOKABLE void setShortcut(const QString &action, int key);
    bool gpuFailed() const;
    void setGpuFailed(bool failed);
    bool crtFilter() const;
    void setCrtFilter(bool on);
    int crtStrength() const;
    void setCrtStrength(int percent);
    bool crtVignette() const;
    void setCrtVignette(bool on);
    bool fpsOverlay() const;
    void setFpsOverlay(bool on);

    int wifiMode() const;
    void setWifiMode(int mode);
    int btMode() const;
    void setBtMode(int mode);
    // "connected", "disconnected", "internal" or "off".
    QString wifiStatus() const;
    QString wifiSsid() const;
    QString btStatus() const;
    QString btName() const;
    QString instanceName() const;
    void setInstanceName(const QString &name);
    QString windowTitle() const;
    // Start a second QuoinHLE process, so another game can run beside this one.
    Q_INVOKABLE void openNewWindow();
    // The manager's own controls: stop any session, then either relaunch the executable or quit it.
    Q_INVOKABLE void restartApp();
    /// Stop every worker thread this bridge owns and wait for it.
    ///
    /// The worker threads touch Qt (`QSettings`, `QString`, `tr`), and a thread that is still alive
    /// while Qt's globals are being torn down dies inside `QSystemLocale::query` at thread exit — the
    /// crash-on-close this fixes. `aboutToQuit` calls it, so the order is: threads first, Qt second.
    Q_INVOKABLE void shutdown();
    Q_INVOKABLE void quitApp();
    /// Compatibility alias: gracefully stop workers, flush settings and quit.
    Q_INVOKABLE void hardExit();
    // Start this pack in a clone space: a new window whose writes land in their own directory, so
    // the same game can run twice with two independent saves.
    Q_INVOKABLE void startClone(const QString &path, int width, int height);
    // Every clone space this pack has, newest first: `{ name, updated }`.
    Q_INVOKABLE QVariantList cloneSpaces(const QString &path) const;
    Q_INVOKABLE QString legacyCloneDirectory(const QString &path) const;
    // Start the pack in a named space; an empty name makes a new one.
    Q_INVOKABLE void startCloneIn(const QString &path, int width, int height, const QString &space);
    Q_INVOKABLE bool deleteCloneSpace(const QString &path, const QString &space);
    // Open the operating system's own network page; the network itself is chosen there, not here.
    Q_INVOKABLE void openNetworkSettings();
    // What the guest's `IWIFI` sees through the platform seam, for the page's own test.
    Q_INVOKABLE QString wifiGuestReport();
    QString languageInEffect() const;
    QString startupLanguage() const { return m_startupLanguage; }

    /// One string in a language other than the installed one.
    Q_INVOKABLE QString translateIn(const QString &code, const QString &context, const QString &source);
    /// The decoders this build carries.
    Q_INVOKABLE QVariantMap audioInfo() const;
    /// The sound banks on offer — the built-in tables and the player's `.sf2` files — as
    /// `{name, path, builtin, size}`.
    Q_INVOKABLE QVariantList soundBanks() const;
    Q_INVOKABLE QString soundBankDir() const;
    Q_INVOKABLE bool importSoundBanks(const QVariantList &paths);
    Q_INVOKABLE bool deleteSoundBank(const QString &path);
    /// Copy one bank out to `target` — the single-file export beside the bundle one.
    Q_INVOKABLE bool exportSoundBank(const QString &source, const QString &target);
    /// Bundle `paths` into `archive` (a .zip).
    Q_INVOKABLE bool exportSoundBanks(const QVariantList &paths, const QString &archive);
    /// Unpack `archive` into the sound-bank directory; returns how many files arrived, or -1.
    Q_INVOKABLE int importSoundBankArchive(const QString &archive);

    /// The faces on offer — the machine's own and the player's `.bbf` files — as
    /// `{name, path, builtin, size, cell, readable}`.
    Q_INVOKABLE QVariantList fonts() const;
    Q_INVOKABLE QString fontsDir() const;
    /// Import `.bbf` files, or `.ttf`/`.otf` ones converted on the way in. A CJK face is rasterized
    /// for a second or two, so this runs on a worker and answers with `fontImportFinished`.
    Q_INVOKABLE void importFonts(const QVariantList &paths);
    Q_INVOKABLE bool deleteFont(const QString &path);
    Q_INVOKABLE bool exportFont(const QString &source, const QString &target);
    Q_INVOKABLE bool exportFonts(const QVariantList &paths, const QString &archive);
    /// Unpack `archive` into the font directory, converting any TrueType files inside.
    Q_INVOKABLE int importFontArchive(const QString &archive);

    /// A device document as the core writes it: `path` names a device file, empty is the built-in one.
    Q_INVOKABLE QString deviceProfileText(const QString &path) const;
    /// A short name and a one-line spec for a device profile, for the sidebar's selector.
    Q_INVOKABLE QString deviceTitle(const QString &path) const;
    Q_INVOKABLE QString deviceSummary(const QString &path) const;
    /// Empty when the document would load, otherwise the reader's complaint.
    Q_INVOKABLE QString deviceCheck(const QString &text) const;
    /// The device files on offer — the shipped ones and the player's own — as
    /// `{name, path, builtin, model, chip, width, height}`.
    Q_INVOKABLE QVariantList deviceProfiles() const;
    /// Where a saved profile goes: the player's own directory, never the shipped assets.
    Q_INVOKABLE QString devicesDir() const;
    /// A free path in the player's own device directory, named after `stem`.
    Q_INVOKABLE QString newDevicePath(const QString &stem) const;
    /// Remove a profile this bridge wrote. Shipped profiles are read-only and refused.
    Q_INVOKABLE bool deleteDeviceFile(const QString &path) const;
    Q_INVOKABLE bool saveDeviceFile(const QString &path, const QString &text);
    /// The authorization profiles on offer — the shipped ones and the player's own — as
    /// `{name, path, own, ok, subscriber, default, apps, error}`.
    Q_INVOKABLE QVariantList authProfiles() const;
    /// What one profile says, read through the core's own reader:
    /// `{ok, subscriber, user, default, apps, error}`.
    Q_INVOKABLE QVariantMap authProfileFacts(const QString &path) const;
    /// Empty when the document would load, otherwise the reader's complaint.
    Q_INVOKABLE QString authCheck(const QString &text) const;
    /// A profile that authorizes nothing, with the format spelled out for the editor.
    Q_INVOKABLE QString authTemplate() const;
    /// Where a saved profile goes: the player's own directory, never the shipped assets.
    Q_INVOKABLE QString authDir() const;
    /// A free path in the player's own authorization directory, named after `stem`.
    Q_INVOKABLE QString newAuthPath(const QString &stem) const;
    Q_INVOKABLE bool saveAuthProfile(const QString &path, const QString &text);
    /// Remove a profile this bridge wrote. Shipped profiles are read-only and refused.
    Q_INVOKABLE bool deleteAuthProfile(const QString &path) const;
    /// Hands a directory to the desktop's own file manager. False when the path is not there.
    Q_INVOKABLE bool openPath(const QString &path) const;

    Q_INVOKABLE QString loadInputMap() const;
    Q_INVOKABLE bool saveInputMap(const QString &json);
    Q_INVOKABLE bool inputMapExists() const;
    Q_INVOKABLE void keyEvent(int key, int modifiers, bool down, bool external, quint32 scanCode=0);
    /// One auto-repeat from the window's keyboard while the key is held.
    Q_INVOKABLE bool hasGameBinding(int key,int modifiers) {return !avkFor(key,modifiers).isEmpty();}
    Q_INVOKABLE void keyRepeat(int key, int modifiers, quint32 scanCode=0);
    Q_INVOKABLE void keyChar(int character, int modifiers, bool external);
    Q_INVOKABLE void keyUpdateChar(int character, int modifiers, bool external);
    Q_INVOKABLE void keyAvk(const QString &avk, int modifiers, bool down);
    Q_INVOKABLE void releaseAllKeys();
    // Which pack's profile the following key events resolve against. Empty means the default table.
    // The window owns the naming (it is the side that scanned the pack), so this only stores it.
    Q_INVOKABLE void selectPack(const QString &key);
    // True when the mapping file was redirected (QUOIN_INPUT_MAP). A test uses it to refuse to write to
    // a real player's configuration.
    Q_INVOKABLE bool inputMapOverridden() const;

    // Pointer contacts, already in guest pixels: the front end does the scale and rotation because it
    // is the side that knows how the frame was drawn.
    Q_INVOKABLE void pointerDown(int x, int y);
    Q_INVOKABLE void pointerMove(int x, int y);
    Q_INVOKABLE void pointerUp(int x, int y);

    // The mapping file's own two operations: the page reads and writes whole documents through these,
    // so import and export use the same bytes the runtime does.
    // The system clipboard: the log view copies a line or a whole filtered log through this.
    Q_INVOKABLE void copyText(const QString &text);
    Q_INVOKABLE QString clipboardText() const;
    Q_INVOKABLE QString readTextFile(const QString &path) const;
    Q_INVOKABLE bool writeTextFile(const QString &path, const QString &text);

    Q_INVOKABLE void scan(const QString &root);
    Q_INVOKABLE bool importGames(const QVariantList &paths, const QString &root);
    Q_SIGNAL void gameImportFinished(const QString &report);
    /// True between the walk's first answer and the last pack: the library paints a progress bar.
    Q_INVOKABLE bool scanning() const { return m_scanning; }
    /// The games actually played, most recent first, as `{path, title, build, width, height}`. The
    /// window joins these with the library it has just scanned, so a card can carry the pack's icon.
    Q_INVOKABLE QVariantList recentPacks() const;
    /// Records `pack` as just played: it moves to the front and the list keeps the last few.
    Q_INVOKABLE void notePlayed(const QVariantMap &pack);
    /// Where a pack's own icon is written for the window to load.
    Q_INVOKABLE QString iconCacheDir() const;
    // Starts loading the module on a worker thread and answers whether the load was begun. The run
    // itself begins with `sessionReady`, so a pack whose `AEEMod_Load` takes seconds no longer freezes
    // the window on the launch overlay — which is what "stuck on the starting screen" was.
    Q_INVOKABLE bool startPack(const QString &path, int width, int height);
    /// The same launch with the handset named for this run only.
    ///
    /// `device` empty means the reference machine, a path means that profile — and neither touches the
    /// setting, which is the point: a drawer that offers a handset has to be able to hand it to one
    /// launch without changing what every other launch uses afterwards.
    Q_INVOKABLE bool startPackAt(const QString &path, int width, int height,
                                 const QString &device);
    Q_INVOKABLE bool starting() const { return m_booting; }
    Q_INVOKABLE bool startDemo(int width, int height);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void pause(bool paused);
    Q_INVOKABLE QString saveScreenshot();
    /// The frame as the bridge holds it, written to `path`. A frame carries the guest's screen alone;
    /// a window grab carries whatever the window composed. Saving both is how the two are told apart.
    Q_INVOKABLE bool saveFrameTo(const QString &path) const;

signals:
    void packsChanged();
    // The library arrives one pack at a time: `scanStarted` carries the count the walk found, so the
    // progress bar has its denominator before the first manifest is read.
    void scanStarted(int total);
    void scanPack(const QVariantMap &pack);
    void scanProgress(int done, int total);
    void scanFinished(int count);
    // The walk could not be started at all; the reason is the folder it was pointed at.
    void scanFailed(const QString &root);
    void recentChanged();
    // The font list changed (an import landed) or an import finished with its tally.
    void fontsChanged();
    void fontImportStarted(int count);
    void fontImportFinished(int imported, int failed);
    void runningChanged();
    void frameReady(const QImage &image, quint32 presentations);
    void keyInputEvent(const QString &avk, int key, int modifiers, bool down, bool external);
    void charInputEvent(const QString &text, int modifiers, bool external);
    void charUpdateEvent(const QString &text, int modifiers, bool external);
    void pointerEvent(int x, int y, bool up);
    void sessionEnded(const QString &reason);
    // The module finished loading: the session is live and frames will follow.
    void sessionReady();
    // It did not load. The reason is the loader's own words, not a status code.
    void sessionFailed(const QString &reason);

    void log(const QString &text);
    void settingsChanged();
    void appearanceChanged();
    void languageChanged();

private:
    quoin_log_filter *m_logFilter = nullptr;
    std::thread m_gameImportWorker;
    bool m_importingGames = false;
    void tick();
    void finishSession();
    // Checks whether the worker's `quoin_session_new` has returned, and adopts or reports it.
    void pollBoot();
    // Hands the library's next packs to the window. The reading itself runs on `m_scanWorker`; this
    // drains what it has finished, so the interface draws while the rest of the tree is still read.
    void pollScan();
    void stopScan();
    // Hands an import's tally to the window once the worker has finished.
    void pollFontImport();
    void sendPointer(const char *name, int x, int y, bool up);
    /// The AVK a physical key + modifiers resolves to in the active table, or an empty name.
    QString avkFor(int key, int modifiers);
    void flushPointerUp();
    void flushPointerMove();
    // The mapping is read once and kept: a key press must not open and parse a file, and the watcher
    // says when the file it came from has been rewritten (the mapping page, or a hand edit).
    void reloadInputMap();
    /// The model, chip and screen of a device document, for the profile list.
    QVariantMap describeDevice(const QString &path) const;

    QVariantList m_packs;
    // The library read in flight. The walk and the per-pack reads happen on `m_scanWorker`; the
    // results wait here until the drain timer hands them to the window, which is what keeps a pack
    // that takes a moment to read from freezing the frame being drawn beside it.
    QTimer m_scanPoll;
    std::thread m_scanWorker;
    std::atomic<bool> m_scanCancel{false};
    std::atomic<bool> m_scanDone{false};
    std::atomic<bool> m_scanTotalKnown{false};
    std::mutex m_scanMutex;
    QVector<QVariantMap> m_scanQueue;
    int m_scanTotal = 0;
    int m_scanCount = 0;
    bool m_scanning = false;
    bool m_scanStarted = false;
    quoin_demo *m_demo = nullptr;
    quoin_session *m_session = nullptr;
    bool m_paused=false;
    bool m_pointerActive=false;
    int m_lastPointerX=0,m_lastPointerY=0;
    // Session-only: set when the run view's GPU item could not build its shader pipeline.
    bool m_gpuFailed = false;

    // The font import in flight. Rasterizing a CJK face takes a second or two, and the page must
    // keep drawing while it happens.
    std::thread m_fontWorker;
    std::atomic<bool> m_fontDone{false};
    std::atomic<bool> m_fontCancel{false};
    std::atomic<bool> m_fontBusy{false};
    std::mutex m_fontMutex;
    int m_fontImported = 0;
    int m_fontFailed = 0;
    QTimer m_fontPoll;

    // The load in flight. `m_boot` produces a session (or an error) that `pollBoot` adopts on this
    // thread: the runtime belongs to this thread once it is live, and only the loading does not.
    std::thread m_boot;
    std::atomic<bool> m_bootFinished{false};
    std::mutex m_bootMutex;
    quoin_session *m_bootSession = nullptr;
    QString m_bootError;
    bool m_booting = false;
    bool m_bootCancel = false;
    bool m_shutdown = false;
    /// Bumped by every scan (and by `stopScan`), so an earlier worker can tell
    /// that its results belong to a request nobody is waiting for any more.
    std::atomic<int> m_scanGeneration{0};
    QString m_bootPath;
    /// This window's name on the internal network. Per process, not per machine: two windows must
    /// not overwrite each other's idea of who they are.
    QString m_instanceName;
    /// The machine's WLAN, shared by the wireless page and the guest's `IWIFI`.
    WifiHost m_wifi;
    uint32_t m_bootWidth = 0;
    uint32_t m_bootHeight = 0;
    QTimer m_bootPoll;
    QTimer m_timer;
    std::vector<unsigned char> m_buffer;
    QImage m_lastFrame;
    quint32 m_last = 0;

    // One entry per key that is down, keyed by the key and the modifiers it went down with: a release
    // that arrives with different modifiers is still the same physical key, and the mapping it fired
    // has to be the one that comes back up. The key and modifiers are kept for the HUD, which cannot
    // reconstruct them from an `AVK_*` name.
    struct HeldKey {
        QString avk;
        int key = 0;
        int modifiers = 0;
    };
    QHash<QString, HeldKey> m_heldKeys;
    QSet<QString> m_directKeys;
    bool avkHeld(const QString &avk) const;
    static QString rotatedAvk(const QString &avk,int degrees);
    friend int runKeyHoldSelfTest(QQuickWindow *, QQuickItem *, Bridge *);

    // A tap shorter than this is held back so its release lands in a later turn than its press; see
    // the comment on `kMinimumPointerHold`.
    QTimer m_pointerUpTimer;
    QElapsedTimer m_pointerClock;
    bool m_pointerUpPending = false;
    int m_pointerUpX = 0;
    int m_pointerUpY = 0;
    qint64 m_pointerDownAt = 0;

    // A mouse reports far faster than a handset screen samples. One move per frame is the most the
    // guest can be said to have seen; the coordinates that arrive in between are superseded, not lost.
    QTimer m_pointerMoveTimer;
    bool m_pointerMovePending = false;
    int m_pointerMoveX = 0;
    int m_pointerMoveY = 0;
    qint64 m_lastPointerMoveAt = 0;

    QHash<QString, QString> m_primary;
    QHash<QString, QString> m_combos;
    // Per-pack overrides. A pack with an entry uses it *instead of* the default table, not on top of
    // it: a profile is a snapshot the player chose, and merging would let a later default quietly
    // re-bind a key inside it.
    struct Bindings {
        QHash<QString, QString> primary;
        QHash<QString, QString> combos;
    };
    Bindings m_default;
    QHash<QString, Bindings> m_profiles;
    QString m_packKey;
    QFileSystemWatcher m_inputWatcher;
    bool m_inputLoaded = false;
    QString m_startupLanguage;
};
