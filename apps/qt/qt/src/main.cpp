#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QIcon>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSettings>
#include <QTimer>
#include <QTemporaryDir>
#include <QLockFile>
#include <memory>
#include <QVariantMap>
#include <QtQml/qqml.h>

#include "Bridge.h"
#include "../tests/BridgeSelfTest.h"
#include "../tests/KeyHoldSelfTest.h"
#include "../tests/WorkspaceSelfTest.h"
#include "Language.h"
#include "GameItem.h"
#include "GameRhiItem.h"



int main(int argc, char *argv[]) {
    // The scene this front end draws is small enough that a single-threaded render loop costs nothing,
    // and the threaded one is not dependable on every machine: on a Windows 11 box with an Intel
    // integrated adapter the render thread stopped after the first frame — the splash froze at 40%,
    // a second window kept showing the first one's picture, and a stock Qt Quick window froze the same
    // way. The loop choice is a deployment fact here, not a tuning knob, so it is settled before the
    // application object exists; a caller that has already chosen one still wins.
    if (qEnvironmentVariableIsEmpty("QSG_RENDER_LOOP"))
        qputenv("QSG_RENDER_LOOP", "basic");

    QGuiApplication app(argc, argv);
    QGuiApplication::setApplicationName(QStringLiteral("QuoinHLE Desktop"));
    QGuiApplication::setOrganizationName(QStringLiteral("QuoinHLE"));
    const int workspaceHomeIndex = app.arguments().indexOf(QStringLiteral("--workspace-test-home"));
    const int workspaceTestIndex = app.arguments().indexOf(QStringLiteral("--workspace-self-test"));
    QString workspaceTestHome, workspaceTestMode;
    if (workspaceHomeIndex >= 0 && workspaceHomeIndex + 1 < app.arguments().size()
        && workspaceTestIndex >= 0 && workspaceTestIndex + 1 < app.arguments().size()) {
        workspaceTestHome = QFileInfo(app.arguments().at(workspaceHomeIndex + 1)).absoluteFilePath();
        workspaceTestMode = app.arguments().at(workspaceTestIndex + 1);
        qputenv("QUOIN_SETTINGS_HOME", (workspaceTestHome + "/settings").toUtf8());
        qputenv("QUOIN_DATA_HOME", (workspaceTestHome + "/data").toUtf8());
        QDir().mkpath(workspaceTestHome + "/games");
    }
    const QString settingsHome = qEnvironmentVariable("QUOIN_SETTINGS_HOME");
    if (!settingsHome.isEmpty()) {
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settingsHome);
    }
    if (workspaceTestMode == QStringLiteral("write")) { QSettings settings; settings.clear(); settings.sync(); }
    std::unique_ptr<QTemporaryDir> keyHoldHome;
    if (app.arguments().contains(QStringLiteral("--key-hold-self-test"))) {
        keyHoldHome = std::make_unique<QTemporaryDir>();
        if (!keyHoldHome->isValid()) return 80;
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, keyHoldHome->path() + "/settings");
        qputenv("QUOIN_DATA_HOME", keyHoldHome->path().toUtf8());
        qputenv("QUOIN_INPUT_MAP", (keyHoldHome->path() + "/input-map.json").toUtf8());
        // Make the test independent of both user bindings and the settings page's lazy defaults.
        QFile map(keyHoldHome->path() + "/input-map.json");
        if (!map.open(QIODevice::WriteOnly)) return 80;
        const QJsonObject keys {
            {QStringLiteral("AVK_RIGHT"), QJsonObject{{"k", int(Qt::Key_Right)}, {"m", 0}}},
            {QStringLiteral("AVK_LEFT"), QJsonObject{{"k", int(Qt::Key_Left)}, {"m", 0}}}
        };
        map.write(QJsonDocument(QJsonObject{{"keys", keys}, {"combos", QJsonArray{}}}).toJson());
        map.close();
    }
    if (app.arguments().contains(QStringLiteral("--bridge-self-test"))) return runBridgeSelfTest();
    // The task bar and title bar icon. It comes from the same artwork as the executable's own icon
    // (see `tools/make-icon.py`); PNG is decoded by QtGui itself, so no image plugin has to be found
    // for the window to be recognisable.
    QGuiApplication::setWindowIcon(QIcon(QStringLiteral(":/app-icon.png")));

    // The language comes from `QUOIN_LANG` when a test or a screenshot asks for one, and otherwise
    // from the setting the settings page writes — which starts as "ask the machine".
    const QString requested = qEnvironmentVariable("QUOIN_LANG");
    const QString language = requested.isEmpty()
        ? QSettings().value(QStringLiteral("language"), QStringLiteral("auto")).toString()
        : requested;
    quoin::installLanguage(language);

    // The library's default folder is `data/` beside the executable, and an instruction to "put
    // packs there" is only actionable if there is a there. Created on start when missing, so a fresh
    // copy of the application has a folder to drop games into instead of a path to make by hand.
    QDir(QCoreApplication::applicationDirPath()).mkpath(QStringLiteral("data"));

    QQuickStyle::setStyle(QStringLiteral("Material"));

    qmlRegisterType<Bridge>("QuoinNative", 1, 0, "Bridge");
    qmlRegisterType<GameItem>("QuoinNative", 1, 0, "GameItem");
    qmlRegisterType<GameRhiItem>("QuoinNative", 1, 0, "GameRhiItem");

    const QStringList arguments = app.arguments();
    // `--instance NAME`: which of several windows this process is. The bridge reads it from the
    // environment, so a spawned window keeps its own name without a second settings key.
    {
        const int index = arguments.indexOf(QStringLiteral("--instance"));
        if (index >= 0 && index + 1 < arguments.size())
            qputenv("QUOIN_INSTANCE_NAME", arguments.at(index + 1).toUtf8());
    }
    std::unique_ptr<QLockFile> spaceLock;
    qunsetenv("QUOIN_SPACE_DIR");
    // `--space DIR`: this window plays in a clone space — its own write layer over the same pack.
    {
        const int index = arguments.indexOf(QStringLiteral("--space"));
        if (index >= 0 && index + 1 < arguments.size()) {
            const QString space = QFileInfo(arguments.at(index + 1)).absoluteFilePath();
            if (QFileInfo(space).isSymLink() || !QDir().mkpath(space)) return 1;
            spaceLock = std::make_unique<QLockFile>(space + ".lock");
            spaceLock->setStaleLockTime(0);
            if (!spaceLock->tryLock(0)) { qWarning("clone space is already in use"); return 1; }
            qputenv("QUOIN_SPACE_DIR", space.toUtf8());
        }
    }
    // `--choose-device PATH`: the same choice the sidebar's handset popup makes, for a script or a
    // support session. The preset rules live in one place (`Bridge::applyDevicePreset`).
    {
        const int index = arguments.indexOf(QStringLiteral("--choose-device"));
        if (index >= 0 && index + 1 < arguments.size()) {
            QSettings settings;
            const QString path = QFileInfo(arguments.at(index + 1)).absoluteFilePath();
            settings.setValue(QStringLiteral("deviceFile"), path);
            Bridge::applyDevicePreset(settings, path);
            settings.sync();
        }
    }
    // `--auth-profile PATH`: the paid-content profile this window starts on, the same choice the
    // handset page's authorization row makes. An empty value goes back to the reference machine.
    {
        const int index = arguments.indexOf(QStringLiteral("--auth-profile"));
        if (index >= 0 && index + 1 < arguments.size()) {
            QSettings settings;
            const QString path = arguments.at(index + 1);
            settings.setValue(QStringLiteral("authProfile"),
                              path.isEmpty() ? QString() : QFileInfo(path).absoluteFilePath());
            settings.sync();
        }
    }
    const int scanIndex = arguments.indexOf(QStringLiteral("--scan"));
    QStringList importSources;
    for (int i = 0; i + 1 < arguments.size(); ++i)
        if (arguments.at(i) == QStringLiteral("--import-games")) importSources.append(arguments.at(++i));
    if (!importSources.isEmpty()) {
        const int into = arguments.indexOf(QStringLiteral("--into-root"));
        if (into < 0 || into + 1 >= arguments.size()) return 2;
        Bridge importer;
        QObject::connect(&importer, &Bridge::gameImportFinished, &app, [&app](const QString &report) {
            std::puts(qPrintable(report));
            const auto value = QJsonDocument::fromJson(report.toUtf8()).object();
            bool ok = !value.contains("error");
            for (const auto &entry : value.value("results").toArray()) ok = ok && entry.toObject().value("installed").toBool();
            app.exit(ok ? 0 : 3);
        });
        QVariantList paths; for (const auto &source : importSources) paths.append(source);
        QTimer::singleShot(0, &app, [&importer, paths, arguments, into]() { importer.importGames(paths, arguments.at(into + 1)); });
        return app.exec();
    }
    if (scanIndex >= 0 && scanIndex + 1 < arguments.size()) {
        // The scan is handed out one pack at a time, so this waits for its end rather than reading a
        // list that has not been filled yet.
        Bridge probe;
        int packs = 0;
        QString first;
        QObject::connect(&probe, &Bridge::scanPack, &app, [&first](const QVariantMap &pack) {
            if (first.isEmpty())
                first = pack.value("title").toString();
        });
        QObject::connect(&probe, &Bridge::scanFinished, &app, [&packs](int count) {
            packs = count;
            QCoreApplication::quit();
        });
        QObject::connect(&probe, &Bridge::scanFailed, &app, []() { QCoreApplication::quit(); });
        // The scan is started once the loop is running: a folder that is not there is answered at
        // once, and a quit the loop has not entered yet would be a windowless hang instead.
        const QString root = arguments.at(scanIndex + 1);
        QTimer::singleShot(0, &app, [&probe, root]() { probe.scan(root); });
        app.exec();
        QFile marker(QDir(QCoreApplication::applicationDirPath()).filePath("scan.txt"));
        if (marker.open(QIODevice::WriteOnly | QIODevice::Truncate))
            marker.write(
                QStringLiteral("packs=%1 first=%2\n").arg(packs).arg(first).toUtf8());
        return packs == 0 ? 2 : 0;
    }

    // `--library-test` walks the real library and checks the two things the page now promises: the
    // games are remembered in the order they were played, and a pack's own picture comes out of the
    // scan as a file the window can load. The saved recent list is put back afterwards.
    if (arguments.contains(QStringLiteral("--library-test"))) {
        Bridge probe;
        QString report;
        int failures = 0;
        QObject::connect(&probe, &Bridge::scanFinished, &app, [&](int count) {
            QSettings settings;
            const QString saved = settings.value(QStringLiteral("library/recent")).toString();
            // An empty list, so the check is about this test's two games and not about whatever the
            // player last ran on this machine. The saved list is put back below either way.
            settings.setValue(QStringLiteral("library/recent"), QString());

            QVariantMap alpha;
            alpha.insert(QStringLiteral("path"), QStringLiteral("test:/alpha"));
            alpha.insert(QStringLiteral("title"), QStringLiteral("alpha"));
            QVariantMap beta;
            beta.insert(QStringLiteral("path"), QStringLiteral("test:/beta"));
            beta.insert(QStringLiteral("title"), QStringLiteral("beta"));
            probe.notePlayed(alpha);
            probe.notePlayed(beta);
            probe.notePlayed(alpha);   // the same game twice moves it, it does not duplicate it
            const QVariantList recents = probe.recentPacks();
            const bool newestFirst = recents.size() >= 2
                    && recents.at(0).toMap().value(QStringLiteral("path")).toString()
                            == QLatin1String("test:/alpha")
                    && recents.at(1).toMap().value(QStringLiteral("path")).toString()
                            == QLatin1String("test:/beta");
            const bool once = recents.size() == 2;
            settings.setValue(QStringLiteral("library/recent"), saved);

            int withIcon = 0;
            int withUrl = 0;
            for (const QVariant &value : probe.packs()) {
                const QVariantMap icon =
                    value.toMap().value(QStringLiteral("icon")).toMap();
                if (icon.isEmpty())
                    continue;
                ++withIcon;
                if (!icon.value(QStringLiteral("url")).toString().isEmpty())
                    ++withUrl;
            }
            if (!newestFirst)
                ++failures;
            if (!once)
                ++failures;
            if (withIcon == 0 || withUrl != withIcon)
                ++failures;
            report = QStringLiteral(
                         "packs=%1 icon=%2 iconUrl=%3 newestFirst=%4 deduped=%5 failures=%6\n")
                         .arg(count)
                         .arg(withIcon)
                         .arg(withUrl)
                         .arg(newestFirst ? "yes" : "no")
                         .arg(once ? "yes" : "no")
                         .arg(failures);
            // The first rows as the list holds them: a card is a title, a build and a picture, and a
            // picture that belongs to another row is visible here as two rows naming one file.
            const QVariantList listed = probe.packs();
            for (int i = 0; i < listed.size() && i < 4; ++i) {
                const QVariantMap pack = listed.at(i).toMap();
                report += QStringLiteral("%1 | %2 | %3\n")
                              .arg(pack.value(QStringLiteral("title")).toString())
                              .arg(pack.value(QStringLiteral("build")).toString())
                              .arg(pack.value(QStringLiteral("icon")).toMap()
                                       .value(QStringLiteral("path")).toString());
            }
            // `--find <text>` answers which row a launch test should name, so a pack can be picked by
            // name instead of by counting a list.
            const int findIndex = arguments.indexOf(QStringLiteral("--find"));
            if (findIndex >= 0 && findIndex + 1 < arguments.size()) {
                const QString needle = arguments.at(findIndex + 1).toLower();
                for (int i = 0; i < listed.size(); ++i) {
                    const QVariantMap pack = listed.at(i).toMap();
                    if (pack.value(QStringLiteral("title")).toString().toLower().contains(needle)) {
                        report += QStringLiteral("found=%1 %2\n")
                                      .arg(i)
                                      .arg(pack.value(QStringLiteral("path")).toString());
                        break;
                    }
                }
            }
            QCoreApplication::quit();
        });
        QObject::connect(&probe, &Bridge::scanFailed, &app, [&]() {
            ++failures;
            report = QStringLiteral("packs=0 failures=1\n");
            QCoreApplication::quit();
        });
        const int rootIndex = arguments.indexOf(QStringLiteral("--root"));
        const QString root = rootIndex >= 0 && rootIndex + 1 < arguments.size()
                ? QFileInfo(arguments.at(rootIndex + 1)).absoluteFilePath()
                : QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral("data"));
        QTimer::singleShot(0, &app, [&probe, root]() { probe.scan(root); });
        app.exec();
        QFile marker(QDir(QCoreApplication::applicationDirPath()).filePath("library-test.txt"));
        if (marker.open(QIODevice::WriteOnly | QIODevice::Truncate))
            marker.write(report.toUtf8());
        return failures == 0 ? 0 : 1;
    }

    QQmlApplicationEngine engine;
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        []() { QCoreApplication::exit(1); }, Qt::QueuedConnection);

    // This module is embedded at :/Quoin. Resolve it without the build directory's qmldir.
    engine.addImportPath(QStringLiteral("qrc:/"));
    engine.loadFromModule("Quoin", "Main");
    // Workers finish before Qt tears down its global state.
    Bridge *appBridge = nullptr;
    if (!engine.rootObjects().isEmpty()) {
        Bridge *bridge = engine.rootObjects().first()->findChild<Bridge *>();
        if (!bridge) {
            // A `Bridge` declared in QML is parented to the engine's object tree rather than to the
            // window item, and `findChild` only walks the second: fall back to the object tree.
            const QObjectList all = engine.rootObjects().first()->findChildren<QObject *>();
            for (QObject *object : all) {
                if (auto *candidate = qobject_cast<Bridge *>(object)) {
                    bridge = candidate;
                    break;
                }
            }
        }
        if (bridge) {
            appBridge = bridge;
            QObject::connect(&app, &QCoreApplication::aboutToQuit, bridge, &Bridge::shutdown);
        } else {
            qWarning("no Bridge object found: worker threads will not be joined at exit");
        }
    }
    const bool loaded = !engine.rootObjects().isEmpty();

    if (!loaded)
        return 1;

    if (!workspaceTestMode.isEmpty())
        return runWorkspaceSelfTest(app, engine.rootObjects().first(), appBridge, workspaceTestMode, workspaceTestHome);

    if (app.arguments().contains(QStringLiteral("--key-hold-self-test"))) {
        auto *testTimer = new QTimer(&app);
        auto deadline = std::make_shared<QElapsedTimer>();
        deadline->start();
        QObject::connect(testTimer, &QTimer::timeout, &app, [&engine, &app, appBridge, testTimer, deadline]() {
            auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
            auto *view = window ? window->findChild<QQuickItem *>(QStringLiteral("gameRunView")) : nullptr;
            if (deadline->elapsed() < 500 || ((!appBridge || !appBridge->running() || !view || !view->isVisible()) && deadline->elapsed() < 10000)) return;
            testTimer->stop();
            const int result = runKeyHoldSelfTest(window, view, appBridge);
            if (appBridge) appBridge->shutdown();
            app.exit(result);
        });
        testTimer->start(20);
    }

    // A time series of the same window: `--shots <prefix> --shot-times 1200,1800,2400`. One run with
    // several frames is how a moving layout is measured — a single screenshot cannot say when a page
    // moved, only that it had.
    const int shotsIndex = arguments.indexOf(QStringLiteral("--shots"));
    const int timesIndex = arguments.indexOf(QStringLiteral("--shot-times"));
    if (shotsIndex >= 0 && shotsIndex + 1 < arguments.size() && timesIndex >= 0
        && timesIndex + 1 < arguments.size()) {
        const QString prefix = arguments.at(shotsIndex + 1);
        int last = 0;
        for (const QString &piece : arguments.at(timesIndex + 1).split(QLatin1Char(','))) {
            bool ok = false;
            const int delay = piece.trimmed().toInt(&ok);
            if (!ok || delay < 0)
                continue;
            last = std::max(last, delay);
            QTimer::singleShot(delay, &app, [&engine, prefix, delay]() {
                if (engine.rootObjects().isEmpty())
                    return;
                if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first())) {
                    const QImage image = window->grabWindow();
                    if (!image.isNull())
                        image.save(prefix + QString::number(delay) + QStringLiteral(".png"),
                                   "PNG");
                }
            });
        }
        QTimer::singleShot(last + 400, &app, []() { QCoreApplication::quit(); });
        return app.exec();
    }

    const int shotIndex = arguments.indexOf(QStringLiteral("--screenshot"));
    if (shotIndex >= 0 && shotIndex + 1 < arguments.size()) {
        const QString path = arguments.at(shotIndex + 1);
        int delay = 2800;
        const int delayIndex = arguments.indexOf(QStringLiteral("--screenshot-delay"));
        if (delayIndex >= 0 && delayIndex + 1 < arguments.size()) {
            bool ok = false;
            const int value = arguments.at(delayIndex + 1).toInt(&ok);
            if (ok && value >= 0)
                delay = value;
        }
        QTimer::singleShot(delay, &app, [&engine, path]() {
            if (!engine.rootObjects().isEmpty()) {
                if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first())) {
                    const QImage image = window->grabWindow();
                    if (!image.isNull())
                        image.save(path, "PNG");
                }
            }
            QCoreApplication::quit();
        });
        return app.exec();
    }

    // `--quit-after MS` (development): close the window on a timer, so a teardown that only shows up
    // on exit can be run under a debugger without a person clicking.
    {
        const int index = arguments.indexOf(QStringLiteral("--quit-after"));
        if (index >= 0 && index + 1 < arguments.size()) {
            bool ok = false;
            const int delay = arguments.at(index + 1).toInt(&ok);
            if (ok && delay > 0)
                QTimer::singleShot(delay, &app, [appBridge]() {
                    if (appBridge)
                        appBridge->quitApp();
                    else
                        QCoreApplication::quit();
                });
        }
    }
    if (app.arguments().contains(QStringLiteral("--smoke"))) {
        Bridge probe;
        int frames = 0;
        QObject::connect(&probe, &Bridge::frameReady, &app,
                         [&frames](const QImage &, quint32) { ++frames; });
        probe.startDemo(240, 320);
        QTimer::singleShot(900, &app, [&app, &frames]() {
            QFile marker(QDir(QCoreApplication::applicationDirPath()).filePath("smoke.txt"));
            if (marker.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
                marker.write(QStringLiteral("loaded frames=%1\n").arg(frames).toUtf8());
                marker.flush();
            }
            app.quit();
        });
        return app.exec();
    }

    return app.exec();
}
