#include "AppController.h"
#include "WorkHistory.h"

#include "integrations/CiNotify.h"
#include "platform/Paths.h"

#include <QCryptographicHash>
#include <QJsonDocument>
#include <QJsonObject>

#include <algorithm>
#include <cmath>

namespace {
constexpr int kLimit = 64;

// Whitelist coordinates and opaque fingerprints. In particular a line draft's
// 'thread' may contain a JSON-encoded path. Never persist that string here.
QJsonObject coordinates(const QVariantMap& input) {
  QJsonObject out;
  for(const auto* field : {"pos", "caret", "line", "first", "length", "y", "sideY", "offset", "page", "row", "delta", "x", "column"}) {
    const auto it = input.constFind(field);
    if(it != input.cend()) {
      bool ok = false;
      const double value = it->toDouble(&ok);
      if(ok && std::isfinite(value) && value >= 0 && value <= 2147483647.) {
        out.insert(field, value);
      }
    }
  }
  for(const auto* field : {"desc", "meta", "comments", "blocks", "composing", "fromCode", "draft", "focused", "inThread"}) {
    if(input.value(field).toBool()) {
      out.insert(field, true);
    }
  }
  for(const auto* field : {"stamp", "discussion", "review", "origin", "head", "file", "base", "job", "step", "run", "textStamp"}) {
    const auto value = input.value(field).toString();
    if((value.size() == 32 || value.size() == 64) && std::all_of(value.cbegin(), value.cend(), [](QChar c) {
         return (c >= u'0' && c <= u'9') || (c >= u'a' && c <= u'f');
       })) {
      out.insert(field, value);
    }
  }
  const auto section = input.value("section").toString();
  for(const auto* kind : {"top", "desc", "check", "body", "steps", "notes", "comments", "files", "discussion", "ci", "drafts"}) {
    if(section == QLatin1String(kind)) {
      out.insert("section", section);
      break;
    }
  }
  return out;
}
}  // namespace

AppController* WorkHistory::controller() const {
  return m_controller;
}

void WorkHistory::setController(AppController* app) {
  if(app == m_controller) {
    return;
  }
  if(m_controller) {
    disconnect(m_controller, nullptr, this, nullptr);
  }
  m_controller = app;
  m_owner.clear();
  m_records = {};
  if(app) {
    connect(app, &AppController::activeProfileChanged, this, [this] {
      m_owner.clear();
      m_records = {};
      ++m_revision;
      emit changed();
    });
  }
}

QString WorkHistory::fingerprint(const QString& value) const {
  if(value.isEmpty()) {
    return {};
  }
  return QString::fromLatin1(QCryptographicHash::hash(value.toUtf8(), QCryptographicHash::Sha256).toHex());
}

QVariantMap WorkHistory::identify(const QString& kind, const QString& id) const {
  if(!m_controller || m_controller->activeProfileId().isEmpty()) {
    return {};
  }
  const auto owner = m_controller->activeProfileId();
  QVariantMap ref{{"owner", owner}, {"kind", kind}, {"id", id}};
  QJsonArray key{owner, kind, id};
  if(kind == QLatin1String("quick")) {
    if(!id.isEmpty()) {
      return {};
    }
  } else if(kind == QLatin1String("note")) {
    const auto* notes = m_controller->notes();
    const int row = notes->indexOfId(id);
    if(row < 0 || id.isEmpty()) {
      return {};
    }
    const auto& note = notes->items().at(row);
    key.append(note.created.toMSecsSinceEpoch());
    ref["title"] = note.title;
    ref["folder"] = note.folder;
  } else if(kind == QLatin1String("task") || kind == QLatin1String("review")) {
    const auto* tasks = m_controller->tasks();
    const int row = tasks->indexOfId(id);
    if(row < 0 || id.isEmpty()) {
      return {};
    }
    const auto& task = tasks->items().at(row);
    const auto& meta = task.externalMeta;
    key.append(task.externalProvider);
    key.append(task.externalId);
    key.append(task.externalUrl);
    key.append(meta.scope);
    key.append(meta.project);
    key.append(meta.details.value("kind").toString());
    key.append(meta.createdAt.toMSecsSinceEpoch());
    ref["title"] = task.title;
    ref["key"] = m_controller->displayKey(id);
    ref["provider"] = task.externalProvider;
    ref["trackerStatus"] = meta.status;
    ref["done"] = m_controller->statusCategory(task.status) == QLatin1String("done");
    ref["archived"] = task.archived;
    ref["hasComment"] = !task.local.commentDraft.trimmed().isEmpty();
    ref["hasReview"] = !task.local.reviewDrafts.isEmpty();
  } else {
    return {};
  }
  ref["address"] = fingerprint(QString::fromUtf8(QJsonDocument(key).toJson(QJsonDocument::Compact)));
  return ref;
}

bool WorkHistory::valid(const QVariantMap& ref) const {
  if(!m_controller || ref.value("owner").toString() != m_controller->activeProfileId()) {
    return false;
  }
  const auto address = ref.value("address").toString();
  return !address.isEmpty() && address == identify(ref.value("kind").toString(), ref.value("id").toString()).value("address").toString();
}

void WorkHistory::load() {
  const auto owner = m_controller ? m_controller->activeProfileId() : QString();
  if(owner == m_owner) {
    return;
  }
  m_owner = owner;
  m_records = {};
  if(!owner.isEmpty()) {
    if(!m_prefs) {
      m_prefs = std::make_unique<QSettings>(heap::paths::dataDir() + QStringLiteral("/work-places.ini"), QSettings::IniFormat);
    }
    m_records = QJsonDocument::fromJson(m_prefs->value(fingerprint(owner)).toByteArray()).array();
    while(m_records.size() > kLimit) {
      m_records.removeLast();
    }
  }
}

void WorkHistory::store() {
  if(m_prefs && m_controller && m_controller->storageState() == QLatin1String("ok") && !m_owner.isEmpty()) {
    const auto key = fingerprint(m_owner);
    if(m_records.isEmpty()) {
      m_prefs->remove(key);
    } else {
      m_prefs->setValue(key, QJsonDocument(m_records).toJson(QJsonDocument::Compact));
    }
  }
  ++m_revision;
  emit changed();
}

int WorkHistory::index(const QVariantMap& ref) const {
  const auto key = ref.value("address").toString();
  if(!key.isEmpty()) {
    for(int i = 0; i < m_records.size(); ++i) {
      if(m_records.at(i).toObject().value("address").toString() == key) {
        return i;
      }
    }
  }
  return -1;
}

QVariantMap WorkHistory::resolve(const QJsonObject& record) const {
  const auto kind = record.value("kind").toString();
  auto ref = identify(kind, record.value("id").toString());
  if(ref.isEmpty() || ref.value("address").toString() != record.value("address").toString()) {
    return {};
  }
  ref["position"] = coordinates(record.value("position").toObject().toVariantMap()).toVariantMap();
  ref["at"] = record.value("at").toInteger();
  ref["seenAt"] = record.value("seenAt").toInteger(ref.value("at").toLongLong());
  ref["facts"] = record.value("facts").toObject().toVariantMap();
  if(record.contains("related")) {
    ref["related"] = record.value("related").toObject().toVariantMap();
  }
  return ref;
}

QVariantMap WorkHistory::read(const QString& kind, const QString& id) {
  load();
  const int i = index(identify(kind, id));
  return i < 0 ? QVariantMap{} : resolve(m_records.at(i).toObject());
}

// A review opened from a linked issue belongs to the review's own account.
// The issue is only a way back. The caller rechecks that link before using it.
QVariantMap WorkHistory::reviewFrom(const QVariantMap& task) {
  if(task.value("kind").toString() != QLatin1String("task") || !valid(task)) {
    return {};
  }
  load();
  const auto origin = task.value("address").toString();
  for(const auto& record : std::as_const(m_records)) {
    const auto row = record.toObject();
    if(row.value("kind").toString() != QLatin1String("review") || row.value("position").toObject().value("origin").toString() != origin) {
      continue;
    }
    const auto review = resolve(row);
    if(!review.isEmpty() && !review.value("archived").toBool() && !review.value("done").toBool()) {
      return review;
    }
  }
  return {};
}

QVariantList WorkHistory::recent(int limit) {
  load();
  QVariantList rows;
  for(const auto& record : std::as_const(m_records)) {
    if(rows.size() >= limit) {
      break;
    }
    if(record.toObject().value("at").toInteger() <= 0) {
      continue;
    }
    const auto ref = resolve(record.toObject());
    if(!ref.isEmpty() && !ref.value("archived").toBool() && !ref.value("done").toBool()) {
      rows.append(ref);
    }
  }
  return rows;
}

// The palette may be the first place visited after an upgrade. Include unsent
// drafts made before navigation marks existed, without opening every issue.
QVariantList WorkHistory::draftTasks(int limit) const {
  QVariantList rows;
  if(!m_controller) {
    return rows;
  }
  for(const auto& task : m_controller->tasks()->items()) {
    if(rows.size() >= limit) {
      break;
    }
    if(!task.archived && (!task.local.reviewDrafts.isEmpty() || !task.local.commentDraft.trimmed().isEmpty())) {
      rows.append(identify(QStringLiteral("task"), task.id));
    }
  }
  return rows;
}

// Only compare observations from the original account and request. A pending
// or stale pipeline is not a successful build, and a changed SHA is not a
// count of commits.
QVariantMap WorkHistory::facts(const QVariantMap& ref) const {
  const auto kind = ref.value("kind").toString();
  if((kind != QLatin1String("task") && kind != QLatin1String("review")) || !valid(ref)) {
    return {};
  }
  const auto id = ref.value("id").toString();
  const auto* tasks = m_controller->tasks();
  const auto& task = tasks->items().at(tasks->indexOfId(id));
  const auto& meta = task.externalMeta;
  const auto target = m_controller->reviewTarget(id);
  QVariantMap out{{"comments", meta.commentCount}, {"status", fingerprint(meta.status)}};
  out["subject"] = fingerprint(heap::ci::keyOf(task.externalUrl));
  const auto address = target.value("returnAddress").toString();
  if(!address.isEmpty() && !target.value("multipleLinks").toBool() && target.value("connected").toBool()) {
    out["review"] = fingerprint(address);
    out["threadSubject"] = fingerprint(heap::ci::keyOf(target.value("url").toString()));
    if(!target.value("moved").toBool()) {
      out["head"] = fingerprint(target.value("head").toString());
    }
    const auto ci = m_controller->ciOf(id);
    if(!ci.value("stale").toBool() && ci.value("requestUrl") == target.value("url")) {
      out["ci"] = ci.value("state").toString();
      const auto run = ci.value("runAddress").toString();
      out["run"] = fingerprint(run.isEmpty() ? ci.value("url").toString() + QLatin1Char('/') + ci.value("sha").toString() : run);
    }
  }
  return out;
}

bool WorkHistory::remember(const QVariantMap& ref, const QVariantMap& position, bool promote) {
  if(!valid(ref)) {
    return false;
  }
  load();
  const int i = index(ref);
  const auto before = i < 0 ? QJsonObject{} : m_records.at(i).toObject();
  const auto pos = coordinates(position);
  if(!promote && (i < 0 || before.value("position").toObject() == pos)) {
    return false;
  }
  QJsonObject next = before;
  if(promote) {
    for(const auto* field : {"kind", "id", "address"}) {
      next.insert(field, ref.value(field).toString());
    }
    const auto now = QDateTime::currentMSecsSinceEpoch();
    next.insert("at", now);
    next.insert("seenAt", now);
    next.insert("facts", QJsonObject::fromVariantMap(facts(ref)));
  }
  next.insert("position", pos);
  retain(i, next, promote);
  return true;
}

// Reading a card establishes a baseline for the next visit. It must not
// displace the draft, code or note the user was actually working on.
void WorkHistory::observe(const QVariantMap& ref, const QVariantList& reviews) {
  if(ref.value("kind").toString() != QLatin1String("task") || !valid(ref)) {
    return;
  }
  const auto current = facts(ref);
  // Seeing a build on an issue is meaningful even without opening its PR.
  // Keep the baseline on that issue, without moving the PR's reading mark.
  QJsonObject related;
  for(const auto& item : reviews) {
    const auto link = item.toMap();
    const auto key = fingerprint(link.value("linkId").toString());
    const auto review = identify(QStringLiteral("review"), link.value("target").toString());
    if(key.isEmpty() || review.isEmpty() || review.value("archived").toBool() || review.value("done").toBool()) {
      continue;
    }
    const auto snapshot = facts(review);
    if(!snapshot.contains("review")) {
      continue;
    }
    QJsonObject row{{"address", review.value("address").toString()}};
    for(const auto* field : {"review", "head", "ci", "run"}) {
      if(snapshot.contains(field)) {
        row.insert(field, snapshot.value(field).toString());
      }
    }
    related.insert(key, row);
    if(related.size() >= kLimit) {
      break;
    }
  }
  if(ref.value("provider").toString().isEmpty() && !current.contains("review") && related.isEmpty()) {
    return;
  }
  load();
  const int i = index(ref);
  auto next = i < 0 ? QJsonObject{} : m_records.at(i).toObject();
  for(const auto* field : {"kind", "id", "address"}) {
    next.insert(field, ref.value(field).toString());
  }
  next.insert("seenAt", QDateTime::currentMSecsSinceEpoch());
  next.insert("facts", QJsonObject::fromVariantMap(current));
  if(related.isEmpty()) {
    next.remove("related");
  } else {
    next.insert("related", related);
  }
  retain(i, next, false);
}

void WorkHistory::retain(int previous, const QJsonObject& next, bool promote) {
  if(previous >= 0) {
    m_records.removeAt(previous);
  }
  if(m_records.size() >= kLimit) {
    // Drop the oldest passive visit before evicting any working location.
    qsizetype oldest = m_records.size() - 1;
    for(qsizetype i = 0; i < m_records.size(); ++i) {
      const auto item = m_records.at(i).toObject();
      if(item.value("at").toInteger() == 0 &&
         (m_records.at(oldest).toObject().value("at").toInteger() != 0 ||
          item.value("seenAt").toInteger() < m_records.at(oldest).toObject().value("seenAt").toInteger())) {
        oldest = i;
      }
    }
    m_records.removeAt(oldest);
  }
  const qsizetype place = previous < 0 ? m_records.size() : previous;
  m_records.insert(promote ? 0 : place, next);
  store();
}

bool WorkHistory::forget(const QVariantMap& ref) {
  if(!valid(ref)) {
    return false;
  }
  load();
  const int i = index(ref);
  if(i < 0) {
    return false;
  }
  m_records.removeAt(i);
  store();
  return true;
}
