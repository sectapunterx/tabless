// Workspace layouts can be copied without leaking local paths. The optional
// portable file also carries the images deliberately chosen for this layout.
#include "AppController.h"

#include <QBuffer>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QThread>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <functional>
#include <memory>

namespace {

constexpr qint64 maxLayout = 8LL * 1024 * 1024;
constexpr qint64 maxImage = 32LL * 1024 * 1024;
constexpr auto magic = "Tabless Workspace 1\n";

QString localPath(const QString& path) {
  const QUrl url(path);
  return url.isLocalFile() ? url.toLocalFile() : (QDir::isAbsolutePath(path) ? path : QString());
}

QString managedName(const QString& source) {
  static const QRegularExpression allowed(QStringLiteral("^(?:asset|bg)_[a-zA-Z0-9-]+(?:_blur)?\\.png$"));
  const QString name = source.startsWith("workspace:") ? source.mid(10) : QFileInfo(localPath(source)).fileName();
  return allowed.match(name).hasMatch() ? name : QString();
}

QString refFor(const QString& fileName) {
  return QStringLiteral("workspace:") + fileName;
}

QString newName(bool background) {
  return (background ? QStringLiteral("bg_") : QStringLiteral("asset_")) + QUuid::createUuid().toString(QUuid::WithoutBraces) +
         QStringLiteral(".png");
}

QVariantMap failure(const QString& key) {
  return {{"ok", false}, {"error", key}};
}

bool savePng(const QImage& image, const QString& path) {
  QSaveFile file(path);
  return file.open(QIODevice::WriteOnly) && image.save(&file, "PNG") && file.commit();
}

QImage scaledImage(QImageReader& reader, int maxDim) {
  reader.setAutoTransform(true);
  const QSize original = reader.size();
  if(!original.isValid() || original.isEmpty() || qint64(original.width()) * original.height() > 64000000) {
    return {};
  }
  if(original.width() > maxDim || original.height() > maxDim) {
    reader.setScaledSize(original.scaled(maxDim, maxDim, Qt::KeepAspectRatio).expandedTo(QSize(1, 1)));
  }
  QImage image = reader.read();
  if(image.width() > maxDim || image.height() > maxDim) {
    image = image.scaled(maxDim, maxDim, Qt::KeepAspectRatio, Qt::SmoothTransformation);
  }
  return image.convertToFormat(QImage::Format_ARGB32);
}

void boxBlurH(const QRgb* src, QRgb* dst, int w, int h, int radius) {
  const int win = 2 * radius + 1;
  for(int y = 0; y < h; ++y) {
    const QRgb* row = src + y * w;
    QRgb* out = dst + y * w;
    int rSum = 0, gSum = 0, bSum = 0, aSum = 0;
    for(int k = -radius; k <= radius; ++k) {
      const QRgb c = row[qBound(0, k, w - 1)];
      rSum += qRed(c);
      gSum += qGreen(c);
      bSum += qBlue(c);
      aSum += qAlpha(c);
    }
    for(int x = 0; x < w; ++x) {
      out[x] = qRgba(rSum / win, gSum / win, bSum / win, aSum / win);
      const QRgb prev = row[qBound(0, x - radius, w - 1)];
      const QRgb next = row[qBound(0, x + radius + 1, w - 1)];
      rSum += qRed(next) - qRed(prev);
      gSum += qGreen(next) - qGreen(prev);
      bSum += qBlue(next) - qBlue(prev);
      aSum += qAlpha(next) - qAlpha(prev);
    }
  }
}

void boxBlurV(const QRgb* src, QRgb* dst, int w, int h, int radius) {
  const int win = 2 * radius + 1;
  for(int x = 0; x < w; ++x) {
    int rSum = 0, gSum = 0, bSum = 0, aSum = 0;
    for(int k = -radius; k <= radius; ++k) {
      const QRgb c = src[qBound(0, k, h - 1) * w + x];
      rSum += qRed(c);
      gSum += qGreen(c);
      bSum += qBlue(c);
      aSum += qAlpha(c);
    }
    for(int y = 0; y < h; ++y) {
      dst[y * w + x] = qRgba(rSum / win, gSum / win, bSum / win, aSum / win);
      const QRgb prev = src[qBound(0, y - radius, h - 1) * w + x];
      const QRgb next = src[qBound(0, y + radius + 1, h - 1) * w + x];
      rSum += qRed(next) - qRed(prev);
      gSum += qGreen(next) - qGreen(prev);
      bSum += qBlue(next) - qBlue(prev);
      aSum += qAlpha(next) - qAlpha(prev);
    }
  }
}

QImage fastBlurredImage(const QImage& input) {
  if(input.isNull()) {
    return {};
  }
  QImage small =
      qMax(input.width(), input.height()) > 480 ? input.scaled(QSize(480, 480), Qt::KeepAspectRatio, Qt::SmoothTransformation) : input;
  if(small.isNull()) {
    return {};
  }
  small = small.convertToFormat(QImage::Format_ARGB32);
  const int w = small.width();
  const int h = small.height();
  if(w <= 0 || h <= 0) {
    return small;
  }
  QImage tmp(w, h, QImage::Format_ARGB32);
  const int radius = 10;
  for(int pass = 0; pass < 3; ++pass) {
    boxBlurH(reinterpret_cast<const QRgb*>(small.constBits()), reinterpret_cast<QRgb*>(tmp.bits()), w, h, radius);
    boxBlurV(reinterpret_cast<const QRgb*>(tmp.constBits()), reinterpret_cast<QRgb*>(small.bits()), w, h, radius);
  }
  return small.scaled(QSize(1280, 1280), Qt::KeepAspectRatio, Qt::SmoothTransformation);
}

QVariantMap storeImage(const QString& folder, const QString& source, bool background) {
  QDir dir(folder);
  const QString path = localPath(source);
  if(path.isEmpty() || !QFileInfo(path).isFile()) {
    return failure("ws.file.readImage");
  }
  if(!dir.mkpath(".") || QFileInfo(folder).isSymLink()) {
    return failure("ws.file.write");
  }
  QImageReader reader(path);
  const QImage img = scaledImage(reader, background ? 2560 : 1600);
  if(img.isNull()) {
    return failure("ws.file.readImage");
  }

  const auto name = newName(background);
  const auto asset = dir.filePath(name);
  if(!savePng(img, asset)) {
    return failure("ws.file.write");
  }
  QVariantMap result{{"ok", true},
                     {"imageUrl", QUrl::fromLocalFile(asset).toString()},
                     {"reference", refFor(name)},
                     {"rev", QDateTime::currentMSecsSinceEpoch()}};
  if(background) {
    const auto blur = name.chopped(4) + QStringLiteral("_blur.png");
    if(!savePng(fastBlurredImage(img), dir.filePath(blur))) {
      QFile::remove(asset);
      return failure("ws.file.write");
    }
    result["blurUrl"] = QUrl::fromLocalFile(dir.filePath(blur)).toString();
    result["blurReference"] = refFor(blur);
  }
  return result;
}

// These are the only image fields owned by Studio. No user-supplied path
// in another field is followed or interpreted as a file to include.
using AssetVisitor = std::function<QString(const QString&, bool)>;

QJsonValue mapAssets(const QJsonValue& value, const AssetVisitor& map, int depth = 0) {
  if(depth > 24) {
    return value;
  }
  if(value.isArray()) {
    QJsonArray rows;
    for(const auto& item : value.toArray()) {
      rows.append(mapAssets(item, map, depth + 1));
    }
    return rows;
  }
  if(!value.isObject()) {
    return value;
  }
  auto object = value.toObject();
  for(auto it = object.begin(); it != object.end(); ++it) {
    const auto key = it.key();
    if(key == "bgImage" || key == "bgBlurImage" || key == "imageUrl") {
      const auto address = it.value().toString();
      if(!address.isEmpty()) {
        it.value() = map(address, key != "imageUrl");
      }
    } else if(it.value().isArray() || it.value().isObject()) {
      it.value() = mapAssets(it.value(), map, depth + 1);
    }
  }
  return object;
}

bool validLayout(const QJsonDocument& document) {
  const auto obj = document.object();
  return document.isObject() && obj.value("version").toInt() >= 1 && obj.value("version").toInt() <= 3 && obj.value("shell").isObject() &&
         obj.value("sidebar").isObject() && obj.value("customPages").isArray();
}

bool writePart(QIODevice& file, const QByteArray& data) {
  const QByteArray size = QByteArray::number(data.size()) + '\n';
  return file.write(size) == size.size() && file.write(data) == data.size();
}

QByteArray readPart(QIODevice& file, qint64 maxSize) {
  const auto line = file.readLine(16);
  bool ok = false;
  const auto length = line.trimmed().toLongLong(&ok);
  if(!ok || !line.endsWith('\n') || length <= 0 || length > maxSize || length > file.bytesAvailable()) {
    return {};
  }
  const auto bytes = file.read(length);
  return bytes.size() == length ? bytes : QByteArray();
}

QVariantMap writeBundle(const QString& folder, const QString& path, const QString& json) {
  const auto input = QJsonDocument::fromJson(json.toUtf8());
  if(!validLayout(input)) {
    return failure("ws.importErr");
  }
  QStringList files;
  bool missing = false;
  const auto manifest = mapAssets(input.object(), [&](const QString& address, bool) {
                          const QString name = managedName(address);
                          if(name.isEmpty()) {
                            missing = true;
                          }
                          if(!files.contains(name)) {
                            files.append(name);
                          }
                          return refFor(name);
                        }).toObject();
  if(missing) {
    return failure("ws.file.missing");
  }
  const auto encoded = QJsonDocument(manifest).toJson(QJsonDocument::Compact);
  if(encoded.size() > maxLayout) {
    return failure("ws.file.tooLarge");
  }
  const QDir dir(folder);
  QSaveFile file(path);
  if(!file.open(QIODevice::WriteOnly) || file.write(magic) != qint64(qstrlen(magic)) || !writePart(file, encoded)) {
    return failure("ws.file.write");
  }
  // Stream single assets. No giant base64 buffer or clipboard of image data.
  for(const QString& name : files) {
    const QString source = dir.filePath(name);
    QFile image(source);
    if(QFileInfo(folder).isSymLink() || QFileInfo(source).isSymLink() || !image.open(QIODevice::ReadOnly)) {
      return failure("ws.file.missing");
    }
    if(image.size() > maxImage) {
      return failure("ws.file.tooLarge");
    }
    const auto bytes = image.read(maxImage + 1);
    if(bytes.size() != image.size() || bytes.size() > maxImage || !bytes.startsWith("\x89PNG\r\n\x1a\n")) {
      return failure("ws.file.missing");
    }
    if(!writePart(file, name.toUtf8()) || !writePart(file, bytes)) {
      return failure("ws.file.write");
    }
  }
  if(!file.commit()) {
    return failure("ws.file.write");
  }
  return {{"ok", true}, {"images", files.size()}};
}

QVariantMap readBundle(const QString& folder, const QString& path) {
  QFile file(path);
  if(!file.open(QIODevice::ReadOnly) || file.readLine(64) != magic) {
    return failure("ws.importErr");
  }
  const auto input = QJsonDocument::fromJson(readPart(file, maxLayout));
  if(!validLayout(input)) {
    return failure("ws.importErr");
  }
  QHash<QString, QString> mapped;
  bool badReference = false;
  const auto layout = mapAssets(input.object(), [&](const QString& address, bool background) {
                        const QString name = managedName(address);
                        if(name.isEmpty() || refFor(name) != address) {
                          badReference = true;
                        }
                        if(!mapped.contains(name)) {
                          mapped.insert(name, newName(background));
                        }
                        return refFor(mapped.value(name));
                      }).toObject();
  if(badReference) {
    return failure("ws.importErr");
  }
  QDir dir(folder);
  if(!dir.mkpath(".") || QFileInfo(folder).isSymLink()) {
    return failure("ws.file.write");
  }
  // Prepare new images privately and roll them back if any part is missing.
  // Never reuse a filename supplied by the sender, even for an existing id.
  QStringList added;
  const auto rollback = [&added](const QString& error) {
    for(const auto& fresh : added) {
      QFile::remove(fresh);
    }
    return failure(error);
  };
  const auto imageCount = mapped.size();
  while(!mapped.isEmpty()) {
    const QString name = QString::fromUtf8(readPart(file, 160));
    if(!mapped.contains(name)) {
      return rollback("ws.importErr");
    }
    QByteArray bytes = readPart(file, maxImage);
    if(bytes.isEmpty()) {
      return rollback("ws.importErr");
    }
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer, "png");
    const auto size = reader.size();
    if(!size.isValid() || size.width() > 2560 || size.height() > 2560) {
      return rollback("ws.file.readImage");
    }
    const auto decoded = reader.read();
    if(decoded.isNull()) {
      return rollback("ws.file.readImage");
    }
    const QString asset = dir.filePath(mapped.take(name));
    if(QFileInfo::exists(asset) || !savePng(decoded, asset)) {
      return rollback("ws.file.write");
    }
    added.append(asset);
  }
  if(!file.atEnd()) {
    return rollback("ws.importErr");
  }
  return {{"ok", true}, {"images", imageCount}, {"layout", QString::fromUtf8(QJsonDocument(layout).toJson(QJsonDocument::Compact))}};
}

}  // namespace

QString AppController::workspaceImageSource(const QString& address) const {
  const auto name = managedName(address);
  if(name.isEmpty()) {
    return {};
  }
  const QDir folder(QDir(dataDir()).filePath("workspace"));
  return QUrl::fromLocalFile(folder.filePath(name)).toString();
}

// A local layout predating profile-qualified pins can be used without a
// prompt only when there is exactly one owner. Do not copy titles, notes or
// task bodies across profiles just to disambiguate a pin.
QVariantMap AppController::workspacePinOwner(const QString& kind, const QString& id, const QString& profileId) const {
  const bool note = kind == QLatin1String("note");
  if(id.isEmpty() || (!note && kind != QLatin1String("pinnedTask"))) {
    return {};
  }
  const Profile* match = nullptr;
  const auto sameId = [&id](const auto& item) {
    return item.id == id;
  };
  for(const Profile& profile : m_profiles) {
    if(!profileId.isEmpty()) {
      if(profile.id == profileId) {
        match = &profile;
        break;
      }
      continue;
    }
    const bool active = profile.id == m_activeProfileId;
    const auto& notes = active ? m_notes.items() : profile.notes;
    const auto& tasks = active ? m_tasks.items() : profile.tasks;
    if(note ? std::any_of(notes.cbegin(), notes.cend(), sameId) : std::any_of(tasks.cbegin(), tasks.cend(), sameId)) {
      if(match) {
        return {};
      }
      match = &profile;
    }
  }
  if(!match) {
    return {};
  }
  return {{QStringLiteral("profileId"), match->id},
          {QStringLiteral("name"), match->name},
          {QStringLiteral("created"), match->createdAt.isValid() ? QString::number(match->createdAt.toMSecsSinceEpoch()) : QString()}};
}

// Plain C++ entry points for the disk tests. UI code always dispatches
// the same operations through workspaceFile() below.
QVariantMap AppController::importWorkspaceBackground(const QString& path) {
  return storeImage(QDir(dataDir()).filePath("workspace"), path, true);
}

QVariantMap AppController::importWorkspaceAsset(const QString& path) {
  return storeImage(QDir(dataDir()).filePath("workspace"), path, false);
}

bool AppController::workspaceFile(const QString& operation, const QString& source, const QString& layout) {
  if(m_workspaceFileBusy || source.isEmpty() || localPath(source).isEmpty()) {
    return false;
  }
  const auto folder = QDir(dataDir()).filePath("workspace");
  const auto path = localPath(source);
  auto result = std::make_shared<QVariantMap>();
  m_workspaceFileBusy = true;
  auto* worker = QThread::create([result, operation, path, layout, folder]() {
    if(operation == "asset" || operation == "background") {
      *result = storeImage(folder, path, operation == "background");
    } else if(operation == "save") {
      *result = writeBundle(folder, path, layout);
    } else if(operation == "open") {
      *result = readBundle(folder, path);
    } else {
      *result = failure("ws.importErr");
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, operation, result]() {
    m_workspaceFileBusy = false;
    emit workspaceFileFinished(operation, *result);
  });
  worker->start(QThread::LowPriority);
  return true;
}
