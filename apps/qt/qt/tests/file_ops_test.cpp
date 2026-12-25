#include "FileOps.h"
#include "CloneSpaces.h"
#include <QCoreApplication>
#include <QTemporaryDir>
#include <QDir>
#include <QUrl>
#include <cstdio>

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QTemporaryDir temp;
    if (!temp.isValid()) return 1;
    const auto source = temp.filePath("font.bbf");
    const auto target = temp.filePath("existing.bbf");
    const auto write = [](const QString &path, const QByteArray &bytes) {
        QFile file(path);
        return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size();
    };
    const auto read = [](const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    };
    if (!write(source, "original") || !write(target, "old")) return 2;
    if (!quoin::desktop::copyFileAtomically(source, source) || read(source) != "original") return 3;
    if (!quoin::desktop::copyFileAtomically(source, target) || read(target) != "original") return 4;
    if (quoin::desktop::copyFileAtomically(temp.filePath("missing"), target) || read(target) != "original") return 5;
    if (quoin::desktop::copyFileAtomically(source, temp.path()) || read(source) != "original") return 6;
    const QString pathWithSpaces = temp.filePath(QString::fromUtf8("中文 font %.bbf"));
    if (QUrl::fromLocalFile(pathWithSpaces).toLocalFile() != pathWithSpaces) return 7;
    if (QUrl("file:///home/user/font.bbf").toLocalFile() != "/home/user/font.bbf") return 8;
    if (quoin::desktop::cloneRoot(temp.path(), temp.filePath("a/main.mod")) == quoin::desktop::cloneRoot(temp.path(), temp.filePath("b/main.mod"))) return 9;
    if (quoin::desktop::validCloneName("..") || quoin::desktop::validCloneName("a/b") || quoin::desktop::validCloneName("C:foo")) return 10;
    if (!quoin::desktop::validCloneName("clone-1")) return 11;
    if (!quoin::desktop::isManagedFile(source, temp.path()) || quoin::desktop::isManagedFile(temp.filePath("../outside.json"), temp.path())) return 12;
    std::puts("Verified self-import, atomic replacement, failure preservation and local URL paths.");
    return 0;
}
