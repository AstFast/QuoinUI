#pragma once
#include "Bridge.h"
#include <QGuiApplication>
#include <QDir>
#include <QFileInfo>
#include <QTimer>
#include <cstdio>

inline int runWorkspaceSelfTest(QGuiApplication &app, QObject *window, Bridge *bridge, const QString &mode, const QString &home) {
    if (!window || !bridge) return 90;
    auto scanned = std::make_shared<bool>(false);
    QObject::connect(bridge, &Bridge::scanFinished, &app, [scanned](int) { *scanned = true; });
    QTimer::singleShot(250, &app, [&app, window, bridge, mode, home, scanned]() {
        const auto fail = [&app](int code) { std::fprintf(stderr, "WORKSPACE-TEST failed=%d\n", code); app.exit(code); };
        QObject *guide = window->findChild<QObject *>(QStringLiteral("libraryGuide"));
        if (!guide) { fail(91); return; }
        const QString folder = QFileInfo(home + "/games").canonicalFilePath();
        if (mode == "write") {
            if (!guide->property("visible").toBool() || bridge->librarySetupComplete()) { fail(92); return; }
            if (!QMetaObject::invokeMethod(guide, "chooseFolder", Q_ARG(QVariant, QVariant(folder)))
                || !QMetaObject::invokeMethod(guide, "advance") || guide->property("step").toInt() != 1) { fail(93); return; }
            auto appearance = bridge->appearance();
            for (const auto &theme : {QStringLiteral("modern"), QStringLiteral("retro"), QStringLiteral("christmas")}) {
                appearance["theme"] = theme;
                bridge->setAppearance(appearance);
                if (window->property("activeTheme").toString() != theme) { fail(101); return; }
            }
            appearance["theme"] = "christmas"; appearance["decoration"] = "snow";
            appearance["intensity"] = 47; appearance["accent"] = "#df8291";
            bridge->setAppearance(appearance);
            if (!QMetaObject::invokeMethod(guide, "finish")) { fail(94); return; }
        } else {
            if (guide->property("visible").toBool() || !bridge->librarySetupComplete()) { fail(95); return; }
            const auto before = bridge->appearance();
            auto bad = before; bad["theme"] = "untrusted"; bridge->setAppearance(bad);
            if (bridge->appearance() != before || bridge->configureLibrary(home + "/missing", false).isEmpty()) { fail(96); return; }
            if (!bridge->configureLibrary(QString(), true).isEmpty()
                || bridge->libraryRoot() != bridge->defaultLibraryRoot()
                || QSettings().contains("libraryRoot")
                || !bridge->configureLibrary(folder, false).isEmpty()) { fail(100); return; }
        }
        if (QDir::cleanPath(bridge->libraryRoot()) != QDir::cleanPath(folder)
            || window->property("rootPath").toString() != bridge->libraryRoot()
            || !bridge->librarySetupComplete()
            || bridge->appearance().value("theme") != "christmas"
            || window->property("activeTheme").toString() != "christmas"
            || bridge->appearance().value("intensity").toInt() != 47
            || bridge->appearance().value("accent") != "#df8291") {
            std::fprintf(stderr, "WORKSPACE-STATE saved=%s current=%s expected=%s theme=%s\n", qPrintable(bridge->libraryRoot()), qPrintable(window->property("rootPath").toString()), qPrintable(folder), qPrintable(window->property("activeTheme").toString()));
            fail(97); return;
        }
        QTimer::singleShot(500, &app, [&app, bridge, guide, scanned, mode]() {
            if (guide->property("visible").toBool()) { app.exit(102); return; }
            if (!*scanned) { std::fprintf(stderr, "WORKSPACE-TEST no startup scan\n"); app.exit(98); return; }
            if (mode == "read") {
                const auto library = bridge->libraryRoot();
                const auto notices = bridge->readReleaseNoticeState();
                bridge->resetPreferences(true);
                if (bridge->appearance().value("theme") != "modern" || bridge->libraryRoot() != library) { app.exit(103); return; }
                bridge->resetPreferences(false);
                if (bridge->libraryRoot() != library || !bridge->librarySetupComplete() || bridge->readReleaseNoticeState() != notices) { app.exit(104); return; }
            }
            bridge->shutdown();
            std::printf("Workspace %s passed: guided selection, persisted root/theme, automatic scan, invalid input preserved settings.\n", qPrintable(mode));
            app.exit(0);
        });
    });
    QTimer::singleShot(8000, &app, [&app]() { app.exit(99); });
    return app.exec();
}
