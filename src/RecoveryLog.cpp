#include "RecoveryLog.h"

#include "diag/JournalPath.h"
#include "platform/Paths.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QVersionNumber>

#include <filesystem>
#include <mutex>

namespace heap::recovery {

namespace {

heap::logging::journalPath::File recoveryFile() {
  namespace path = heap::logging::journalPath;
  return path::checked(path::directory(heap::paths::dataDir()), path::Kind::Recovery);
}

// Build a new record from the allowed fields, never by deleting known secrets.
// In older journals even "from" and "to" can be file names, not schema numbers.
QJsonObject technicalRecord(const QString& kind, const QJsonObject& fields) {
  QJsonObject record;
  const auto schema = [&](const QString& name) {
    const int value = fields.value(name).toInt();
    if(value > 0 && value <= 65535) {
      record.insert(name, value);
    }
  };
  if(kind == QLatin1String(kQuarantined)) {
    if(fields.value("copied").isBool()) {
      record.insert("copied", fields.value("copied").toBool());
    }
  } else if(kind == QLatin1String(kWriteFailed)) {
    const int bytes = fields.value("bytes").toInt(-1);
    if(bytes >= 0) {
      record.insert("bytes", bytes);
    }
  } else if(kind == QLatin1String(kMigrated)) {
    schema(QStringLiteral("from"));
    schema(QStringLiteral("to"));
  } else if(kind == QLatin1String(kPreMigration)) {
    schema(QStringLiteral("schema"));
  } else if(kind == QLatin1String(kSchemaTooNew)) {
    schema(QStringLiteral("onDisk"));
    schema(QStringLiteral("supported"));
  } else if(kind != QLatin1String(kRecovered) && kind != QLatin1String(kUnrecovered) && kind != QLatin1String(kUnreadable) &&
            kind != QLatin1String(kQuarantineFailed)) {
    return {};
  }
  record.insert("kind", kind);

  // Only a UTC timestamp and a three-part numeric release number. Never
  // forward a build label, machine name or suffix supplied by a caller.
  const QString stamp = fields.value("at").toString();
  if((stamp.size() == 24 || stamp.size() == 20) && stamp.endsWith(QLatin1Char('Z'))) {
    const auto at = QDateTime::fromString(stamp, Qt::ISODate);
    if(at.isValid()) {
      record.insert("at", at.toUTC().toString(Qt::ISODateWithMs));
    }
  }
  const QString version = fields.value("version").toString();
  if(!version.isEmpty() && version.size() <= 11) {
    const auto parsed = QVersionNumber::fromString(version);
    if(parsed.segmentCount() == 3 && parsed.majorVersion() <= 999 && parsed.minorVersion() <= 999 && parsed.microVersion() <= 999 &&
       parsed.toString() == version) {
      record.insert("version", parsed.toString());
    }
  }
  return record;
}

QByteArray encode(const QJsonObject& record) {
  return QJsonDocument(record).toJson(QJsonDocument::Compact) + '\n';
}

// Read a snapshot of the original extent. Discard an oversized line in
// bounded pieces, including its final fragment, even if it looks like JSON.
template<typename Visitor>
bool visitRecords(QFile& file, Visitor visit, int tailBytes = 0) {
  qint64 remaining = file.size();
  bool skip = tailBytes > 0 && remaining > tailBytes;
  if(skip) {
    // Include the preceding byte so a record exactly on the boundary survives.
    if(!file.seek(remaining - tailBytes - 1)) {
      return false;
    }
    remaining = static_cast<qint64>(tailBytes) + 1;
  }
  while(remaining > 0) {
    const QByteArray line = file.readLine(qMin<qint64>(remaining, 64 * 1024) + 1);
    if(line.isEmpty()) {
      return false;
    }
    remaining -= line.size();
    const bool continuation = skip;
    skip = remaining > 0 && !line.endsWith('\n');
    if(continuation || skip) {
      continue;
    }
    const auto fields = QJsonDocument::fromJson(line).object();
    const auto record = technicalRecord(fields.value("kind").toString(), fields);
    if(!record.isEmpty() && !visit(record)) {
      return false;
    }
  }
  return true;
}

}  // namespace

QString recoveryLogPath() {
  return recoveryFile().path;
}

void append(const QString& kind, const QVariantMap& details) {
  QJsonObject fields = QJsonObject::fromVariantMap(details);
  fields.insert("at", QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs));
  fields.insert("version", QCoreApplication::applicationVersion());
  const auto record = technicalRecord(kind, fields);
  if(record.isEmpty()) {
    return;
  }

  static std::mutex appendMutex;
  const std::lock_guard lock(appendMutex);
  QFile f;
  if(!recoveryFile().openAppend(f)) {
    return;
  }
  f.write(encode(record));
}

QVariantList entries() {
  QFile f(recoveryLogPath());
  if(f.fileName().isEmpty() || !f.open(QIODevice::ReadOnly)) {
    return {};
  }
  QVariantList out;
  visitRecords(f, [&out](const QJsonObject& record) {
    out.append(record.toVariantMap());
    return true;
  });
  return out;
}

bool exportTo(const QString& destPath) {
  QFile src(recoveryLogPath());
  const QFileInfo source(src);
  if(destPath.isEmpty() || src.fileName().isEmpty() || !source.isFile() || !src.open(QIODevice::ReadOnly)) {
    return false;
  }
  // QSaveFile follows symbolic links. A hard link can also point back to the
  // live log under a completely different canonical name.
  const QFileInfo target(destPath);
  if(target.isSymbolicLink()) {
    return false;
  }
  if(target.exists()) {
    std::error_code error;
    if(!target.isFile() || std::filesystem::equivalent(source.filesystemFilePath(), target.filesystemFilePath(), error) || error) {
      return false;
    }
  }

  // Re-encode even older logs. A raw file copy can expose paths and error
  // messages. Never replace a previous export with an empty or partial one.
  QSaveFile out(destPath);
  out.setDirectWriteFallback(false);
  if(!out.open(QIODevice::WriteOnly)) {
    return false;
  }
  const bool complete = visitRecords(src, [&out](const QJsonObject& record) {
    const auto line = encode(record);
    return out.write(line) == line.size();
  });
  return complete && out.pos() > 0 && out.commit();
}

QString tail(int maxBytes) {
  QFile f(recoveryLogPath());
  if(maxBytes <= 0 || f.fileName().isEmpty() || !f.open(QIODevice::ReadOnly)) {
    return {};
  }
  QByteArray out;
  visitRecords(
      f,
      [&out](const QJsonObject& record) {
        out += encode(record);
        return true;
      },
      maxBytes);
  // Legacy timestamps without milliseconds grow when normalized.
  if(out.size() > maxBytes) {
    out.remove(0, out.indexOf('\n', out.size() - maxBytes - 1) + 1);
  }
  return QString::fromUtf8(out);
}

}  // namespace heap::recovery
