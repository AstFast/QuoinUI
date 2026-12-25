#!/usr/bin/env python3
"""Turn the translation catalogue into the `.ts` files `lrelease` compiles.

`i18n/catalog.json` is the source of truth: one entry per context (a QML file's base name, or a C++
class for `tr()` strings), and inside it the English source string mapped to its translations.
English is the source language and has no catalogue of its own — a string the catalogue does not
name is shown as written.

    python tools/make-translations.py            # rewrite apps/qt/qt/i18n/quoin_*.ts
    python tools/make-translations.py --check    # only report gaps, write nothing

`--check` is the useful one while the interface is being translated: it lists every string a
`.qml` file asks `qsTr()` for that the catalogue does not answer, so a half-finished screen cannot
ship as "translated" by accident.
"""

from __future__ import annotations

import json
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

HERE = pathlib.Path(__file__).resolve().parent
DESKTOP = HERE.parent
QT_DIR = DESKTOP / "apps" / "qt" / "qt"
CATALOG = QT_DIR / "i18n" / "catalog.json"
LANGS = ["zh_CN", "zh_TW", "ko", "ja"]

# `qsTr("...")` with a plain double-quoted literal: the form every string in this interface uses.
QS_TR = re.compile(r'qsTr\("((?:[^"\\]|\\.)*)"')
# `translateIn(code, context, "...")`: a string shown in a language other than the installed one.
# Its source text belongs to the context it names, not to the file it is written in.
TRANSLATE_IN = re.compile(r'translateIn\([^,]+,\s*"([^"]+)"\s*,\s*"((?:[^"\\]|\\.)*)"')


# The same for C++: `tr("...")`.
TR_CPP = re.compile(r'\btr\("((?:[^"\\]|\\.)*)"')


def unescape(literal: str) -> str:
    """The text a QML/C++ literal stands for: the escapes these strings actually use."""
    return (literal.replace('\\n', '\n')
            .replace('\\t', '\t')
            .replace('\\"', '"')
            .replace('\\\\', '\\'))


def qml_contexts() -> dict[str, set[str]]:
    """Every string each QML file asks for, keyed by the context Qt will look it up under."""
    found: dict[str, set[str]] = {}
    for path in sorted((QT_DIR / "qml").glob("*.qml")):
        text = path.read_text(encoding="utf-8")
        strings = {unescape(m.group(1)) for m in QS_TR.finditer(text)}
        if strings:
            found[path.stem] = strings
        for match in TRANSLATE_IN.finditer(text):
            found.setdefault(match.group(1), set()).add(unescape(match.group(2)))
    return found


def cpp_contexts() -> dict[str, set[str]]:
    found: dict[str, set[str]] = {}
    for path in sorted((QT_DIR / "src").glob("*.cpp")):
        text = path.read_text(encoding="utf-8")
        strings = {unescape(m.group(1)) for m in TR_CPP.finditer(text)}
        if strings:
            found[path.stem] = strings
    return found


def load_catalog() -> dict:
    with CATALOG.open(encoding="utf-8") as handle:
        return json.load(handle)


def check(catalog: dict) -> int:
    problems = 0
    for source, contexts in (("qml", qml_contexts()), ("cpp", cpp_contexts())):
        for context, strings in contexts.items():
            entries = catalog.get(context, {})
            for string in sorted(strings):
                if string not in entries:
                    print(f"missing: {source} {context}: {string!r}")
                    problems += 1
                elif not all(entries[string].get(lang) for lang in LANGS):
                    gaps = [lang for lang in LANGS if not entries[string].get(lang)]
                    print(f"untranslated ({','.join(gaps)}): {context}: {string!r}")
                    problems += 1
    for context, entries in catalog.items():
        known = qml_contexts().get(context, set()) | cpp_contexts().get(context, set())
        for string in entries:
            if string not in known:
                print(f"stale (no qsTr/tr asks for it): {context}: {string!r}")
                problems += 1
    if problems == 0:
        print("catalogue covers every string")
    return 1 if problems else 0


def write_catalogues(catalog: dict) -> int:
    written = 0
    for lang in LANGS:
        root = ET.Element("TS", version="2.1", language=lang, sourcelanguage="en")
        for context in sorted(catalog):
            entries = catalog[context]
            node = ET.SubElement(root, "context")
            ET.SubElement(node, "name").text = context
            for source in sorted(entries):
                message = ET.SubElement(node, "message")
                ET.SubElement(message, "source").text = source
                translation = ET.SubElement(message, "translation")
                text = entries[source].get(lang)
                if text:
                    translation.text = text
                else:
                    translation.set("type", "unfinished")
        tree = ET.ElementTree(root)
        ET.indent(tree, space=" ")
        out = QT_DIR / "i18n" / f"quoin_{lang}.ts"
        tree.write(out, encoding="utf-8", xml_declaration=True)
        written += 1
        print(f"wrote {out.relative_to(DESKTOP)}")
    return written


def main(argv: list[str]) -> int:
    catalog = load_catalog()
    if "--check" in argv:
        return check(catalog)
    write_catalogues(catalog)
    return check(catalog)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
