#include "ReviewSummary.h"

#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"

#include <QJsonDocument>
#include <QNetworkReply>
#include <QPointer>

namespace heap::integrations {
namespace {

QString identity(const QJsonValue& value) {
  const auto id = value.toVariant().toString();
  return id.toULongLong() > 0 && QString::number(id.toULongLong()) == id ? id : QString();
}

QString commentText(const QJsonObject& value) {
  return value.value("body").toString().replace(QStringLiteral("\r\n"), QStringLiteral("\n")).trimmed();
}

bool validFence(const QJsonValue& value) {
  return value.toString() == QLatin1String("0") || !identity(value).isEmpty();
}

QString changed() {
  return QStringLiteral("review.changed");
}

QString unknown() {
  return QStringLiteral("ci.unconfirmed");
}

bool onSameReview(const QJsonObject& row, const QJsonObject& review) {
  for(const auto* name : {"head", "base", "start", "target"}) {
    if(row.value(QLatin1String(name)).toString() != review.value(QLatin1String(name)).toString()) {
      return false;
    }
  }
  return !row.value("head").toString().isEmpty();
}

QJsonObject endpoint(bool left, int number) {
  return {{"type", left ? "old" : "new"}, {left ? "old_line" : "new_line", number}};
}

bool atEndpoint(const QJsonObject& value, bool left, int number) {
  return value.value("type").toString() == (left ? QLatin1String("old") : QLatin1String("new")) &&
         value.value(left ? "old_line" : "new_line").toInt() == number;
}

bool reviewMatches(const QJsonObject& response, const QJsonObject& attempt) {
  return !identity(response.value("id")).isEmpty() && response.value("state").toString() == QLatin1String("COMMENTED") &&
         response.value("commit_id") == attempt.value("head") &&
         identity(response.value("user").toObject().value("id")) == attempt.value("viewer").toString() &&
         (!attempt.contains("summaryDigest") ||
          heap::review::summary::digest(commentText(response)) == attempt.value("summaryDigest").toString());
}

}  // namespace

// Both single and grouped comments use the same end coordinate. Older
// single-line drafts intentionally have no startLine field.
QJsonObject RestIssueProvider::inlinePayload(const QJsonObject& draft, bool lab) {
  const auto path = draft.value("path").toString();
  const auto old = draft.value("oldPath").toString();
  const auto side = draft.value("side").toString();
  const auto end = draft.value("line").toInt();
  const auto start = draft.contains("startLine") ? draft.value("startLine").toInt(-1) : 0;
  const auto head = draft.value("head").toString();
  const bool left = side == QLatin1String("LEFT");
  const auto body = commentText(draft);
  if(body.isEmpty() || path.isEmpty() || old.isEmpty() || head.isEmpty() || draft.value("readOnly").toBool() || draft.contains("mode") ||
     (!left && side != QLatin1String("RIGHT")) || end <= 0 || start < 0 || start >= end ||
     (draft.contains("startSide") && draft.value("startSide").toString() != side)) {
    return {};
  }
  if(!lab) {
    QJsonObject result{{"body", body}, {"commit_id", head}, {"path", path}, {"side", side}, {"line", end}};
    if(start > 0) {
      result["start_side"] = side;
      result["start_line"] = start;
    }
    return result;
  }
  if(draft.value("base").toString().isEmpty() || draft.value("start").toString().isEmpty()) {
    return {};
  }
  QJsonObject position{{"position_type", "text"},
                       {"base_sha", draft.value("base")},
                       {"head_sha", head},
                       {"start_sha", draft.value("start")},
                       {"old_path", old},
                       {"new_path", path}};
  position.insert(left ? "old_line" : "new_line", end);
  if(start > 0) {
    // The Discussions API accepts typed endpoints. line_code is optional.
    // Do not infer the opposite-side line number on a changed line.
    position["line_range"] = QJsonObject{{"start", endpoint(left, start)}, {"end", endpoint(left, end)}};
  }
  return {{"body", body}, {"position", position}};
}

bool RestIssueProvider::confirmsLine(const QJsonObject& note, const QJsonObject& draft, bool lab) {
  const auto side = draft.value("side").toString();
  const bool left = side == QLatin1String("LEFT");
  const auto line = draft.value("line").toInt();
  const auto start = draft.value("startLine").toInt();
  const auto viewer = draft.value("viewer").toString();
  const auto id = identity(note.value("id"));
  if(commentText(note) != commentText(draft) || commentText(note).isEmpty() || (!lab && id.isEmpty()) ||
     (!viewer.isEmpty() && (identity(note.value(lab ? "author" : "user").toObject().value("id")) != viewer ||
                            id.toULongLong() <= draft.value("fence").toString().toULongLong()))) {
    return false;
  }
  if(!lab) {
    if(!note.value("in_reply_to_id").isNull() && !note.value("in_reply_to_id").isUndefined()) {
      return false;
    }
    return note.value("path") == draft.value("path") && note.value("side").toString() == side &&
           note.value("commit_id") == draft.value("head") && note.value("line").toInt() == line &&
           note.value("start_line").toInt() == start && (!start || note.value("start_side").toString() == side);
  }
  const auto pos = note.value("position").toObject();
  if(pos.value("head_sha") != draft.value("head") || pos.value("new_path") != draft.value("path") ||
     pos.value(left ? "old_line" : "new_line").toInt() != line ||
     ((!viewer.isEmpty() || start > 0) &&
      (pos.value("old_path") != draft.value("oldPath") || pos.value("base_sha") != draft.value("base") ||
       pos.value("start_sha") != draft.value("start")))) {
    return false;
  }
  const auto range = pos.value("line_range").toObject();
  if(range.isEmpty()) {
    return start == 0;
  }
  return atEndpoint(range.value("start").toObject(), left, start > 0 ? start : line) &&
         atEndpoint(range.value("end").toObject(), left, line);
}

void RestIssueProvider::reviewViewer(const ExternalTask& review, const Current& stillCurrent, const JsonResult& done) {
  if(!matchesReview(review) || !stillCurrent || !stillCurrent()) {
    done({}, changed());
    return;
  }
  const auto path = id() == QLatin1String("gitlab") ? QStringLiteral("/api/v4/user") : QStringLiteral("/user");
  forgeRequest(path,
               "GET",
               {},
               heap::net::features::mrThreads(),
               [this, stillCurrent, done, generation = m_configGeneration](const QJsonValue& answer, const QString& error) {
                 const auto viewer = identity(answer.toObject().value("id"));
                 if(!error.isEmpty() || viewer.isEmpty() || retired() || generation != m_configGeneration || !stillCurrent()) {
                   done({}, error.isEmpty() ? changed() : error);
                   return;
                 }
                 done(viewer, {});
               });
}

// An earlier comment with the same body and coordinates cannot confirm a
// lost POST. Pin both the authenticated user and the latest note before it.
void RestIssueProvider::reviewLineFence(const ExternalTask& review, const Current& stillCurrent, const JsonResult& done) {
  reviewViewer(review, stillCurrent, [this, review, stillCurrent, done](const QJsonValue& viewer, const QString& failure) {
    if(!failure.isEmpty() || !m_cfg.value("writeComments").toBool() || !matchesReview(review) || !stillCurrent()) {
      done({}, failure.isEmpty() ? changed() : failure);
      return;
    }
    const auto suffix = id() == QLatin1String("gitlab") ? QStringLiteral("/notes?sort=desc&order_by=created_at&per_page=1")
                                                        : QStringLiteral("/comments?sort=created&direction=desc&per_page=1");
    forgeRequest(reviewPath(review) + suffix,
                 "GET",
                 {},
                 heap::net::features::mrThreads(),
                 [this, viewer, stillCurrent, done, generation = m_configGeneration](const QJsonValue& value, const QString& error) {
                   const auto rows = value.toArray();
                   const auto fence = rows.isEmpty() ? QStringLiteral("0") : identity(rows.first().toObject().value("id"));
                   if(!error.isEmpty() || !value.isArray() || rows.size() > 1 || fence.isEmpty() || retired() ||
                      m_configGeneration != generation || !stillCurrent()) {
                     done({}, error.isEmpty() ? changed() : error);
                     return;
                   }
                   done(QJsonObject{{"viewer", viewer}, {"fence", fence}}, {});
                 });
  });
}

// Verification is GET-only. If a page is unavailable, an ID is repeated,
// or two new messages fit the same receipt, keep the receipt for the user.
struct RestIssueProvider::ReviewLineCheck : std::enable_shared_from_this<ReviewLineCheck> {
  QPointer<RestIssueProvider> owner;
  quint64 generation = 0;
  ExternalTask review;
  QJsonArray attempts;
  Current current;
  JsonResult done;
  bool lab = false;
  QString reviewId;
  QString foundReview;
  QHash<QString, int> hits;
  QSet<QString> seen;
  QStringList abbreviated;
  int page = 1;

  bool active() const {
    return owner && generation == owner->m_configGeneration && owner->matchesReview(review) && current && current();
  }

  bool samePull(const QJsonObject& response) const {
    return owner && response.value("pull_request_url").toString() == owner->resolvedBaseUrl() + owner->reviewPath(review);
  }

  void finish(const QString& failure = {}) {
    QJsonArray sent;
    if(failure.isEmpty() && active()) {
      for(const auto& item : attempts) {
        const auto key = item.toObject().value("id").toString();
        if(hits.value(key) == 1) {
          sent.append(key);
        }
      }
    }
    const QJsonObject result{{"confirmed", sent}, {"reviewId", reviewId}};
    const bool incomplete = sent.size() != attempts.size();
    done(result, failure.isEmpty() && incomplete ? unknown() : failure);
  }

  void verifyGroup() {
    const auto first = attempts.first().toObject();
    if(lab || !reviewId.isEmpty() || hits.isEmpty() || (foundReview.isEmpty() && !first.contains("summaryDigest"))) {
      finish();
      return;
    }
    if(!active() || foundReview.isEmpty()) {
      finish(unknown());
      return;
    }
    owner->forgeRequest(owner->reviewPath(review) + QStringLiteral("/reviews/") + foundReview,
                        "GET",
                        {},
                        heap::net::features::mrThreads(),
                        [self = shared_from_this(), first](const QJsonValue& value, const QString& error) {
                          const auto response = value.toObject();
                          if(!error.isEmpty() || !self->active() || !self->samePull(response) ||
                             identity(response.value("id")) != self->foundReview || !reviewMatches(response, first)) {
                            self->finish(unknown());
                            return;
                          }
                          self->reviewId = self->foundReview;
                          self->finish();
                        });
  }

  bool include(const QJsonObject& row, const QString& expected = {}) {
    auto note = row;
    if(lab) {
      const auto notes = row.value("notes").toArray();
      if(notes.isEmpty() || row.value("id").toString().isEmpty()) {
        return false;
      }
      note = notes.first().toObject();
    }
    const auto id = identity(note.value("id"));
    if(id.isEmpty() || (expected.isEmpty() ? seen.contains(id) : id != expected)) {
      return false;
    }
    seen.insert(id);
    const auto group = identity(note.value("pull_request_review_id"));
    if((!reviewId.isEmpty() && group != reviewId) ||
       (!lab && (!expected.isEmpty() || note.contains("pull_request_url")) && !samePull(note))) {
      return false;
    }
    // Every receipt in this group was pinned to one author and one
    // cutoff. Old threads never need to be compared to each draft.
    const auto first = attempts.first().toObject();
    if(id.toULongLong() <= first.value("fence").toString().toULongLong() ||
       identity(note.value(lab ? "author" : "user").toObject().value("id")) != first.value("viewer").toString()) {
      return true;
    }
    bool matched = false;
    for(const auto& item : attempts) {
      const auto draft = item.toObject();
      // Some GitHub versions use a reduced schema for review comments.
      // Position is a diff offset, never a line number. Fetch the full
      // resource only for a matching candidate from this exact review.
      if(!reviewId.isEmpty() && expected.isEmpty() && (!note.contains("line") || !note.contains("side")) &&
         note.value("path") == draft.value("path") && note.value("commit_id") == draft.value("head") &&
         commentText(note) == commentText(draft)) {
        abbreviated.append(id);
        return abbreviated.size() <= 100;
      }
      if(!confirmsLine(note, draft, lab)) {
        continue;
      }
      if(matched || (!lab && ((draft.contains("summaryDigest") && group.isEmpty()) || (!foundReview.isEmpty() && foundReview != group)))) {
        return false;
      }
      matched = true;
      foundReview = group;
      ++hits[draft.value("id").toString()];
    }
    return true;
  }

  void complete() {
    if(abbreviated.isEmpty()) {
      verifyGroup();
      return;
    }
    if(!active()) {
      finish(unknown());
      return;
    }
    const auto id = abbreviated.takeFirst();
    owner->forgeRequest(owner->repositoryPath(review.project) + QStringLiteral("/pulls/comments/") + id,
                        "GET",
                        {},
                        heap::net::features::mrThreads(),
                        [self = shared_from_this(), id](const QJsonValue& value, const QString& error) {
                          if(!error.isEmpty() || !self->active() || !self->include(value.toObject(), id)) {
                            self->finish(unknown());
                            return;
                          }
                          self->complete();
                        });
  }

  void read() {
    if(!active() || page > 20) {
      finish(unknown());
      return;
    }
    auto path = owner->reviewPath(review);
    if(!reviewId.isEmpty()) {
      path += QStringLiteral("/reviews/") + reviewId;
    }
    path += lab ? QStringLiteral("/discussions") : QStringLiteral("/comments");
    path += QStringLiteral("?per_page=50&page=%1").arg(page);
    owner->forgePage(path,
                     "GET",
                     {},
                     heap::net::features::mrThreads(),
                     [self = shared_from_this()](const QJsonValue& value, const QString& error, const QNetworkReply* reply) {
                       if(!error.isEmpty() || !reply || !value.isArray() || !self->active()) {
                         self->finish(error.isEmpty() ? unknown() : error);
                         return;
                       }
                       const auto rows = value.toArray();
                       for(const auto& row : rows) {
                         if(!self->include(row.toObject())) {
                           self->finish(unknown());
                           return;
                         }
                       }
                       const auto info =
                           reviewPagination(reviewHeaders(*reply), self->lab, self->page, static_cast<int>(rows.size()), {}, 1000, true);
                       if(info.isEmpty() || info.value("limited").toBool()) {
                         self->finish(unknown());
                       } else if(info.value("next").toBool()) {
                         ++self->page;
                         self->read();
                       } else {
                         self->complete();
                       }
                     });
  }
};

void RestIssueProvider::checkReviewLines(const ExternalTask& review,
                                         const QJsonArray& attempts,
                                         const Current& stillCurrent,
                                         const JsonResult& done) {
  if(attempts.isEmpty() || !matchesReview(review) || !stillCurrent || !stillCurrent()) {
    done({}, changed());
    return;
  }
  const auto first = attempts.first().toObject();
  const bool lab = id() == QLatin1String("gitlab");
  const auto group = first.value("group").toString();
  const auto known = first.value("reviewId").toString();
  QSet<QString> ids;
  QSet<QString> threads;
  for(const auto& item : attempts) {
    const auto row = item.toObject();
    const auto token = row.value("id").toString();
    const auto thread = row.value("thread").toString();
    if(group.isEmpty() || token.isEmpty() || thread.isEmpty() || ids.contains(token) || threads.contains(thread) ||
       row.value("group").toString() != group || row.value("reviewId").toString() != known || !onSameReview(row, first) ||
       row.value("viewer") != first.value("viewer") || row.value("summaryDigest") != first.value("summaryDigest") ||
       !validFence(row.value("fence")) || row.value("fence") != first.value("fence") || inlinePayload(row, lab).isEmpty() ||
       (!known.isEmpty() && (lab || identity(row.value("reviewId")).isEmpty()))) {
      done({}, changed());
      return;
    }
    ids.insert(token);
    threads.insert(thread);
  }
  auto scan = std::make_shared<ReviewLineCheck>();
  scan->owner = this;
  scan->generation = m_configGeneration;
  scan->review = review;
  scan->attempts = attempts;
  scan->current = stillCurrent;
  scan->done = done;
  scan->lab = lab;
  scan->reviewId = known;
  reviewViewer(review, stillCurrent, [scan, first](const QJsonValue& viewer, const QString& error) {
    if(!error.isEmpty() || !scan->active() || viewer != first.value("viewer")) {
      scan->finish(error.isEmpty() ? changed() : error);
      return;
    }
    if(scan->reviewId.isEmpty()) {
      scan->read();
      return;
    }
    scan->owner->forgeRequest(scan->owner->reviewPath(scan->review) + QStringLiteral("/reviews/") + scan->reviewId,
                              "GET",
                              {},
                              heap::net::features::mrThreads(),
                              [scan, first](const QJsonValue& result, const QString& failure) {
                                const auto response = result.toObject();
                                if(!failure.isEmpty() || !scan->active() || !scan->samePull(response) ||
                                   identity(response.value("id")) != scan->reviewId || !reviewMatches(response, first)) {
                                  scan->finish(unknown());
                                  return;
                                }
                                scan->read();
                              });
  });
}

// GitHub creates a single submitted COMMENT review. GitLab has no safe
// equivalent across supported versions: the controller sends only the
// chosen discussions in order. Never publish or mutate a remote draft.
void RestIssueProvider::submitReviewBatch(const ExternalTask& review,
                                          const QJsonObject& request,
                                          const Current& stillCurrent,
                                          const JsonResult& done,
                                          const Current& beforeWrite) {
  const auto lines = request.value("items").toArray();
  const auto summary = heap::review::summary::normalized(request.value("summary").toString());
  const auto head = request.value("head").toString();
  if(id() != QLatin1String("github") || !matchesReview(review) || !stillCurrent || !stillCurrent() || !beforeWrite ||
     request.contains("mode") || request.value("readOnly").toBool() || !m_cfg.value("writeComments").toBool() || lines.isEmpty() ||
     summary.isEmpty() || !validReviewSha(head) || head != review.details.value("headSha").toString()) {
    done({}, changed());
    return;
  }
  const auto first = lines.first().toObject();
  if(first.value("group").toString().isEmpty() || !validFence(first.value("fence")) ||
     first.value("summaryDigest").toString() != heap::review::summary::digest(summary)) {
    done({}, changed());
    return;
  }
  QJsonArray comments;
  QSet<QByteArray> coordinates;
  QSet<QString> tokens;
  for(const auto& item : lines) {
    const auto draft = item.toObject();
    auto payload = inlinePayload(draft, false);
    payload.remove("commit_id");
    const auto key =
        QJsonDocument(QJsonArray{draft.value("path"), draft.value("side"), draft.value("line"), draft.value("startLine").toInt()})
            .toJson(QJsonDocument::Compact);
    const auto token = draft.value("id").toString();
    if(payload.isEmpty() || !onSameReview(draft, request) || coordinates.contains(key) || token.isEmpty() || tokens.contains(token) ||
       draft.value("group") != first.value("group") || draft.value("fence") != first.value("fence") ||
       identity(draft.value("viewer")).isEmpty() || draft.value("viewer") != first.value("viewer") ||
       draft.value("summaryDigest") != first.value("summaryDigest")) {
      done({}, changed());
      return;
    }
    tokens.insert(token);
    coordinates.insert(key);
    comments.append(payload);
  }
  const QJsonObject payload{{"event", "COMMENT"}, {"body", summary}, {"comments", comments}, {"commit_id", head}};
  const auto generation = m_configGeneration;
  reviewVersion(review,
                [this, generation, request, stillCurrent, beforeWrite, done, review, payload, first, lines](const QJsonValue& value,
                                                                                                            const QString& error) {
                  if(!error.isEmpty() || retired() || generation != m_configGeneration || !stillCurrent() ||
                     !onSameReview(value.toObject(), request) || !m_cfg.value("writeComments").toBool() || !beforeWrite()) {
                    done({}, error.isEmpty() ? changed() : error);
                    return;
                  }
                  const auto path = reviewPath(review);
                  const auto expected = resolvedBaseUrl() + path;
                  forgeRequest(path + QStringLiteral("/reviews"),
                               "POST",
                               payload,
                               heap::net::features::edit(id()),
                               [this, review, generation, expected, lines, first, stillCurrent, done](const QJsonValue& answer,
                                                                                                      const QString& failure) {
                                 if(!failure.isEmpty()) {
                                   done({}, failure);
                                   return;
                                 }
                                 const auto response = answer.toObject();
                                 if(retired() || generation != m_configGeneration || !stillCurrent() || !reviewMatches(response, first) ||
                                    response.value("pull_request_url").toString() != expected) {
                                   done({}, unknown());
                                   return;
                                 }
                                 auto scan = std::make_shared<ReviewLineCheck>();
                                 scan->owner = this;
                                 scan->generation = generation;
                                 scan->review = review;
                                 scan->attempts = lines;
                                 scan->current = stillCurrent;
                                 scan->lab = false;
                                 scan->reviewId = identity(response.value("id"));
                                 scan->done = [done](const QJsonValue& result, const QString& readError) {
                                   // A failed read after the POST cannot permit a retry.
                                   done(result, readError.isEmpty() ? QString() : unknown());
                                 };
                                 scan->read();
                               });
                });
}

}  // namespace heap::integrations
