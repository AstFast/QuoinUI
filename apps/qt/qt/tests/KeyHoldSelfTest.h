#pragma once
#include "Bridge.h"
#include <QCoreApplication>
#include <QJSValue>
#include <QKeyEvent>
#include <QElapsedTimer>
#include <QThread>
#include <QQuickItem>
#include <QQuickWindow>
#include <cstdio>

inline int runKeyHoldSelfTest(QQuickWindow *window, QQuickItem *view, Bridge *bridge) {
    if (!window || !view || !bridge || !bridge->running()) return 81;
    view->forceActiveFocus();
    QCoreApplication::processEvents();
    int presses = 0, releases = 0;
    int frames = 0;
    const bool realTime = QCoreApplication::arguments().contains(QStringLiteral("--play"));
    QElapsedTimer heldTime;
    heldTime.start();
    const auto frameConnection = QObject::connect(bridge, &Bridge::frameReady, window,
        [&](const QImage &, quint32) { ++frames; });
    const auto connection = QObject::connect(bridge, &Bridge::keyInputEvent, window,
        [&](const QString &, int, int, bool down, bool) { down ? ++presses : ++releases; });
    const auto held = [&](int key) {
        const QVariant value = view->property("heldMods");
        if (value.canConvert<QJSValue>()) return !value.value<QJSValue>().property(QString::number(key)).isUndefined();
        return value.toMap().contains(QString::number(key));
    };
    const auto send = [&](QEvent::Type type, int key, bool repeat) {
        QKeyEvent event(type, key, Qt::NoModifier, QString(), repeat);
        QCoreApplication::sendEvent(window, &event);
    };
    int failure = 0;
    if (Bridge::rotatedAvk("AVK_UP",90)!="AVK_LEFT" || Bridge::rotatedAvk("AVK_UP",180)!="AVK_DOWN" || Bridge::rotatedAvk("AVK_LEFT",270)!="AVK_UP" || Bridge::rotatedAvk("AVK_SELECT",90)!="AVK_SELECT") return 94;
    send(QEvent::KeyPress, Qt::Key_Right, false);
    if (presses != 1 || releases != 0 || !held(Qt::Key_Right)) {
        std::fprintf(stderr, "KEY-HOLD-INITIAL held=%d focused=%d active=%s\n", held(Qt::Key_Right), view->hasActiveFocus(), window->activeFocusItem() ? window->activeFocusItem()->metaObject()->className() : "none");
        failure = 82;
    }
    for (int i = 0; i < (realTime ? 120 : 1000) && !failure; ++i) {
        // Some Qt keyboard paths represent a repeat as a synthetic release/press pair.
        send(QEvent::KeyRelease, Qt::Key_Right, true);
        send(QEvent::KeyPress, Qt::Key_Right, true);
        if (presses != 1 || releases != 0 || !held(Qt::Key_Right)) failure = 83;
        if (realTime) {
            QCoreApplication::processEvents();
            QThread::msleep(33);
        }
    }
    send(QEvent::KeyRelease, Qt::Key_Right, false);
    if (!failure && (presses != 1 || releases != 1 || held(Qt::Key_Right))) failure = 84;
    if (!failure) {
        send(QEvent::KeyPress, Qt::Key_Left, false);
        send(QEvent::KeyPress, Qt::Key_Right, false);
        send(QEvent::KeyRelease, Qt::Key_Left, true);
        send(QEvent::KeyPress, Qt::Key_Left, true);
        if (!held(Qt::Key_Left) || !held(Qt::Key_Right) || releases != 1) failure = 85;
        QMetaObject::invokeMethod(view, "releaseAllKeys");
        if (held(Qt::Key_Left) || held(Qt::Key_Right) || releases != 3) failure = 86;
        send(QEvent::KeyRelease, Qt::Key_Left, false);
        send(QEvent::KeyRelease, Qt::Key_Right, false);
        if (releases != 3) failure = 87;
        send(QEvent::KeyPress, Qt::Key_Left, true);
        if (presses != 3 || held(Qt::Key_Left)) failure = 88;
    }
    if (!failure) {
        // Exercise a named/IME owner sharing the physical key's resolved AVK.
        bridge->keyEvent(Qt::Key_Right,0,true,true);
        const QString avk=bridge->avkFor(Qt::Key_Right,0);
        bridge->keyAvk(avk,0,true);
        bridge->keyEvent(Qt::Key_Right,0,false,true);
        if (!bridge->avkHeld(avk)) failure=89;
        bridge->keyAvk(avk,0,false);
        if (bridge->avkHeld(avk)) failure=90;
        // Two physical sources with the same resolved AVK keep the last owner down.
        bridge->keyEvent(Qt::Key_Right,0,true,true);
        bridge->m_heldKeys.insert(QString::number(Qt::Key_A),Bridge::HeldKey{avk,Qt::Key_A,0});
        bridge->keyEvent(Qt::Key_Right,0,false,true);
        if (!bridge->avkHeld(avk)) failure=91;
        bridge->keyEvent(Qt::Key_A,0,false,true);
        if (bridge->avkHeld(avk)) failure=92;
        bridge->keyAvk(avk,0,true);
        bridge->releaseAllKeys();
        if (bridge->avkHeld(avk)) failure=93;
    }
    if (!failure) {
        bridge->keyEvent(Qt::Key_Right,0,true,true);
        bridge->pointerDown(10,20);
        bridge->pause(true);
        const int before=presses;
        bridge->keyEvent(Qt::Key_Left,0,true,true);
        bridge->keyAvk("AVK_SELECT",0,true);
        bridge->keyRepeat(Qt::Key_Left,0);
        bridge->pointerDown(30,40);
        bridge->pointerMove(40,50);
        if (presses!=before || !bridge->m_heldKeys.isEmpty() || !bridge->m_directKeys.isEmpty() || bridge->m_pointerActive) failure=95;
        bridge->pause(false);
        bridge->keyEvent(Qt::Key_Right,0,true,true);
        if (presses!=before+1) failure=96;
        bridge->releaseAllKeys();
    }
    if (!failure) {
        QVariant shortcut;
        if (!QMetaObject::invokeMethod(view,"isWindowShortcut",Q_RETURN_ARG(QVariant,shortcut),Q_ARG(QVariant,bridge->shortcutPause()),Q_ARG(QVariant,int(Qt::ControlModifier))) || shortcut.toBool()) failure=97;
        if (!QMetaObject::invokeMethod(view,"isWindowShortcut",Q_RETURN_ARG(QVariant,shortcut),Q_ARG(QVariant,int(Qt::Key_Right)),Q_ARG(QVariant,0)) || shortcut.toBool()) failure=98;
    }
    if (!failure) {
        const int beforePress=presses,beforeRelease=releases;
        QKeyEvent down(QEvent::KeyPress,Qt::Key_Right,Qt::NoModifier,123,0,0);
        QKeyEvent up(QEvent::KeyRelease,Qt::Key_Left,Qt::NoModifier,123,0,0);
        QCoreApplication::sendEvent(window,&down);QCoreApplication::sendEvent(window,&up);
        if (presses!=beforePress+1 || releases!=beforeRelease+1 || !bridge->m_heldKeys.isEmpty()) failure=99;
    }
    QObject::disconnect(connection);
    QObject::disconnect(frameConnection);
    std::fprintf(stderr, "KEY-HOLD-TEST %s code=%d presses=%d releases=%d duration_ms=%lld frames=%d\n", failure ? "failed" : "passed", failure, presses, releases, static_cast<long long>(heldTime.elapsed()), frames);
    return failure;
}
