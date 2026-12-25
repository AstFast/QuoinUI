#pragma once

#include <QString>

class QLocale;

/// Which catalogue a language code asks for, and what code a machine's locale means.
///
/// The window can change its language while it runs, so installing one is a function rather than
/// three lines in `main`: the settings page and the start-up path have to agree about which `.qm`
/// a code maps to, and about what "follow the system" resolves to on this machine.
namespace quoin {

/// The shipped languages, in the order a settings page lists them: the source language first.
/// `auto` is not a catalogue — it means "ask the machine".
inline constexpr const char *kLanguages[] = {"auto", "en", "zh_CN", "zh_TW", "ko", "ja"};

/// The code (`en`, `zh_CN`, `zh_TW`, `ko`, `ja`) a locale reads in.
QString languageFor(const QLocale &locale);

/// What `auto` means on this machine.
QString systemLanguage();

/// The code in effect right now — `installLanguage`'s answer, kept.
QString languageInEffect();

/// One string in a language that is *not* the one installed. The restart notice has to be readable
/// by the person who just picked a language they may not be able to read the current one in.
QString translateFor(const QString &code, const QString &context, const QString &source);

/// Installs the catalogue for `code` and removes the one before it. English — the source language —
/// has no catalogue, so it uninstalls and leaves the written strings in place. Returns the code that
/// ended up in effect, which is never empty.
QString installLanguage(const QString &code);

} // namespace quoin
