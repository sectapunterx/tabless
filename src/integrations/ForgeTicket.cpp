#include "integrations/RestIssueProvider.h"
#include "integrations/TicketForm.h"
#include "net/FeatureGate.h"

#include <QUrl>

namespace heap::integrations {

QString RestIssueProvider::ticketSite() const {
  if(id() == QLatin1String("gitlab")) {
    return resolvedBaseUrl();
  }
  if(id() != QLatin1String("github")) {
    return {};
  }
  return resolvedBaseUrl() == QLatin1String("https://api.github.com") ? QStringLiteral("https://github.com") : resolvedBaseUrl();
}

void RestIssueProvider::ticketForm(const QJsonObject& input, const FormResult& done) {
  const bool lab = id() == QLatin1String("gitlab");
  const auto project = tickets::text(input, "project");
  if(ticketSite().isEmpty() || !tickets::validProject(project, lab) || !issueCreationEnabled() ||
     !m_cfg.value(QStringLiteral("writeCreate")).toBool()) {
    done({}, tickets::invalid());
    return;
  }
  forgeRequest(repositoryPath(project),
               "GET",
               {},
               heap::net::features::edit(id()),
               [this, done, project, lab](const QJsonValue& value, const QString& error) {
                 const auto object = value.toObject();
                 const auto full = tickets::text(object, lab ? "path_with_namespace" : "full_name");
                 const auto id = tickets::text(object, "id");
                 if(!error.isEmpty() || full != project || id.isEmpty() || object.value(QStringLiteral("archived")).toBool() ||
                    !object.value(lab ? QStringLiteral("issues_enabled") : QStringLiteral("has_issues")).toBool(true) ||
                    tickets::text(object, "issues_access_level") == QLatin1String("disabled")) {
                   done({}, error.isEmpty() ? tickets::changed() : error);
                   return;
                 }
                 done(tickets::stamped(QJsonObject{
                          {QStringLiteral("project"), full}, {QStringLiteral("id"), id}, {QStringLiteral("site"), ticketSite()}}),
                      {});
               });
}

void RestIssueProvider::lookupTicket(const QJsonObject& input, const TicketResult& done) {
  const auto lab = id() == QLatin1String("gitlab");
  const auto project = tickets::text(input, "project");
  const auto key = tickets::text(input, "lookup");
  const auto title = tickets::text(input, "title");
  if(key.isEmpty() && !title.isEmpty() && !ticketSite().isEmpty() && tickets::validProject(project, lab)) {
    // Unknown outcome: an explicit, read-only reconciliation. Suggest a
    // matching key, never silently attach a similarly titled issue.
    const auto list = lab ? QStringLiteral("/issues?scope=all&order_by=created_at&sort=desc&per_page=100")
                          : QStringLiteral("/issues?state=all&sort=created&direction=desc&per_page=100");
    forgeRequest(repositoryPath(project) + list,
                 "GET",
                 {},
                 heap::net::features::sync(id()),
                 [lab, title, done](const QJsonValue& value, const QString& error) {
                   if(!error.isEmpty() || !value.isArray()) {
                     done({}, {}, error.isEmpty() ? tickets::changed() : error);
                     return;
                   }
                   QJsonArray matches;
                   for(const auto& item : value.toArray()) {
                     const auto issue = item.toObject();
                     if(issue.contains(QStringLiteral("pull_request")) || tickets::text(issue, "title") != title) {
                       continue;
                     }
                     const auto candidate = tickets::text(issue, lab ? "iid" : "number");
                     if(candidate.toULongLong() == 0 || QString::number(candidate.toULongLong()) != candidate) {
                       done({}, {}, tickets::changed());
                       return;
                     }
                     const auto actor = issue.value(lab ? QStringLiteral("author") : QStringLiteral("user")).toObject();
                     matches.append(QJsonObject{{QStringLiteral("key"), candidate},
                                                {QStringLiteral("created"), tickets::text(issue, "created_at")},
                                                {QStringLiteral("author"), tickets::text(actor, lab ? "username" : "login")}});
                   }
                   ExternalTask result;
                   result.details.insert(QStringLiteral("candidates"), matches);
                   done(result, {}, matches.isEmpty() ? QStringLiteral("ticketForm.notFound") : QString());
                 });
    return;
  }
  if(ticketSite().isEmpty() || !tickets::validProject(project, lab) || key.toULongLong() == 0 ||
     QString::number(key.toULongLong()) != key) {
    done({}, {}, tickets::invalid());
    return;
  }
  forgeRequest(
      repositoryPath(project) + QStringLiteral("/issues/") + key,
      "GET",
      {},
      heap::net::features::sync(id()),
      [this, lab, project, key, done](const QJsonValue& result, const QString& error) {
        const auto item = result.toObject();
        const auto expected = ticketSite() + QChar('/') + project + (lab ? QStringLiteral("/-/issues/") : QStringLiteral("/issues/")) + key;
        if(!error.isEmpty() || tickets::text(item, lab ? "iid" : "number") != key || item.contains(QStringLiteral("pull_request")) ||
           tickets::text(item, lab ? "web_url" : "html_url") != expected) {
          done({}, {}, error.isEmpty() ? tickets::changed() : error);
          return;
        }
        const auto list = QJsonDocument(QJsonArray{item}).toJson(QJsonDocument::Compact);
        const auto base = resolvedBaseUrl();
        const auto parsed = m_desc.parser ? m_desc.parser(list, base) : parseWithFieldMap(list, m_desc.fields, id(), base);
        if(parsed.size() != 1 || parsed.front().externalId != key || parsed.front().url != expected || parsed.front().title.isEmpty()) {
          done({}, {}, tickets::changed());
          return;
        }
        auto issue = parsed.front();
        issue.project = project;
        issue.crossProject = inSelfScope() || project != m_cfg.value(m_desc.scopeKey).toString();
        done(issue, key, {});
      });
}

void RestIssueProvider::createTicket(const QJsonObject& input, const TicketCurrent& current, const TicketResult& done) {
  const auto title = tickets::text(input, "title");
  const auto project = tickets::text(input, "project");
  const auto lab = id() == QLatin1String("gitlab");
  if(title.isEmpty() || !current || !current() || !issueCreationEnabled()) {
    done({}, {}, tickets::invalid());
    return;
  }
  ticketForm(input, [this, input, title, project, lab, current, done](const QJsonObject& form, const QString& error) {
    if(!error.isEmpty() || !current() || !issueCreationEnabled() || tickets::text(form, "stamp") != tickets::text(input, "stamp")) {
      done({}, {}, error.isEmpty() ? tickets::changed() : error);
      return;
    }
    QJsonObject body{{QStringLiteral("title"), title}};
    const auto description = input.value(QStringLiteral("body")).toString();
    if(!description.isEmpty()) {
      body.insert(lab ? QStringLiteral("description") : QStringLiteral("body"), description);
    }
    forgeRequest(repositoryPath(project) + QStringLiteral("/issues"),
                 "POST",
                 body,
                 heap::net::features::edit(id()),
                 [this, input, lab, current, done](const QJsonValue& value, const QString& failure) {
                   const auto key = tickets::text(value.toObject(), lab ? "iid" : "number");
                   if(!failure.isEmpty()) {
                     done({}, {}, failure == QLatin1String("ci.unconfirmed") ? tickets::unknown() : failure);
                     return;
                   }
                   if(!current() || key.toULongLong() == 0) {
                     done({}, key, tickets::unknown());
                     return;
                   }
                   auto check = input;
                   check.insert(QStringLiteral("lookup"), key);
                   lookupTicket(check, [done, key](const ExternalTask& task, const QString&, const QString& error) {
                     done(task, key, error.isEmpty() ? QString() : tickets::unknown());
                   });
                 });
  });
}

}  // namespace heap::integrations
