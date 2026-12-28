#include "integrations/JiraProvider.h"
#include "integrations/TicketForm.h"

#include <QSet>
#include <QTimeZone>

#include <algorithm>
#include <utility>

namespace heap::integrations {
namespace {

using tickets::text;

QString userOf(const QJsonObject& person) {
  for(const char* key : {"accountId", "key", "name"}) {
    const auto id = text(person, key);
    if(!id.isEmpty()) {
      return id;
    }
  }
  return {};
}

qint64 worklogStart(QString stamp) {
  // Both deployments return an explicit UTC offset, often without a colon.
  static const QRegularExpression compact(QStringLiteral(R"(([+-]\d{2})(\d{2})$)"));
  const auto match = compact.match(stamp);
  if(match.hasMatch()) {
    stamp.insert(stamp.size() - 2, QChar(':'));
  }
  const auto at = QDateTime::fromString(stamp, Qt::ISODate);
  if(!at.isValid() || at.timeSpec() == Qt::LocalTime) {
    return -1;
  }
  return at.toSecsSinceEpoch();
}

QString started(qint64 when, const QString& zoneName) {
  const QTimeZone zone(zoneName.toUtf8());
  const auto dt = QDateTime::fromSecsSinceEpoch(when, zone.isValid() ? zone : QTimeZone::utc());
  return tickets::jiraDateTime(dt);
}

bool numeric(const QString& value) {
  return value.toULongLong() > 0 && QString::number(value.toULongLong()) == value;
}

QString issuePath(const QJsonObject& form) {
  return QStringLiteral("/issue/") + text(form, "issue") + QStringLiteral("/worklog");
}

// A receipt never contains the user's notes, issue body or credentials.
QJsonObject receipt(const QJsonObject& form, const QString& id = {}) {
  QJsonObject entry;
  for(const char* field : {"site", "issue", "viewer", "at", "seconds"}) {
    entry.insert(QLatin1String(field), form.value(QLatin1String(field)));
  }
  if(!id.isEmpty()) {
    entry.insert(QStringLiteral("id"), id);
  }
  return entry;
}

void propose(QJsonObject form, const QJsonArray& rows, const JiraProvider::FormResult& done) {
  const auto from = form.value(QStringLiteral("from")).toInteger();
  const auto until = from + form.value(QStringLiteral("duration")).toInt();
  const auto viewer = text(form, "viewer");
  const auto issue = text(form, "issue");
  QSet<QString> ids;
  QVector<QPair<qint64, qint64>> logged;
  QHash<qint64, QStringList> match;
  const auto history = form.value(QStringLiteral("history")).toArray();
  QHash<QString, QPair<qint64, int>> seen;
  for(const auto& item : rows) {
    const auto row = item.toObject();
    const auto id = text(row, "id");
    const auto owner = userOf(row.value(QStringLiteral("author")).toObject());
    const auto issueId = text(row, "issueId");
    if(!numeric(id) || ids.contains(id) || (!issueId.isEmpty() && issueId != issue) || owner.isEmpty()) {
      done({}, QStringLiteral("worklog.incomplete"));
      return;
    }
    ids.insert(id);
    if(owner != viewer) {
      continue;
    }
    const auto start = worklogStart(text(row, "started"));
    const int seconds = row.value(QStringLiteral("timeSpentSeconds")).toInt();
    if(start < 0 || seconds <= 0) {
      done({}, QStringLiteral("worklog.incomplete"));
      return;
    }
    match[start].append(id);
    seen.insert(id, {start, seconds});
    if(start < until && start + seconds > from) {
      logged.append({std::max(from, start), std::min(until, start + seconds)});
    }
  }
  QJsonArray checked;
  QSet<QString> receipts;
  for(const auto& before : history) {
    auto entry = before.toObject();
    const auto at = entry.value(QStringLiteral("at")).toInteger();
    const auto seconds = entry.value(QStringLiteral("seconds")).toInt();
    const auto id = text(entry, "id");
    if(text(entry, "viewer") != viewer || text(entry, "issue") != issue || text(entry, "site") != text(form, "site")) {
      done({}, QStringLiteral("worklog.changed"));
      return;
    }
    if(id.isEmpty()) {
      // A timeout may leave a POST committed. A complete, exact match is
      // required to release the pending segment, even after restarting.
      const auto options = match.value(at);
      if(options.size() != 1 || seen.value(options.constFirst()).second != seconds) {
        done({}, QStringLiteral("worklog.pending"));
        return;
      }
      entry.insert(QStringLiteral("id"), options.constFirst());
    } else if(!seen.contains(id) || seen.value(id).first != at || seen.value(id).second != seconds) {
      done({}, QStringLiteral("worklog.modified"));
      return;
    }
    // A user can correct a timer after publishing it. Extending an interval
    // can expose a new gap. Moving its published part is not more work.
    if(at < from || seconds <= 0 || at > until - seconds || receipts.contains(text(entry, "id"))) {
      done({}, QStringLiteral("worklog.moved"));
      return;
    }
    receipts.insert(text(entry, "id"));
    checked.append(entry);
  }

  // Subtract the union of my existing worklogs on this issue. If there are
  // several gaps the first is offered now. Each further gap needs its own
  // confirmation and a fresh server read.
  std::sort(logged.begin(), logged.end());
  qint64 cursor = from;
  qint64 uncovered = 0;
  qint64 at = 0;
  int duration = 0;
  const auto gap = [&](qint64 end) {
    if(end <= cursor) {
      return;
    }
    if(duration == 0) {
      at = cursor;
      duration = static_cast<int>(end - cursor);
    }
    uncovered += end - cursor;
  };
  for(const auto& interval : std::as_const(logged)) {
    gap(interval.first);
    cursor = std::max(cursor, interval.second);
  }
  gap(until);
  form.insert(QStringLiteral("at"), at);
  form.insert(QStringLiteral("seconds"), duration);
  form.insert(QStringLiteral("uncovered"), uncovered);
  form.insert(QStringLiteral("started"), duration ? started(at, text(form, "zone")) : QString());
  form.insert(QStringLiteral("history"), checked);
  if(duration) {
    form.insert(QStringLiteral("reservation"), receipt(form));
  }
  done(form, {});
}

}  // namespace

void JiraProvider::worklogPage(const QJsonObject& form,
                               const TicketCurrent& current,
                               const FormResult& done,
                               int offset,
                               int previousTotal,
                               const QJsonArray& previous) {
  if(!current()) {
    done({}, QStringLiteral("worklog.changed"));
    return;
  }
  const auto path = issuePath(form) + QStringLiteral("?startAt=%1&maxResults=100").arg(offset);
  send("GET", path, {}, [this, form, current, done, offset, previousTotal, previous](const ApiResult& result) {
    if(!current() || !result.ok) {
      done({}, result.ok ? QStringLiteral("worklog.changed") : result.error);
      return;
    }
    const auto page = QJsonDocument::fromJson(result.body).object();
    const auto rows = page.value(QStringLiteral("worklogs"));
    const int total = page.value(QStringLiteral("total")).toInt(-1);
    const int next = offset + static_cast<int>(rows.toArray().size());
    if(!rows.isArray() || total < 0 || total > 10000 || (previousTotal >= 0 && total != previousTotal) ||
       page.value(QStringLiteral("startAt")).toInt(-1) != offset || next > total || (next < total && next == offset)) {
      done({}, QStringLiteral("worklog.incomplete"));
      return;
    }
    auto all = previous;
    for(const auto& item : rows.toArray()) {
      const auto row = item.toObject();
      // Retain only the fields used for identity and overlap. Comments
      // on unrelated worklogs are not copied into a local cache.
      QJsonObject minimal;
      for(const char* field : {"id", "issueId", "author", "started", "timeSpentSeconds"}) {
        minimal.insert(QLatin1String(field), row.value(QLatin1String(field)));
      }
      all.append(minimal);
    }
    if(next < total) {
      worklogPage(form, current, done, next, total, all);
      return;
    }
    propose(form, all, done);
  });
}

void JiraProvider::worklogForm(const QJsonObject& request, const TicketCurrent& current, const FormResult& done) {
  const auto key = text(request, "key");
  const auto project = text(request, "project");
  const auto start = request.value(QStringLiteral("from")).toInteger();
  const int duration = request.value(QStringLiteral("duration")).toInt();
  if(!current || !current() || !isConfigured() || retired() || !tickets::jiraKey(project, key) || ticketSite() != text(request, "site") ||
     start <= 0 || duration <= 0 || start > QDateTime::currentSecsSinceEpoch() - duration) {
    done({}, QStringLiteral("worklog.changed"));
    return;
  }
  send("GET", QStringLiteral("/myself"), {}, [this, request, current, done, key, project](const ApiResult& me) {
    const auto user = QJsonDocument::fromJson(me.body).object();
    const auto viewer = userOf(user);
    if(!me.ok || !current() || viewer.isEmpty() || !user.value(QStringLiteral("active")).toBool(true)) {
      done({}, me.ok ? QStringLiteral("worklog.changed") : me.error);
      return;
    }
    auto form = request;
    form.insert(QStringLiteral("viewer"), viewer);
    form.insert(QStringLiteral("actor"), text(user, "displayName"));
    form.insert(QStringLiteral("zone"), text(user, "timeZone"));
    const auto path = QStringLiteral("/issue/") + key + QStringLiteral("?fields=project");
    send("GET", path, {}, [this, form, current, done, key, project](const ApiResult& result) mutable {
      const auto issue = QJsonDocument::fromJson(result.body).object();
      const auto issueProject = issue.value(QStringLiteral("fields")).toObject().value(QStringLiteral("project")).toObject();
      if(!result.ok || !current() || text(issue, "key") != key || text(issueProject, "key") != project || !numeric(text(issue, "id"))) {
        done({}, result.ok ? QStringLiteral("worklog.changed") : result.error);
        return;
      }
      form.insert(QStringLiteral("issue"), text(issue, "id"));
      const auto permissions = QStringLiteral("/mypermissions?permissions=WORK_ON_ISSUES&issueKey=") + key;
      send("GET", permissions, {}, [this, form, current, done](const ApiResult& access) mutable {
        const auto granted = QJsonDocument::fromJson(access.body)
                                 .object()
                                 .value(QStringLiteral("permissions"))
                                 .toObject()
                                 .value(QStringLiteral("WORK_ON_ISSUES"))
                                 .toObject()
                                 .value(QStringLiteral("havePermission"))
                                 .toBool();
        if(!access.ok || !current()) {
          done({}, access.ok ? QStringLiteral("worklog.changed") : access.error);
          return;
        }
        form.insert(QStringLiteral("allowed"), granted);
        worklogPage(form, current, done);
      });
    });
  });
}

void JiraProvider::submitWorklog(const QJsonObject& request,
                                 const QJsonObject& preview,
                                 const TicketCurrent& current,
                                 const FormResult& done) {
  if(!m_worklogEnabled || !current || !current() || !preview.value(QStringLiteral("allowed")).toBool() ||
     preview.value(QStringLiteral("seconds")).toInt() <= 0) {
    done({}, QStringLiteral("worklog.changed"));
    return;
  }
  worklogForm(request, current, [this, request, preview, current, done](const QJsonObject& form, const QString& error) {
    if(!error.isEmpty() || !current() || !m_worklogEnabled || form != preview) {
      done({}, error.isEmpty() ? QStringLiteral("worklog.changed") : error);
      return;
    }
    const QJsonObject body{{QStringLiteral("started"), text(form, "started")},
                           {QStringLiteral("timeSpentSeconds"), form.value(QStringLiteral("seconds"))}};
    const auto path = issuePath(form) + QStringLiteral("?adjustEstimate=leave");
    // All reads have selected the right API root. Never replay a worklog
    // POST, including a scoped-token gateway fallback after an auth error.
    sendOnce(
        "POST", path, QJsonDocument(body).toJson(QJsonDocument::Compact), [this, request, form, current, done](const ApiResult& result) {
          if(!result.ok && result.status >= 400 && result.status < 500 && result.status != 408) {
            done({}, result.error);
            return;
          }
          const QJsonObject pending{{QStringLiteral("uncertain"), true}};
          if(!current()) {
            done(pending, QStringLiteral("worklog.pending"));
            return;
          }
          const auto response = QJsonDocument::fromJson(result.body).object();
          const auto id = text(response, "id");
          auto verification = request;
          auto history = form.value(QStringLiteral("history")).toArray();
          history.append(receipt(form, numeric(id) ? id : QString()));
          verification.insert(QStringLiteral("history"), history);
          worklogForm(verification, current, [done, pending, form](const QJsonObject& checked, const QString& reason) {
            if(!reason.isEmpty() || text(checked, "viewer") != text(form, "viewer") || text(checked, "issue") != text(form, "issue")) {
              done(pending, QStringLiteral("worklog.pending"));
              return;
            }
            done(checked, {});
          });
        });
  });
}

}  // namespace heap::integrations
