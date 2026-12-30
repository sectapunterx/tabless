#include "storage/Snapshots.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QtEndian>

#include <algorithm>
#include <utility>

#ifndef ZLIB_CONST
#define ZLIB_CONST
#endif
#include <zlib.h>

namespace heap::history {

namespace {

constexpr char kMagic[] = "HEAPSNAP 1\n";
constexpr int kMagicLen = sizeof(kMagic) - 1;
// zlib level 1: a 10k-task state compresses ~8x either way, and level 1 is
// several times faster than the default 6 (measured in test_snapshots).
constexpr int kCompressionLevel = 1;
// Includes the summary line and zlib's worst-case framing overhead.
constexpr qint64 kMaxFileBytes = kMaxSnapshotBytes + 1024LL * 1024;

bool newer(const SnapshotFile& a, const SnapshotFile& b) {
  if(a.at != b.at) {
    return a.at > b.at;
  }
  if(a.tag != b.tag) {
    return a.tag > b.tag;
  }
  // With the same minute and tag only the numerical suffix can differ.
  // Lexical order alone puts the original before "-2", and "-9" before "-10".
  return a.name.size() == b.name.size() ? a.name > b.name : a.name.size() > b.name.size();
}

const QRegularExpression& nameRx() {
  static const QRegularExpression rx(QStringLiteral("^state-(\\d{8})-(\\d{4})(?:-([a-z]+|before-git-sync))?(?:-(\\d+))?\\.json\\.z$"));
  return rx;
}

}  // namespace

Policy policyFrom(const QVariantMap& dataSettings) {
  Policy p;
  bool ok = false;
  const int days = dataSettings.value(QStringLiteral("historyDays")).toInt(&ok);
  p.dailyDays = ok && days > 0 ? std::clamp(days, 2, 365) : kDefaultDays;
  const int mb = dataSettings.value(QStringLiteral("historyMaxMb")).toInt(&ok);
  p.maxBytes = static_cast<qint64>(ok && mb > 0 ? std::clamp(mb, 10, 10000) : kDefaultMaxMb) * 1024 * 1024;
  // Settings → Safety net "Snapshots": every hour (the default) or every day.
  if(dataSettings.value(QStringLiteral("historyEvery")).toString() == QLatin1String("daily")) {
    p.minIntervalSecs = 24 * 3600;
  }
  return p;
}

QString dirFor(const QString& dataDir) {
  return dataDir + QStringLiteral("/history");
}

QString fileNameFor(const QDateTime& at, const QString& tag) {
  QString name = QStringLiteral("state-") + at.toString(QStringLiteral("yyyyMMdd-HHmm"));
  if(!tag.isEmpty()) {
    name += QLatin1Char('-') + tag;
  }
  return name + QStringLiteral(".json.z");
}

bool parseName(const QString& name, QDateTime* at, QString* tag) {
  const auto m = nameRx().match(name);
  if(!m.hasMatch()) {
    return false;
  }
  const QDateTime when = QDateTime::fromString(m.captured(1) + m.captured(2), QStringLiteral("yyyyMMddHHmm"));
  if(!when.isValid()) {
    return false;
  }
  if(at) {
    *at = when;
  }
  if(tag) {
    *tag = m.captured(3);
  }
  return true;
}

QVector<SnapshotFile> list(const QString& dir) {
  QVector<SnapshotFile> out;
  const QDir d(dir);
  const QFileInfoList infos = d.entryInfoList({QStringLiteral("state-*.json.z")}, QDir::Files | QDir::NoSymLinks);
  for(const QFileInfo& fi : infos) {
    SnapshotFile f;
    if(!parseName(fi.fileName(), &f.at, &f.tag)) {
      continue;
    }
    f.name = fi.fileName();
    f.bytes = fi.size();
    out.append(f);
  }
  std::sort(out.begin(), out.end(), newer);
  return out;
}

bool isDue(const QVector<SnapshotFile>& existing, const QDateTime& now, qint64 minIntervalSecs) {
  QDateTime newest;
  for(const SnapshotFile& f : existing) {
    if(!f.tag.isEmpty()) {
      continue;  // a copy taken before a restore is not the hourly one
    }
    if(!newest.isValid() || f.at > newest) {
      newest = f.at;
    }
  }
  if(!newest.isValid()) {
    return true;
  }
  const qint64 age = newest.secsTo(now);
  return age < 0 || age >= minIntervalSecs;
}

QStringList pickToDelete(const QVector<SnapshotFile>& files, const QDateTime& now, const Policy& policy) {
  QVector<SnapshotFile> sorted = files;
  std::sort(sorted.begin(), sorted.end(), newer);
  const qint64 hourlySecs = static_cast<qint64>(policy.hourlyHours) * 3600;
  const QDate oldestDay = now.date().addDays(-policy.dailyDays);

  QVector<SnapshotFile> kept;
  QStringList out;
  QSet<QString> hoursSeen;
  QSet<QDate> daysSeen;
  // The newest copy taken before a restore is the way back from that restore
  // (TM-3): neither its age nor the size cap takes it, so no prune that runs
  // after a restore can remove what the restore replaced.
  QString wayBack;
  for(const SnapshotFile& f : std::as_const(sorted)) {
    if(f.tag == QLatin1String("pre")) {
      wayBack = f.name;
      break;
    }
  }
  for(int i = 0; i < sorted.size(); ++i) {
    const SnapshotFile& f = sorted.at(i);
    const qint64 age = f.at.secsTo(now);
    bool keep = false;
    if(i == 0) {
      keep = true;  // whatever its age: the one copy there is
    } else if(f.name == wayBack) {
      keep = true;
    } else if(age < hourlySecs) {
      // Newest first, so the first one seen in an hour is that hour's last.
      const QString hour = f.at.toString(QStringLiteral("yyyyMMddHH"));
      keep = !f.tag.isEmpty() || !hoursSeen.contains(hour);
    } else if(f.at.date() > oldestDay) {
      keep = !daysSeen.contains(f.at.date());
    }
    if(keep && f.tag.isEmpty()) {
      hoursSeen.insert(f.at.toString(QStringLiteral("yyyyMMddHH")));
    }
    daysSeen.insert(f.at.date());
    if(keep) {
      kept.append(f);
    } else {
      out.append(f.name);
    }
  }

  // The size cap takes the oldest of what is left; the newest and the way
  // back from the last restore always stay, and count first.
  qint64 total = 0;
  for(const SnapshotFile& f : std::as_const(kept)) {
    if(f.name == wayBack) {
      total += f.bytes;
    }
  }
  for(int i = 0; i < kept.size(); ++i) {
    if(kept.at(i).name == wayBack) {
      continue;
    }
    total += kept.at(i).bytes;
    if(i > 0 && total > policy.maxBytes) {
      out.append(kept.at(i).name);
    }
  }
  return out;
}

QJsonObject summarize(const QJsonObject& stateRoot) {
  int tasks = 0;
  int notes = 0;
  int docs = 0;
  int people = 0;
  const QJsonArray profiles = stateRoot.value(QStringLiteral("profiles")).toArray();
  for(const auto& v : profiles) {
    const QJsonObject p = v.toObject();
    tasks += static_cast<int>(p.value(QStringLiteral("tasks")).toArray().size());
    notes += static_cast<int>(p.value(QStringLiteral("notes")).toArray().size());
    docs += static_cast<int>(p.value(QStringLiteral("docPages")).toArray().size());
    people += static_cast<int>(p.value(QStringLiteral("people")).toArray().size());
  }
  return QJsonObject{{QStringLiteral("schema"), stateRoot.value(QStringLiteral("schemaVersion")).toInt()},
                     {QStringLiteral("profiles"), static_cast<int>(profiles.size())},
                     {QStringLiteral("tasks"), tasks},
                     {QStringLiteral("notes"), notes},
                     {QStringLiteral("docs"), docs},
                     {QStringLiteral("people"), people},
                     {QStringLiteral("events"), static_cast<int>(stateRoot.value(QStringLiteral("events")).toArray().size())}};
}

QByteArray encode(const QByteArray& stateJson, const QJsonObject& summary) {
  if(stateJson.isEmpty() || stateJson.size() > kMaxSnapshotBytes) {
    return {};
  }
  QByteArray out(kMagic, kMagicLen);
  out += QJsonDocument(summary).toJson(QJsonDocument::Compact);
  out += '\n';
  const auto compressed = qCompress(stateJson, kCompressionLevel);
  if(compressed.isEmpty()) {
    return {};
  }
  out += compressed;
  return out;
}

bool decode(const QByteArray& fileBytes, QByteArray* stateJson, QJsonObject* summary, bool* tooLarge) {
  if(tooLarge) {
    *tooLarge = false;
  }
  if(!fileBytes.startsWith(QByteArray(kMagic, kMagicLen))) {
    return false;
  }
  const qsizetype eol = fileBytes.indexOf('\n', kMagicLen);
  if(eol < 0 || eol - kMagicLen > 4096 || fileBytes.size() - eol <= 5) {
    return false;
  }
  const auto* packed = fileBytes.constData() + eol + 1;
  const auto declared = qFromBigEndian<quint32>(packed);
  if(fileBytes.size() > kMaxFileBytes || declared > kMaxSnapshotBytes) {
    if(tooLarge) {
      *tooLarge = true;
    }
    return false;
  }
  if(summary) {
    *summary = QJsonDocument::fromJson(fileBytes.mid(kMagicLen, eol - kMagicLen)).object();
  }
  if(!stateJson) {
    return true;
  }
  // qCompress writes the expected length in big endian, followed by zlib.
  // qUncompress treats that length as an allocation hint and can grow past
  // it. Inflate in chunks so neither a forged small nor a huge hint wins.
  z_stream stream{};
  stream.next_in = reinterpret_cast<const Bytef*>(packed + 4);
  stream.avail_in = static_cast<uInt>(fileBytes.size() - eol - 5);
  if(!declared || inflateInit(&stream) != Z_OK) {
    return false;
  }
  QByteArray out;
  QByteArray block(qsizetype{64} * 1024, Qt::Uninitialized);
  int result = Z_OK;
  while(result == Z_OK) {
    stream.next_out = reinterpret_cast<Bytef*>(block.data());
    stream.avail_out = static_cast<uInt>(block.size());
    result = inflate(&stream, Z_NO_FLUSH);
    if(stream.total_out > declared) {
      result = Z_DATA_ERROR;
      break;
    }
    out.append(block.constData(), block.size() - stream.avail_out);
  }
  const bool valid = result == Z_STREAM_END && !stream.avail_in && out.size() == declared;
  inflateEnd(&stream);
  if(valid) {
    *stateJson = std::move(out);
  }
  return valid;
}

QJsonObject readSummary(const QString& path) {
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  if(f.read(kMagicLen) != QByteArray(kMagic, kMagicLen)) {
    return {};
  }
  return QJsonDocument::fromJson(f.readLine(4096).trimmed()).object();
}

QByteArray read(const QString& path, QString* error, bool* tooLarge) {
  if(tooLarge) {
    *tooLarge = false;
  }
  const QFileInfo info(path);
  if(!info.isFile() || info.isSymLink()) {
    if(error) {
      *error = QStringLiteral("Not a regular Tabless snapshot");
    }
    return {};
  }
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    if(error) {
      *error = f.errorString();
    }
    return {};
  }
  QByteArray state;
  const auto size = f.size();
  bool over = size > kMaxFileBytes;
  if(over || size < 0 || !decode(f.read(size), &state, nullptr, &over)) {
    if(tooLarge) {
      *tooLarge = over;
    }
    if(error) {
      *error = over ? QStringLiteral("The Tabless snapshot exceeds the size limit")
                    : QStringLiteral("The file is damaged or is not a Tabless snapshot");
    }
    return {};
  }
  return state;
}

QString write(
    const QString& dir, const QByteArray& stateJson, const QJsonObject& summary, const QDateTime& at, const QString& tag, QString* error) {
  if(!QDir().mkpath(dir)) {
    if(error) {
      *error = QStringLiteral("cannot create ") + dir;
    }
    return {};
  }
  QString name = fileNameFor(at, tag);
  const QString stem = name.chopped(7);  // without ".json.z"
  for(int n = 2; QFile::exists(dir + QLatin1Char('/') + name); ++n) {
    name = stem + QLatin1Char('-') + QString::number(n) + QStringLiteral(".json.z");
  }
  QSaveFile f(dir + QLatin1Char('/') + name);
  if(!f.open(QIODevice::WriteOnly)) {
    if(error) {
      *error = f.errorString();
    }
    return {};
  }
  const QByteArray bytes = encode(stateJson, summary);
  if(bytes.isEmpty() || f.write(bytes) != bytes.size()) {
    if(error) {
      *error = f.errorString();
    }
    f.cancelWriting();
    return {};
  }
  if(!f.commit()) {
    if(error) {
      *error = f.errorString();
    }
    return {};
  }
  return name;
}

int prune(const QString& dir, const QDateTime& now, const Policy& policy) {
  int removed = 0;
  QDir d(dir);
  for(const QString& name : pickToDelete(list(dir), now, policy)) {
    removed += d.remove(name) ? 1 : 0;
  }
  return removed;
}

QString maybeSnapshot(
    const QString& dir, const QByteArray& stateJson, const QJsonObject& summary, const QDateTime& now, const Policy& policy) {
  if(!isDue(list(dir), now, policy.minIntervalSecs)) {
    return {};
  }
  const QString name = write(dir, stateJson, summary, now);
  prune(dir, now, policy);
  return name;
}

}  // namespace heap::history
