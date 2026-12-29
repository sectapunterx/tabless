#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"

#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUrl>

namespace heap::integrations {
namespace {

QString numberOf(const QJsonValue& value) {
  return value.toVariant().toString();
}

QString text(const QJsonObject& o, const char* field) {
  return o.value(QLatin1String(field)).toString();
}

QJsonObject object(const QJsonObject& o, const char* field) {
  return o.value(QLatin1String(field)).toObject();
}

QString mismatch() {
  return QStringLiteral("review.changed");
}

QString unknown() {
  return QStringLiteral("ci.unconfirmed");
}

bool successfulId(const QJsonObject& o) {
  return numberOf(o.value(QStringLiteral("id"))).toULongLong() > 0;
}

// Scan backwards to the exact note displayed before sending. Keep ids and
// a match flag, never a growing copy of the conversation.
struct ReplySearch {
  QString last;
  QSet<QString> seen;
  bool found = false;
  bool complete = false;

  bool include(const QJsonObject& note, const QString& me, const QString& anchor, const QString& body) {
    const auto id = numberOf(note.value("id"));
    if(id.toULongLong() == 0 || seen.contains(id)) {
      return false;
    }
    if(last.isEmpty()) {
      last = id;
    }
    seen.insert(id);
    if(id == anchor) {
      complete = true;
      return true;
    }
    const auto author = numberOf(object(note, "author").value("id"));
    if(author.isEmpty() || !note.value("body").isString()) {
      return false;
    }
    found = found || (author == me && text(note, "body").replace(QStringLiteral("\r\n"), QStringLiteral("\n")).trimmed() == body);
    return true;
  }

  QJsonObject result() const {
    return {{"found", found}, {"last", last}};
  }
};

struct ReplyPages {
  ReplySearch search;
  QString viewer;
  QString before;
  QJsonObject tail;
  QJsonObject boundary;
  int total = 0;
  int pages = 0;

  // Overlap one edge: a changing page boundary cannot skip a reply.
  // Also pin the tail independently, as newer comments can arrive without
  // affecting an older page at all.
  QString append(const QJsonObject& data, const QString& anchor, const QString& body) {
    const auto me = text(object(data, "viewer"), "id");
    const auto node = object(data, "node");
    const auto last = object(node, "last").value("nodes").toArray();
    const auto comments = object(node, "comments");
    const auto edges = comments.value("edges").toArray();
    const auto older = object(comments, "pageInfo").value("hasPreviousPage");
    const auto count = comments.value("totalCount").toInt();
    if(me.isEmpty() || last.size() != 1 || edges.isEmpty() || edges.size() > 100 || !older.isBool() || count <= 0) {
      return QStringLiteral("review.replyHistory");
    }
    const auto newest = last.first().toObject();
    if(pages == 0) {
      viewer = me;
      tail = object(edges.last().toObject(), "node");
      total = count;
    }
    if(viewer != me || tail != newest || total != count || (pages > 0 && boundary != edges.last().toObject())) {
      return QStringLiteral("review.replyMoved");
    }
    const auto fresh = edges.size() - (pages > 0 ? 1 : 0);
    const auto covered = search.seen.size() + fresh;
    if(fresh <= 0 || covered > total || older.toBool() != (covered < total) || (older.toBool() && edges.size() != 100)) {
      return QStringLiteral("review.replyHistory");
    }
    for(auto i = fresh; i > 0; --i) {
      const auto note = object(edges.at(i - 1).toObject(), "node");
      if(!search.include(note, viewer, anchor, body)) {
        return QStringLiteral("review.replyHistory");
      }
      if(search.complete) {
        return {};
      }
    }
    if(!older.toBool()) {
      return QStringLiteral("review.replyHistory");
    }
    if(++pages >= 10) {
      return QStringLiteral("review.replyLimit");
    }
    const auto cursor = text(edges.at(1).toObject(), "cursor");
    if(cursor.isEmpty() || cursor == before || cursor.size() > 4096) {
      return QStringLiteral("review.replyHistory");
    }
    before = cursor;
    boundary = edges.first().toObject();
    return {};
  }
};

bool versionMatches(const QJsonObject& version, const QJsonObject& request) {
  // A general comment from the task composer has no diff coordinates.
  // Validate the open request and the reviewed head, just like a comment
  // from the files view. A line or a decision always needs the full base.
  if(text(request, "action") == QLatin1String("comment") && !request.contains(QStringLiteral("base"))) {
    return !text(request, "head").isEmpty() && text(version, "head") == text(request, "head") &&
           (text(request, "target").isEmpty() || text(request, "target") == text(version, "target"));
  }
  return !text(request, "head").isEmpty() && text(version, "head") == text(request, "head") &&
         text(version, "base") == text(request, "base") && text(version, "start") == text(request, "start") &&
         text(version, "target") == text(request, "target");
}

}  // namespace

void RestIssueProvider::reviewVersion(const ExternalTask& review, const JsonResult& done) {
  const bool lab = id() == QLatin1String("gitlab");
  forgeRequest(
      reviewPath(review), "GET", {}, heap::net::features::mrThreads(), [lab, review, done](const QJsonValue& answer, const QString& error) {
        const auto o = answer.toObject();
        const auto refs = object(o, "diff_refs");
        const auto head = lab ? text(o, "sha") : text(object(o, "head"), "sha");
        const auto start = lab ? text(refs, "start_sha") : QString();
        const auto base = lab ? text(refs, "base_sha") : text(object(o, "base"), "sha");
        const auto target = lab ? text(o, "target_branch") : text(object(o, "base"), "ref");
        const auto number = numberOf(o.value(lab ? QStringLiteral("iid") : QStringLiteral("number")));
        const auto expected = lab ? review.externalId.mid(1) : review.externalId;
        const auto state = text(o, "state");
        const auto url = text(o, lab ? "web_url" : "html_url");
        if(!error.isEmpty() || head.isEmpty() || number != expected ||
           (state != QLatin1String("opened") && state != QLatin1String("open")) || (!url.isEmpty() && QUrl(url) != QUrl(review.url)) ||
           (lab && !refs.isEmpty() && text(refs, "head_sha") != head)) {
          done({}, error.isEmpty() ? mismatch() : error);
          return;
        }
        done(QJsonObject{{QStringLiteral("head"), head},
                         {QStringLiteral("base"), base},
                         {QStringLiteral("start"), start},
                         {QStringLiteral("target"), target}},
             {});
      });
}

// Read the head around the file list. A list from an intermediate version is
// never displayed with the original SHA or used to address an inline reply.
void RestIssueProvider::reviewPage(const ExternalTask& review, int page, const JsonResult& done) {
  if(!matchesReview(review) || page < 1) {
    done({}, mismatch());
    return;
  }
  reviewVersion(review, [this, review, page, done](const QJsonValue& version, const QString& error) {
    if(!error.isEmpty()) {
      done({}, error);
      return;
    }
    const bool lab = id() == QLatin1String("gitlab");
    const auto path = reviewPath(review) + (lab ? QStringLiteral("/diffs") : QStringLiteral("/files")) +
                      QStringLiteral("?per_page=50&page=") + QString::number(page);
    forgeRequest(path,
                 "GET",
                 {},
                 heap::net::features::mrThreads(),
                 [this, review, page, lab, version, done](const QJsonValue& value, const QString& failure) {
                   if(!failure.isEmpty() || !value.isArray()) {
                     done({}, failure.isEmpty() ? QStringLiteral("review.noDiff") : failure);
                     return;
                   }
                   const auto list = value.toArray();
                   QJsonArray files;
                   for(const auto& item : list) {
                     const auto f = item.toObject();
                     const auto name = text(f, lab ? "new_path" : "filename");
                     if(name.isEmpty()) {
                       done({}, QStringLiteral("review.noDiff"));
                       return;
                     }
                     const auto oldName = text(f, lab ? "old_path" : "previous_filename");
                     files.append(QJsonObject{{QStringLiteral("path"), name},
                                              {QStringLiteral("oldPath"), oldName.isEmpty() ? name : oldName},
                                              {QStringLiteral("patch"), text(f, lab ? "diff" : "patch")}});
                   }
                   reviewVersion(review, [done, version, files, page](const QJsonValue& after, const QString& lastError) {
                     if(!lastError.isEmpty() || after != version) {
                       done({}, lastError.isEmpty() ? mismatch() : lastError);
                       return;
                     }
                     auto result = version.toObject();
                     result.insert(QStringLiteral("files"), files);
                     result.insert(QStringLiteral("next"), files.size() == 50);
                     result.insert(QStringLiteral("page"), page);
                     done(result, {});
                   });
                 });
  });
}

void RestIssueProvider::reviewHistory(
    const ExternalTask& review, const QString& thread, const QString& last, const QString& before, const JsonResult& done) {
  if(id() != QLatin1String("github") || !matchesReview(review) || thread.isEmpty() || last.toULongLong() == 0 || before.isEmpty() ||
     text(review.details, "headSha").isEmpty()) {
    done({}, mismatch());
    return;
  }
  const bool general = thread == QLatin1String("conversation");
  QJsonObject vars{{QStringLiteral("before"), before}};
  QString query;
  if(general) {
    vars.insert(QStringLiteral("owner"), review.project.section(QChar('/'), 0, 0));
    vars.insert(QStringLiteral("repo"), review.project.section(QChar('/'), 1, 1));
    vars.insert(QStringLiteral("number"), review.externalId.toInt());
    query = QStringLiteral(
        "query($before:String!,$owner:String!,$repo:String!,$number:Int!){repository(owner:$owner,name:$repo){"
        "pullRequest(number:$number){url headRefOid ");
  } else {
    vars.insert(QStringLiteral("id"), thread);
    query = QStringLiteral("query($before:String!,$id:ID!){node(id:$id){... on PullRequestReviewThread{id pullRequest{url headRefOid} ");
  }
  query += QStringLiteral(
      "last:comments(last:1){nodes{databaseId:fullDatabaseId}} "
      "comments(last:50,before:$before){pageInfo{startCursor hasPreviousPage} "
      "nodes{databaseId:fullDatabaseId author{login} body createdAt}}}}}");
  forgeRequest(QStringLiteral("/graphql"),
               "POST",
               {{QStringLiteral("query"), query}, {QStringLiteral("variables"), vars}},
               heap::net::features::mrThreads(),
               [general, review, thread, last, before, done](const QJsonValue& value, const QString& error) {
                 const auto data = object(value.toObject(), "data");
                 const auto node = general ? object(object(data, "repository"), "pullRequest") : object(data, "node");
                 const auto pr = general ? node : object(node, "pullRequest");
                 const auto tail = object(node, "last").value(QStringLiteral("nodes")).toArray();
                 const auto comments = object(node, "comments");
                 const auto page = object(comments, "pageInfo");
                 const auto older = page.value(QStringLiteral("hasPreviousPage")).toBool();
                 const auto cursor = older ? text(page, "startCursor") : QString();
                 const auto items = comments.value(QStringLiteral("nodes")).toArray();
                 if(!error.isEmpty() || (!general && text(node, "id") != thread) ||
                    !value.toObject().value(QStringLiteral("errors")).toArray().isEmpty() || text(pr, "url") != review.url ||
                    text(pr, "headRefOid") != text(review.details, "headSha") || tail.isEmpty() ||
                    numberOf(tail.last().toObject().value(QStringLiteral("databaseId"))) != last || items.isEmpty() || page.isEmpty() ||
                    (older && (cursor.isEmpty() || cursor == before))) {
                   done({}, error.isEmpty() ? mismatch() : error);
                   return;
                 }
                 QJsonArray notes;
                 for(const auto& item : items) {
                   const auto note = item.toObject();
                   const auto id = numberOf(note.value(QStringLiteral("databaseId")));
                   if(id.toULongLong() == 0 || id == last) {
                     done({}, mismatch());
                     return;
                   }
                   notes.append(QJsonObject{{QStringLiteral("id"), id},
                                            {QStringLiteral("author"), text(object(note, "author"), "login")},
                                            {QStringLiteral("at"), text(note, "createdAt")},
                                            {QStringLiteral("body"), text(note, "body")}});
                 }
                 done(QJsonObject{{QStringLiteral("notes"), notes}, {QStringLiteral("before"), cursor}}, {});
               });
}

// The discussion is looked up on the selected request, never by its last
// author's name or by a thread number on its own.
void RestIssueProvider::reviewThread(const ExternalTask& review, const QString& thread, const JsonResult& done) {
  const bool lab = id() == QLatin1String("gitlab");
  if(lab) {
    forgeRequest(reviewPath(review) + QStringLiteral("/discussions/") + thread,
                 "GET",
                 {},
                 heap::net::features::mrThreads(),
                 [done, thread](const QJsonValue& result, const QString& error) {
                   const auto discussion = result.toObject();
                   const auto notes = discussion.value(QStringLiteral("notes")).toArray();
                   if(!error.isEmpty() || text(discussion, "id") != thread || notes.isEmpty()) {
                     done({}, error.isEmpty() ? mismatch() : error);
                     return;
                   }
                   bool canResolve = false;
                   bool resolvable = false;
                   for(const auto& value : notes) {
                     const auto note = value.toObject();
                     resolvable = resolvable || note.value(QStringLiteral("resolvable")).toBool();
                     if(note.value(QStringLiteral("resolvable")).toBool() && !note.value(QStringLiteral("resolved")).toBool()) {
                       canResolve = true;
                     }
                   }
                   done(QJsonObject{{QStringLiteral("last"), numberOf(notes.last().toObject().value(QStringLiteral("id")))},
                                    {QStringLiteral("canReply"),
                                     !discussion.value(QStringLiteral("individual_note")).toBool() && (!resolvable || canResolve)},
                                    {QStringLiteral("canResolve"), canResolve}},
                        {});
                 });
    return;
  }
  // GitHub's REST reply endpoint needs the root comment's databaseId.
  // Its GraphQL thread id, the PR URL and the current head bind it to a PR.
  const QJsonObject query{
      {QStringLiteral("query"),
       QStringLiteral("query($id:ID!){node(id:$id){... on PullRequestReviewThread{id isResolved viewerCanResolve viewerCanReply "
                      "first:comments(first:1){nodes{databaseId:fullDatabaseId pullRequest{url headRefOid}}} "
                      "last:comments(last:1){nodes{databaseId:fullDatabaseId}}}}}")},
      {QStringLiteral("variables"), QJsonObject{{QStringLiteral("id"), thread}}}};
  forgeRequest(QStringLiteral("/graphql"),
               "POST",
               query,
               heap::net::features::mrThreads(),
               [done, review, thread](const QJsonValue& result, const QString& failure) {
                 const auto node = object(object(result.toObject(), "data"), "node");
                 const auto first = object(node, "first").value(QStringLiteral("nodes")).toArray();
                 const auto last = object(node, "last").value(QStringLiteral("nodes")).toArray();
                 const auto pr = first.isEmpty() ? QJsonObject{} : object(first.first().toObject(), "pullRequest");
                 if(!failure.isEmpty() || text(node, "id") != thread ||
                    !result.toObject().value(QStringLiteral("errors")).toArray().isEmpty() || last.isEmpty() ||
                    text(pr, "url") != review.url || text(pr, "headRefOid") != text(review.details, "headSha") ||
                    node.value(QStringLiteral("isResolved")).toBool()) {
                   done({}, failure.isEmpty() ? mismatch() : failure);
                   return;
                 }
                 done(QJsonObject{{QStringLiteral("first"), numberOf(first.first().toObject().value(QStringLiteral("databaseId")))},
                                  {QStringLiteral("last"), numberOf(last.last().toObject().value(QStringLiteral("databaseId")))},
                                  {QStringLiteral("canReply"), node.value(QStringLiteral("viewerCanReply")).toBool()},
                                  {QStringLiteral("canResolve"), node.value(QStringLiteral("viewerCanResolve")).toBool()}},
                      {});
               });
}

// A reply POST can succeed just before we lose the VPN or leave the
// profile. Only my own reply *after* the note I answered counts. A missing
// anchor or a partial response does not establish that it is safe to retry.
void RestIssueProvider::checkReviewReply(
    const ExternalTask& review, const QString& thread, const QJsonObject& attempt, const Current& stillCurrent, const JsonResult& done) {
  const auto anchor = text(attempt, "last");
  const auto body = text(attempt, "body").replace(QStringLiteral("\r\n"), QStringLiteral("\n")).trimmed();
  static const QRegularExpression threadId(QStringLiteral("^[a-zA-Z0-9_=-]+$"));
  if(!matchesReview(review) || !stillCurrent || !stillCurrent() || !threadId.match(thread).hasMatch() || anchor.isEmpty() ||
     body.isEmpty()) {
    done({}, mismatch());
    return;
  }
  const auto inspect = [anchor, body, stillCurrent, done](const QString& me, const QJsonArray& notes) {
    if(!stillCurrent() || me.isEmpty()) {
      done({}, mismatch());
      return;
    }
    ReplySearch search;
    for(auto i = notes.size(); i > 0; --i) {
      if(!search.include(notes.at(i - 1).toObject(), me, anchor, body)) {
        break;
      }
      if(search.complete) {
        done(search.result(), {});
        return;
      }
    }
    done({}, QStringLiteral("review.replyHistory"));
  };
  const auto feature = heap::net::features::mrThreads();
  if(id() == QLatin1String("gitlab")) {
    const auto path = reviewPath(review) + QStringLiteral("/discussions/") + thread;
    forgeRequest(m_desc.selfUserPath,
                 "GET",
                 {},
                 feature,
                 [this, path, thread, feature, stillCurrent, inspect, done](const QJsonValue& user, const QString& error) {
                   const auto me = numberOf(user.toObject().value("id"));
                   if(!error.isEmpty() || me.isEmpty() || !stillCurrent()) {
                     done({}, error.isEmpty() ? mismatch() : error);
                     return;
                   }
                   forgeRequest(path, "GET", {}, feature, [thread, me, inspect, done](const QJsonValue& response, const QString& failure) {
                     const auto discussion = response.toObject();
                     if(!failure.isEmpty() || text(discussion, "id") != thread) {
                       done({}, failure.isEmpty() ? mismatch() : failure);
                       return;
                     }
                     inspect(me, discussion.value("notes").toArray());
                   });
                 });
    return;
  }
  const auto pages = std::make_shared<ReplyPages>();
  const auto fetch = [this, review, thread, anchor, body, stillCurrent, done, feature, pages](auto next) -> void {
    if(!stillCurrent() || !matchesReview(review)) {
      done({}, mismatch());
      return;
    }
    static const QString query = QStringLiteral(
        "query($id:ID!,$before:String){viewer{id} node(id:$id){... on PullRequestReviewThread{id pullRequest{url headRefOid} "
        "last:comments(last:1){nodes{...note}} comments(last:100,before:$before){totalCount pageInfo{hasPreviousPage} "
        "edges{cursor node{...note}}}}}} "
        "fragment note on PullRequestReviewComment{id:fullDatabaseId author{... on User{id} ... on Bot{id}} body updatedAt}");
    QJsonObject variables{{"id", thread}};
    if(!pages->before.isEmpty()) {
      variables.insert("before", pages->before);
    }
    forgeRequest("/graphql",
                 "POST",
                 {{"query", query}, {"variables", variables}},
                 feature,
                 [review, thread, anchor, body, stillCurrent, done, pages, next](const QJsonValue& result, const QString& failure) {
                   const auto data = object(result.toObject(), "data");
                   const auto node = object(data, "node");
                   const auto pr = object(node, "pullRequest");
                   if(!failure.isEmpty() || !result.toObject().value("errors").toArray().isEmpty()) {
                     done({}, QStringLiteral("review.replyPage"));
                     return;
                   }
                   if(!stillCurrent() || text(node, "id") != thread || text(pr, "url") != review.url ||
                      text(pr, "headRefOid") != text(review.details, "headSha")) {
                     done({}, mismatch());
                     return;
                   }
                   const auto error = pages->append(data, anchor, body);
                   if(!error.isEmpty()) {
                     done({}, error);
                   } else if(pages->search.complete) {
                     done(pages->search.result(), {});
                   } else {
                     next(next);
                   }
                 });
  };
  fetch(fetch);
}

void RestIssueProvider::submitReview(
    const ExternalTask& review, const QJsonObject& draft, const Current& stillCurrent, const JsonResult& done, const Current& beforeWrite) {
  const bool lab = id() == QLatin1String("gitlab");
  const auto action = text(draft, "action");
  const auto thread = text(draft, "thread");
  const auto body = text(draft, "body").trimmed();
  const bool reply = action == QLatin1String("reply");
  const bool comment = action == QLatin1String("comment");
  const bool resolve = action == QLatin1String("resolve");
  const bool line = action == QLatin1String("line");
  const bool approve = action == QLatin1String("approve");
  const bool request = !lab && action == QLatin1String("requestChanges");
  const auto right = reply || line || comment ? QStringLiteral("writeComments") : QStringLiteral("writeReviews");
  static const QRegularExpression threadId(QStringLiteral("^[a-zA-Z0-9_=-]+$"));
  if(!matchesReview(review) || !stillCurrent || !stillCurrent() || !m_cfg.value(right).toBool() ||
     (!reply && !line && !resolve && !approve && !request && !comment) || (lab && approve && !body.isEmpty()) ||
     (body.isEmpty() && (reply || line || request || comment)) || ((reply || resolve) && !threadId.match(thread).hasMatch()) ||
     text(review.details, "headSha").isEmpty() || text(review.details, "headSha") != text(draft, "head")) {
    done({}, mismatch());
    return;
  }
  const auto write =
      [this, lab, review, draft, right, thread, body, reply, resolve, line, approve, comment, stillCurrent, done, beforeWrite](
          const QJsonValue& conversation, const QString& error) {
        const auto info = conversation.toObject();
        const auto head = text(draft, "head");
        if(!error.isEmpty() || !stillCurrent() || retired() || !m_cfg.value(right).toBool() ||
           ((reply || resolve) && (text(info, "last").isEmpty() || text(info, "last") != text(draft, "last"))) ||
           (reply && !info.value(QStringLiteral("canReply")).toBool()) || (resolve && !info.value(QStringLiteral("canResolve")).toBool())) {
          done({}, error.isEmpty() ? mismatch() : error);
          return;
        }
        QString path = reviewPath(review);
        QByteArray method = "POST";
        QJsonObject payload;
        if(comment) {
          path = lab ? path + QStringLiteral("/notes")
                     : repositoryPath(review.project) + QStringLiteral("/issues/") + review.externalId + QStringLiteral("/comments");
          payload.insert(QStringLiteral("body"), body);
        } else if(resolve) {
          if(lab) {
            path += QStringLiteral("/discussions/") + thread;
            method = "PUT";
            payload.insert(QStringLiteral("resolved"), true);
          } else {
            path = QStringLiteral("/graphql");
            payload.insert(QStringLiteral("query"),
                           QStringLiteral("mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{id isResolved}}}"));
            payload.insert(QStringLiteral("variables"), QJsonObject{{QStringLiteral("id"), thread}});
          }
        } else if(reply) {
          if(lab) {
            path += QStringLiteral("/discussions/") + thread + QStringLiteral("/notes");
          } else {
            const auto first = text(info, "first");
            if(first.toULongLong() == 0) {
              done({}, mismatch());
              return;
            }
            path += QStringLiteral("/comments/") + first + QStringLiteral("/replies");
          }
          payload.insert(QStringLiteral("body"), body);
        } else if(line) {
          const auto file = text(draft, "path");
          const auto oldPath = text(draft, "oldPath");
          const auto side = text(draft, "side");
          const int number = draft.value(QStringLiteral("line")).toInt();
          if(file.isEmpty() || oldPath.isEmpty() || number <= 0 || (side != QLatin1String("LEFT") && side != QLatin1String("RIGHT")) ||
             (lab && (text(draft, "base").isEmpty() || text(draft, "start").isEmpty()))) {
            done({}, mismatch());
            return;
          }
          payload.insert(QStringLiteral("body"), body);
          if(lab) {
            path += QStringLiteral("/discussions");
            QJsonObject position{{QStringLiteral("position_type"), QStringLiteral("text")},
                                 {QStringLiteral("base_sha"), text(draft, "base")},
                                 {QStringLiteral("head_sha"), head},
                                 {QStringLiteral("start_sha"), text(draft, "start")},
                                 {QStringLiteral("old_path"), oldPath},
                                 {QStringLiteral("new_path"), file}};
            position.insert(side == QLatin1String("LEFT") ? QStringLiteral("old_line") : QStringLiteral("new_line"), number);
            payload.insert(QStringLiteral("position"), position);
          } else {
            path += QStringLiteral("/comments");
            payload.insert(QStringLiteral("commit_id"), head);
            payload.insert(QStringLiteral("path"), file);
            payload.insert(QStringLiteral("side"), side);
            payload.insert(QStringLiteral("line"), number);
          }
        } else if(lab) {
          path += QStringLiteral("/approve");
          payload.insert(QStringLiteral("sha"), head);
        } else {
          path += QStringLiteral("/reviews");
          payload.insert(QStringLiteral("commit_id"), head);
          payload.insert(QStringLiteral("event"), approve ? QStringLiteral("APPROVE") : QStringLiteral("REQUEST_CHANGES"));
          if(!body.isEmpty()) {
            payload.insert(QStringLiteral("body"), body);
          }
        }
        if(beforeWrite && !beforeWrite()) {
          done({}, mismatch());
          return;
        }
        forgeRequest(path,
                     method,
                     payload,
                     heap::net::features::edit(id()),
                     [lab, thread, resolve, reply, comment, line, approve, head, body, draft, done, review, info](
                         const QJsonValue& response, const QString& failure) {
                       if(!failure.isEmpty()) {
                         done({}, failure);
                         return;
                       }
                       const auto result = response.toObject();
                       const auto notes = result.value(QStringLiteral("notes")).toArray();
                       bool confirmed = false;
                       if(resolve) {
                         if(lab) {
                           bool any = false;
                           bool pending = false;
                           for(const auto& value : notes) {
                             const auto note = value.toObject();
                             if(note.value(QStringLiteral("resolvable")).toBool()) {
                               any = true;
                               pending = pending || !note.value(QStringLiteral("resolved")).toBool();
                             }
                           }
                           confirmed = text(result, "id") == thread && any && !pending;
                         } else {
                           const auto checked = object(object(object(result, "data"), "resolveReviewThread"), "thread");
                           confirmed = text(checked, "id") == thread && checked.value(QStringLiteral("isResolved")).toBool() &&
                                       result.value(QStringLiteral("errors")).toArray().isEmpty();
                         }
                       } else if(reply || comment) {
                         confirmed = successfulId(result) && text(result, "body").trimmed() == body;
                         if(reply && !lab) {
                           confirmed = confirmed && numberOf(result.value(QStringLiteral("in_reply_to_id"))) == text(info, "first");
                         }
                       } else if(line) {
                         if(lab && !notes.isEmpty()) {
                           const auto pos = object(notes.first().toObject(), "position");
                           confirmed = !text(result, "id").isEmpty() && text(notes.first().toObject(), "body").trimmed() == body &&
                                       text(pos, "head_sha") == head && text(pos, "new_path") == text(draft, "path") &&
                                       pos.value(text(draft, "side") == QLatin1String("LEFT")
                                                     ? QStringLiteral("old_line")
                                                     : QStringLiteral("new_line")) == draft.value(QStringLiteral("line"));
                         } else if(!lab) {
                           confirmed = successfulId(result) && text(result, "body").trimmed() == body &&
                                       text(result, "side") == text(draft, "side") && text(result, "commit_id") == head &&
                                       text(result, "path") == text(draft, "path") &&
                                       result.value(QStringLiteral("line")) == draft.value(QStringLiteral("line"));
                         }
                       } else if(lab) {
                         confirmed = successfulId(result) && numberOf(result.value(QStringLiteral("iid"))) == review.externalId.mid(1) &&
                                     !result.value(QStringLiteral("approved_by")).toArray().isEmpty();
                       } else {
                         confirmed = successfulId(result) && text(result, "commit_id") == head &&
                                     text(result, "state") == (approve ? QStringLiteral("APPROVED") : QStringLiteral("CHANGES_REQUESTED"));
                       }
                       done(result, confirmed ? QString() : unknown());
                     });
      };
  reviewVersion(review,
                [this, review, draft, thread, reply, resolve, stillCurrent, write, done](const QJsonValue& version, const QString& error) {
                  if(!error.isEmpty() || !stillCurrent() || !versionMatches(version.toObject(), draft)) {
                    done({}, error.isEmpty() ? mismatch() : error);
                    return;
                  }
                  if(reply || resolve) {
                    reviewThread(review, thread, write);
                  } else {
                    write({}, {});
                  }
                });
}

}  // namespace heap::integrations
