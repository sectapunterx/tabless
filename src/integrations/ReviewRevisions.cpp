#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"

#include <QFutureWatcher>
#include <QJsonDocument>
#include <QNetworkReply>
#include <QPointer>
#include <QPromise>
#include <QThreadPool>

#include <algorithm>
#include <utility>

namespace heap::integrations {
// A ref name, short hash or path supplied by a caller is not a commit.
bool validReviewSha(const QString& sha) {
  return (sha.size() == 40 || sha.size() == 64) && std::all_of(sha.cbegin(), sha.cend(), [](QChar c) {
           return (c >= u'0' && c <= u'9') || (c >= u'a' && c <= u'f');
         });
}

namespace {

constexpr int historyPageSize = 50;
constexpr int githubCommitLimit = 250;
constexpr int githubComparisonLimit = 300;
constexpr int githubFileLimit = 3000;
constexpr qint64 historyBudget = 8LL * 1024 * 1024;
constexpr qint64 pageBudget = 16LL * 1024 * 1024;

QString changed() {
  return QStringLiteral("review.changed");
}

QString missing() {
  return QStringLiteral("review.revisionMissing");
}

QString number(const QJsonValue& value) {
  const auto id = value.toVariant().toString();
  return id.toULongLong() > 0 && QString::number(id.toULongLong()) == id ? id : QString();
}

QString titleOf(const QString& message) {
  return message.section(QChar('\n'), 0, 0).trimmed();
}

bool validPick(const QJsonObject& item, bool lab, bool commitOnly) {
  const auto sha = item.value("sha").toString();
  const auto page = item.value("page").toInt();
  if(!validReviewSha(sha) || page <= 0 || (!lab && page > githubCommitLimit / historyPageSize)) {
    return false;
  }
  if(item.value("kind").toString() == QLatin1String("commit")) {
    return item.value("id").toString() == sha;
  }
  return lab && !commitOnly && item.value("kind").toString() == QLatin1String("version") && !number(item.value("id")).isEmpty();
}

bool samePage(const QJsonObject& a, const QJsonObject& b) {
  return a.value("kind") == b.value("kind") && a.value("page") == b.value("page");
}

QJsonObject historyItem(const QJsonObject& row, bool lab, bool versions, const QString& reviewId, int page) {
  const char* const commitKey = lab ? "id" : "sha";
  const auto sha = row.value(versions ? "head_commit_sha" : commitKey).toString();
  const auto id = versions ? number(row.value("id")) : sha;
  if(!validReviewSha(sha) || id.isEmpty() || (versions && number(row.value("merge_request_id")) != reviewId)) {
    return {};
  }
  QJsonObject entry{{"kind", versions ? "version" : "commit"}, {"sha", sha}, {"id", id}, {"page", page}};
  if(versions) {
    entry["date"] = row.value("created_at").toString();
    entry["size"] = row.value("real_size").toString();
    entry["title"] = QString();
    entry["author"] = QString();
  } else if(lab) {
    entry["title"] = titleOf(row.value("title").toString(row.value("message").toString()));
    entry["author"] = row.value("author_name").toString();
    entry["date"] = row.value("committed_date").toString(row.value("created_at").toString());
    const auto parents = row.value("parent_ids").toArray();
    if(!parents.isEmpty()) {
      entry["parent"] = parents.first().toString();
    }
  } else {
    const auto commit = row.value("commit").toObject();
    const auto author = commit.value("author").toObject();
    entry["title"] = titleOf(commit.value("message").toString());
    entry["author"] = author.value("name").toString(row.value("author").toObject().value("login").toString());
    entry["date"] = commit.value("committer").toObject().value("date").toString(author.value("date").toString());
    const auto parents = row.value("parents").toArray();
    if(!parents.isEmpty()) {
      entry["parent"] = parents.first().toObject().value("sha").toString();
    }
  }
  if(!validReviewSha(entry.value("parent").toString())) {
    entry.remove("parent");
  }
  return entry;
}

struct Lookup {
  bool lab = false;
  QString type;
  int page = 1;
  QString reviewId;
  QString count;
  QString from;
  QString to;
};

struct Parsed {
  QJsonObject value;
  QString error;
};

}  // namespace

// A read owns no credentials or persistent data. Its only authority
// for a repository SHA is a fresh page of this MR, the pinned current head,
// or an explicit local checkpoint supplied separately by the controller.
struct RestIssueProvider::RevisionRead : std::enable_shared_from_this<RevisionRead> {
  QPointer<RestIssueProvider> owner;
  ExternalTask review;
  quint64 generation = 0;
  Current current;
  JsonResult done;
  bool lab = false;
  int page = 1;
  QJsonObject version;
  QString mode;
  QString reviewId;
  QString count;
  QString from;
  QString to;
  QList<QJsonObject> picks;
  bool diverged = false;

  bool active() const {
    return owner && owner->m_configGeneration == generation && owner->matchesReview(review) && current && current() &&
           !heap::net::FeatureGate::instance().isPaused(heap::net::features::mrThreads());
  }

  void fail(const QString& error) const {
    done({}, error.isEmpty() ? changed() : error);
  }

  static Parsed list(const QJsonArray& rows, const ReviewHeaders& headers, const Lookup& query) {
    const bool versions = query.type == QLatin1String("versions");
    auto value =
        reviewPagination(headers, query.lab, query.page, static_cast<int>(rows.size()), query.count, githubCommitLimit, !query.lab);
    if(value.isEmpty()) {
      return {{}, changed()};
    }
    if(value.contains("totalFiles")) {
      value.insert("total", value.take("totalFiles"));
    }
    QSet<QString> ids;
    QJsonArray items;
    for(const auto& row : rows) {
      const auto item = historyItem(row.toObject(), query.lab, versions, query.reviewId, query.page);
      const auto id = item.value("id").toString();
      if(id.isEmpty() || ids.contains(id)) {
        return {{}, changed()};
      }
      ids.insert(id);
      items.append(item);
    }
    value["items"] = items;
    return {value, {}};
  }

  static Parsed decode(const QByteArray& raw, const ReviewHeaders& headers, const Lookup& query) {
    const auto doc = QJsonDocument::fromJson(raw);
    if(query.type == QLatin1String("versions") || query.type == QLatin1String("commits")) {
      return doc.isArray() ? list(doc.array(), headers, query) : Parsed{{}, missing()};
    }
    const auto o = doc.object();
    if(query.type == QLatin1String("mergeBase")) {
      const auto sha = o.value("id").toString();
      return validReviewSha(sha) ? Parsed{{{"mergeBase", sha}}, {}} : Parsed{{}, missing()};
    }
    QJsonArray rows;
    QJsonObject value;
    const bool pageRead = query.type == QLatin1String("page");
    if(pageRead) {
      if(!doc.isArray()) {
        return {{}, QStringLiteral("review.noDiff")};
      }
      rows = doc.array();
      value = reviewPagination(headers, query.lab, query.page, static_cast<int>(rows.size()), query.count, githubFileLimit, true);
      if(value.isEmpty()) {
        return {{}, changed()};
      }
    } else if(query.type == QLatin1String("commit")) {
      if(query.lab ? !doc.isArray() : !o.value("files").isArray() || o.value("sha").toString() != query.to) {
        return {{}, changed()};
      }
      rows = query.lab ? doc.array() : o.value("files").toArray();
      value = reviewPagination(headers, query.lab, query.page, static_cast<int>(rows.size()), {}, githubFileLimit, query.lab);
      if(value.isEmpty()) {
        return {{}, changed()};
      }
      if(o.value("truncated").toBool() || o.value("overflow").toBool()) {
        value["limited"] = true;
      }
    } else {
      const auto diffs = o.value(query.lab ? "diffs" : "files");
      if(query.lab) {
        if(o.value("compare_same_ref").toBool() || o.value("commit").toObject().value("id").toString() != query.to) {
          return {{}, changed()};
        }
      } else {
        // GitHub compares from the merge base. A rebase or a reversed
        // pair would silently change the left side chosen by the reader.
        if(o.value("base_commit").toObject().value("sha").toString() != query.from) {
          return {{}, changed()};
        }
        if(o.value("status").toString() == QLatin1String("behind")) {
          return {{}, QStringLiteral("review.reverseComparison")};
        }
        if(o.value("merge_base_commit").toObject().value("sha").toString() != query.from ||
           o.value("status").toString() == QLatin1String("diverged")) {
          return {{}, QStringLiteral("review.rebased")};
        }
        // With no page argument GitHub guarantees the final commit is
        // the latest in the comparison, including ranges over 250 commits.
        const auto commits = o.value("commits").toArray();
        if(o.value("status").toString() != QLatin1String("ahead") || commits.isEmpty() ||
           commits.last().toObject().value("sha").toString() != query.to) {
          return {{}, changed()};
        }
      }
      const bool timeout = o.value("compare_timeout").toBool();
      if(!diffs.isArray() && !timeout) {
        return {{}, missing()};
      }
      // Some GitLab versions omit the diffs entirely on timeout. A
      // verified comparison with missing files is not an empty change.
      rows = diffs.toArray();
      const bool limited =
          timeout || o.value("overflow").toBool() || o.value("truncated").toBool() || (!query.lab && rows.size() >= githubComparisonLimit);
      value = {{"page", 1}, {"next", false}, {"limited", limited}, {"timeout", timeout}};
      if(!limited) {
        value["totalFiles"] = static_cast<int>(rows.size());
      }
    }
    QString error;
    auto files = reviewFiles(rows, query.lab, error);
    if(!error.isEmpty()) {
      return {{}, error};
    }
    bool partial = value.value("limited").toBool() || value.value("next").toBool() || query.page > 1;
    for(qsizetype i = 0; i < files.size(); ++i) {
      auto file = files.at(i).toObject();
      file["name"] = file.value("path").toString().section(QChar('/'), -1);
      if(!pageRead) {
        file["readOnly"] = true;
      }
      files.replace(i, file);
      partial = partial || file.value("partial").toBool();
    }
    value["partial"] = partial;
    value["files"] = files;
    return {value, {}};
  }

  using Next = std::function<void(const QJsonObject&)>;

  void get(const QString& path, const Lookup& query, const Next& next) {
    if(!active()) {
      fail(changed());
      return;
    }
    const auto receive = [self = shared_from_this(), next, query](const QByteArray& raw, const QString& error, const QNetworkReply* reply) {
      if(!self->active()) {
        self->fail(changed());
        return;
      }
      if(!error.isEmpty() || !reply) {
        if(error == QLatin1String("review.fileLimit") || error.startsWith(QStringLiteral("HTTP 413"))) {
          self->fail(query.type == QLatin1String("page") ? QStringLiteral("review.pageLimit") : QStringLiteral("review.revisionLimit"));
        } else if(query.type != QLatin1String("page") &&
                  (error.startsWith(QStringLiteral("HTTP 404")) || error.startsWith(QStringLiteral("HTTP 410")))) {
          self->fail(missing());
        } else {
          self->fail(error);
        }
        return;
      }
      // Only a copy of the paging headers reaches the worker. Qt reply
      // objects and the addresses of the authenticated clients stay here.
      const auto headers = reviewHeaders(*reply);
      auto promise = std::make_shared<QPromise<Parsed>>();
      auto* watcher = new QFutureWatcher<Parsed>(self->owner.data());
      QObject::connect(watcher, &QFutureWatcher<Parsed>::finished, self->owner.data(), [watcher, self, next] {
        watcher->deleteLater();
        if(watcher->isCanceled() || !self->active()) {
          self->fail(changed());
          return;
        }
        const auto result = watcher->result();
        if(!result.error.isEmpty()) {
          self->fail(result.error);
          return;
        }
        next(result.value);
      });
      promise->start();
      watcher->setFuture(promise->future());
      QThreadPool::globalInstance()->start(
          [promise, raw, headers, query] {
            promise->addResult(decode(raw, headers, query));
            promise->finish();
          },
          -1);
    };
    owner->forgeBytes(
        path, "GET", {}, heap::net::features::mrThreads(), query.type == QLatin1String("page") ? pageBudget : historyBudget, receive);
  }

  bool addressed(const QJsonObject& meta) const {
    if(number(meta.value("id")).isEmpty() || meta.value(lab ? "web_url" : "html_url").toString().isEmpty()) {
      return false;
    }
    const auto project = meta.value("base").toObject().value("repo").toObject().value("full_name").toString();
    return lab || project.isEmpty() || project.compare(review.project, Qt::CaseInsensitive) == 0;
  }

  // Bracket every read with the same full MR identity. An old request
  // number, a new target branch or a changed source head invalidates it.
  void finish(const QJsonObject& snapshot) {
    if(!active()) {
      fail(changed());
      return;
    }
    owner->reviewMetadata(review,
                          [self = shared_from_this(), snapshot](const QJsonObject& version, const QJsonObject& meta, const QString& error) {
                            if(!error.isEmpty() || !self->active() || version != self->version ||
                               (!self->mode.isEmpty() && !self->addressed(meta)) || self->reviewId != number(meta.value("id"))) {
                              self->fail(error);
                              return;
                            }
                            auto result = snapshot;
                            for(auto it = version.constBegin(); it != version.constEnd(); ++it) {
                              result.insert(it.key(), it.value());
                            }
                            if(self->mode.isEmpty()) {
                              self->done(result, {});
                              return;
                            }
                            result["mode"] = self->mode;
                            result["readOnly"] = true;
                            if(result.contains("files")) {
                              result["from"] = self->from;
                              result["to"] = self->to;
                              result["diverged"] = self->diverged;
                            }
                            self->done(result, {});
                          });
  }

  QString paging(int pageNumber) const {
    return QStringLiteral("?per_page=%1&page=%2").arg(historyPageSize).arg(pageNumber);
  }

  void history(const QString& type, int pageNumber, const Next& next) {
    const auto path = owner->reviewPath(review) + QChar('/') + type + paging(pageNumber);
    get(path, {lab, type, pageNumber, reviewId, count, {}, {}}, next);
  }

  void changes() {
    const auto repo = owner->repositoryPath(review.project);
    const Lookup query{lab, mode, page, {}, {}, from, to};
    const auto accept = [self = shared_from_this()](const QJsonObject& value) {
      self->finish(value);
    };
    if(mode == QLatin1String("commit")) {
      const auto path = lab ? QStringLiteral("/repository/commits/%1/diff").arg(to) : QStringLiteral("/commits/%1").arg(to);
      get(repo + path + paging(page), query, accept);
    } else if(lab) {
      // Always ask for the two exact trees. A merge-base diff can include
      // code the user has already reviewed after a rebase.
      const auto common = repo + QStringLiteral("/repository/merge_base?refs%5B%5D=") + from + QStringLiteral("&refs%5B%5D=") + to;
      const auto compare = repo + QStringLiteral("/repository/compare?from=%1&to=%2&straight=true").arg(from, to);
      auto ancestry = query;
      ancestry.type = QStringLiteral("mergeBase");
      get(common, ancestry, [self = shared_from_this(), query, compare, accept](const QJsonObject& result) {
        if(result.value("mergeBase").toString() == self->to && self->mode == QLatin1String("compare")) {
          self->fail(QStringLiteral("review.reverseComparison"));
          return;
        }
        self->diverged = result.value("mergeBase").toString() != self->from;
        self->get(compare, query, accept);
      });
    } else {
      get(repo + QStringLiteral("/compare/%1...%2").arg(from, to), query, accept);
    }
  }

  // Refetch the one or two relevant MR pages. The supplied item is a
  // locator only, even when it came from the immediately preceding click.
  void verifyPicks() {
    if(picks.isEmpty()) {
      changes();
      return;
    }
    const auto pick = picks.constFirst();
    const bool versionItem = pick.value("kind").toString() == QLatin1String("version");
    history(versionItem ? QStringLiteral("versions") : QStringLiteral("commits"),
            pick.value("page").toInt(),
            [self = shared_from_this(), pick](const QJsonObject& result) {
              const auto rows = result.value("items").toArray();
              while(!self->picks.isEmpty() && samePage(pick, self->picks.constFirst())) {
                const auto expected = self->picks.takeFirst();
                const auto match = std::find_if(rows.constBegin(), rows.constEnd(), [&expected](const QJsonValue& value) {
                  const auto row = value.toObject();
                  return row.value("sha") == expected.value("sha") && row.value("id") == expected.value("id");
                });
                if(match == rows.constEnd()) {
                  self->fail(changed());
                  return;
                }
                if(self->mode == QLatin1String("commit")) {
                  self->from = (*match).toObject().value("parent").toString();
                }
              }
              self->verifyPicks();
            });
  }

  void start(const QJsonObject& options, const QString& checkpoint) {
    mode = options.value("mode").toString();
    const bool commit = mode == QLatin1String("commit");
    const bool compare = mode == QLatin1String("compare");
    const bool since = mode == QLatin1String("since");
    const bool listing = mode == QLatin1String("commits") || (lab && mode == QLatin1String("versions"));
    const auto head = options.value("head").toString();
    const auto base = options.value("base").toString();
    const auto startSha = options.value("start").toString();
    const auto target = options.value("target").toString();
    const auto left = options.value("from").toObject();
    const auto right = options.value("to").toObject();
    if(!active() || options.value("requestId").toString().isEmpty() || !validReviewSha(head) ||
       head != review.details.value("headSha").toString() || !validReviewSha(base) ||
       (lab ? !validReviewSha(startSha) : !startSha.isEmpty()) || target.isEmpty() || page < 1 ||
       (!listing && !commit && !compare && !since) || (!listing && !commit && page != 1) ||
       (!lab && page > (commit ? githubFileLimit : githubCommitLimit) / historyPageSize) || (options.contains("from") && !compare) ||
       (options.contains("to") && !compare && !commit) || (options.contains("baseline") && !since) ||
       (compare && !validPick(left, lab, false)) || ((commit || options.contains("to")) && !validPick(right, lab, commit)) ||
       (since && (!validReviewSha(checkpoint) || checkpoint != options.value("baseline").toString()))) {
      fail(changed());
      return;
    }
    version = {{"head", head}, {"base", base}, {"start", startSha}, {"target", target}};
    if(compare) {
      picks.append(left);
      from = left.value("sha").toString();
    } else if(since) {
      from = checkpoint;
    }
    if(!right.isEmpty()) {
      picks.append(right);
      to = right.value("sha").toString();
    } else {
      to = head;
    }
    if(from == to) {
      fail(QStringLiteral("review.sameRevision"));
      return;
    }
    owner->reviewMetadata(review,
                          [self = shared_from_this(), listing](const QJsonObject& version, const QJsonObject& meta, const QString& error) {
                            if(!error.isEmpty() || !self->active() || version != self->version || !self->addressed(meta)) {
                              self->fail(error);
                              return;
                            }
                            self->reviewId = number(meta.value("id"));
                            if(!self->lab) {
                              self->count = number(meta.value("commits"));
                            }
                            if(listing) {
                              self->history(self->mode, self->page, [self](const QJsonObject& data) {
                                self->finish(data);
                              });
                            } else {
                              self->verifyPicks();
                            }
                          });
  }
};

// The ordinary MR/PR page uses the same bounded, off-thread decoder as
// historical snapshots. It may discover a new head. Only publish it after
// rereading that same head and target, with no change of connection.
void RestIssueProvider::reviewPage(const ExternalTask& review, int page, const JsonResult& done) {
  const bool lab = id() == QLatin1String("gitlab");
  if(!matchesReview(review) || page < 1 || (!lab && page > githubFileLimit / historyPageSize)) {
    done({}, changed());
    return;
  }
  auto read = std::make_shared<RevisionRead>();
  read->owner = this;
  read->generation = m_configGeneration;
  read->review = review;
  read->lab = lab;
  read->page = page;
  read->current = [] {
    return true;
  };
  read->done = done;
  const auto path = reviewPath(review) + (lab ? QStringLiteral("/diffs") : QStringLiteral("/files")) + read->paging(page);
  reviewMetadata(review, [read, path](const QJsonObject& version, const QJsonObject& meta, const QString& error) {
    if(!error.isEmpty() || version.isEmpty() || !read->active()) {
      read->fail(error);
      return;
    }
    read->version = version;
    read->reviewId = number(meta.value("id"));
    const auto reported = meta.value(read->lab ? "changes_count" : "changed_files").toVariant().toString();
    read->get(path, {read->lab, QStringLiteral("page"), read->page, read->reviewId, reported, {}, {}}, [read](const QJsonObject& data) {
      read->finish(data);
    });
  });
}

void RestIssueProvider::reviewRevision(const ExternalTask& review,
                                       int page,
                                       const QJsonObject& options,
                                       const Current& stillCurrent,
                                       const JsonResult& done,
                                       const QString& checkpoint) {
  auto read = std::make_shared<RevisionRead>();
  read->owner = this;
  read->generation = m_configGeneration;
  read->review = review;
  read->lab = id() == QLatin1String("gitlab");
  read->page = page;
  read->current = stillCurrent;
  read->done = done;
  read->start(options, checkpoint);
}

}  // namespace heap::integrations
