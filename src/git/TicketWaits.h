#pragma once

#include "Models.h"

#include <QDateTime>
#include <QString>
#include <QStringList>
#include <QVector>

// Pure "Waiting on me" rules for tracker issues (PLAN 6a).
//
// Evaluates whether a tracker task currently needs the developer's response:
//   1. Mentioned in a recent comment after the user's last comment (or never replied).
//   2. Someone asked a question (`?`) after the user's last comment.
//   3. Freshly assigned to the user since `lastSeenAt` (or unseen newly synced issue).
//
// Pure & deterministic with explicit `now` — zero network calls.
namespace heap::git {

struct TicketCommentInput {
  QString author;  // login / handle / display name
  QString body;
  QDateTime createdAt;
};

struct TicketWaitReason {
  bool waiting = false;
  bool mentioned = false;
  bool question = false;
  bool assigned = false;
  QDateTime since;  // oldest waiting reason timestamp
  QString snippet;  // short preview of the waiting comment
  QString author;   // who is waiting
};

// Matches a comment author against the user's known logins/handles (case-insensitive).
bool isSelfAuthor(const QString& author, const QStringList& myHandles);

// Checks whether `body` mentions any of `myHandles` as `@handle` or `[~handle]`.
bool bodyMentionsSelf(const QString& body, const QStringList& myHandles);

// Evaluates a single tracker task + its cached comments against `myHandles`
// and `lastSeenAt`. Done/archived tasks are never waiting.
TicketWaitReason judgeTicketWait(const Task& task,
                                 const QVector<TicketCommentInput>& comments,
                                 const QStringList& myHandles,
                                 const QDateTime& lastSeenAt,
                                 bool isDoneColumn);

}  // namespace heap::git
