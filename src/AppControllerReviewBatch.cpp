#include "AppController.h"
#include "ReviewIndex.h"
#include "ReviewReceipt.h"
#include "ReviewSummary.h"

#include "git/MrThreads.h"
#include "integrations/ProviderMessage.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"

#include <QFutureWatcher>
#include <QJsonDocument>
#include <QPointer>
#include <QPromise>
#include <QUuid>

#include <algorithm>
#include <utility>

namespace {

using Provider = heap::integrations::RestIssueProvider;

QString token() {
  return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString changedDraft() {
  return QStringLiteral("review.draftChanged");
}

QString stale() {
  return QStringLiteral("review.changed");
}

QString unconfirmed() {
  return QStringLiteral("review.batchUnknown");
}

bool sameVersion(const QJsonObject& a, const QJsonObject& b) {
  for(const auto* field : {"head", "base", "start", "target"}) {
    if(a.value(QLatin1String(field)).toString() != b.value(QLatin1String(field)).toString()) {
      return false;
    }
  }
  return !a.value("head").toString().isEmpty();
}

bool sameInput(const QVariantMap& draft, const QJsonObject& attempted) {
  if(draft.isEmpty() || draft.value("body").toString() != attempted.value("body").toString() ||
     draft.value("head").toString() != attempted.value("head").toString() ||
     draft.value("page").toInt() != attempted.value("page").toInt()) {
    return false;
  }
  static constexpr const char* fields[] = {"oldPath", "base", "start", "target"};
  return std::all_of(std::begin(fields), std::end(fields), [&](const char* field) {
    const auto key = QLatin1String(field);
    return !draft.contains(key) || draft.value(key).toString() == attempted.value(key).toString();
  });
}

bool sameCoordinates(const QJsonObject& a, const QJsonObject& b) {
  return !a.value("path").toString().isEmpty() && a.value("path") == b.value("path") && a.value("side") == b.value("side") &&
         a.value("line").toInt() == b.value("line").toInt() && a.value("startLine").toInt() == b.value("startLine").toInt();
}

bool atCurrentLines(const QHash<QString, QString>& patches, const QHash<QString, QByteArray>& expanded, const QJsonArray& rows) {
  // Use the reader's actual hunk index. A range may span a replacement,
  // but both endpoints must be changed lines of one side and one hunk.
  for(auto it = patches.constBegin(); it != patches.constEnd(); ++it) {
    const auto patch = it.value().isEmpty() ? QString::fromUtf8(expanded.value(it.key())) : it.value();
    const ReviewText index(patch);
    for(const auto& item : rows) {
      const auto row = item.toObject();
      if(row.value("path").toString() != it.key()) {
        continue;
      }
      const auto side = row.value("side").toString();
      const int end = index.anchor(side, row.value("line").toInt());
      if(end < 0 || index.row(end).value("side").toString() != side) {
        return false;
      }
      const int start = row.value("startLine").toInt();
      if(start > 0) {
        const int first = index.anchor(side, start);
        if(first < 0 || first >= end || index.row(first).value("side").toString() != side ||
           index.row(first).value("group") != index.row(end).value("group")) {
          return false;
        }
      }
    }
  }
  return !patches.isEmpty();
}

}  // namespace

QString AppController::expandedReviewKey(const QString& targetKey, int page, const QJsonObject& file) {
  const QJsonArray address{targetKey,
                           page,
                           file.value("head"),
                           file.value("base"),
                           file.value("start"),
                           file.value("target"),
                           file.value("path"),
                           file.value("oldPath")};
  return QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact));
}

// A receipt belongs to a particular attempt, not to the current contents
// of the editor. A subsequent edit survives both a success and a manual
// decision about the earlier POST.
bool AppController::setReviewLineReceipt(const QString& taskId,
                                         const QString& targetKey,
                                         const QString& thread,
                                         const QVariantMap& expected,
                                         const QVariantMap& next,
                                         bool posted) {
  const auto current = reviewDraft(taskId, targetKey, thread);
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0 || current.isEmpty() || current.value("pendingLine").toMap() != expected ||
     (expected.isEmpty() && (next.isEmpty() || !sameInput(current, QJsonObject::fromVariantMap(next))))) {
    return false;
  }
  const auto src = reviewSourceOf(taskId);
  const auto account = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
  const auto address = draftAddress(activeProfileId(), account, src.url, thread);
  auto local = m_tasks.items().at(row).local;
  auto& drafts = local.reviewDrafts;
  drafts.remove(draftAddress(activeProfileId(), src.scope, src.url, thread));
  if(posted && sameInput(current, QJsonObject::fromVariantMap(expected))) {
    drafts.remove(address);
  } else {
    auto updated = QJsonObject::fromVariantMap(current);
    if(next.isEmpty()) {
      updated.remove("pendingLine");
    } else {
      updated.insert("pendingLine", QJsonObject::fromVariantMap(next));
    }
    drafts.insert(address, updated);
  }
  if(posted && expected.contains("summaryId")) {
    heap::review::summary::acknowledge(drafts, {activeProfileId(), account, src.url}, QJsonObject::fromVariantMap(expected));
  }
  m_tasks.setMessageDrafts(taskId, local);
  bumpMrRevision();
  scheduleSave();
  return true;
}

bool AppController::resolveReviewLine(
    const QString& taskId, const QString& targetKey, const QString& thread, const QString& receipt, bool posted) {
  const auto pending = reviewDraft(taskId, targetKey, thread).value("pendingLine").toMap();
  return !receipt.isEmpty() && !m_reviewActions.contains(targetKey) && pending.value("id").toString() == receipt &&
         pending.value("checked").toBool() && setReviewLineReceipt(taskId, targetKey, thread, pending, {}, posted);
}

struct AppController::ReviewBatch : std::enable_shared_from_this<ReviewBatch> {
  QPointer<AppController> app;
  QPointer<Provider> forge;
  heap::integrations::ExternalTask review;
  QString taskId;
  QString key;
  QString provider;
  QString requestId;
  QString group = token();
  QString summary;
  QString summaryThread;
  QString summaryId;
  QJsonObject version;
  QJsonObject fence;
  QList<int> pages;
  QList<QJsonObject> queue;
  QJsonArray inFlight;
  QStringList selected;
  QStringList sent;
  QStringList unknown;
  QStringList changed;
  bool checking = false;
  bool single = false;
  bool together = false;
  bool locked = false;
  bool started = false;
  bool finished = false;

  bool current() const {
    if(!app || finished || key.isEmpty()) {
      return false;
    }
    const auto now = app->reviewTarget(taskId);
    return now.value("key").toString() == key && now.value("provider").toString() == provider && now.value("connected").toBool() &&
           (checking || (now.value("canComment").toBool() && now.value("head").toString() == version.value("head").toString()));
  }

  void finish(const QString& error) {
    if(!app || finished || (locked && !app->m_reviewActions.remove(key))) {
      return;
    }
    finished = true;
    if(locked) {
      app->bumpMrRevision();
    }
    if(!sent.isEmpty() && app->m_threadWatch) {
      app->m_threadWatch->invalidate(review.url);
      app->syncMrThreads();
    }
    if(!app) {
      return;
    }
    using heap::integrations::RequestStage;
    const auto writeStage = started ? RequestStage::Write : RequestStage::BeforeSend;
    const auto stage = checking ? RequestStage::Verify : writeStage;
    const auto message = heap::integrations::providerMessage(*app.data(), error, stage, QLatin1String("review."));
    if(single) {
      const bool ok = sent.size() == 1 && changed.isEmpty() && error.isEmpty();
      const auto failure = message.isEmpty() ? app->tr_("review.batchEdited") : message;
      emit app->reviewFinished(taskId, key, ok ? app->tr_("review.linePosted") : failure, ok);
      return;
    }
    QStringList remaining;
    for(const auto& thread : std::as_const(selected)) {
      if(!sent.contains(thread) && !unknown.contains(thread)) {
        remaining.append(thread);
      }
    }
    const QVariantMap result{{"sent", sent}, {"unknown", unknown}, {"remaining", remaining}, {"changed", changed}, {"checking", checking}};
    emit app->reviewBatchFinished(taskId, key, requestId, result, message);
  }

  QHash<QString, QVariantMap> availableLines() const {
    QHash<QString, QVariantMap> available;
    const auto drafts = app->reviewDraftsForTarget(taskId, key);
    for(const auto& item : drafts) {
      const auto draft = item.toMap();
      if(!draft.contains("localKey") && draft.contains("path")) {
        available.insert(draft.value("thread").toString(), draft);
      }
    }
    return available;
  }

  bool summaryCurrent() const {
    if(!together) {
      return true;
    }
    const auto saved = app->reviewDraft(taskId, key, summaryThread);
    return !summaryId.isEmpty() && saved.value("summaryId").toString() == summaryId &&
           saved.value("head").toString() == version.value("head").toString() && saved.value("body").toString() == summary;
  }

  bool ready() const {
    if(!current() || !forge || !summaryCurrent()) {
      return false;
    }
    // Resolving a target walks the draft collection. Resolve the queue
    // once per preflight, not once per remaining comment on every POST.
    // A legacy single-line draft may not yet have all position fields.
    const auto available = !single && !queue.isEmpty() ? availableLines() : QHash<QString, QVariantMap>{};
    for(const auto& row : queue) {
      const auto thread = row.value("thread").toString();
      const auto saved = single ? app->reviewDraft(taskId, key, thread) : available.value(thread);
      if(saved.value("uncertain").toBool() || !saved.value("pendingLine").toMap().isEmpty() || !sameInput(saved, row)) {
        return false;
      }
    }
    return std::all_of(inFlight.cbegin(), inFlight.cend(), [&](const QJsonValue& item) {
      const auto row = item.toObject();
      const auto saved = app->reviewDraft(taskId, key, row.value("thread").toString());
      return sameInput(saved, row) && saved.value("pendingLine").toMap() == row.toVariantMap();
    });
  }

  void received(const QJsonValue& value, const QString& error) {
    if(!app || finished) {
      return;
    }
    const auto response = value.toObject();
    const auto confirmed = response.value("confirmed").toArray();
    const bool ambiguous = checking || (started && error == QLatin1String("ci.unconfirmed"));
    for(const auto& item : std::as_const(inFlight)) {
      const auto attempt = item.toObject();
      const auto thread = attempt.value("thread").toString();
      const auto saved = app->reviewDraft(taskId, key, thread);
      const bool ok = (checking || together) ? confirmed.contains(attempt.value("id")) : started && error.isEmpty();
      auto keep = QJsonObject{};
      if(ok) {
        sent.append(thread);
      } else if(ambiguous || (started && error.isEmpty())) {
        unknown.append(thread);
        keep = attempt;
        if(!response.value("reviewId").toString().isEmpty()) {
          keep["reviewId"] = response.value("reviewId");
        }
        if(checking) {
          keep["checked"] = true;
        }
      }
      const bool same = sameInput(saved, attempt);
      if(!app->setReviewLineReceipt(taskId, key, thread, attempt.toVariantMap(), keep.toVariantMap(), ok) || !same) {
        changed.append(thread);
      }
    }
    inFlight = {};
    if(!checking && (!error.isEmpty() || !unknown.isEmpty() || !changed.isEmpty())) {
      const auto problem = error.isEmpty() ? QStringLiteral("review.batchEdited") : error;
      finish(unknown.isEmpty() ? problem : unconfirmed());
      return;
    }
    if(!checking && queue.isEmpty()) {
      finish({});
      return;
    }
    if(checking && (!error.isEmpty() && error != QLatin1String("ci.unconfirmed"))) {
      finish(error);
      return;
    }
    next();
  }

  void send() {
    if(!ready()) {
      received({}, changedDraft());
      return;
    }
    const auto alive = [self = shared_from_this()] {
      return self->current();
    };
    const auto beforeWrite = [self = shared_from_this()] {
      if(self->started || !self->ready()) {
        return false;
      }
      self->started = true;
      return true;
    };
    const auto done = [self = shared_from_this()](const QJsonValue& response, const QString& error) {
      self->received(response, error);
    };
    if(together) {
      auto data = version;
      data["items"] = inFlight;
      data["summary"] = heap::review::summary::normalized(summary);
      forge->submitReviewBatch(review, data, alive, done, beforeWrite);
    } else {
      auto draft = inFlight.first().toObject();
      draft["action"] = QStringLiteral("line");
      forge->submitReview(review, draft, alive, done, beforeWrite);
    }
  }

  // Never wait on the GUI thread or dispatch a POST before its exact
  // receipt is on disk. A coalesced save may finish at a later generation.
  void persist() {
    if(!ready()) {
      received({}, changedDraft());
      return;
    }
    const bool writable = !app->m_loading && !app->m_saveBlocked && app->m_storageState == QLatin1String("ok");
    heap::review::persistReceipt(
        app.data(),
        writable ? app->m_saver.get() : nullptr,
        app->m_saveTimer,
        app->m_saveGeneration,
        [this] {
          app->saveStateNow();
        },
        [self = shared_from_this()](bool ok) {
          if(!ok) {
            self->received({}, QStringLiteral("review.batchSave"));
          } else {
            self->send();
          }
        });
  }

  void next() {
    if(queue.isEmpty()) {
      finish(unknown.isEmpty() ? QString() : unconfirmed());
      return;
    }
    if(!current() || !forge) {
      finish(stale());
      return;
    }
    started = false;
    if(checking) {
      const auto checks = queue.first().value("group");
      while(!queue.isEmpty() && queue.first().value("group") == checks) {
        inFlight.append(queue.takeFirst());
      }
      forge->checkReviewLines(
          review,
          inFlight,
          [self = shared_from_this()] {
            return self->current();
          },
          [self = shared_from_this()](const QJsonValue& answer, const QString& error) {
            self->received(answer, error);
          });
      return;
    }
    if(!ready()) {
      finish(changedDraft());
      return;
    }
    const auto digest = together ? heap::review::summary::digest(summary) : QString();
    while(!queue.isEmpty()) {
      auto row = queue.takeFirst();
      row["id"] = token();
      row["group"] = group;
      row["fence"] = fence.value("fence");
      row["viewer"] = fence.value("viewer");
      if(together) {
        row["summaryDigest"] = digest;
        row["summaryId"] = summaryId;
      }
      if(!app->setReviewLineReceipt(taskId, key, row.value("thread").toString(), {}, row.toVariantMap(), false)) {
        received({}, changedDraft());
        return;
      }
      inFlight.append(row);
      if(!together) {
        break;
      }
    }
    persist();
  }

  void checkPage(int page, const QJsonObject& response) {
    if(!sameVersion(version, response) || response.value("page").toInt() != page || !ready()) {
      finish(stale());
      return;
    }
    QHash<QString, QJsonObject> files;
    const auto entries = response.value("files").toArray();
    for(const auto& item : entries) {
      const auto file = item.toObject();
      files.insert(file.value("path").toString(), file);
    }
    QHash<QString, QString> patches;
    QHash<QString, QByteArray> expanded;
    QJsonArray rows;
    for(const auto& row : std::as_const(queue)) {
      if(row.value("page").toInt() != page) {
        continue;
      }
      const auto path = row.value("path").toString();
      const auto file = files.value(path);
      if(file.isEmpty() || file.value("oldPath") != row.value("oldPath")) {
        finish(QStringLiteral("review.batchLocation"));
        return;
      }
      const auto patch = file.value("patch").toString();
      if(patch.isEmpty()) {
        const auto* cached = app->m_expandedReviewPatches.object(expandedReviewKey(key, page, row));
        if(!cached || file.value("reason").toString() != QLatin1String("collapsed")) {
          finish(QStringLiteral("review.batchLocation"));
          return;
        }
        expanded.insert(path, *cached);
      }
      patches.insert(path, patch);
      rows.append(row);
    }
    auto promise = std::make_shared<QPromise<bool>>();
    auto* watcher = new QFutureWatcher<bool>(app.data());
    QObject::connect(watcher, &QFutureWatcher<bool>::finished, app.data(), [self = shared_from_this(), watcher] {
      watcher->deleteLater();
      if(watcher->isCanceled() || !watcher->result()) {
        self->finish(QStringLiteral("review.batchLocation"));
      } else {
        self->verifyPages();
      }
    });
    promise->start();
    watcher->setFuture(promise->future());
    QThreadPool::globalInstance()->start(
        [promise, patches, expanded, rows] {
          promise->addResult(atCurrentLines(patches, expanded, rows));
          promise->finish();
        },
        -1);
  }

  void verifyPages() {
    if(!ready()) {
      finish(changedDraft());
      return;
    }
    if(pages.isEmpty()) {
      forge->reviewLineFence(
          review,
          [self = shared_from_this()] {
            return self->current();
          },
          [self = shared_from_this()](const QJsonValue& result, const QString& error) {
            if(!error.isEmpty()) {
              self->finish(error);
              return;
            }
            self->fence = result.toObject();
            self->next();
          });
      return;
    }
    const int page = pages.takeFirst();
    forge->reviewPage(review, page, [self = shared_from_this(), page](const QJsonValue& value, const QString& error) {
      if(!error.isEmpty()) {
        self->finish(error);
        return;
      }
      self->checkPage(page, value.toObject());
    });
  }

  bool collect(const QJsonArray& requested) {
    auto available = availableLines();
    // Keep the entire local selection for the result, even if the first
    // snapshot no longer matches. Never count another account's draft.
    QSet<QString> seen;
    for(const auto& entry : requested) {
      const auto input = entry.toObject();
      const auto thread = input.value("thread").toString();
      if(!input.contains("localKey") && available.contains(thread) && !seen.contains(thread)) {
        selected.append(thread);
        seen.insert(thread);
      }
    }
    QSet<QByteArray> addresses;
    for(const auto& entry : requested) {
      const auto input = entry.toObject();
      const auto thread = input.value("thread").toString();
      auto actual = QJsonObject::fromVariantMap(available.take(thread));
      if(actual.isEmpty() || input.contains("localKey") || input.contains("mode") || input.value("readOnly").toBool() ||
         !sameCoordinates(actual, input)) {
        return false;
      }
      const auto coordinate =
          QJsonDocument(QJsonArray{actual.value("path"), actual.value("side"), actual.value("line"), actual.value("startLine").toInt()})
              .toJson(QJsonDocument::Compact);
      if(addresses.contains(coordinate)) {
        return false;
      }
      addresses.insert(coordinate);
      if(checking) {
        const auto attempt = QJsonObject::fromVariantMap(app->reviewDraft(taskId, key, thread).value("pendingLine").toMap());
        if(attempt.value("id").toString().isEmpty() || attempt.value("id") != input.value("receipt") ||
           attempt.value("thread").toString() != thread || !sameCoordinates(attempt, actual)) {
          return false;
        }
        queue.append(attempt);
        continue;
      }
      if(actual.value("uncertain").toBool() || actual.value("body").toString().trimmed().isEmpty() ||
         actual.value("body") != input.value("body") || actual.value("head") != input.value("head")) {
        return false;
      }
      // A legacy draft may be sent individually from its exact location.
      // Do not infer missing metadata for a set of saved comments.
      for(const auto* name : {"base", "start", "target", "oldPath"}) {
        const auto field = QLatin1String(name);
        if(single && actual.value(field).toString().isEmpty()) {
          actual.insert(field, input.value(field).toString());
        } else if(actual.value(field).toString() != input.value(field).toString()) {
          return false;
        }
      }
      const int page = actual.value("page").toInt();
      if(page <= 0 || (!single && page != input.value("page").toInt()) || !sameVersion(actual, version) ||
         actual.value("oldPath").toString().isEmpty()) {
        return false;
      }
      if(!pages.contains(page)) {
        pages.append(page);
      }
      queue.append(actual);
    }
    return !queue.isEmpty();
  }

  void begin(const QVariantMap& request) {
    const auto source = QJsonObject::fromVariantMap(request);
    const auto target = app->reviewTarget(taskId);
    requestId = source.value("requestId").toString();
    provider = target.value("provider").toString();
    checking = !single && source.value("check").toBool();
    together = !single && !checking && provider == QLatin1String("github");
    summary = source.value("summary").toString();
    summaryThread = source.value("summaryThread").toString();
    summaryId = source.value("summaryId").toString();
    for(const auto* field : {"head", "base", "start", "target"}) {
      version.insert(QLatin1String(field), source.value(QLatin1String(field)).toString());
    }
    if(!current() || app->m_reviewActions.contains(key) || source.contains("mode") || source.value("readOnly").toBool() ||
       (!single && requestId.isEmpty()) ||
       (!checking && (version.value("base").toString().isEmpty() || version.value("target").toString().isEmpty() ||
                      (provider == QLatin1String("gitlab") && version.value("start").toString().isEmpty())))) {
      finish(stale());
      return;
    }
    if(!checking && together != !summary.trimmed().isEmpty()) {
      finish(together ? QStringLiteral("review.batchSummary") : QStringLiteral("review.batchNoSummary"));
      return;
    }
    if(!collect(single ? QJsonArray{source} : source.value("items").toArray()) ||
       (together && (!heap::review::summary::matches(summaryThread, version, selected) || !summaryCurrent()))) {
      finish(changedDraft());
      return;
    }
    locked = true;
    app->m_reviewActions.insert(key);
    app->bumpMrRevision();
    app->ensureFreshToken(
        provider,
        [self = shared_from_this()] {
          if(!self->current()) {
            self->finish(stale());
            return;
          }
          self->forge = self->app->reviewProvider(self->provider);
          self->review = self->app->reviewTask(self->app->reviewSourceOf(self->taskId));
          if(self->checking) {
            self->next();
          } else {
            self->verifyPages();
          }
        },
        [self = shared_from_this()] {
          self->finish(QStringLiteral("token refresh failed"));
        });
  }
};

void AppController::sendReviewLines(const QString& taskId, const QString& targetKey, const QVariantMap& request, bool single) {
  auto batch = std::make_shared<ReviewBatch>();
  batch->app = this;
  batch->taskId = taskId;
  batch->key = targetKey;
  batch->single = single;
  batch->begin(request);
}

void AppController::publishReviewBatch(const QString& taskId, const QString& targetKey, const QVariantMap& request) {
  sendReviewLines(taskId, targetKey, request, false);
}
