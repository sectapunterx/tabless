#include "git/TicketWaits.h"

#include <QRegularExpression>

#include <algorithm>

namespace heap::git {

namespace {

QString cleanHandle(QString h) {
  h = h.trimmed();
  if(h.startsWith(QLatin1Char('@'))) {
    h.remove(0, 1);
  }
  return h.toLower();
}

QString firstSnippetLine(const QString& body) {
  for(const QString& line : body.split(QLatin1Char('\n'))) {
    const QString t = line.trimmed();
    if(t.isEmpty() || t.startsWith(QLatin1Char('>'))) {
      continue;
    }
    return t.size() > 110 ? (t.left(107).trimmed() + QStringLiteral("…")) : t;
  }
  return {};
}

bool looksLikeQuestion(const QString& body) {
  for(const QString& line : body.split(QLatin1Char('\n'))) {
    const QString t = line.trimmed();
    if(t.isEmpty() || t.startsWith(QLatin1Char('>'))) {
      continue;
    }
    if(t.contains(QLatin1Char('?'))) {
      return true;
    }
  }
  return false;
}

}  // namespace

bool isSelfAuthor(const QString& author, const QStringList& myHandles) {
  const QString a = cleanHandle(author);
  if(a.isEmpty()) {
    return false;
  }
  for(const QString& raw : myHandles) {
    const QString h = cleanHandle(raw);
    if(!h.isEmpty() && a == h) {
      return true;
    }
  }
  return false;
}

bool bodyMentionsSelf(const QString& body, const QStringList& myHandles) {
  if(body.isEmpty()) {
    return false;
  }
  for(const QString& raw : myHandles) {
    const QString h = cleanHandle(raw);
    if(h.isEmpty()) {
      continue;
    }
    const QString esc = QRegularExpression::escape(h);
    // @handle (GitHub/GitLab/Gitea/Redmine/Markdown) or [~handle] (Jira wiki)
    const QRegularExpression rx(QStringLiteral(R"((?:(?<![A-Za-z0-9_.\-])@%1(?![A-Za-z0-9_\-])|\[~%1\]))").arg(esc),
                                QRegularExpression::CaseInsensitiveOption);
    if(rx.match(body).hasMatch()) {
      return true;
    }
  }
  return false;
}

TicketWaitReason judgeTicketWait(const Task& task,
                                 const QVector<TicketCommentInput>& comments,
                                 const QStringList& myHandles,
                                 const QDateTime& lastSeenAt,
                                 bool isDoneColumn) {
  TicketWaitReason out;
  if(task.archived || isDoneColumn || task.externalProvider.isEmpty()) {
    return out;
  }

  // Sort a copy chronologically so oldest-to-newest scanning is reliable.
  QVector<TicketCommentInput> sorted = comments;
  std::stable_sort(sorted.begin(), sorted.end(), [](const TicketCommentInput& a, const TicketCommentInput& b) {
    return a.createdAt < b.createdAt;
  });

  // Find the timestamp of my latest comment (if any).
  QDateTime lastMine;
  for(const TicketCommentInput& c : sorted) {
    if(isSelfAuthor(c.author, myHandles) && c.createdAt.isValid()) {
      lastMine = c.createdAt;
    }
  }

  for(const TicketCommentInput& c : sorted) {
    if(isSelfAuthor(c.author, myHandles)) {
      continue;
    }
    // Comments before my last reply are considered answered.
    if(lastMine.isValid() && c.createdAt.isValid() && c.createdAt <= lastMine) {
      continue;
    }
    // Comments already viewed after they arrived do not keep pinging.
    const bool mentioned = bodyMentionsSelf(c.body, myHandles);
    const bool asked = lastMine.isValid() && looksLikeQuestion(c.body);
    if(!mentioned && !asked) {
      continue;
    }
    if(lastSeenAt.isValid() && c.createdAt.isValid() && c.createdAt <= lastSeenAt) {
      continue;
    }
    out.waiting = true;
    if(mentioned) {
      out.mentioned = true;
    }
    if(asked) {
      out.question = true;
    }
    if(!out.since.isValid() || (c.createdAt.isValid() && c.createdAt < out.since)) {
      out.since = c.createdAt;
    }
    out.author = c.author;
    out.snippet = firstSnippetLine(c.body);
  }

  // Freshly assigned ticket: assigned to me and updated/created after lastSeenAt
  // (only if no comment wait already triggered, or combine as an extra flag).
  if(!task.assignee.isEmpty() && isSelfAuthor(task.assignee, myHandles)) {
    const QDateTime refTime = task.externalMeta.updatedAt.isValid()   ? task.externalMeta.updatedAt
                              : task.externalMeta.createdAt.isValid() ? task.externalMeta.createdAt
                                                                      : task.statusChangedAt;
    if(refTime.isValid() && (!lastSeenAt.isValid() || refTime > lastSeenAt)) {
      // Only treat as "newly assigned" when the user hasn't started working on it yet.
      if(!lastMine.isValid() && task.trackedSeconds == 0 && task.branch.isEmpty()) {
        out.waiting = true;
        out.assigned = true;
        if(!out.since.isValid() || refTime < out.since) {
          out.since = refTime;
        }
      }
    }
  }

  return out;
}

}  // namespace heap::git
