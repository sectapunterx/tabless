#include "integrations/JiraContentWrite.h"
#include "integrations/JiraProvider.h"
#include "integrations/TicketForm.h"

#include <QUrl>

namespace heap::integrations {

// Cloud returns issueTypes/fields, Data Center returns values. A truncated
// schema must not be used to approve a write with missing required fields.
namespace {

// Requested only when opening a related issue or the complete field list. Do
// not persist this potentially large, permission-dependent response on a card.
QJsonArray previewFields(const QJsonObject& issue) {
  const auto values = issue.value(QStringLiteral("fields")).toObject();
  const auto names = issue.value(QStringLiteral("names")).toObject();
  const auto schemas = issue.value(QStringLiteral("schema")).toObject();
  QJsonArray rows;
  for(auto it = values.constBegin(); it != values.constEnd(); ++it) {
    const auto key = it.key();
    const auto raw = it.value();
    const auto type = tickets::fieldType(key, schemas.value(key).toObject());
    const auto label = names.value(key).toString(key);
    const auto value = raw.isObject() && tickets::text(raw.toObject(), "type") == QLatin1String("doc")
                           ? jiraAdfToMarkdown(QJsonDocument(raw.toObject()).toJson(QJsonDocument::Compact))
                           : tickets::fieldLabel(raw);
    rows.append(QJsonObject{
        {QStringLiteral("key"), key}, {QStringLiteral("label"), label}, {QStringLiteral("kind"), type}, {QStringLiteral("value"), value}});
  }
  return rows;
}

}  // namespace

void JiraProvider::createMetadata(const QString& path, const QString& field, const ApiCallback& done, const QJsonArray& previous) {
  send("GET",
       path + QStringLiteral("?maxResults=100&startAt=") + QString::number(previous.size()),
       {},
       [this, path, field, done, previous](const ApiResult& result) {
         if(!result.ok) {
           done(result);
           return;
         }
         const auto data = QJsonDocument::fromJson(result.body).object();
         const auto page = data.contains(field) ? data.value(field) : data.value(QStringLiteral("values"));
         const auto start = data.value(QStringLiteral("startAt")).toInt();
         auto all = previous;
         for(const auto& item : page.toArray()) {
           all.append(item);
         }
         const auto total = data.value(QStringLiteral("total")).toInt(static_cast<int>(all.size()));
         if(!page.isArray() || start != previous.size() || all.size() > total || (all.size() < total && page.toArray().isEmpty())) {
           auto failed = result;
           failed.ok = false;
           failed.error = tickets::changed();
           done(failed);
           return;
         }
         if(all.size() < total) {
           createMetadata(path, field, done, all);
           return;
         }
         auto combined = result;
         combined.body = QJsonDocument(all).toJson(QJsonDocument::Compact);
         done(combined);
       });
}

void JiraProvider::ticketForm(const QJsonObject& input, const FormResult& done) {
  const auto project = tickets::text(input, "project").toUpper();
  static const QRegularExpression slug(QStringLiteral("^[A-Z][A-Z0-9_]+$"));
  if(!issueCreationEnabled() || !isConfigured() || !slug.match(project).hasMatch()) {
    done({}, tickets::invalid());
    return;
  }
  const auto root = QStringLiteral("/issue/createmeta/") + project + QStringLiteral("/issuetypes");
  const auto choose = [this, root, project, input, done](const QJsonArray& choices) {
    const auto relation = tickets::text(input, "relation");
    const bool epic = relation == QLatin1String("epic");
    const bool sub = relation == QLatin1String("subtask");
    if(!relation.isEmpty() && !epic && !sub) {
      done({}, tickets::invalid());
      return;
    }
    const auto wanted = tickets::text(input, "type");
    QJsonObject selected;
    QJsonArray types;
    for(const auto& value : choices) {
      const auto item = value.toObject();
      const auto id = tickets::text(item, "id");
      const auto label = tickets::text(item, "name");
      if(id.toULongLong() == 0 || label.isEmpty()) {
        continue;
      }
      const bool subtask = item.value(QStringLiteral("subtask")).toBool();
      if((sub && !subtask) || (epic && (subtask || tickets::jiraEpic(item) || item.value(QStringLiteral("hierarchyLevel")).toInt() != 0))) {
        continue;
      }
      types.append(QJsonObject{{QStringLiteral("id"), id}, {QStringLiteral("label"), label}, {QStringLiteral("subtask"), subtask}});
      if(id == wanted || (wanted.isEmpty() && (selected.isEmpty() || (!subtask && selected.value(QStringLiteral("subtask")).toBool()) ||
                                               (epic && (label.compare(QStringLiteral("task"), Qt::CaseInsensitive) == 0 ||
                                                         label.compare(QStringLiteral("задача"), Qt::CaseInsensitive) == 0))))) {
        selected = item;
      }
    }
    if(selected.isEmpty()) {
      done({}, types.isEmpty() && !relation.isEmpty() ? QStringLiteral("ticketForm.noChildType") : tickets::changed());
      return;
    }
    const auto type = tickets::text(selected, "id");
    const auto process = [this, project, input, types, selected, type, done, epic](const QJsonValue& definitions) {
      bool description = false;
      bool required = false;
      QString epicField;
      bool duplicateLink = false;
      bool hasParent = false;
      bool child = selected.value(QStringLiteral("subtask")).toBool();
      const auto check = [&](const QString& name, const QJsonObject& field) {
        if(name == QLatin1String("parent")) {
          hasParent = true;
        }
        if(epic && m_deployment == JiraDeployment::Server && (tickets::isEpicField(field) || name == m_epicLinkField) &&
           name.startsWith(QStringLiteral("customfield_")) && name.mid(12).toULongLong()) {
          duplicateLink = duplicateLink || !epicField.isEmpty();
          epicField = name;
        }
        const bool mandatory = field.value(QStringLiteral("required")).toBool() && !field.value(QStringLiteral("hasDefaultValue")).toBool();
        if(name == QLatin1String("description")) {
          description = true;
          required = mandatory;
        } else if(name == QLatin1String("parent") && mandatory) {
          child = true;
        }
      };
      const auto byId = definitions.toObject();
      for(auto it = byId.constBegin(); it != byId.constEnd(); ++it) {
        check(it.key(), it.value().toObject());
      }
      for(const auto& f : definitions.toArray()) {
        const auto item = f.toObject();
        const auto key = tickets::text(item, "fieldId");
        const auto alias = key.isEmpty() ? tickets::text(item, "key") : key;
        check(alias.isEmpty() ? tickets::text(item, "id") : alias, item);
      }
      const bool server = m_deployment == JiraDeployment::Server;
      if(epic && (server ? (duplicateLink || epicField.isEmpty() || child) : !hasParent)) {
        done({}, QStringLiteral("ticketForm.noEpicField"));
        return;
      }
      child = child || epic;
      auto extras = tickets::fields(definitions, true, server);
      if(!epicField.isEmpty()) {
        for(auto i = extras.size(); i > 0; --i) {
          if(tickets::text(extras.at(i - 1).toObject(), "key") == epicField) {
            extras.removeAt(i - 1);
          }
        }
      }
      QJsonObject form{{QStringLiteral("project"), project},
                       {QStringLiteral("type"), type},
                       {QStringLiteral("types"), types},
                       {QStringLiteral("site"), m_baseUrl},
                       {QStringLiteral("requiresParent"), child},
                       {QStringLiteral("server"), m_deployment == JiraDeployment::Server},
                       {QStringLiteral("description"), description},
                       {QStringLiteral("requiresBody"), required},
                       {QStringLiteral("fields"), extras}};
      if(epic) {
        form.insert(QStringLiteral("epicField"), epicField);
      }
      const auto parent = tickets::text(input, "parent").toUpper();
      if(!child || parent.isEmpty()) {
        done(tickets::stamped(form), {});
        return;
      }
      const auto parentProject = epic ? parent.section(QChar('-'), 0, 0) : project;
      if(!tickets::jiraKey(parentProject, parent)) {
        done({}, QStringLiteral("ticketForm.parentInvalid"));
        return;
      }
      send("GET",
           QStringLiteral("/issue/") + parent + QStringLiteral("?fields=project,summary,issuetype"),
           {},
           [done, form, parent, parentProject, epic](const ApiResult& reply) mutable {
             const auto issue = QJsonDocument::fromJson(reply.body).object();
             const auto values = issue.value(QStringLiteral("fields")).toObject();
             if(!reply.ok || tickets::text(issue, "key") != parent || tickets::text(issue, "id").isEmpty() ||
                tickets::text(values.value(QStringLiteral("project")).toObject(), "key") != parentProject ||
                (epic && !tickets::jiraEpic(values.value(QStringLiteral("issuetype")).toObject())) ||
                values.value(QStringLiteral("issuetype")).toObject().value(QStringLiteral("subtask")).toBool()) {
               done({}, reply.ok ? QStringLiteral("ticketForm.parentInvalid") : reply.error);
               return;
             }
             form.insert(QStringLiteral("parent"), parent);
             form.insert(QStringLiteral("parentId"), tickets::text(issue, "id"));
             form.insert(QStringLiteral("parentTitle"), tickets::text(values, "summary"));
             done(tickets::stamped(form), {});
           });
    };
    if(selected.contains(QStringLiteral("fields"))) {
      process(selected.value(QStringLiteral("fields")));
      return;
    }
    createMetadata(root + QChar('/') + type, QStringLiteral("fields"), [done, process](const ApiResult& result) {
      if(!result.ok) {
        done({}, result.error);
        return;
      }
      process(QJsonDocument::fromJson(result.body).array());
    });
  };
  createMetadata(root, QStringLiteral("issueTypes"), [this, choose, done, project](const ApiResult& reply) {
    if(reply.ok) {
      choose(QJsonDocument::fromJson(reply.body).array());
    } else if(m_deployment == JiraDeployment::Server && (reply.status == 404 || reply.status == 405)) {
      // Server before 8.4.
      send("GET",
           QStringLiteral("/issue/createmeta?projectKeys=") + project + QStringLiteral("&expand=projects.issuetypes.fields"),
           {},
           [choose, done, project](const ApiResult& legacy) {
             const auto projects = QJsonDocument::fromJson(legacy.body).object().value(QStringLiteral("projects")).toArray();
             if(!legacy.ok || projects.size() != 1 || tickets::text(projects.first().toObject(), "key") != project) {
               done({}, legacy.ok ? tickets::changed() : legacy.error);
               return;
             }
             choose(projects.first().toObject().value(QStringLiteral("issuetypes")).toArray());
           });
    } else {
      done({}, reply.error);
    }
  });
}

void JiraProvider::lookupTicket(const QJsonObject& input, const TicketResult& done) {
  const auto key = tickets::text(input, "lookup").toUpper();
  const auto project = tickets::text(input, "project").toUpper();
  const auto title = tickets::text(input, "title");
  if(isConfigured() && !retired() && key.isEmpty() && !title.isEmpty() && tickets::jiraKey(project, project + QStringLiteral("-1"))) {
    ensureDeployment([this, title, project, done]() {
      const auto root = m_deployment == JiraDeployment::Server ? QStringLiteral("/search") : QStringLiteral("/search/jql");
      const auto jql = QStringLiteral("project = ") + project + QStringLiteral(" ORDER BY created DESC");
      const auto path =
          root + QStringLiteral("?maxResults=100&fields=summary,created,creator&jql=") + QString::fromLatin1(QUrl::toPercentEncoding(jql));
      send("GET", path, {}, [title, project, done](const ApiResult& reply) {
        const auto list = QJsonDocument::fromJson(reply.body).object().value(QStringLiteral("issues"));
        if(!reply.ok || !list.isArray()) {
          done({}, {}, reply.ok ? tickets::changed() : reply.error);
          return;
        }
        QJsonArray matches;
        for(const auto& item : list.toArray()) {
          const auto issue = item.toObject();
          const auto fields = issue.value(QStringLiteral("fields")).toObject();
          if(tickets::text(fields, "summary") != title) {
            continue;
          }
          const auto candidate = tickets::text(issue, "key");
          if(!tickets::jiraKey(project, candidate)) {
            done({}, {}, tickets::changed());
            return;
          }
          matches.append(
              QJsonObject{{QStringLiteral("key"), candidate},
                          {QStringLiteral("created"), tickets::text(fields, "created")},
                          {QStringLiteral("author"), tickets::text(fields.value(QStringLiteral("creator")).toObject(), "displayName")}});
        }
        ExternalTask result;
        result.details.insert(QStringLiteral("candidates"), matches);
        done(result, {}, matches.isEmpty() ? QStringLiteral("ticketForm.notFound") : QString());
      });
    });
    return;
  }
  if(!isConfigured() || retired() || !tickets::jiraKey(project, key)) {
    done({}, {}, tickets::invalid());
    return;
  }
  const auto preview = input.value(QStringLiteral("preview")).toBool();
  const auto epicField = tickets::text(input, "relation") == QLatin1String("epic") ? tickets::text(input, "epicField") : QString();
  const auto parent = tickets::text(input, "parent").toUpper();
  send("GET",
       QStringLiteral("/issue/") + key +
           (preview ? QStringLiteral("?fields=*all&expand=names,schema") : QStringLiteral("?expand=transitions")),
       {},
       [this, key, project, parent, done, epicField, preview](const ApiResult& r) {
         if(!r.ok) {
           done({}, {}, r.error);
           return;
         }
         const auto issue = QJsonDocument::fromJson(r.body).object();
         const auto fields = issue.value(QStringLiteral("fields")).toObject();
         const auto actual = epicField.isEmpty() ? tickets::text(fields.value(QStringLiteral("parent")).toObject(), "key")
                                                 : fields.value(epicField).toString().trimmed();
         if(!parent.isEmpty() && actual != parent) {
           done({}, {}, QStringLiteral("ticketForm.parentInvalid"));
           return;
         }
         const auto parsed =
             parseJiraIssues(QJsonDocument(QJsonObject{{QStringLiteral("issues"), QJsonArray{issue}}}).toJson(QJsonDocument::Compact),
                             m_baseUrl,
                             m_sprintField,
                             m_pointsFields,
                             m_checklistFields,
                             epicField.isEmpty() ? m_epicLinkField : epicField);
         if(parsed.size() != 1 || parsed.front().externalId != key || parsed.front().project != project || parsed.front().title.isEmpty()) {
           done({}, {}, tickets::changed());
           return;
         }
         auto result = parsed.front();
         if(preview) {
           result.details.insert(QStringLiteral("jiraFields"), previewFields(issue));
         }
         done(result, key, {});
       });
}

void JiraProvider::createTicket(const QJsonObject& input, const TicketCurrent& current, const TicketResult& done) {
  const auto title = tickets::text(input, "title");
  if(title.isEmpty() || !current || !current() || !issueCreationEnabled()) {
    done({}, {}, tickets::invalid());
    return;
  }
  ticketForm(input, [this, current, input, title, done](const QJsonObject& form, const QString& error) {
    if(!error.isEmpty() || !current() || !issueCreationEnabled() || tickets::text(form, "stamp") != tickets::text(input, "stamp")) {
      done({}, {}, error.isEmpty() ? tickets::changed() : error);
      return;
    }
    const auto project = tickets::text(form, "project");
    QJsonObject fields{{QStringLiteral("summary"), title},
                       {QStringLiteral("project"), QJsonObject{{QStringLiteral("key"), project}}},
                       {QStringLiteral("issuetype"), QJsonObject{{QStringLiteral("id"), tickets::text(form, "type")}}}};
    if(form.value(QStringLiteral("requiresParent")).toBool()) {
      if(tickets::text(form, "parentId").isEmpty()) {
        done({}, {}, QStringLiteral("ticketForm.parentInvalid"));
        return;
      }
      const auto epicField = tickets::text(form, "epicField");
      if(epicField.isEmpty()) {
        fields.insert(QStringLiteral("parent"), QJsonObject{{QStringLiteral("id"), tickets::text(form, "parentId")}});
      } else {
        fields.insert(epicField, tickets::text(form, "parent"));
      }
    }
    const bool server = m_deployment == JiraDeployment::Server;
    const auto body = input.value(QStringLiteral("body")).toString();
    if((!body.isEmpty() && !form.value(QStringLiteral("description")).toBool()) ||
       (body.trimmed().isEmpty() && form.value(QStringLiteral("requiresBody")).toBool()) ||
       !tickets::fillFields(
           fields, form.value(QStringLiteral("fields")).toArray(), input.value(QStringLiteral("values")).toObject(), server)) {
      done({}, {}, tickets::invalid());
      return;
    }
    if(!body.isEmpty()) {
      const auto encoded = server ? jiraDescriptionForServer(body, {}) : jiraDescriptionForCloud(body, {});
      if(!encoded.ok || encoded.value.isNull() || encoded.value.isUndefined()) {
        done({}, {}, QStringLiteral("ticketForm.format"));
        return;
      }
      fields.insert(QStringLiteral("description"), encoded.value);
    }
    // Deployment and the gateway have already been resolved on the metadata
    // GET. Never retry a create, even on a timeout or unknown response.
    const auto payload = QJsonDocument(QJsonObject{{QStringLiteral("fields"), fields}}).toJson(QJsonDocument::Compact);
    auto checked = input;
    checked.insert(QStringLiteral("epicField"), tickets::text(form, "epicField"));
    sendOnce("POST", QStringLiteral("/issue"), payload, [this, current, project, done, checked](const ApiResult& result) {
      if(!result.ok && result.status >= 400 && result.status < 500 && result.status != 408) {
        done({}, {}, result.error);
        return;
      }
      const auto key = tickets::text(QJsonDocument::fromJson(result.body).object(), "key");
      if(!result.ok || result.status != 201 || !tickets::jiraKey(project, key) || !current()) {
        done({}, key, tickets::unknown());
        return;
      }
      auto check = checked;
      check.insert(QStringLiteral("lookup"), key);
      lookupTicket(check, [done, key](const ExternalTask& task, const QString&, const QString& error) {
        done(task, key, error.isEmpty() ? QString() : tickets::unknown());
      });
    });
  });
}

void JiraProvider::transitionForm(const QString& externalId, const QString& column, const FormResult& done) {
  if(!isConfigured() || retired() || externalId.isEmpty() || column.isEmpty()) {
    done({}, tickets::invalid());
    return;
  }
  const auto path = QStringLiteral("/issue/") + QString::fromLatin1(QUrl::toPercentEncoding(externalId)) +
                    QStringLiteral("/transitions?expand=transitions.fields");
  send("GET", path, {}, [this, externalId, column, done](const ApiResult& reply) {
    if(!reply.ok) {
      done({}, reply.error);
      return;
    }
    const auto list = QJsonDocument::fromJson(reply.body).object().value(QStringLiteral("transitions")).toArray();
    QJsonArray options;
    for(const auto& item : list) {
      const auto transition = item.toObject();
      const auto id = tickets::text(transition, "id");
      const auto to = transition.value(QStringLiteral("to")).toObject();
      const auto target = tickets::text(to, "name");
      if(id.isEmpty() || target.isEmpty() || pickJiraTransition(QJsonArray{item}, column, m_statusOverrides, nullptr).isEmpty()) {
        continue;
      }
      const auto name = tickets::text(transition, "name");
      const auto fields = tickets::fields(transition.value(QStringLiteral("fields")), false, m_deployment == JiraDeployment::Server);
      options.append(QJsonObject{{QStringLiteral("id"), id},
                                 {QStringLiteral("label"), name.isEmpty() ? target : name},
                                 {QStringLiteral("status"), target},
                                 {QStringLiteral("statusId"), tickets::text(to, "id")},
                                 {QStringLiteral("fields"), fields}});
    }
    if(options.isEmpty()) {
      done({}, QStringLiteral("transition.missing"));
      return;
    }
    done(tickets::stamped(QJsonObject{{QStringLiteral("site"), m_baseUrl},
                                      {QStringLiteral("issue"), externalId},
                                      {QStringLiteral("column"), column},
                                      {QStringLiteral("choices"), options},
                                      {QStringLiteral("server"), m_deployment == JiraDeployment::Server}}),
         {});
  });
}

void JiraProvider::submitTransition(const QJsonObject& request, const TicketCurrent& current, const FormResult& done) {
  const auto externalId = tickets::text(request, "issue");
  const auto column = tickets::text(request, "column");
  const auto previous = tickets::text(request, "from");
  const auto choice = tickets::text(request, "id");
  if(!current || !current() || !isConfigured() || retired() || externalId.isEmpty() || previous.isEmpty() || choice.isEmpty()) {
    done({}, tickets::changed());
    return;
  }
  const auto path = QStringLiteral("/issue/") + QString::fromLatin1(QUrl::toPercentEncoding(externalId));
  const auto read = path + QStringLiteral("?fields=status");
  const auto statusOf = [externalId](const ApiResult& reply) {
    const auto issue = QJsonDocument::fromJson(reply.body).object();
    if(!reply.ok || tickets::text(issue, "key") != externalId) {
      return QJsonObject{};
    }
    return issue.value(QStringLiteral("fields")).toObject().value(QStringLiteral("status")).toObject();
  };
  send(
      "GET", read, {}, [this, request, current, done, externalId, column, previous, choice, path, read, statusOf](const ApiResult& before) {
        if(!before.ok || !current() || tickets::text(statusOf(before), "name") != previous) {
          done({}, before.ok ? tickets::changed() : before.error);
          return;
        }
        transitionForm(
            externalId,
            column,
            [this, request, current, done, choice, path, read, statusOf](const QJsonObject& form, const QString& error) {
              if(!error.isEmpty() || !current() || retired() || tickets::text(form, "stamp") != tickets::text(request, "stamp")) {
                done({}, error.isEmpty() ? tickets::changed() : error);
                return;
              }
              QJsonObject selected;
              for(const auto& option : form.value(QStringLiteral("choices")).toArray()) {
                if(tickets::text(option.toObject(), "id") == choice) {
                  selected = option.toObject();
                }
              }
              QJsonObject values;
              if(selected.isEmpty() || !tickets::fillFields(values,
                                                            selected.value(QStringLiteral("fields")).toArray(),
                                                            request.value(QStringLiteral("values")).toObject(),
                                                            m_deployment == JiraDeployment::Server)) {
                done({}, tickets::invalid());
                return;
              }
              QJsonObject payload{{QStringLiteral("transition"), QJsonObject{{QStringLiteral("id"), choice}}}};
              if(!values.isEmpty()) {
                payload.insert(QStringLiteral("fields"), values);
              }
              sendOnce("POST",
                       path + QStringLiteral("/transitions"),
                       QJsonDocument(payload).toJson(QJsonDocument::Compact),
                       [this, current, done, selected, read, statusOf](const ApiResult& write) {
                         if(!write.ok && write.status >= 400 && write.status < 500) {
                           done({}, write.error);
                           return;
                         }
                         if(!current() || retired()) {
                           done({}, QStringLiteral("transition.unknown"));
                           return;
                         }
                         // Even when the POST timed out, checking the resulting status is
                         // safe. Never issue another transition as a recovery action.
                         send("GET", read, {}, [done, selected, statusOf](const ApiResult& after) {
                           const auto status = statusOf(after);
                           const auto id = tickets::text(selected, "statusId");
                           if(!after.ok || tickets::text(status, "name") != tickets::text(selected, "status") ||
                              (!id.isEmpty() && id != tickets::text(status, "id"))) {
                             done({}, QStringLiteral("transition.unknown"));
                             return;
                           }
                           done(selected, {});
                         });
                       });
            });
      });
}

}  // namespace heap::integrations
