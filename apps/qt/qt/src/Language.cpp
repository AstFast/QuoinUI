#include "Language.h"

#include <QCoreApplication>
#include <QLocale>
#include <QTranslator>

namespace quoin {
namespace {

// The catalogue that is installed right now. One at a time: installing a second without removing the
// first leaves the old strings winning, because the last translator installed is asked first only
// when the one before it has nothing to say.
QTranslator *g_installed = nullptr;
QString g_language = QStringLiteral("en");

} // namespace

QString languageFor(const QLocale &locale)
{
    switch (locale.language()) {
    case QLocale::Chinese:
        // Territory and script are both consulted: Windows reports `zh_TW` / `zh_HK`, a POSIX
        // environment may carry only `zh_Hant`.
        if (locale.script() == QLocale::TraditionalChineseScript
            || locale.territory() == QLocale::Taiwan
            || locale.territory() == QLocale::HongKong
            || locale.territory() == QLocale::Macao) {
            return QStringLiteral("zh_TW");
        }
        return QStringLiteral("zh_CN");
    case QLocale::Korean:
        return QStringLiteral("ko");
    case QLocale::Japanese:
        return QStringLiteral("ja");
    default:
        return QStringLiteral("en");
    }
}

QString systemLanguage()
{
    return languageFor(QLocale::system());
}

QString installLanguage(const QString &code)
{
    const QString wanted = code.isEmpty() || code == QLatin1String("auto") ? systemLanguage() : code;

    if (g_installed) {
        QCoreApplication::removeTranslator(g_installed);
        delete g_installed;
        g_installed = nullptr;
    }

    // English is the language the strings are written in, so asking for it is asking for nothing.
    if (wanted != QLatin1String("en")) {
        auto *translator = new QTranslator;
        if (translator->load(QStringLiteral("quoin_") + wanted, QStringLiteral(":/i18n"))) {
            QCoreApplication::installTranslator(translator);
            g_installed = translator;
        } else {
            delete translator;
        }
    }

    QLocale::setDefault(wanted == QLatin1String("en") ? QLocale(QLocale::English)
                                                     : QLocale(wanted));
    g_language = wanted;
    return wanted;
}

QString languageInEffect()
{
    return g_language;
}

QString translateFor(const QString &code, const QString &context, const QString &source)
{
    if (code.isEmpty() || code == QLatin1String("auto"))
        return source;
    QTranslator translator;
    if (!translator.load(QStringLiteral("quoin_") + code, QStringLiteral(":/i18n")))
        return source;
    return translator.translate(context.toUtf8().constData(), source.toUtf8().constData());
}

} // namespace quoin
