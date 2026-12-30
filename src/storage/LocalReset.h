#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QDir>
#include <QString>
#include <QStringList>
#include <QVector>

#include <functional>
#include <memory>

namespace heap::storage {

// A new local identity deliberately leaves previous keychain entries alone.
// Kept outside state.json so restoring an old profile cannot opt back in.
inline constexpr char kCredentialScopeFile[] = "credential-scope.id";

// This is a read-only interlock, not a command file. No launch, including a
// CLI launch, can resume an interrupted destructive operation.
inline QString interruptedReset(const QString& root) {
  const QDir folder(root);
  const auto entries = folder.entryList({QStringLiteral(".tabless-reset-*")}, QDir::Dirs | QDir::Hidden | QDir::NoDotAndDotDot);
  return entries.isEmpty() ? QString() : folder.filePath(entries.first());
}

inline QString interruptedResetMessage(const QString& root) {
  const auto pending = interruptedReset(root);
  return pending.isEmpty() ? QString()
                           : QStringLiteral("tabless: reset interrupted, check the data folder before continuing: %1\n")
                                 .arg(QDir::toNativeSeparators(pending));
}

// The desktop confirms the exact in-memory review. It destroys the QML engine
// and its writers before applying this plan, while still holding the data
// directory's single-instance lock. No serialized request can authorize it.
class LocalReset final {
 public:
  enum class Status { Clean, Refused, RolledBack, Incomplete, Residue };

  struct Result {
    Status status = Status::Refused;
    QString folder;
  };

  static std::shared_ptr<const LocalReset> prepare(
      const QString& directory, const QStringList& profiles, const QString& active, const QByteArray& replacement, QString* obstacle);

  // Deterministic failure injection for isolated filesystem tests.
  enum class Step { Stage, Replace, Rollback, Cleanup };
  using Check = std::function<bool(Step, const QString&)>;
  Result apply(const Check& check = {}) const;

 private:
  LocalReset() = default;

  struct Entry {
    QString name;
    qint64 size = -1;
    QDateTime modified;
    bool operator==(const Entry&) const = default;
  };

  bool inspect(QVector<Entry>& entries, QString* obstacle) const;
  bool matchesState(const QByteArray& state) const;

  QString m_root;
  QByteArray m_digest;
  QByteArray m_replacement;
  QVector<Entry> m_entries;
};

}  // namespace heap::storage
