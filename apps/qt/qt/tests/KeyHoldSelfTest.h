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
    QObject::disconnect(connection);
    QObject::disconnect(frameConnection);
    std::fprintf(stderr, "KEY-HOLD-TEST %s code=%d presses=%d releases=%d duration_ms=%lld frames=%d\n", failure ? "failed" : "passed", failure, presses, releases, static_cast<long long>(heldTime.elapsed()), frames);
    return failure;
}
