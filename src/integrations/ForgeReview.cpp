#include "integrations/RestIssueProvider.h"
#include "integrations/ReviewThreadState.h"
#include "integrations/TrackerFields.h"
#include "net/FeatureGate.h"

#include <QFutureWatcher>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QPromise>
#include <QRegularExpression>
#include <QSet>
#include <QStringView>
#include <QThreadPool>
#include <QUrl>
#include <QUrlQuery>

#include <algorithm>
#include <memory>

namespace heap::integrations {
namespace {

QString numberOf(const QJsonValue& value) {
  return value.toVariant().toString();
}

QString reviewNumber(const ExternalTask& review) {
  const auto& id = review.externalId;
  return id.startsWith(QChar('!')) ? id.mid(1) : id;
}

QString text(const QJsonObject& o, const char* field) {
  return o.value(QLatin1String(field)).toString();
}

QJsonObject object(const QJsonObject& o, const char* field) {
  return o.value(QLatin1String(field)).toObject();
}

bool sameThreadTail(const QJsonObject& current, const QJsonObject& request) {
  return text(current, "last").toULongLong() > 0 && text(current, "last") == text(request, "last") &&
         (text(request, "lastStamp").isEmpty() || text(current, "lastStamp") == text(request, "lastStamp"));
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

bool matchesOptionalId(const QJsonObject& result, const char* field, const QString& expected) {
  const auto name = QLatin1String(field);
  return expected.isEmpty() || !result.contains(name) || numberOf(result.value(name)) == expected;
}

bool confirmsApproval(const QJsonObject& result, const ExternalTask& review, const QJsonObject& info) {
  if(!successfulId(result) || numberOf(result.value("iid")) != reviewNumber(review) ||
     !matchesOptionalId(result, "id", text(info, "reviewId")) || !matchesOptionalId(result, "project_id", text(info, "projectId")) ||
     (result.contains("sha") && text(result, "sha") != text(review.details, "headSha")) ||
     (result.contains("web_url") && QUrl(text(result, "web_url")) != QUrl(review.url))) {
    return false;
  }
  // The list can already contain other approvers. Prefer the numeric
  // identity. Older instances can omit it, but must return the same login.
  const auto viewer = text(info, "viewer");
  const auto login = text(info, "login");
  const auto people = result.value("approved_by").toArray();
  return std::any_of(people.cbegin(), people.cend(), [&](const QJsonValue& item) {
    const auto user = object(item.toObject(), "user");
    const auto id = numberOf(user.value("id"));
    if(!viewer.isEmpty() && !id.isEmpty()) {
      return viewer == id;
    }
    return !login.isEmpty() && login.compare(text(user, "username"), Qt::CaseInsensitive) == 0;
  });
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

// File totals can change while a forge computes a diff, even for an
// unchanged head. Keep them out of the identity used to approve or reply.
QJsonObject reviewIdentity(const ExternalTask& review, bool lab, const QJsonObject& o) {
  const auto refs = object(o, "diff_refs");
  const auto head = lab ? text(o, "sha") : text(object(o, "head"), "sha");
  const auto start = lab ? text(refs, "start_sha") : QString();
  const auto base = lab ? text(refs, "base_sha") : text(object(o, "base"), "sha");
  const auto target = lab ? text(o, "target_branch") : text(object(o, "base"), "ref");
  const auto number = numberOf(o.value(lab ? QStringLiteral("iid") : QStringLiteral("number")));
  const auto expected = reviewNumber(review);
  const auto state = text(o, "state");
  const auto url = text(o, lab ? "web_url" : "html_url");
  if(head.isEmpty() || number != expected || (state != QLatin1String("opened") && state != QLatin1String("open")) ||
     (!url.isEmpty() && QUrl(url) != QUrl(review.url)) || (lab && !refs.isEmpty() && text(refs, "head_sha") != head)) {
    return {};
  }
  return {
      {QStringLiteral("head"), head}, {QStringLiteral("base"), base}, {QStringLiteral("start"), start}, {QStringLiteral("target"), target}};
}

// A forge can stop in the middle of a hunk without setting a flag. Check
// each advertised pair of line counts, plus GitHub's file totals when
// present. This scan runs on the same worker as JSON decoding.
bool shortPatch(const QString& patch, int added = -1, int removed = -1) {
  if(patch.isEmpty()) {
    return false;
  }
  static const QRegularExpression header(QStringLiteral(R"(^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@)"));
  const QStringView source(patch);
  int plus = 0;
  int minus = 0;
  int left = 0;
  int right = 0;
  bool hunk = false;
  for(qsizetype pos = 0; pos < source.size();) {
    const auto next = source.indexOf(u'\n', pos);
    auto line = source.mid(pos, next < 0 ? -1 : next - pos);
    if(line.endsWith(u'\r')) {
      line.chop(1);
    }
    if(line.startsWith(u"@@ ")) {
      const auto match = header.matchView(line);
      if(left || right || !match.hasMatch()) {
        return true;
      }
      hunk = true;
      left = match.capturedStart(1) < 0 ? 1 : match.capturedView(1).toInt();
      right = match.capturedStart(2) < 0 ? 1 : match.capturedView(2).toInt();
    } else if(hunk) {
      if(line.startsWith(u'+')) {
        ++plus;
        --right;
      } else if(line.startsWith(u'-')) {
        ++minus;
        --left;
      } else if(line.startsWith(u' ') || (line.isEmpty() && (left || right))) {
        --left;
        --right;
      } else if(!line.isEmpty() && !line.startsWith(u'\\')) {
        return true;
      }
      if(left < 0 || right < 0) {
        return true;
      }
    }
    if(next < 0) {
      break;
    }
    pos = next + 1;
  }
  return !hunk || left || right || (added >= 0 && added != plus) || (removed >= 0 && removed != minus);
}

QJsonObject reviewFile(const QJsonObject& f, bool lab) {
  const auto name = text(f, lab ? "new_path" : "filename");
  const auto oldName = text(f, lab ? "old_path" : "previous_filename");
  const auto patch = text(f, lab ? "diff" : "patch");
  const int added = f.value("additions").toInt(-1);
  const int removed = f.value("deletions").toInt(-1);
  QString reason;
  if(patch.isEmpty()) {
    // Older GitLab instances omit both flags. An absent patch is not
    // evidence of an empty diff or of a binary file.
    if(lab && f.value("too_large").toBool()) {
      reason = QStringLiteral("tooLarge");
    } else if(lab && f.value("collapsed").toBool()) {
      reason = QStringLiteral("collapsed");
    } else if(!oldName.isEmpty() && oldName != name && added <= 0 && removed <= 0 &&
              (lab ? f.value("renamed_file").toBool() : text(f, "status") == QLatin1String("renamed"))) {
      reason = QStringLiteral("renamed");
    } else if(lab && !f.value("new_file").toBool() && !f.value("deleted_file").toBool() && !text(f, "a_mode").isEmpty() &&
              !text(f, "b_mode").isEmpty() && text(f, "a_mode") != text(f, "b_mode")) {
      reason = QStringLiteral("mode");
    } else {
      reason = QStringLiteral("unavailable");
    }
  }
  QJsonObject result{{QStringLiteral("path"), name},
                     {QStringLiteral("oldPath"), oldName.isEmpty() ? name : oldName},
                     {QStringLiteral("patch"), patch},
                     {QStringLiteral("reason"), reason},
                     {QStringLiteral("generated"), f.value("generated_file").toBool()}};
  if(added >= 0) {
    result.insert(QStringLiteral("added"), added);
  }
  if(removed >= 0) {
    result.insert(QStringLiteral("removed"), removed);
  }
  result["partial"] = reason == QLatin1String("tooLarge") || reason == QLatin1String("collapsed") ||
                      reason == QLatin1String("unavailable") || f.value("truncated").toBool() || f.value("too_large").toBool() ||
                      shortPatch(patch, added, removed);
  return result;
}

constexpr int reviewPageSize = 50;

}  // namespace

QJsonArray RestIssueProvider::reviewFiles(const QJsonArray& rows, bool lab, QString& error) {
  QJsonArray files;
  QSet<QString> paths;
  for(const auto& item : rows) {
    const auto file = reviewFile(item.toObject(), lab);
    const auto name = text(file, "path");
    if(name.isEmpty() || paths.contains(name)) {
      error = name.isEmpty() ? QStringLiteral("review.noDiff") : mismatch();
      return {};
    }
    paths.insert(name);
    files.append(file);
  }
  return files;
}

RestIssueProvider::ReviewHeaders RestIssueProvider::reviewHeaders(const QNetworkReply& reply) {
  ReviewHeaders headers;
  for(const auto* name : {"X-Next-Page", "Link", "X-Page", "X-Per-Page", "X-Total", "X-Total-Pages"}) {
    if(reply.hasRawHeader(name)) {
      headers.insert(name, reply.rawHeader(name));
    }
  }
  return headers;
}

// Inspect pagination hints only. Every next request is constructed from the
// validated review and a page number, never a URL supplied in a Link header.
QJsonObject RestIssueProvider::reviewPagination(
    const ReviewHeaders& headers, bool lab, int page, int count, const QString& reported, int limit, bool inferNext) {
  const auto next = headers.value("X-Next-Page").trimmed();
  const auto link = headers.value("Link");
  const auto nextLink = nextLinkFromHeader(link);
  const auto linkPage = QUrlQuery(QUrl(nextLink)).queryItemValue(QStringLiteral("page"));
  const auto step = qint64{page} + 1;
  if((headers.contains("X-Page") && headers.value("X-Page").toInt() != page) || (!next.isEmpty() && next.toLongLong() != step) ||
     (!linkPage.isEmpty() && linkPage.toLongLong() != step)) {
    return {};
  }
  const int advertised = headers.value("X-Per-Page").toInt();
  const int perPage = advertised > 0 && advertised <= 100 ? advertised : reviewPageSize;
  const qint64 covered = qint64{page - 1} * perPage + count;
  bool hasTotal = false;
  const int available = headers.value("X-Total").toInt(&hasTotal);
  const int pages = headers.value("X-Total-Pages").toInt();
  const bool capped = lab && reported == QLatin1String("1000+");
  bool exact = false;
  int total = reported.toInt(&exact);
  if(!exact || total < covered) {
    total = hasTotal && available >= covered && !capped ? available : -1;
  }
  bool more = !next.isEmpty() || !nextLink.isEmpty();
  if(!more && !headers.contains("X-Next-Page") && link.isEmpty()) {
    if(pages > 0) {
      more = page < pages;
    } else if(hasTotal && available >= covered) {
      more = covered < available;
    } else {
      more = inferNext && count == perPage && (total < 0 || covered < total);
    }
  }
  const bool atLimit = !lab && covered >= limit;
  more = more && count > 0 && !atLimit;
  const bool limited = (!lab && total > limit) || (hasTotal && available >= covered && total > available) ||
                       (!more && (covered < total || (capped && covered <= 1000) || (atLimit && total < 0)));
  QJsonObject result{{"page", page}, {"perPage", perPage}, {"next", more}, {"limited", limited}};
  if(total >= 0) {
    result.insert(QStringLiteral("totalFiles"), total);
  }
  return result;
}

void RestIssueProvider::reviewMetadata(const ExternalTask& review, const ReviewMetadata& done) {
  const bool lab = id() == QLatin1String("gitlab");
  forgeRequest(
      reviewPath(review), "GET", {}, heap::net::features::mrThreads(), [lab, review, done](const QJsonValue& answer, const QString& error) {
        const auto version = reviewIdentity(review, lab, answer.toObject());
        if(!error.isEmpty() || version.isEmpty()) {
          done({}, {}, error.isEmpty() ? mismatch() : error);
          return;
        }
        done(version, answer.toObject(), {});
      });
}

void RestIssueProvider::reviewVersion(const ExternalTask& review, const JsonResult& done) {
  reviewMetadata(review, [done](const QJsonObject& version, const QJsonObject&, const QString& error) {
    done(version, error);
  });
}

namespace {

constexpr qint64 rawReviewBudget = 8LL * 1024 * 1024;

struct ExpandedFile {
  QString patch;
  QString error;
};

// GitLab v4 returns the whole MR. Parse it off the GUI thread and bring
// only the exact file back. Do not retain the MR description or other code.
ExpandedFile expandedFile(const QByteArray& raw, const ExternalTask& review, const QJsonObject& version, const QJsonObject& file) {
  const auto response = QJsonDocument::fromJson(raw).object();
  const auto changes = response.value("changes");
  if(!changes.isArray() || response.value("overflow").toBool()) {
    return {{}, QStringLiteral("review.fileUnavailable")};
  }
  if(text(response, "web_url").isEmpty() || reviewIdentity(review, true, response) != version) {
    return {{}, mismatch()};
  }
  const auto path = text(file, "path");
  const auto source = text(file, "oldPath");
  bool found = false;
  QString patch;
  const auto entries = changes.toArray();
  for(const auto& item : entries) {
    const auto entry = item.toObject();
    if(text(entry, "new_path") != path) {
      continue;
    }
    if(found || text(entry, "old_path") != source) {
      return {{}, mismatch()};
    }
    found = true;
    if(!entry.value("too_large").toBool() && !entry.value("truncated").toBool()) {
      patch = text(entry, "diff");
    }
  }
  if(!patch.startsWith(QLatin1String("@@ ")) || shortPatch(patch)) {
    return {{}, QStringLiteral("review.fileUnavailable")};
  }
  return {patch, {}};
}

}  // namespace

void RestIssueProvider::collapsedReviewFile(
    const ExternalTask& review, int page, const QJsonObject& options, const Current& stillCurrent, const JsonResult& done) {
  const auto current = [this, review, stillCurrent, generation = m_configGeneration] {
    return !retired() && generation == m_configGeneration && matchesReview(review) && stillCurrent && stillCurrent() &&
           !heap::net::FeatureGate::instance().isPaused(heap::net::features::mrThreads());
  };
  if(id() != QLatin1String("gitlab") || !current() || page < 1 || text(options, "reason") != QLatin1String("collapsed") ||
     !options.value("patch").isString() || !text(options, "patch").isEmpty() || text(options, "path").isEmpty() ||
     text(options, "oldPath").isEmpty() || text(options, "head").isEmpty() || text(options, "head") != text(review.details, "headSha") ||
     text(options, "base").isEmpty() || text(options, "start").isEmpty() || text(options, "target").isEmpty()) {
    done({}, mismatch());
    return;
  }
  // The button is only a request. Verify the exact version, page and
  // collapsed state at the forge before making the more expensive read.
  reviewPage(review, page, [this, review, current, options, done](const QJsonValue& value, const QString& error) {
    const auto listing = value.toObject();
    if(!error.isEmpty() || !current() || !versionMatches(listing, options)) {
      done({}, error.isEmpty() ? mismatch() : error);
      return;
    }
    QJsonObject file;
    const auto files = listing.value("files").toArray();
    for(const auto& item : files) {
      const auto entry = item.toObject();
      if(text(entry, "path") == text(options, "path") && text(entry, "oldPath") == text(options, "oldPath")) {
        file = entry;
        break;
      }
    }
    if(text(file, "reason") != QLatin1String("collapsed") || !text(file, "patch").isEmpty()) {
      done({}, mismatch());
      return;
    }
    QJsonObject version;
    for(const auto* field : {"head", "base", "start", "target"}) {
      version.insert(QLatin1String(field), listing.value(QLatin1String(field)));
    }
    const auto receive = [this, review, current, version, file, done](const QByteArray& raw, const QString& failure, const QNetworkReply*) {
      if(!failure.isEmpty() || !current()) {
        done({}, failure.isEmpty() ? mismatch() : failure);
        return;
      }
      auto promise = std::make_shared<QPromise<ExpandedFile>>();
      auto* watcher = new QFutureWatcher<ExpandedFile>(this);
      connect(watcher, &QFutureWatcher<ExpandedFile>::finished, this, [this, watcher, current, version, file, review, done] {
        watcher->deleteLater();
        if(watcher->isCanceled() || !current()) {
          done({}, mismatch());
          return;
        }
        const auto result = watcher->result();
        if(!result.error.isEmpty()) {
          done({}, result.error);
          return;
        }
        reviewVersion(review, [version, file, result, done, current](const QJsonValue& after, const QString& lastError) {
          if(!lastError.isEmpty() || !current() || after.toObject() != version) {
            done({}, lastError.isEmpty() ? mismatch() : lastError);
            return;
          }
          auto opened = file;
          for(auto it = version.constBegin(); it != version.constEnd(); ++it) {
            opened.insert(it.key(), it.value());
          }
          opened.insert(QStringLiteral("patch"), result.patch);
          opened.insert(QStringLiteral("reason"), QString());
          opened.insert(QStringLiteral("partial"), false);
          done(opened, {});
        });
      });
      promise->start();
      watcher->setFuture(promise->future());
      QThreadPool::globalInstance()->start(
          [promise, raw, review, version, file] {
            promise->addResult(expandedFile(raw, review, version, file));
            promise->finish();
          },
          -1);
    };
    forgeBytes(reviewPath(review) + QStringLiteral("/changes?access_raw_diffs=true"),
               "GET",
               {},
               heap::net::features::mrThreads(),
               rawReviewBudget,
               receive);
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
      "nodes{databaseId:fullDatabaseId author{login avatarUrl(size:64) ... on User{name email}} body createdAt}}}}}");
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
                                            {QStringLiteral("displayName"), text(object(note, "author"), "name")},
                                            {QStringLiteral("email"), text(object(note, "author"), "email")},
                                            {QStringLiteral("avatar"), text(object(note, "author"), "avatarUrl")},
                                            {QStringLiteral("at"), text(note, "createdAt")},
                                            {QStringLiteral("body"), text(note, "body")}});
                 }
                 done(QJsonObject{{QStringLiteral("notes"), notes}, {QStringLiteral("before"), cursor}}, {});
               });
}

// The discussion is looked up on the selected request, never by its last
// author's name or by a thread number on its own.
void RestIssueProvider::reviewThread(const ExternalTask& review, const QString& thread, const JsonResult& done) {
  if(id() == QLatin1String("gitlab")) {
    forgeRequest(reviewPath(review) + QStringLiteral("/discussions/") + thread,
                 "GET",
                 {},
                 heap::net::features::mrThreads(),
                 [done, thread](const QJsonValue& result, const QString& error) {
                   const auto discussion = result.toObject();
                   const auto notes = discussion.value("notes").toArray();
                   if(!error.isEmpty() || text(discussion, "id") != thread || notes.isEmpty()) {
                     done({}, error.isEmpty() ? mismatch() : error);
                     return;
                   }
                   heap::review::threads::GitlabState state;
                   QJsonObject last;
                   for(const auto& row : notes) {
                     const auto note = row.toObject();
                     if(!note.value("system").toBool()) {
                       state.observe(note);
                       last = note;
                     }
                   }
                   const bool individual = discussion.value("individual_note").toBool();
                   done(QJsonObject{{"last", numberOf(last.value("id"))},
                                    {"lastStamp", heap::review::threads::stamp(text(last, "body"))},
                                    {"resolved", state.confirmedState()},
                                    {"canReply", !individual && (!state.any || state.canResolve())},
                                    {"canResolve", !individual && state.canResolve()},
                                    {"canReopen", !individual && state.canReopen()}},
                        {});
                 });
    return;
  }
  // GitHub's REST reply endpoint needs the root comment's databaseId.
  // Its GraphQL thread id, the PR URL and the current head bind it to a PR.
  const QJsonObject query{
      {QStringLiteral("query"),
       QStringLiteral(
           "query($id:ID!){node(id:$id){... on PullRequestReviewThread{id isResolved viewerCanResolve viewerCanUnresolve viewerCanReply "
           "first:comments(first:1){nodes{databaseId:fullDatabaseId pullRequest{url headRefOid}}} "
           "last:comments(last:1){nodes{databaseId:fullDatabaseId body}}}}}")},
      {QStringLiteral("variables"), QJsonObject{{QStringLiteral("id"), thread}}}};
  forgeRequest(QStringLiteral("/graphql"),
               "POST",
               query,
               heap::net::features::mrThreads(),
               [done, review, thread](const QJsonValue& result, const QString& failure) {
                 const auto node = object(object(result.toObject(), "data"), "node");
                 const auto first = object(node, "first").value("nodes").toArray();
                 const auto last = object(node, "last").value("nodes").toArray();
                 const auto pr = first.isEmpty() ? QJsonObject{} : object(first.first().toObject(), "pullRequest");
                 const auto state = node.value("isResolved");
                 if(!failure.isEmpty() || text(node, "id") != thread || !result.toObject().value("errors").toArray().isEmpty() ||
                    first.size() != 1 || last.size() != 1 || text(pr, "url") != review.url ||
                    text(pr, "headRefOid") != text(review.details, "headSha") || !state.isBool()) {
                   done({}, failure.isEmpty() ? mismatch() : failure);
                   return;
                 }
                 done(QJsonObject{{"first", numberOf(first.first().toObject().value("databaseId"))},
                                  {"last", numberOf(last.first().toObject().value("databaseId"))},
                                  {"lastStamp", heap::review::threads::stamp(text(last.first().toObject(), "body"))},
                                  {"resolved", state},
                                  {"canReply", !state.toBool() && node.value("viewerCanReply").toBool()},
                                  {"canResolve", !state.toBool() && node.value("viewerCanResolve").toBool()},
                                  {"canReopen", state.toBool() && node.value("viewerCanUnresolve").toBool()}},
                      {});
               });
}

// Never replay an ambiguous PUT or GraphQL mutation. Verify the state of
// the exact discussion, and only on the revision the user reviewed.
void RestIssueProvider::checkThreadState(const ExternalTask& review,
                                         const QJsonObject& draft,
                                         const Current& current,
                                         const JsonResult& done) {
  if(!current() || !matchesReview(review)) {
    done({}, unknown());
    return;
  }
  reviewVersion(review, [this, review, draft, current, done](const QJsonValue& result, const QString& error) {
    if(!error.isEmpty() || !current() || !versionMatches(result.toObject(), draft)) {
      done({}, unknown());
      return;
    }
    reviewThread(review, text(draft, "thread"), [draft, current, done](const QJsonValue& value, const QString& failure) {
      const auto info = value.toObject();
      const auto resolved = info.value("resolved");
      const bool closed = text(draft, "action") == QLatin1String("resolve");
      if(!failure.isEmpty() || !current() || !sameThreadTail(info, draft) || !resolved.isBool() || resolved.toBool() != closed) {
        done({}, unknown());
        return;
      }
      done(info, {});
    });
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
    const ExternalTask& review, const QJsonObject& draft, const Current& current, const JsonResult& done, const Current& beforeWrite) {
  const auto stillCurrent = [this, current, generation = m_configGeneration] {
    return current && generation == m_configGeneration && !retired() && current();
  };
  const bool lab = id() == QLatin1String("gitlab");
  const auto action = text(draft, "action");
  const auto thread = text(draft, "thread");
  const auto body = text(draft, "body").trimmed();
  const bool reply = action == QLatin1String("reply");
  const bool comment = action == QLatin1String("comment");
  const bool reopen = action == QLatin1String("reopen");
  const bool resolve = action == QLatin1String("resolve") || reopen;
  const bool line = action == QLatin1String("line");
  const bool approve = action == QLatin1String("approve");
  const bool request = !lab && action == QLatin1String("requestChanges");
  const auto right = reply || line || comment ? QStringLiteral("writeComments") : QStringLiteral("writeReviews");
  static const QRegularExpression threadId(QStringLiteral("^[a-zA-Z0-9_=-]+$"));
  if(draft.value("readOnly").toBool() || draft.contains("mode") || !matchesReview(review) || !stillCurrent() ||
     !m_cfg.value(right).toBool() || (!reply && !line && !resolve && !approve && !request && !comment) ||
     (((lab && approve) || resolve) && !body.isEmpty()) || (body.isEmpty() && (reply || line || request || comment)) ||
     ((reply || resolve) && !threadId.match(thread).hasMatch()) || text(review.details, "headSha").isEmpty() ||
     text(review.details, "headSha") != text(draft, "head")) {
    done({}, mismatch());
    return;
  }
  const auto write =
      [this, lab, review, draft, right, thread, body, reply, resolve, reopen, line, approve, comment, stillCurrent, done, beforeWrite](
          const QJsonValue& conversation, const QString& error) {
        const auto info = conversation.toObject();
        const auto head = text(draft, "head");
        if(!error.isEmpty() || !stillCurrent() || retired() || !m_cfg.value(right).toBool() ||
           ((reply || resolve) && !sameThreadTail(info, draft)) || (reply && !info.value(QStringLiteral("canReply")).toBool()) ||
           (resolve && !info.value(reopen ? "canReopen" : "canResolve").toBool())) {
          done({}, error.isEmpty() ? mismatch() : error);
          return;
        }
        QString path = reviewPath(review);
        const auto pullUrl = !lab ? resolvedBaseUrl() + path : QString();
        const auto issue = !lab && comment ? repositoryPath(review.project) + QStringLiteral("/issues/") + review.externalId : QString();
        const auto issueUrl = issue.isEmpty() ? QString() : resolvedBaseUrl() + issue;
        QByteArray method = "POST";
        QJsonObject payload;
        if(comment) {
          path = lab ? path + QStringLiteral("/notes") : issue + QStringLiteral("/comments");
          payload.insert(QStringLiteral("body"), body);
        } else if(resolve) {
          if(lab) {
            path += QStringLiteral("/discussions/") + thread;
            method = "PUT";
            payload.insert(QStringLiteral("resolved"), !reopen);
          } else {
            path = QStringLiteral("/graphql");
            payload.insert(QStringLiteral("query"),
                           reopen ? QStringLiteral("mutation($id:ID!){unresolveReviewThread(input:{threadId:$id}){thread{id isResolved}}}")
                                  : QStringLiteral("mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{id isResolved}}}"));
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
          payload = inlinePayload(draft, lab);
          if(payload.isEmpty()) {
            done({}, mismatch());
            return;
          }
          path += lab ? QStringLiteral("/discussions") : QStringLiteral("/comments");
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
        forgeRequest(
            path,
            method,
            payload,
            heap::net::features::edit(id()),
            [this,
             lab,
             thread,
             resolve,
             reopen,
             reply,
             comment,
             line,
             approve,
             head,
             body,
             draft,
             done,
             review,
             info,
             pullUrl,
             issueUrl,
             stillCurrent](const QJsonValue& response, const QString& failure) {
              if(!failure.isEmpty() && (!resolve || failure != unknown())) {
                done({}, failure);
                return;
              }
              const auto result = response.toObject();
              const auto notes = result.value(QStringLiteral("notes")).toArray();
              bool confirmed = false;
              if(resolve) {
                if(lab) {
                  heap::review::threads::GitlabState state;
                  for(const auto& row : notes) {
                    state.observe(row.toObject());
                  }
                  const auto status = state.confirmedState();
                  confirmed = text(result, "id") == thread && status.isBool() && status.toBool() == !reopen;
                } else {
                  const char* const mutation = reopen ? "unresolveReviewThread" : "resolveReviewThread";
                  const auto checked = object(object(object(result, "data"), mutation), "thread");
                  const auto state = checked.value("isResolved");
                  confirmed = text(checked, "id") == thread && state.isBool() && state.toBool() == !reopen &&
                              result.value("errors").toArray().isEmpty();
                }
                if(!confirmed || !failure.isEmpty()) {
                  checkThreadState(review, draft, stillCurrent, done);
                  return;
                }
              } else if(reply || comment) {
                confirmed = successfulId(result) && text(result, "body").trimmed() == body;
                if(reply && !lab) {
                  confirmed = confirmed && numberOf(result.value("in_reply_to_id")) == text(info, "first") &&
                              (!result.contains("pull_request_url") || text(result, "pull_request_url") == pullUrl);
                } else if(lab) {
                  confirmed = confirmed && (!reply || !result.contains("discussion_id") || text(result, "discussion_id") == thread) &&
                              (!result.contains("noteable_type") || text(result, "noteable_type") == QLatin1String("MergeRequest")) &&
                              matchesOptionalId(result, "noteable_iid", reviewNumber(review)) &&
                              matchesOptionalId(result, "noteable_id", text(info, "reviewId")) &&
                              matchesOptionalId(result, "project_id", text(info, "projectId"));
                } else {
                  confirmed = confirmed && (!result.contains("issue_url") || text(result, "issue_url") == issueUrl);
                }
              } else if(line) {
                if(!stillCurrent()) {
                  done({}, unknown());
                  return;
                }
                if(lab) {
                  confirmed = !text(result, "id").isEmpty() && !notes.isEmpty() && confirmsLine(notes.first().toObject(), draft, true);
                } else {
                  confirmed = (!result.contains("pull_request_url") || text(result, "pull_request_url") == pullUrl) &&
                              confirmsLine(result, draft, false);
                }
              } else if(lab) {
                confirmed = confirmsApproval(result, review, info);
              } else {
                confirmed = successfulId(result) && text(result, "commit_id") == head &&
                            (!result.contains("pull_request_url") || text(result, "pull_request_url") == pullUrl) &&
                            text(result, "body").trimmed() == body &&
                            text(result, "state") == (approve ? QStringLiteral("APPROVED") : QStringLiteral("CHANGES_REQUESTED"));
              }
              done(result, confirmed ? QString() : unknown());
            });
      };
  reviewMetadata(review,
                 [this, review, draft, thread, reply, resolve, lab, approve, stillCurrent, write, done](
                     const QJsonObject& version, const QJsonObject& meta, const QString& error) {
                   if(!error.isEmpty() || !stillCurrent() || !versionMatches(version, draft)) {
                     done({}, error.isEmpty() ? mismatch() : error);
                     return;
                   }
                   const auto prepared = [write, reviewId = numberOf(meta.value("id")), projectId = numberOf(meta.value("project_id"))](
                                             const QJsonValue& details, const QString& failure) {
                     auto info = details.toObject();
                     info["reviewId"] = reviewId;
                     info["projectId"] = projectId;
                     write(info, failure);
                   };
                   if(reply || resolve) {
                     reviewThread(review, thread, prepared);
                   } else if(lab && approve) {
                     forgeRequest(m_desc.selfUserPath,
                                  "GET",
                                  {},
                                  heap::net::features::mrThreads(),
                                  [prepared, done](const QJsonValue& value, const QString& failure) {
                                    const auto me = value.toObject();
                                    const auto viewer = numberOf(me.value("id"));
                                    const auto login = text(me, "username");
                                    if(!failure.isEmpty() || (viewer.isEmpty() && login.trimmed().isEmpty()) ||
                                       (!viewer.isEmpty() && viewer.toULongLong() == 0)) {
                                      done({}, failure.isEmpty() ? mismatch() : failure);
                                      return;
                                    }
                                    prepared(QJsonObject{{"viewer", viewer}, {"login", login}}, {});
                                  });
                   } else {
                     prepared({}, {});
                   }
                 });
}

}  // namespace heap::integrations
