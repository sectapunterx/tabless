#pragma once

#include <QHash>
#include <QObject>
#include <QPair>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVector>

#include <functional>
#include <memory>

namespace heap::integrations {

// The adapter never receives a state file path. Production uses QtKeychain,
// tests can exercise locked stores and late completions entirely in memory.
class CredentialBackend {
 public:
  using Read = std::function<void(const QString& value, const QString& error)>;
  using Done = std::function<void(const QString& error)>;
  virtual ~CredentialBackend() = default;
  virtual void read(const QString& service, const QString& key, const Read& done) = 0;
  virtual void write(const QString& service, const QString& key, const QString& value, const Done& done) = 0;
  virtual void erase(const QString& service, const QString& key, const Done& done) = 0;
};

// A synchronous in-memory cache backed by asynchronous OS keychain jobs.
// A redirected data directory, a test profile or a build without a backend
// never creates a credentials file and never touches the user's keychain.
class SecretStore : public QObject {
  Q_OBJECT

 public:
  explicit SecretStore(QObject* parent = nullptr);
  SecretStore(std::unique_ptr<CredentialBackend> backend, QObject* parent);

  QString value(const QString& providerId, const QString& field) const;
  bool has(const QString& providerId, const QString& field) const;
  void setValue(const QString& providerId, const QString& field, const QString& value);
  void remove(const QString& providerId, const QString& field);
  void load(const QVector<QPair<QString, QString>>& keys, const std::function<void()>& done);

  bool busy() const {
    return m_loading != 0 || !m_writing.isEmpty();
  }

  bool usingKeychain() const {
    return m_backend != nullptr;
  }

  static QStringList chunkValue(const QString& value, int maxBytes);
  // Read only. Before 0.14.1 an isolated build or a user who opted out of
  // the keychain could have a plaintext or Windows DPAPI file.
  static QString unprotectFromFile(const QString& stored);

  void retryKeychain(const QString& providerId) {
    retryProviders({providerId});
  }

  void retryProviders(const QStringList& providerIds);

 signals:
  void keychainWriteFailed(const QString& providerId, const QString& error);
  void keychainReadFailed(const QString& providerId, const QString& error);
  void credentialsReloaded();
  void keychainRecovered(const QString& providerId);

 private:
  using Read = CredentialBackend::Read;
  static QString cacheKey(const QString& providerId, const QString& field);
  static QString providerOf(const QString& key);
  static QString fallbackPath();
  bool discardLegacyEntry(const QString& key);
  void store(const QString& key);
  void recoveredIfComplete(const QString& key);
  void finishWrite(const QString& key, quint64 revision, const QString& error);
  void readChain(int legacyIndex, const QString& key, const Read& done);
  void readValue(const QString& service, const QString& key, const Read& done);
  void removeChunks(const QString& service, const QString& prefix, int count);
  void forget(const QString& key, quint64 revision);

  std::unique_ptr<CredentialBackend> m_backend;
  QString m_service;
  int m_loading = 0;
  QHash<QString, QString> m_cache;
  QHash<QString, QString> m_legacyEntries;
  QHash<QString, quint64> m_revision;
  QHash<QString, QPair<QString, int>> m_chunks;
  QSet<QString> m_writing;
  QSet<QString> m_failedWrites;
  QSet<QString> m_failedReads;
  QSet<QString> m_failedReported;
};

}  // namespace heap::integrations
