#include "markdown/MdParser.h"
#include "storage/Attachments.h"

#include <QByteArrayView>
#include <QCryptographicHash>
#include <QDesktopServices>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QMimeDatabase>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QScopeGuard>
#include <QSet>
#include <QThread>
#include <QUrl>
#include <QUuid>
#include <QVariantMap>

#include <algorithm>

namespace heap::attachments {

void collectTextRefs(const QString& text, QSet<QString>* ids) {
  for(const QString& id : refsIn(text)) {
    ids->insert(id);
  }
}

void collectTaskRefs(const Task& t, QSet<QString>* ids) {
  for(const Attachment& a : t.attachments) {
    if(isValidId(a.id)) {
      ids->insert(a.id);
    }
  }
  collectTextRefs(t.desc, ids);
  collectTextRefs(t.local.notes, ids);
  for(const auto& draft : heap::local::draftTexts(t.local)) {
    collectTextRefs(draft, ids);
  }
}

void collectProfileRefs(const Profile& p, QSet<QString>* ids) {
  for(const Task& t : p.tasks) {
    collectTaskRefs(t, ids);
  }
  for(const Note& n : p.notes) {
    collectTextRefs(n.body, ids);
  }
  for(const DocPage& d : p.docPages) {
    collectTextRefs(d.body, ids);
  }
  collectTextRefs(p.notesState, ids);
  collectTextRefs(p.docsState, ids);
}

namespace {

const QRegularExpression& idPattern() {
  static const QRegularExpression re(QStringLiteral("^[0-9a-f]{32}(?:\\.[a-z0-9]{1,12})?$"));
  return re;
}

// "attachments/<id>" anywhere. The id's own pattern ends at the first
// character that cannot be part of it, so ")" and "#" stop it.
const QRegularExpression& refPattern() {
  static const QRegularExpression re(QStringLiteral("attachments/([0-9a-f]{32}(?:\\.[a-z0-9]{1,12})?)(?![a-z0-9.])"));
  return re;
}

// `[label](target "title")` and `![label](<target>)`. A candidate is safe
// to rewrite only when md4c found a real link at that exact position.
const QRegularExpression& linkPattern() {
  static const QRegularExpression re(
      QStringLiteral("(!?)\\[((?:\\\\.|[^\\[\\]\\\\\\n])*)\\]\\(\\s*(<[^>\\n]+>|[^)\\s]+)((?:\\s+\"[^\"\\n]*\")?\\s*)\\)"));
  return re;
}

QSet<qsizetype> linkTargets(const QString& markdown) {
  const md::MdSourceMap src(markdown);
  const auto ast = md::parse(src);
  QSet<qsizetype> offsets;
  for(const auto& item : ast.inlines) {
    if(item.hrefByteOffset >= 0) {
      offsets.insert(src.byteToUtf16(item.hrefByteOffset));
    }
  }
  return offsets;
}

bool hasTarget(const QSet<qsizetype>& offsets, const QRegularExpressionMatch& m) {
  return offsets.contains(m.capturedStart(3) + (m.captured(3).startsWith(QLatin1Char('<')) ? 1 : 0));
}

// Only an explicit one-based source position is a log bookmark. Keep the
// fragment separate from the byte-addressed file id across Vault round trips.
QString logBookmark(const QString& target) {
  if(!target.contains(QLatin1Char('#'))) {
    return {};
  }
  static const QRegularExpression bookmark(QStringLiteral("#L[1-9][0-9]{0,8}C[1-9][0-9]{0,8}$"));
  return bookmark.match(target).captured(0);
}

QString linkedId(const QString& target) {
  const auto prefix = static_cast<qsizetype>(qstrlen(kRefPrefix));
  return target.mid(prefix, target.size() - prefix - logBookmark(target).size());
}

QString linkLabel(QString label) {
  label.replace(QStringLiteral("\\]"), QStringLiteral("]"));
  label.replace(QStringLiteral("\\["), QStringLiteral("["));
  label.replace(QStringLiteral("\\\\"), QStringLiteral("\\"));
  return label;
}

constexpr qint64 kChunk = 1 << 20;

// A file that has just been written is often held for a moment by a virus
// scanner or an indexer, and a rename fails while it is. Retry for a couple of
// seconds, then fall back to a copy — the temp file is ours either way.
bool moveIntoPlace(const QString& from, const QString& to) {
  for(int attempt = 0; attempt < 10; ++attempt) {
    if(QFile::rename(from, to)) {
      return true;
    }
    if(QFileInfo::exists(to)) {
      break;
    }
    QThread::msleep(50);
  }
  if(!QFileInfo::exists(to) && QFile::copy(from, to)) {
    QFile::remove(from);
    return true;
  }
  return false;
}

bool isLinkLike(const QFileInfo& fi) {
  return fi.isSymLink() || fi.isJunction() || fi.isShortcut() || fi.isAlias();
}

}  // namespace

bool isValidId(const QString& id) {
  return idPattern().match(id).hasMatch();
}

QString extensionOf(const QString& name) {
  const QString suffix = QFileInfo(name).suffix().toLower();
  static const QRegularExpression ok(QStringLiteral("^[a-z0-9]{1,12}$"));
  return ok.match(suffix).hasMatch() ? suffix : QString();
}

QString idFor(const QByteArray& sha256, const QString& originalName) {
  const QString hex = QString::fromLatin1(sha256.toHex()).left(32);
  const QString ext = extensionOf(originalName);
  return ext.isEmpty() ? hex : hex + QLatin1Char('.') + ext;
}

QString mimeFor(const QString& name, const QByteArray& head) {
  static const QMimeDatabase db;
  const QMimeType type =
      head.isEmpty() ? db.mimeTypeForFile(name, QMimeDatabase::MatchExtension) : db.mimeTypeForFileNameAndData(name, head);
  return type.isValid() ? type.name() : QStringLiteral("application/octet-stream");
}

bool isDisplayableImage(const QString& mime) {
  static const QSet<QString> kShown = {QStringLiteral("image/png"),
                                       QStringLiteral("image/jpeg"),
                                       QStringLiteral("image/gif"),
                                       QStringLiteral("image/webp"),
                                       QStringLiteral("image/bmp"),
                                       QStringLiteral("image/svg+xml")};
  return kShown.contains(mime);
}

bool needsOpenConfirmation(const QString& name) {
  // The shell hands far more types to a program than anyone can list (.msc,
  // .chm, .jnlp, .xll, .iso...), so only the plain document, picture, media and
  // archive types open without asking; anything else waits for a confirmation.
  static const QSet<QString> kOpensQuietly = {// Pictures
                                              QStringLiteral("png"),
                                              QStringLiteral("jpg"),
                                              QStringLiteral("jpeg"),
                                              QStringLiteral("gif"),
                                              QStringLiteral("webp"),
                                              QStringLiteral("bmp"),
                                              QStringLiteral("tif"),
                                              QStringLiteral("tiff"),
                                              QStringLiteral("heic"),
                                              QStringLiteral("avif"),
                                              QStringLiteral("ico"),
                                              // Text and data
                                              QStringLiteral("txt"),
                                              QStringLiteral("md"),
                                              QStringLiteral("markdown"),
                                              QStringLiteral("log"),
                                              QStringLiteral("csv"),
                                              QStringLiteral("tsv"),
                                              QStringLiteral("json"),
                                              QStringLiteral("yaml"),
                                              QStringLiteral("yml"),
                                              QStringLiteral("toml"),
                                              QStringLiteral("diff"),
                                              QStringLiteral("patch"),
                                              // Documents without macros
                                              QStringLiteral("pdf"),
                                              QStringLiteral("rtf"),
                                              QStringLiteral("docx"),
                                              QStringLiteral("xlsx"),
                                              QStringLiteral("pptx"),
                                              QStringLiteral("odt"),
                                              QStringLiteral("ods"),
                                              QStringLiteral("odp"),
                                              // Audio and video
                                              QStringLiteral("mp3"),
                                              QStringLiteral("m4a"),
                                              QStringLiteral("wav"),
                                              QStringLiteral("flac"),
                                              QStringLiteral("ogg"),
                                              QStringLiteral("opus"),
                                              QStringLiteral("mp4"),
                                              QStringLiteral("m4v"),
                                              QStringLiteral("mov"),
                                              QStringLiteral("mkv"),
                                              QStringLiteral("webm"),
                                              QStringLiteral("avi"),
                                              // Archives (opening one lists it, nothing inside runs)
                                              QStringLiteral("zip"),
                                              QStringLiteral("7z"),
                                              QStringLiteral("tar"),
                                              QStringLiteral("gz"),
                                              QStringLiteral("tgz"),
                                              QStringLiteral("bz2"),
                                              QStringLiteral("xz"),
                                              QStringLiteral("rar")};
  // No extension at all: on Unix that is how a program looks.
  return !kOpensQuietly.contains(QFileInfo(name).suffix().toLower());
}

QString markdownRef(const Attachment& a) {
  QString label = a.name.isEmpty() ? a.id : a.name;
  label.replace(QLatin1Char('\\'), QStringLiteral("\\\\"));
  label.replace(QLatin1Char('['), QStringLiteral("\\["));
  label.replace(QLatin1Char(']'), QStringLiteral("\\]"));
  label.replace(QLatin1Char('\n'), QLatin1Char(' '));
  const QString target = QString::fromLatin1(kRefPrefix) + a.id;
  return (isDisplayableImage(a.mime) ? QStringLiteral("![%1](%2)") : QStringLiteral("[%1](%2)")).arg(label, target);
}

QStringList refsIn(const QString& markdown) {
  QStringList out;
  if(!markdown.contains(QLatin1String(kRefPrefix))) {
    return out;
  }
  auto it = refPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const QString id = it.next().captured(1);
    if(!out.contains(id)) {
      out.append(id);
    }
  }
  return out;
}

QStringList linkedFilesIn(const QString& markdown) {
  QStringList files;
  if(!markdown.contains(QLatin1String(kRefPrefix))) {
    return files;
  }
  const auto ast = md::parse(markdown);
  for(const auto& item : ast.inlines) {
    if((item.type != md::InlineType::Link && item.type != md::InlineType::Image) || !item.href.startsWith(QLatin1String(kRefPrefix))) {
      continue;
    }
    const auto id = linkedId(item.href);
    if(isValidId(id) && !files.contains(id)) {
      files.append(id);
    }
  }
  return files;
}

QVector<InlineFileLink> inlineFileLinks(const QString& markdown) {
  QVector<InlineFileLink> links;
  if(!markdown.contains(QLatin1String(kRefPrefix))) {
    return links;
  }
  const auto targets = linkTargets(markdown);
  auto it = linkPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const auto m = it.next();
    if(!hasTarget(targets, m)) {
      continue;
    }
    auto target = m.captured(3);
    if(target.startsWith(QLatin1Char('<'))) {
      target = target.mid(1, target.size() - 2);
    }
    if(!target.startsWith(QLatin1String(kRefPrefix))) {
      continue;
    }
    const auto id = linkedId(target);
    if(!isValidId(id)) {
      continue;
    }
    auto start = m.capturedStart();
    if(!m.captured(1).isEmpty()) {
      // In \![label](file) the escaped "!" is part of the preceding text.
      auto left = start;
      while(left > 0 && markdown.at(left - 1) == QLatin1Char('\\')) {
        --left;
      }
      if((start - left) % 2) {
        ++start;
      }
    }
    links.append({id, linkLabel(m.captured(2)), start, m.capturedEnd()});
  }
  return links;
}

QHash<QString, QString> refLabelsIn(const QString& markdown) {
  QHash<QString, QString> out;
  for(const QString& id : refsIn(markdown)) {
    out.insert(id, QString());
  }
  if(out.isEmpty()) {
    return out;
  }
  auto it = linkPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const QRegularExpressionMatch m = it.next();
    QString target = m.captured(3);
    if(target.startsWith(QLatin1Char('<'))) {
      target = target.mid(1, target.size() - 2);
    }
    if(!target.startsWith(QLatin1String(kRefPrefix))) {
      continue;
    }
    const QString id = linkedId(target);
    auto slot = out.find(id);
    if(slot != out.end() && slot->isEmpty()) {
      *slot = linkLabel(m.captured(2));
    }
  }
  return out;
}

QString remapRefs(const QString& markdown, const QHash<QString, QString>& idMap) {
  if(idMap.isEmpty() || !markdown.contains(QLatin1String(kRefPrefix))) {
    return markdown;
  }
  QString out;
  out.reserve(markdown.size());
  qsizetype last = 0;
  auto it = refPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const QRegularExpressionMatch m = it.next();
    const auto to = idMap.constFind(m.captured(1));
    if(to == idMap.constEnd()) {
      continue;
    }
    out += QStringView(markdown).mid(last, m.capturedStart(1) - last);
    out += *to;
    last = m.capturedEnd(1);
  }
  out += QStringView(markdown).mid(last);
  return out;
}

QString prefixRefLinks(const QString& markdown, const QString& prefix) {
  if(prefix.isEmpty() || !markdown.contains(QLatin1String(kRefPrefix))) {
    return markdown;
  }
  const auto targets = linkTargets(markdown);
  QString out;
  out.reserve(markdown.size());
  qsizetype last = 0;
  auto it = linkPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const QRegularExpressionMatch m = it.next();
    if(!hasTarget(targets, m)) {
      continue;
    }
    const QString target = m.captured(3);
    const bool angled = target.startsWith(QLatin1Char('<'));
    const QString bare = angled ? target.mid(1, target.size() - 2) : target;
    if(!bare.startsWith(QLatin1String(kRefPrefix)) || !isValidId(linkedId(bare))) {
      continue;
    }
    const qsizetype at = m.capturedStart(3) + (angled ? 1 : 0);
    out += QStringView(markdown).mid(last, at - last);
    out += prefix;
    last = at;
  }
  out += QStringView(markdown).mid(last);
  return out;
}

QVariantList toVariantList(const QVector<Attachment>& xs) {
  QVariantList out;
  out.reserve(xs.size());
  for(const Attachment& a : xs) {
    QVariantMap m;
    m[QStringLiteral("id")] = a.id;
    m[QStringLiteral("name")] = a.name;
    m[QStringLiteral("size")] = static_cast<double>(a.size);
    m[QStringLiteral("mime")] = a.mime;
    out.append(m);
  }
  return out;
}

QVector<Attachment> fromVariantList(const QVariantList& xs) {
  QVector<Attachment> out;
  for(const QVariant& v : xs) {
    const QVariantMap m = v.toMap();
    Attachment a{m.value(QStringLiteral("id")).toString(),
                 m.value(QStringLiteral("name")).toString(),
                 static_cast<qint64>(m.value(QStringLiteral("size")).toDouble()),
                 m.value(QStringLiteral("mime")).toString()};
    const bool dup = std::any_of(out.cbegin(), out.cend(), [&](const Attachment& x) {
      return x.id == a.id;
    });
    if(isValidId(a.id) && !dup) {
      out.append(a);
    }
  }
  return out;
}

void remapProfile(Profile& p, const QHash<QString, QString>& idMap) {
  if(idMap.isEmpty()) {
    return;
  }
  // Rewrite only draft payloads. Keys can contain URLs, and the revision
  // and receipt are the proof used to recover an interrupted request.
  const auto rewrite = [&](QJsonObject& fields, const QString& key) {
    const auto value = fields.value(key);
    if(value.isString()) {
      fields.insert(key, remapRefs(value.toString(), idMap));
    }
  };
  const auto drafts = [&](QJsonObject& rows, const QStringList& fields, bool custom) {
    for(auto it = rows.begin(); it != rows.end(); ++it) {
      if(!it.value().isObject()) {
        continue;
      }
      auto item = it.value().toObject();
      for(const auto& field : fields) {
        rewrite(item, field);
      }
      if(custom && item.value(QStringLiteral("values")).isObject()) {
        auto values = item.value(QStringLiteral("values")).toObject();
        const auto keys = values.keys();
        for(const auto& key : keys) {
          rewrite(values, key);
        }
        item.insert(QStringLiteral("values"), values);
      }
      it.value() = item;
    }
  };
  for(Task& t : p.tasks) {
    for(Attachment& a : t.attachments) {
      a.id = idMap.value(a.id, a.id);
    }
    t.desc = remapRefs(t.desc, idMap);
    t.local.notes = remapRefs(t.local.notes, idMap);
    t.local.commentDraft = remapRefs(t.local.commentDraft, idMap);
    drafts(t.local.trackerDrafts, {QStringLiteral("value")}, false);
    drafts(t.local.reviewDrafts, {QStringLiteral("body")}, false);
    drafts(t.local.issueDrafts, {QStringLiteral("title"), QStringLiteral("body")}, true);
  }
  for(Note& n : p.notes) {
    n.body = remapRefs(n.body, idMap);
  }
  for(DocPage& d : p.docPages) {
    d.body = remapRefs(d.body, idMap);
  }
  p.notesState = remapRefs(p.notesState, idMap);
  p.docsState = remapRefs(p.docsState, idMap);
}

QString formatSize(qint64 bytes, bool ru) {
  const double b = static_cast<double>(qMax<qint64>(0, bytes));
  const auto num = [](double v) {
    return v < 10.0 ? QString::number(v, 'f', 1) : QString::number(qRound64(v));
  };
  if(b < 1024.0) {
    return QString::number(qMax<qint64>(0, bytes)) + (ru ? QStringLiteral(" Б") : QStringLiteral(" B"));
  }
  if(b < 1024.0 * 1024.0) {
    return num(b / 1024.0) + (ru ? QStringLiteral(" КБ") : QStringLiteral(" KB"));
  }
  if(b < 1024.0 * 1024.0 * 1024.0) {
    return num(b / (1024.0 * 1024.0)) + (ru ? QStringLiteral(" МБ") : QStringLiteral(" MB"));
  }
  return num(b / (1024.0 * 1024.0 * 1024.0)) + (ru ? QStringLiteral(" ГБ") : QStringLiteral(" GB"));
}

namespace {
Shell& shellSlot() {
  static Shell slot;
  return slot;
}
}  // namespace

void setShellForTesting(Shell s) {
  shellSlot() = std::move(s);
}

bool shell(const QString& path, bool reveal) {
  if(shellSlot()) {
    return shellSlot()(path, reveal);
  }
  if(!reveal) {
    return QDesktopServices::openUrl(QUrl::fromLocalFile(path));
  }
#if defined(Q_OS_WIN)
  // One argument: explorer parses "/select,<path>" itself, quotes included.
  return QProcess::startDetached(QStringLiteral("explorer.exe"), {QStringLiteral("/select,") + QDir::toNativeSeparators(path)});
#elif defined(Q_OS_MACOS)
  return QProcess::startDetached(QStringLiteral("open"), {QStringLiteral("-R"), path});
#else
  // No portable "select this file"; the folder is the next best thing.
  return QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo(path).absolutePath()));
#endif
}

QString errorText(AddResult::Error error, const QString& name, bool ru) {
  switch(error) {
    case AddResult::None:
      return QString();
    case AddResult::NotFound:
      return (ru ? QStringLiteral("Файл «%1» не найден") : QStringLiteral("%1 was not found")).arg(name);
    case AddResult::NotAFile:
      return (ru ? QStringLiteral("«%1» — не файл, прикрепить можно только файл")
                 : QStringLiteral("%1 is not a file — only files can be attached"))
          .arg(name);
    case AddResult::Link:
      return (ru ? QStringLiteral("«%1» — ссылка на другой файл; прикрепите сам файл")
                 : QStringLiteral("%1 is a link to another file — attach the file itself"))
          .arg(name);
    case AddResult::TooLarge:
      return (ru ? QStringLiteral("«%1» больше %2 — такой файл не прикрепить")
                 : QStringLiteral("%1 is larger than %2 and was not attached"))
          .arg(name, formatSize(kMaxFileBytes, ru));
    case AddResult::Unreadable:
      return (ru ? QStringLiteral("Не удалось прочитать «%1»") : QStringLiteral("Could not read %1")).arg(name);
    case AddResult::WriteFailed:
      return (ru ? QStringLiteral("Не удалось сохранить «%1» в папку вложений")
                 : QStringLiteral("Could not save %1 to the attachments folder"))
          .arg(name);
  }
  return QString();
}

// ── Store ──

Store::Store(QString dir) : m_dir(QDir::cleanPath(std::move(dir))) {
}

QString Store::pathFor(const QString& id) const {
  if(!isValidId(id) || m_dir.isEmpty()) {
    return QString();
  }
  return m_dir + QLatin1Char('/') + id;
}

bool Store::contains(const QString& id) const {
  const QString p = pathFor(id);
  if(p.isEmpty()) {
    return false;
  }
  const QFileInfo fi(p);
  return fi.isFile() && !isLinkLike(fi);
}

qint64 Store::sizeOf(const QString& id) const {
  return contains(id) ? QFileInfo(pathFor(id)).size() : -1;
}

AddResult Store::commitTemp(const QString& tempPath, const QByteArray& sha, const QString& name, const QString& mime, qint64 size) const {
  AddResult r;
  r.attachment.id = idFor(sha, name);
  r.attachment.name = name;
  r.attachment.size = size;
  r.attachment.mime = mime;
  const QString dest = pathFor(r.attachment.id);
  const QFileInfo target(dest);
  if(isLinkLike(target) || (target.exists() && !target.isFile())) {
    QFile::remove(tempPath);
    r.error = AddResult::WriteFailed;
    return r;
  }
  if(target.exists() && target.size() == size) {
    QFile existing(dest);
    QCryptographicHash check(QCryptographicHash::Sha256);
    if(!existing.open(QIODevice::ReadOnly) || !check.addData(&existing)) {
      QFile::remove(tempPath);
      r.error = AddResult::Unreadable;
      return r;
    }
    if(check.result() == sha) {
      QFile::remove(tempPath);
      r.deduplicated = true;
      return r;
    }
  }
  // The old file may have been edited outside Tabless, even without
  // changing its length. Preserve it until the replacement is in place.
  const QString damaged = target.exists() ? m_dir + QStringLiteral("/.damaged-") + QUuid::createUuid().toString(QUuid::Id128) +
                                                QLatin1Char('-') + r.attachment.id
                                          : QString();
  if(!damaged.isEmpty() && !QFile::rename(dest, damaged)) {
    QFile::remove(tempPath);
    r.error = AddResult::WriteFailed;
    return r;
  }
  if(!moveIntoPlace(tempPath, dest)) {
    if(!damaged.isEmpty()) {
      QFile::rename(damaged, dest);
    }
    QFile::remove(tempPath);
    r.error = AddResult::WriteFailed;
    return r;
  }
  // Read-only, so an editor the file is opened in cannot change the bytes the
  // name promises.
  QFile::setPermissions(dest, QFile::ReadOwner | QFile::ReadUser | QFile::ReadGroup | QFile::ReadOther);
  return r;
}

AddResult Store::addFile(const QString& path, const QString& displayName, qint64 maxBytes, const QString& expectedId) const {
  AddResult r;
  const QFileInfo fi(path);
  const QString name = displayName.isEmpty() ? fi.fileName() : displayName;
  r.attachment.name = name;
  if(isLinkLike(fi)) {
    r.error = AddResult::Link;
    return r;
  }
  if(!fi.exists()) {
    r.error = AddResult::NotFound;
    return r;
  }
  if(!fi.isFile()) {
    r.error = AddResult::NotAFile;
    return r;
  }
  const qint64 initialSize = fi.size();
  if(initialSize > maxBytes) {
    r.error = AddResult::TooLarge;
    return r;
  }
  QFile src(fi.absoluteFilePath());
  if(!src.open(QIODevice::ReadOnly)) {
    r.error = AddResult::Unreadable;
    return r;
  }
  if(!QDir().mkpath(m_dir)) {
    r.error = AddResult::WriteFailed;
    return r;
  }
  // A plain QFile under a name of our own rather than QTemporaryFile, which
  // on Windows can keep its handle past close() and make the rename fail.
  QFile tmp(m_dir + QStringLiteral("/.incoming-") + QUuid::createUuid().toString(QUuid::Id128));
  if(!tmp.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
    r.error = AddResult::WriteFailed;
    return r;
  }
  QCryptographicHash hash(QCryptographicHash::Sha256);
  QByteArray head;
  // Reuse a single read buffer for the hash and the staged copy. Only the
  // short MIME probe needs to outlive the next read.
  QByteArray buffer(std::clamp<qint64>(initialSize, 4096, kChunk), Qt::Uninitialized);
  qint64 total = 0;
  for(;;) {
    const qint64 count = src.read(buffer.data(), buffer.size());
    if(count <= 0) {
      if(count < 0 || src.error() != QFileDevice::NoError || total < initialSize || !src.atEnd()) {
        tmp.close();
        QFile::remove(tmp.fileName());
        r.error = AddResult::Unreadable;
        return r;
      }
      break;
    }
    const QByteArrayView chunk(buffer.constData(), count);
    if(head.isEmpty()) {
      head = QByteArray(chunk.data(), std::min<qsizetype>(chunk.size(), 4096));
    }
    total += chunk.size();
    // The file grew while it was read.
    if(total > maxBytes) {
      tmp.close();
      QFile::remove(tmp.fileName());
      r.error = AddResult::TooLarge;
      return r;
    }
    hash.addData(chunk);
    if(tmp.write(chunk.data(), chunk.size()) != chunk.size()) {
      tmp.close();
      QFile::remove(tmp.fileName());
      r.error = AddResult::WriteFailed;
      return r;
    }
  }
  const QString tempPath = tmp.fileName();
  if(!tmp.flush()) {
    tmp.close();
    QFile::remove(tempPath);
    r.error = AddResult::WriteFailed;
    return r;
  }
  tmp.close();
  if(!expectedId.isEmpty() && idFor(hash.result(), name) != expectedId) {
    QFile::remove(tempPath);
    r.error = AddResult::Unreadable;
    return r;
  }
  return commitTemp(tempPath, hash.result(), name, mimeFor(name, head), total);
}

AddResult Store::addBytes(const QByteArray& bytes, const QString& name, const QString& mime, qint64 maxBytes) const {
  AddResult r;
  r.attachment.name = name;
  if(bytes.size() > maxBytes) {
    r.error = AddResult::TooLarge;
    return r;
  }
  if(!QDir().mkpath(m_dir)) {
    r.error = AddResult::WriteFailed;
    return r;
  }
  QFile tmp(m_dir + QStringLiteral("/.incoming-") + QUuid::createUuid().toString(QUuid::Id128));
  if(!tmp.open(QIODevice::WriteOnly | QIODevice::NewOnly) || tmp.write(bytes) != bytes.size() || !tmp.flush()) {
    const QString p = tmp.fileName();
    tmp.close();
    QFile::remove(p);
    r.error = AddResult::WriteFailed;
    return r;
  }
  const QString tempPath = tmp.fileName();
  tmp.close();
  const QByteArray sha = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
  return commitTemp(tempPath, sha, name, mime.isEmpty() ? mimeFor(name, bytes.left(4096)) : mime, bytes.size());
}

QStringList Store::ids() const {
  QStringList out;
  const QDir d(m_dir);
  if(!d.exists()) {
    return out;
  }
  for(const QFileInfo& fi : d.entryInfoList(QDir::Files | QDir::Hidden | QDir::System, QDir::Name)) {
    if(isValidId(fi.fileName()) && !isLinkLike(fi)) {
      out.append(fi.fileName());
    }
  }
  return out;
}

bool Store::remove(const QString& id) const {
  const QString p = pathFor(id);
  if(!contains(id)) {
    return false;
  }
  QFile::setPermissions(p, QFile::ReadOwner | QFile::WriteOwner);
  return QFile::remove(p);
}

// ── Folder of .md files ──

namespace {

// The file a relative link names, or an empty path when it names something
// that is not a plain file inside the vault.
QString resolveInVault(const QString& target, const QDir& root, const QString& rootCanonical, const QString& noteDir) {
  QString decoded = QUrl::fromPercentEncoding(target.toUtf8());
  const qsizetype hash = decoded.indexOf(QLatin1Char('#'));
  if(hash >= 0) {
    decoded.truncate(hash);
  }
  decoded = QDir::fromNativeSeparators(decoded.trimmed());
  if(decoded.isEmpty() || decoded.startsWith(QLatin1Char('/')) || decoded.startsWith(QLatin1Char('#'))) {
    return QString();
  }
  // Any scheme, or a drive letter.
  const qsizetype colon = decoded.indexOf(QLatin1Char(':'));
  const qsizetype slash = decoded.indexOf(QLatin1Char('/'));
  if(colon >= 0 && (slash < 0 || colon < slash)) {
    return QString();
  }
  const QString suffix = QFileInfo(decoded).suffix().toLower();
  if(suffix == QLatin1String("md") || suffix == QLatin1String("markdown")) {
    return QString();
  }
  const QStringList candidates = {QDir::cleanPath(root.filePath(noteDir.isEmpty() ? decoded : noteDir + QLatin1Char('/') + decoded)),
                                  QDir::cleanPath(root.filePath(decoded))};
  for(const QString& c : candidates) {
    const QFileInfo fi(c);
    if(isLinkLike(fi) || !fi.isFile()) {
      continue;
    }
    // canonicalFilePath does not resolve an NTFS junction on Windows, so walk
    // every folder between the vault root and the file and refuse a link.
    const QString rel = root.relativeFilePath(c);
    if(rel.startsWith(QLatin1String("..")) || QDir::isAbsolutePath(rel)) {
      continue;
    }
    bool viaLink = false;
    QString walked = root.absolutePath();
    const QStringList parts = rel.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    for(qsizetype i = 0; i + 1 < parts.size() && !viaLink; ++i) {
      walked += QLatin1Char('/') + parts.at(i);
      viaLink = isLinkLike(QFileInfo(walked));
    }
    if(viaLink) {
      continue;
    }
    // The canonical path settles "..", and a symlink somewhere up the path.
    const QString real = fi.canonicalFilePath();
    if(real.isEmpty() || !real.startsWith(rootCanonical + QLatin1Char('/'), Qt::CaseInsensitive)) {
      continue;
    }
    return real;
  }
  return QString();
}

// Hash a file without storing it (the import preview).
bool hashFile(const QString& path, qint64 maxBytes, QByteArray* sha, QByteArray* head, qint64* size) {
  QFile f(path);
  if(f.size() > maxBytes || !f.open(QIODevice::ReadOnly)) {
    return false;
  }
  QCryptographicHash hash(QCryptographicHash::Sha256);
  *size = 0;
  while(!f.atEnd()) {
    const QByteArray chunk = f.read(kChunk);
    if(chunk.isEmpty()) {
      break;
    }
    if(head->isEmpty()) {
      *head = chunk.left(4096);
    }
    *size += chunk.size();
    hash.addData(chunk);
  }
  *sha = hash.result();
  return f.error() == QFileDevice::NoError && *size <= maxBytes;
}

}  // namespace

// Never overwrite an existing user file with a name that happens to match a
// store ID. An earlier export can be reused only if the bytes still match.
bool exportVaultAttachment(const Store& store, const QDir& root, const QString& id) {
  const QString dir = QStringLiteral("attachments");
  const QFileInfo folder(root.filePath(dir));
  if(!store.contains(id) || folder.isSymLink() || folder.isJunction() || !root.mkpath(dir)) {
    return false;
  }
  const QString path = root.filePath(dir + QLatin1Char('/') + id);
  const QFileInfo target(path);
  if(target.isSymLink() || target.isJunction()) {
    return false;
  }
  if(target.exists()) {
    QFile existing(path);
    if(!target.isFile() || target.size() != QFileInfo(store.pathFor(id)).size() || !existing.open(QIODevice::ReadOnly)) {
      return false;
    }
    QCryptographicHash hash(QCryptographicHash::Sha256);
    return hash.addData(&existing) && heap::attachments::idFor(hash.result(), id) == id;
  }
  QFile source(store.pathFor(id));
  const QString temp = root.filePath(dir + QStringLiteral("/.export-") + QUuid::createUuid().toString(QUuid::Id128));
  QFile staged(temp);
  if(!source.open(QIODevice::ReadOnly) || !staged.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
    return false;
  }
  auto cleanup = qScopeGuard([&] {
    staged.close();
    QFile::remove(temp);
  });
  QCryptographicHash hash(QCryptographicHash::Sha256);
  while(!source.atEnd()) {
    const auto bytes = source.read(kChunk);
    if(bytes.isEmpty() || staged.write(bytes) != bytes.size()) {
      return false;
    }
    hash.addData(bytes);
  }
  if(source.error() != QFile::NoError || idFor(hash.result(), id) != id || !staged.flush()) {
    return false;
  }
  staged.close();
  if(!QFile::rename(temp, path)) {
    return false;
  }
  cleanup.dismiss();
  return true;
}

QString restoreVaultRefs(const QString& markdown, const QHash<QString, QStringList>& originals) {
  if(originals.isEmpty() || !markdown.contains(QLatin1String(kRefPrefix))) {
    return markdown;
  }
  const auto targets = linkTargets(markdown);
  QHash<QString, int> used;
  QString restored;
  qsizetype last = 0;
  auto it = linkPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const auto m = it.next();
    if(!hasTarget(targets, m)) {
      continue;
    }
    const QString target = m.captured(3);
    if(!target.startsWith(QLatin1String(kRefPrefix))) {
      continue;
    }
    const QString id = linkedId(target);
    const auto found = originals.constFind(id);
    if(found == originals.cend() || found->isEmpty()) {
      continue;
    }
    const qsizetype index = std::min<qsizetype>(used[id]++, found->size() - 1);
    restored += QStringView(markdown).mid(last, m.capturedStart(3) - last);
    auto original = found->at(index);
    const bool angled = original.startsWith(QLatin1Char('<'));
    if(angled) {
      original = original.mid(1, original.size() - 2);
    }
    original.chop(logBookmark(original).size());
    original += logBookmark(target);
    restored += angled ? QLatin1Char('<') + original + QLatin1Char('>') : original;
    last = m.capturedEnd(3);
  }
  restored += QStringView(markdown).mid(last);
  return restored;
}

VaultRefResult importVaultRefs(
    const QString& markdown, const QDir& vaultRoot, const QString& noteRelativePath, const Store* store, bool ru) {
  VaultRefResult out;
  out.text = markdown;
  if(!markdown.contains(QLatin1String("](")) && !markdown.contains(QLatin1String("]( "))) {
    return out;
  }
  const QString rootCanonical = QFileInfo(vaultRoot.absolutePath()).canonicalFilePath();
  if(rootCanonical.isEmpty()) {
    return out;
  }
  QString noteDir = QFileInfo(noteRelativePath).path();
  if(noteDir == QLatin1String(".")) {
    noteDir.clear();
  }
  QHash<QString, QString> done;  // resolved path → id
  const auto targets = linkTargets(markdown);
  QString rebuilt;
  qsizetype last = 0;
  auto it = linkPattern().globalMatch(markdown);
  while(it.hasNext()) {
    const QRegularExpressionMatch m = it.next();
    if(!hasTarget(targets, m)) {
      continue;
    }
    QString target = m.captured(3);
    const bool angled = target.startsWith(QLatin1Char('<'));
    if(angled) {
      target = target.mid(1, target.size() - 2);
    }
    const QString real = resolveInVault(target, vaultRoot, rootCanonical, noteDir);
    if(real.isEmpty()) {
      const auto path = target.left(target.size() - logBookmark(target).size());
      const QString cleaned = QDir::cleanPath(QDir::fromNativeSeparators(path));
      const QString fileName = QFileInfo(cleaned).fileName();
      if((cleaned.startsWith(QLatin1String(kRefPrefix)) || cleaned.contains(QLatin1String("/attachments/"))) && isValidId(fileName) &&
         !cleaned.contains(QLatin1Char(':'))) {
        out.warnings << errorText(AddResult::NotFound, noteRelativePath + QStringLiteral(" · ") + fileName, ru);
      }
      continue;
    }
    QString id = done.value(real);
    if(id.isEmpty()) {
      const QString label = m.captured(2);
      const QString fileName = QFileInfo(real).fileName();
      // A file heap exported keeps the name it had in heap, which the link
      // label carries; one written by hand keeps its own file name.
      const bool heapNamed = isValidId(fileName);
      QString name = heapNamed && !label.isEmpty() ? label : fileName;
      // The extension decides the id, so it has to be the file's own.
      if(heapNamed && extensionOf(name) != extensionOf(fileName) && !extensionOf(fileName).isEmpty()) {
        name += QLatin1Char('.') + extensionOf(fileName);
      }
      Attachment a;
      if(QFileInfo(real).size() > kMaxFileBytes) {
        out.warnings << errorText(AddResult::TooLarge, fileName, ru);
        continue;
      }
      if(store != nullptr) {
        const AddResult r = store->addFile(real, name);
        if(!r.ok()) {
          out.warnings << errorText(r.error, fileName, ru);
          continue;
        }
        a = r.attachment;
      } else {
        QByteArray sha;
        QByteArray head;
        qint64 size = 0;
        if(!hashFile(real, kMaxFileBytes, &sha, &head, &size)) {
          out.warnings << errorText(AddResult::Unreadable, fileName, ru);
          continue;
        }
        a.id = idFor(sha, name);
        a.name = name;
        a.size = size;
        a.mime = mimeFor(name, head);
      }
      id = a.id;
      done.insert(real, id);
      out.attachments.append(a);
      out.sources.append(real);
    }
    out.originals[id].append(m.captured(3));
    const QString newTarget = QString::fromLatin1(kRefPrefix) + id + logBookmark(target);
    if(newTarget == target) {
      continue;
    }
    rebuilt += QStringView(markdown).mid(last, m.capturedStart(3) - last);
    rebuilt += newTarget;
    last = m.capturedEnd(3);
  }
  if(last > 0) {
    rebuilt += QStringView(markdown).mid(last);
    out.text = rebuilt;
  }
  return out;
}

}  // namespace heap::attachments
