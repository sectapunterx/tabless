#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"

#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QUrl>

#include <algorithm>

namespace heap::integrations {
namespace {

bool included(const QJsonArray& people, const QString& field, const QString& login) {
  return std::any_of(people.cbegin(), people.cend(), [&](const QJsonValue& item) {
    return item.toObject().value(field).toString().compare(login, Qt::CaseInsensitive) == 0;
  });
}

struct ReviewerFields {
  QString request;
  QString members;
  QString login;
};

ReviewerFields reviewerFields(bool gitlab, bool team) {
  if(gitlab) {
    return {"reviewer_ids", "reviewers", "username"};
  }
  if(team) {
    return {"team_reviewers", "requested_teams", "slug"};
  }
  return {"reviewers", "requested_reviewers", "login"};
}
}  // namespace

// GitHub adds to an existing set. GitLab expects all reviewer ids in a PUT.
// In the latter case read the complete current set immediately before writing,
// refuse a partial response and verify both old and newly requested reviewers.
void RestIssueProvider::requestCodeOwner(const ExternalTask& review,
                                         const QString& handle,
                                         const Current& current,
                                         const JsonResult& done) {
  const bool lab = id() == QLatin1String("gitlab");
  const auto head = review.details.value("headSha").toString();
  const auto valid = [this, review, current] {
    return current && current() && matchesReview(review) && !retired() && m_cfg.value("writeRequestReview").toBool();
  };
  static const QRegularExpression user(QStringLiteral("^@([a-zA-Z0-9._-]+)(?:/([a-zA-Z0-9._-]+))?$"));
  const auto match = user.match(handle);
  const bool team = match.hasCaptured(2);
  const auto login = match.captured(team ? 2 : 1);
  const auto changed = QStringLiteral("review.changed");
  if(head.isEmpty() || !match.hasMatch() || !valid() ||
     (team && (lab || match.captured(1).compare(review.project.section('/', 0, 0), Qt::CaseInsensitive) != 0))) {
    done({}, changed);
    return;
  }
  const auto path = reviewPath(review);
  const auto send = [this, lab, team, login, path, head, valid, changed, done, review](const QJsonArray& ids) {
    if(!valid()) {
      done({}, changed);
      return;
    }
    const auto fields = reviewerFields(lab, team);
    const QJsonObject data{{fields.request, lab ? ids : QJsonArray{login}}};
    forgeRequest(lab ? path : path + QStringLiteral("/requested_reviewers"),
                 lab ? "PUT" : "POST",
                 data,
                 heap::net::features::edit(id()),
                 [lab, fields, login, ids, head, valid, review, done](const QJsonValue& value, const QString& error) {
                   if(!error.isEmpty()) {
                     done({}, error);
                     return;
                   }
                   const auto answer = value.toObject();
                   const auto receivedHead = lab ? answer.value("sha").toString() : answer.value("head").toObject().value("sha").toString();
                   const auto receivedUrl = answer.value(lab ? "web_url" : "html_url").toString();
                   const auto members = answer.value(fields.members).toArray();
                   bool confirmed =
                       valid() && receivedHead == head && QUrl(receivedUrl) == QUrl(review.url) && included(members, fields.login, login);
                   if(lab) {
                     QSet<qint64> assigned;
                     for(const auto& person : members) {
                       assigned.insert(person.toObject().value("id").toInteger());
                     }
                     for(const auto& entry : ids) {
                       confirmed = confirmed && assigned.contains(entry.toInteger());
                     }
                   }
                   done(value, confirmed ? QString() : QStringLiteral("ci.unconfirmed"));
                 });
  };
  const auto preflight = [this, review, lab, login, head, valid, send, path, changed, done](qint64 userId) {
    if(!valid()) {
      done({}, changed);
      return;
    }
    reviewVersion(
        review,
        [this, review, lab, login, head, valid, send, path, userId, changed, done](const QJsonValue& version, const QString& error) {
          if(!error.isEmpty()) {
            done({}, error);
            return;
          }
          if(!valid() || version.toObject().value("head").toString() != head) {
            done({}, changed);
            return;
          }
          if(!lab) {
            send({});
            return;
          }
          forgeRequest(path,
                       "GET",
                       {},
                       heap::net::features::mrThreads(),
                       [review, login, userId, head, valid, send, changed, done](const QJsonValue& value, const QString& error) {
                         if(!error.isEmpty()) {
                           done({}, error);
                           return;
                         }
                         const auto mr = value.toObject();
                         const auto people = mr.value("reviewers");
                         if(!valid() || !people.isArray() || mr.value("sha").toString() != head ||
                            mr.value("state").toString() != "opened" || QUrl(mr.value("web_url").toString()) != QUrl(review.url) ||
                            mr.value("iid").toInteger() != review.externalId.mid(1).toLongLong()) {
                           done({}, changed);
                           return;
                         }
                         QJsonArray ids;
                         for(const auto& person : people.toArray()) {
                           const auto id = person.toObject().value("id").toInteger();
                           if(id <= 0) {
                             done({}, changed);
                             return;
                           }
                           ids.append(id);
                         }
                         if(included(people.toArray(), "username", login)) {
                           done(value, {});
                           return;
                         }
                         ids.append(userId);
                         send(ids);
                       });
        });
  };
  if(!lab) {
    preflight(0);
    return;
  }
  forgeRequest(QStringLiteral("/api/v4/users?username=") + QString::fromLatin1(QUrl::toPercentEncoding(login)),
               "GET",
               {},
               heap::net::features::mrThreads(),
               [login, preflight, changed, done](const QJsonValue& result, const QString& error) {
                 if(!error.isEmpty()) {
                   done({}, error);
                   return;
                 }
                 const auto people = result.toArray();
                 if(people.size() != 1 || !included(people, "username", login) || people.first().toObject().value("id").toInteger() <= 0) {
                   done({}, changed);
                   return;
                 }
                 preflight(people.first().toObject().value("id").toInteger());
               });
}

}  // namespace heap::integrations
