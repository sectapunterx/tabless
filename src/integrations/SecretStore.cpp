#include "integrations/SecretStore.h"
#include "platform/Brand.h"
#include "platform/Paths.h"
#include "storage/LocalReset.h"

#include <QDebug>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>

#include <memory>
#include <utility>

#ifdef HEAP_USE_KEYCHAIN
#include <qt6keychain/keychain.h>
#endif

#ifdef Q_OS_WIN
// clang-format off
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <dpapi.h>
// clang-format on
#endif

namespace heap::integrations {

namespace {
const QString kService = QLatin1String(heap::brand::kKeychainService);
const QString kProtectedPrefix = QStringLiteral("dpapi:");
const QString kChunkMarker = QStringLiteral("heap-chunked:");
constexpr int kMaxKeychainBytes = 2000;
constexpr int kMaxChunks = 256;

QString chunkKey(const QString& prefix, int i) {
  return prefix + QLatin1Char('#') + QString::number(i);
}

#ifdef HEAP_USE_KEYCHAIN
class QtBackend final : public QObject, public CredentialBackend {
 public:
  void read(const QString& service, const QString& key, const Read& done) override {
    auto* job = new QKeychain::ReadPasswordJob(service, this);
    start(job, key, [job, done](QKeychain::Job* j) {
      done(j->error() == QKeychain::NoError ? job->textData() : QString(), error(j, true));
    });
  }

  void write(const QString& service, const QString& key, const QString& value, const Done& done) override {
    auto* job = new QKeychain::WritePasswordJob(service, this);
    job->setTextData(value);
    start(job, key, [done](QKeychain::Job* j) {
      done(error(j, false));
    });
  }

  void erase(const QString& service, const QString& key, const Done& done) override {
    auto* job = new QKeychain::DeletePasswordJob(service, this);
    start(job, key, [done](QKeychain::Job* j) {
      done(error(j, true));
    });
  }

 private:
  static QString error(QKeychain::Job* job, bool allowMissing) {
    if(job->error() == QKeychain::NoError || (allowMissing && job->error() == QKeychain::EntryNotFound)) {
      return {};
    }
    const auto message = job->errorString();
    return message.isEmpty() ? QStringLiteral("Keychain unavailable") : message;
  }

  template<typename Callback>
  void start(QKeychain::Job* job, const QString& key, Callback callback) {
    job->setKey(key);
    job->setInsecureFallback(false);
    job->setAutoDelete(true);
    connect(job, &QKeychain::Job::finished, this, callback);
    job->start();
  }
};
#endif

std::unique_ptr<CredentialBackend> systemBackend() {
#ifdef HEAP_USE_KEYCHAIN
  if(!heap::paths::dataDirOverridden() && !QStandardPaths::isTestModeEnabled()) {
    return std::make_unique<QtBackend>();
  }
#endif
  return {};
}
}  // namespace

SecretStore::SecretStore(QObject* parent) : SecretStore(systemBackend(), parent) {
}

SecretStore::SecretStore(std::unique_ptr<CredentialBackend> backend, QObject* parent) :
    QObject(parent), m_backend(std::move(backend)), m_service(kService) {
  const QFileInfo stamp(QDir(heap::paths::dataDir()).filePath(QString::fromLatin1(heap::storage::kCredentialScopeFile)));
  if(stamp.exists() || stamp.isSymLink() || stamp.isJunction()) {
    // Only an explicitly reset installation has a fresh local identity.
    // Its primary account must not inherit any earlier primary credential.
    QFile file(stamp.absoluteFilePath());
    const auto id = stamp.isFile() && !stamp.isSymLink() && !stamp.isJunction() && !stamp.isAlias() && !stamp.isShortcut() &&
                            file.open(QIODevice::ReadOnly)
                        ? file.read(37)
                        : QByteArray();
    const auto parsed = QUuid::fromString(QString::fromLatin1(id));
    if(parsed.isNull() || parsed.toString(QUuid::WithoutBraces).toLatin1() != id) {
      // A damaged stamp is not permission to load the pre-reset identity.
      m_backend.reset();
      return;
    }
    m_service += QLatin1Char('.') + QString::fromLatin1(id);
    return;
  }
  QFile file(fallbackPath());
  if(!file.open(QIODevice::ReadOnly)) {
    return;
  }
  const auto entries = QJsonDocument::fromJson(file.readAll()).object();
  for(auto it = entries.constBegin(); it != entries.constEnd(); ++it) {
    if(it.value().isString()) {
      m_legacyEntries.insert(it.key(), it.value().toString());
    }
  }
}

QString SecretStore::cacheKey(const QString& providerId, const QString& field) {
  return providerId + QLatin1Char('/') + field;
}

QStringList SecretStore::chunkValue(const QString& value, int maxBytes) {
  if(maxBytes <= 0 || value.toUtf8().size() <= maxBytes) {
    return {value};
  }
  QStringList parts;
  qsizetype start = 0;
  int bytes = 0;
  for(qsizetype pos = 0; pos < value.size();) {
    const bool pair = value.at(pos).isHighSurrogate() && pos + 1 < value.size() && value.at(pos + 1).isLowSurrogate();
    const auto unit = value.at(pos).unicode();
    int size = 1;
    if(pair) {
      size = 4;
    } else if(unit >= 0x800) {
      size = 3;
    } else if(unit >= 0x80) {
      size = 2;
    }
    if(bytes != 0 && bytes + size > maxBytes) {
      parts.append(value.mid(start, pos - start));
      start = pos;
      bytes = 0;
    }
    bytes += size;
    pos += pair ? 2 : 1;
  }
  parts.append(value.mid(start));
  return parts;
}

QString SecretStore::value(const QString& providerId, const QString& field) const {
  return m_cache.value(cacheKey(providerId, field));
}

bool SecretStore::has(const QString& providerId, const QString& field) const {
  return !value(providerId, field).isEmpty();
}

void SecretStore::setValue(const QString& providerId, const QString& field, const QString& value) {
  if(value.isEmpty()) {
    remove(providerId, field);
    return;
  }
  const auto key = cacheKey(providerId, field);
  m_cache.insert(key, value);
  ++m_revision[key];
  m_failedReads.remove(key);
  store(key);
}

void SecretStore::remove(const QString& providerId, const QString& field) {
  const auto key = cacheKey(providerId, field);
  ++m_revision[key];
  m_failedReads.remove(key);
  m_cache.remove(key);
  if(!m_backend) {
    finishWrite(key, m_revision.value(key), {});
    return;
  }
  store(key);
}

void SecretStore::finishWrite(const QString& key, quint64 revision, const QString& error) {
  m_writing.remove(key);
  if(m_revision.value(key) != revision) {
    store(key);
    return;
  }
  if(error.isEmpty() && discardLegacyEntry(key)) {
    m_failedWrites.remove(key);
    recoveredIfComplete(key);
    return;
  }
  m_failedWrites.insert(key);
  const auto provider = providerOf(key);
  if(!m_failedReported.contains(provider)) {
    m_failedReported.insert(provider);
    emit keychainWriteFailed(provider, error.isEmpty() ? QStringLiteral("Legacy entry cleanup failed") : error);
  }
}

void SecretStore::removeChunks(const QString& service, const QString& prefix, int count) {
  for(int i = 0; i < count; ++i) {
    m_backend->erase(service, chunkKey(prefix, i), [](const QString&) {});
  }
}

// Serialize updates per logical key. Different trackers remain independent.
// A multi-part credential gets a fresh generation so a failed rotation cannot
// splice parts from two different tokens. Publish its marker only at the end.
void SecretStore::store(const QString& key) {
  if(!m_backend || m_writing.contains(key)) {
    return;
  }
  m_writing.insert(key);
  const quint64 revision = m_revision.value(key);
  if(!m_cache.contains(key)) {
    forget(key, revision);
    return;
  }
  const QString value = m_cache.value(key);
  const auto parts = chunkValue(value, kMaxKeychainBytes);
  if(parts.size() > kMaxChunks) {
    finishWrite(key, revision, QStringLiteral("Credential too large for the keychain"));
    return;
  }
  const auto previous = m_chunks.value(m_service + QLatin1Char('/') + key);
  const bool split = parts.size() > 1 || value.startsWith(kChunkMarker);
  const QString generation = split ? QUuid::createUuid().toString(QUuid::Id128) : QString();
  const QString prefix = key + QLatin1Char('#') + generation;
  const int count = split ? static_cast<int>(parts.size()) : 0;
  const QString marker = split ? kChunkMarker + QString::number(count) + QLatin1Char(':') + generation : value;
  const auto publish = [this, key, revision, previous, count, prefix, marker, value]() {
    if(m_revision.value(key) != revision) {
      removeChunks(m_service, prefix, count);
      finishWrite(key, revision, {});
      return;
    }
    m_backend->write(m_service, key, marker, [this, key, revision, previous, count, prefix, value](const QString& error) {
      if(!error.isEmpty()) {
        removeChunks(m_service, prefix, count);
        finishWrite(key, revision, error);
        return;
      }
      // Never retire the previous file entry (or generation) before the
      // complete credential can be read back through the normal read path.
      readValue(m_service, key, [this, key, revision, previous, value](const QString& result, const QString& readError) {
        if(!readError.isEmpty() || result != value) {
          finishWrite(key, revision, readError.isEmpty() ? QStringLiteral("Keychain verification failed") : readError);
          return;
        }
        removeChunks(m_service, previous.first, previous.second);
        finishWrite(key, revision, {});
      });
    });
  };
  if(!split) {
    publish();
    return;
  }
  auto left = std::make_shared<int>(count);
  auto failed = std::make_shared<QString>();
  for(int i = 0; i < count; ++i) {
    m_backend->write(
        m_service, chunkKey(prefix, i), parts.at(i), [this, key, revision, prefix, count, left, failed, publish](const QString& error) {
          if(!error.isEmpty()) {
            *failed = error;
          }
          if(--(*left) == 0) {
            if(failed->isEmpty()) {
              publish();
            } else {
              removeChunks(m_service, prefix, count);
              finishWrite(key, revision, *failed);
            }
          }
        });
  }
}

void SecretStore::forget(const QString& key, quint64 revision) {
  // An older installation's token must not silently return at the next
  // launch after an explicit sign-out. Remove only this field in each store.
  QStringList services{m_service};
  if(m_service == kService) {
    for(const auto& legacy : heap::brand::kLegacy) {
      services.append(QLatin1String(legacy.keychainService));
    }
  }
  auto left = std::make_shared<int>(static_cast<int>(services.size()));
  auto failed = std::make_shared<QString>();
  for(const auto& service : services) {
    m_backend->erase(service, key, [this, service, key, revision, left, failed](const QString& error) {
      if(!error.isEmpty()) {
        *failed = error;
      } else {
        const auto previous = m_chunks.take(service + QLatin1Char('/') + key);
        removeChunks(service, previous.first, previous.second);
      }
      if(--(*left) == 0) {
        finishWrite(key, revision, *failed);
      }
    });
  }
}

void SecretStore::readValue(const QString& service, const QString& key, const Read& done) {
  m_backend->read(service, key, [this, service, key, done](const QString& marker, const QString& error) {
    if(!error.isEmpty()) {
      done({}, error);
      return;
    }
    const auto address = service + QLatin1Char('/') + key;
    if(!marker.startsWith(kChunkMarker)) {
      m_chunks.remove(address);
      done(marker, {});
      return;
    }
    // A previous release used key#0 … key#N directly, without a generation.
    const auto manifest = marker.mid(kChunkMarker.size()).split(QLatin1Char(':'));
    const int count = manifest.at(0).toInt();
    if(count < 1 || count > kMaxChunks || manifest.size() > 2 || (manifest.size() == 2 && manifest.at(1).size() != 32)) {
      done({}, QStringLiteral("Invalid keychain entry"));
      return;
    }
    const QString prefix = manifest.size() == 2 ? key + QLatin1Char('#') + manifest.at(1) : key;
    auto parts = std::make_shared<QStringList>(count);
    auto left = std::make_shared<int>(count);
    auto failed = std::make_shared<QString>();
    for(int i = 0; i < count; ++i) {
      m_backend->read(service,
                      chunkKey(prefix, i),
                      [this, address, prefix, i, count, parts, left, failed, done](const QString& part, const QString& problem) {
                        if(!problem.isEmpty() || part.isEmpty()) {
                          *failed = problem.isEmpty() ? QStringLiteral("Incomplete keychain entry") : problem;
                        } else {
                          (*parts)[i] = part;
                        }
                        if(--(*left) == 0) {
                          if(failed->isEmpty()) {
                            m_chunks.insert(address, {prefix, count});
                            done(parts->join(QString()), {});
                          } else {
                            done({}, *failed);
                          }
                        }
                      });
    }
  });
}

void SecretStore::readChain(int legacyIndex, const QString& key, const Read& done) {
  const auto& legacy = heap::brand::kLegacy;
  const QString service = legacyIndex < 0 ? m_service : QString::fromLatin1(legacy.at(static_cast<size_t>(legacyIndex)).keychainService);
  readValue(service, key, [this, key, legacyIndex, done](const QString& value, const QString& error) {
    if(m_service != kService || !value.isEmpty() || !error.isEmpty() || legacyIndex + 1 == static_cast<int>(heap::brand::kLegacy.size())) {
      if(legacyIndex >= 0 && !value.isEmpty() && !m_revision.contains(key)) {
        setValue(providerOf(key), key.section(QLatin1Char('/'), 1), value);
      }
      done(value, error);
      return;
    }
    readChain(legacyIndex + 1, key, done);
  });
}

void SecretStore::load(const QVector<QPair<QString, QString>>& keys, const std::function<void()>& done) {
  if(keys.isEmpty()) {
    if(done) {
      done();
    }
    return;
  }
  auto remaining = std::make_shared<qsizetype>(keys.size());
  ++m_loading;
  const auto finishOne = [this, remaining, done]() {
    if(--(*remaining) == 0) {
      --m_loading;
      if(done) {
        done();
      }
    }
  };
  for(const auto& item : keys) {
    const auto key = cacheKey(item.first, item.second);
    if(m_revision.contains(key)) {
      finishOne();
      continue;
    }
    if(m_legacyEntries.contains(key)) {
      const auto raw = m_legacyEntries.value(key);
      const auto legacy = unprotectFromFile(raw);
      if(!legacy.isEmpty()) {
        // Older versions preferred an explicit per-provider file choice.
        // Its value may be newer than the keychain entry. It stays intact
        // until finishWrite verifies the new copy.
        setValue(item.first, item.second, legacy);
        finishOne();
        continue;
      }
    }
    if(!m_backend) {
      finishOne();
      continue;
    }
    readChain(-1, key, [this, key, finishOne](const QString& value, const QString& error) {
      // A newer manual entry, refresh or sign-out always wins over a late read.
      if(!m_revision.contains(key)) {
        if(error.isEmpty()) {
          const bool recovered = m_failedReads.remove(key);
          if(!value.isEmpty()) {
            m_cache.insert(key, value);
          }
          if(recovered) {
            recoveredIfComplete(key);
          }
        } else {
          m_failedReads.insert(key);
          emit keychainReadFailed(providerOf(key), error);
        }
      }
      finishOne();
    });
  }
}

void SecretStore::recoveredIfComplete(const QString& key) {
  const auto provider = providerOf(key);
  for(const auto* fields : {&m_failedReads, &m_failedWrites}) {
    for(const auto& failed : std::as_const(*fields)) {
      if(providerOf(failed) == provider) {
        return;
      }
    }
  }
  m_failedReported.remove(provider);
  emit keychainRecovered(provider);
}

void SecretStore::retryProviders(const QStringList& providerIds) {
  // A locked keyring often affects a proxy, a calendar and several trackers
  // together. Only retry configured providers. Rebuild consumers once, after
  // all the requested reads finish, so none start with half the credentials.
  for(const auto& id : providerIds) {
    m_failedReported.remove(id);
  }
  QVector<QPair<QString, QString>> missing;
  for(const QString& key : std::as_const(m_failedReads)) {
    const auto id = providerOf(key);
    if(providerIds.contains(id)) {
      missing.append({id, key.section(QLatin1Char('/'), 1)});
    }
  }
  const auto pending = m_failedWrites;
  for(const auto& key : pending) {
    if(providerIds.contains(providerOf(key))) {
      if(!m_backend && !m_cache.contains(key)) {
        finishWrite(key, m_revision.value(key), {});
      } else {
        store(key);
      }
    }
  }
  if(!missing.isEmpty()) {
    load(missing, [this]() {
      emit credentialsReloaded();
    });
  }
}

QString SecretStore::fallbackPath() {
  return heap::paths::dataDir() + QStringLiteral("/secrets.json");
}

bool SecretStore::discardLegacyEntry(const QString& key) {
  if(!m_legacyEntries.contains(key)) {
    return true;
  }
  const auto path = fallbackPath();
  QFile in(path);
  if(!in.exists()) {
    m_legacyEntries.remove(key);
    return true;
  }
  if(QFileInfo(path).isSymLink() || !in.open(QIODevice::ReadOnly)) {
    return false;
  }
  const auto doc = QJsonDocument::fromJson(in.readAll());
  in.close();
  auto previous = doc.object();
  if(!doc.isObject() || previous.value(key).toString() != m_legacyEntries.value(key)) {
    return false;
  }
  previous.remove(key);
  if(previous.isEmpty()) {
    if(!QFile::remove(path)) {
      return false;
    }
  } else {
    // Only the old, unmigrated entries survive. Never serialize the cache.
    QSaveFile out(path);
    const auto bytes = QJsonDocument(previous).toJson(QJsonDocument::Compact);
    if(!out.open(QIODevice::WriteOnly) || !out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner) ||
       out.write(bytes) != bytes.size() || !out.commit()) {
      return false;
    }
  }
  m_legacyEntries.remove(key);
  return true;
}

QString SecretStore::unprotectFromFile(const QString& stored) {
  if(!stored.startsWith(kProtectedPrefix)) {
    return stored;  // plaintext, as written by an older build or another OS
  }
#ifdef Q_OS_WIN
  QByteArray blob = QByteArray::fromBase64(stored.mid(kProtectedPrefix.size()).toLatin1());
  DATA_BLOB in{static_cast<DWORD>(blob.size()), reinterpret_cast<BYTE*>(blob.data())};
  DATA_BLOB out{};
  if(CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    const QString plain = QString::fromUtf8(reinterpret_cast<const char*>(out.pbData), static_cast<qsizetype>(out.cbData));
    LocalFree(out.pbData);
    return plain;
  }
  qWarning() << "CryptUnprotectData failed; the stored secret is unreadable here";
#endif
  return {};
}

QString SecretStore::providerOf(const QString& key) {
  return key.section(QLatin1Char('/'), 0, 0);
}

}  // namespace heap::integrations
