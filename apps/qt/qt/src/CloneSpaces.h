#pragma once
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>
namespace quoin::desktop {
inline QString cloneRoot(const QString &base, const QString &pack) {
    const QFileInfo file(pack);
    QString identity = file.canonicalFilePath();
    if (identity.isEmpty()) identity = file.absoluteFilePath();
    identity = QDir::cleanPath(identity);
#ifdef Q_OS_WIN
    identity = identity.toCaseFolded();
#endif
    const QString key = QString::fromLatin1(QCryptographicHash::hash(identity.toUtf8(), QCryptographicHash::Sha256).toHex());
    return QDir(base).filePath(key);
}
inline bool validCloneName(const QString &name) {
    return QRegularExpression(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$")).match(name).hasMatch();
}
}
