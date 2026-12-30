#pragma once

#include "Models.h"

#include <QJsonArray>
#include <QVariantMap>

// Profile exchange is content-only. These operations are independent of
// editor objects and controller state so that file IO, JSON and attachment
// processing can run on a worker with immutable inputs.
namespace heap::profiles {

struct Export {
  QByteArray bytes;
  qint64 omittedBytes = 0;
  int overLimit = 0;
  int missing = 0;
};

struct Import {
  Profile profile;
  QVector<CalEvent> events;
  QJsonArray files;
  QVariantMap summary;
  QString errorKey;
  QString detail;
};

// Detached copies keep elapsed time and explicit intra-profile links,
// but do not start a second running timer.
void retarget(Profile& profile, const QString& id);
int freezeTimers(Profile& profile, const QDateTime& captured);
// Restoring a document does not restore the linked Markdown file on disk.
QString restoredVaultHash(const QString& source, const QString& path, const Note* live);
void prepareRestoredState(QJsonObject& root, const QDateTime& at, const QVector<Profile>& live);

Export pack(const Profile& profile, const QVector<CalEvent>& events, const QString& directory, const QString& version);
bool validRecoveryProfiles(const QJsonObject& root);
Import parse(const QByteArray& bytes);
Import read(const QString& path, const QString& expectedHash = {}, const QString& recoveryId = {});
void inspect(Import& incoming, const Profile& target, const QVector<CalEvent>& calendar);
QStringList unpack(Import& incoming, const QString& directory, bool ru);

// Add missing catalogue entries, preserving local entries on conflicts.
// Returns the number of skipped entries and reports additions separately.
int mergeDocs(QString& docs, const QString& incoming, int* added);

}  // namespace heap::profiles
