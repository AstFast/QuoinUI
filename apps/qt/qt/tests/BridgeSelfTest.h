#pragma once
#include "Bridge.h"
#include "CloneSpaces.h"
#include <QLockFile>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>
#include <QTemporaryDir>
#include <QElapsedTimer>
#include <cstdio>

inline int runBridgeSelfTest() {
    QTemporaryDir home;
    if (!home.isValid()) return 2;
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, home.path() + "/settings");
    qputenv("QUOIN_DATA_HOME", home.path().toUtf8());
    qunsetenv("QUOIN_SPACE_DIR");
    QDir().mkpath(home.path() + "/empty");
    Bridge bridge;
    const QString privateLog = "C:/Users/Alice/private.mod https://example.test/?token=secret";
    if (!bridge.logPrivacy() || bridge.filterLogText(privateLog).contains("Alice")) return 80;
    if (!bridge.filterLogText("instruction fetch from 0x00000000 at 0x10001234 (ARM)").contains("0x10001234")) return 81;
    bridge.setLogPrivacy(false);
    if (bridge.logPrivacy() || bridge.filterLogText(privateLog) != privateLog || QSettings().value("privacy/logFilter").toBool()) return 82;
    const QString debugReport = QStringLiteral("QuoinHLE debug diagnostics v1\n") + QString(7000, QLatin1Char('x'));
    if (bridge.filterLogText(debugReport) != debugReport) return 84;
    if (bridge.filterLogText(QString(20000, QLatin1Char('x'))).size() != 16384) return 85;
    bridge.setLogPrivacy(true);
    if (bridge.filterLogText(debugReport) != debugReport) return 86;
    const QString fault = bridge.filterLogText("open C:/Users/Alice/Private Game/data.dat pc=0x10001234 failed_hle=IFile_Read result=-1");
    if (fault.contains("Alice") || !fault.contains("pc=0x10001234 failed_hle=IFile_Read result=-1")) return 87;
    if (!bridge.filterLogText("Screenshot failed: no frame yet").contains("no frame yet")) return 88;
    if (!bridge.filterLogText(QString(20000, QLatin1Char('x'))).contains("[truncated]")) return 89;
    if (!bridge.logPrivacy() || bridge.filterLogText(privateLog).contains("secret")) return 83;
    if (!bridge.releaseNoticeSource().trimmed().isEmpty() && !QJsonDocument::fromJson(bridge.releaseNoticeSource().toUtf8()).isObject()) return 70;
    const QString noticeState = QStringLiteral("{\"sequence\":1,\"lastShown\":0,\"disabled\":false}");
    if (!bridge.claimReleaseNoticeState(bridge.readReleaseNoticeState(), noticeState)) return 71;
    if (bridge.claimReleaseNoticeState(QString(), noticeState)) return 72;
    if (!bridge.setReleaseNoticeDisabled(true)) return 73;
    const auto noticeSettings = QJsonDocument::fromJson(bridge.readReleaseNoticeState().toUtf8()).object();
    if (!noticeSettings.value("disabled").toBool() || noticeSettings.value("sequence").toInt() != 1) return 74;
    {
        QLockFile noticeLock(home.path() + "/release-notice.lock");
        if (!noticeLock.tryLock(0)) return 75;
        if (bridge.setReleaseNoticeDisabled(false) || bridge.claimReleaseNoticeState(bridge.readReleaseNoticeState(), noticeState)) return 76;
    }
    int builtins = 0;
    for (const auto &font : bridge.fonts()) if (font.toMap().value("builtin").toBool()) ++builtins;
    if (builtins != 5) return 3;
    for (const auto &locale : {"en", "zh", "ja", "ko"}) {
        const QString prefix = QStringLiteral(":/font-licenses/") + QString::fromLatin1(locale);
        if (!bridge.readTextFile(prefix + "/OFL.txt").contains("SIL OPEN FONT LICENSE")) return 15;
        if (!QJsonDocument::fromJson(bridge.readTextFile(prefix + "/manifest.json").toUtf8()).isObject()) return 16;
    }
    int embedded = 0;
    QString profile;
    for (const auto &value : bridge.deviceProfiles()) {
        const QString path = value.toMap().value("path").toString();
        if (!path.startsWith(":/devices/")) continue;
        ++embedded;
        if (!bridge.deviceCheck(bridge.deviceProfileText(path)).isEmpty()) return 4;
        profile = path;
    }
    if (embedded < 4) return 5;
    const QString document = bridge.deviceProfileText(":/devices/kddi-w53s.json");
    if (bridge.saveDeviceFile(profile, document)) return 6;
    const QString copy = bridge.newDevicePath("renamed-profile");
    if (!bridge.saveDeviceFile(copy, document)) return 7;
    bridge.setDeviceFile(copy);
    if (bridge.carrierName() != "kddi" || bridge.platformName() != "classic-3.1.2") return 8;
    QFile before(copy); if (!before.open(QIODevice::ReadOnly)) return 9;
    const auto bytes = before.readAll(); before.close();
    if (bridge.saveDeviceFile(copy, "{broken") || bridge.saveDeviceFile(home.path()+"/outside.json", document)) return 10;
    QFile after(copy); if (!after.open(QIODevice::ReadOnly) || after.readAll() != bytes) return 11;
    bridge.setDeviceFile(home.path()+"/missing.json");
    if (bridge.deviceFile() != copy) return 12;
    const QString koreanCopy = bridge.newDevicePath("renamed-korean");
    if (!bridge.saveDeviceFile(koreanCopy, bridge.deviceProfileText(":/devices/ktf-kp2100.json"))) return 19;
    bridge.setDeviceFile(koreanCopy);
    if (bridge.carrierName() != "ktf" || bridge.platformName() != "classic-1.2.3") return 20;
    const QString packA = home.path()+"/a/main.mod", packB = home.path()+"/b/main.mod";
    const QString cloneA = quoin::desktop::cloneRoot(home.path()+"/spaces", packA) + "/clone-1";
    const QString cloneB = quoin::desktop::cloneRoot(home.path()+"/spaces", packB) + "/clone-1";
    QDir().mkpath(cloneA); QDir().mkpath(cloneB);
    if (bridge.cloneSpaces(packA).size() != 1 || bridge.cloneSpaces(packB).size() != 1) return 16;
    QLockFile active(cloneA + ".lock");
    active.setStaleLockTime(0);
    if (!active.tryLock(0) || bridge.deleteCloneSpace(packA, "clone-1")) return 17;
    active.unlock();
    if (!bridge.deleteCloneSpace(packA,"clone-1") || !QFileInfo(cloneB).isDir() || bridge.deleteCloneSpace(packB,"..")) return 18;
    QElapsedTimer clock; clock.start();
    for (int i = 0; i < 40; ++i) bridge.scan(home.path() + "/empty");
    bridge.shutdown();
    if (clock.elapsed() > 10000) return 13;
    for (int i = 0; i < 10; ++i) {
        Bridge worker;
        worker.importFonts({copy}); // Unsupported .json: exercise worker completion and destruction.
        worker.shutdown();
    }
    {
        Bridge loader;
        loader.startPack(home.path()+"/missing.mod",240,320);
        loader.stop();
        loader.startPack(home.path()+"/another-missing.mod",176,220);
        loader.stop();
        if (loader.running()) return 14;
    }
    std::puts("Bridge self-test passed: embedded profiles/fonts, profile validation, 40 rescans, 10 imports, cancelled boots.");
    std::fflush(stdout);
    return 0;
}
