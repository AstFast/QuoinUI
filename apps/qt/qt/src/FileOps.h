#pragma once
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QDir>

namespace quoin::desktop {
inline bool isManagedFile(const QString &path, const QString &directory) {
    const QFileInfo file(path);
    const QString root = QFileInfo(directory).canonicalFilePath();
    return !root.isEmpty() && !file.isSymLink() && !file.isDir()
        && file.dir().canonicalPath() == root && file.fileName() != "." && file.fileName() != "..";
}
inline bool copyFileAtomically(const QString &source, const QString &target) {
    const QString canonicalSource = QFileInfo(source).canonicalFilePath();
    if (!canonicalSource.isEmpty() && canonicalSource == QFileInfo(target).canonicalFilePath())
        return true;
    QFile input(source);
    if (!input.open(QIODevice::ReadOnly))
        return false;
    QSaveFile output(target);
    if (!output.open(QIODevice::WriteOnly))
        return false;
    while (!input.atEnd()) {
        const QByteArray block = input.read(65536);
        if (input.error() != QFileDevice::NoError || output.write(block) != block.size())
            return false;
    }
    return output.commit();
}
}
