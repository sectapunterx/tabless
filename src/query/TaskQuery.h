#pragma once

#include "Models.h"

#include <QDate>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>

#include <functional>

namespace heap::query {

enum class Op { Eq, In, Lt, Le, Gt, Ge };

// A search-box query with its date literals resolved and its AST built, ready
// to test rows against.
//
// Supported syntax:
//   status:blocked            column by id, name or slug
//   status:"code review"      quoted value with spaces
//   priority:P0,P1            comma = any of; comparison ops priority:<=P1
//   priority:none             no priority
//   tag:infra   #infra        label or local tag
//   mention:@ada              assignee or @name in text
//   assignee:me|none|<sub >   assignee
//   author:<sub|none|me>      tracker author
//   project:<sub|none>        tracker project
//   type:<sub|none>           tracker issue type
//   due:today  due:overdue    (deadline: is alias) today, overdue, week, -7d, <7d, ISO/NL date
//   scheduled:today|none|...  planned date
//   created:<date / updated:  created / updated date comparisons
//   estimate:none|<30m|>1.5h  estimate minutes
//   branch:login|none         branch substring
//   sprint:current|none|14    Jira sprint
//   source:jira|local         tracker provider
//   has:notes|draft|checklist|links|tags|priority|estimate|due|branch|attachments|pr
//   is:open|done|closed|archived|overdue|recurring|undated|new|someday|unscheduled|blocked|tracker|local|pr|conflict
//   Russian field aliases: статус:, приоритет:, тег:, срок:, исполнитель:, автор:, проект:, тип:
//   (a OR b) AND -c           parentheses grouping, case-insensitive AND/OR/|, branch-scoped negation
//   "quoted phrase"           contiguous phrase match
//   word1 word2               unquoted words are ANDed in any order
class TaskQuery {
 public:
  // `today` anchors relative dates ("friday", "3d", "-7d").
  // `statuses` is the board's column list ([{id, name, category}]).
  // `newIds` is what `is:new` matches (cards the latest sync brought in).
  // `strictStatus` is for a saved view's stored query: a `status:` naming a
  // deleted column matches nothing instead of being dropped.
  // `weekStart` is the ISO weekday (1=Monday .. 7=Sunday) for `due:week` / `scheduled:week`.
  // `meNames` holds the current user's name/login variants for `assignee:me` / `author:me`.
  static TaskQuery compile(const QString& text,
                           const QDate& today,
                           const QVariantList& statuses = {},
                           const QStringList& newIds = {},
                           bool strictStatus = false,
                           int weekStart = 1,
                           const QStringList& meNames = {});

  // True when at least one clause, operator, grouping, phrase, or negation was recognised.
  bool isQuery() const {
    return m_isQuery;
  }

  // Unquoted free-text words (folded, space-joined) when the query is a simple
  // top-level conjunction with no OR/parens/phrases. Empty when evaluated inside matches().
  QString freeText() const {
    return m_freeText;
  }

  // Tokens that looked like clauses or had syntax errors (e.g. unknown field,
  // unknown column, invalid priority/date/estimate, unmatched parenthesis).
  QStringList unknownClauses() const {
    return m_unknown;
  }

  // Does this task satisfy the query? `haystack` is the task's folded search
  // text (the model's cached one); empty = built from the task.
  bool matches(const Task& t, const QString& haystack = QString()) const;

  bool usesBlocked() const {
    return m_usesBlocked;
  }

  void setBlockedIds(QSet<QString> ids) {
    m_blocked = std::move(ids);
  }

  bool asksArchived() const {
    return m_asksArchived;
  }

  bool isDone(const Task& t) const {
    return m_doneIds.contains(t.status);
  }

  // Every column id a `status:` clause named, negated ones included.
  QSet<QString> statusIds() const;

 private:
  struct Clause {
    QString field;
    Op op = Op::Eq;
    QStringList values;       // folded/lowercased
    QSet<QString> statusIds;  // `status`: the column ids the values named
    QDate date;               // resolved date; invalid otherwise
    QDate dateTo;             // `week`: end of range
    QString special;          // "none" | "overdue" | "range"
    int minutes = 0;          // `estimate`: minutes compared against
    bool negate = false;
  };

  enum class NodeKind { Clause, Word, Phrase, Not, And, Or };

  struct Node {
    NodeKind kind = NodeKind::Clause;
    Clause clause;
    QString text;  // for Word / Phrase (folded)
    QVector<int> children;
  };

  bool clauseMatches(const Clause& c, const Task& t, const QString& haystack) const;
  bool evalNode(int idx, const Task& t, const QString& haystack) const;
  static bool mergeSingleValued(QVector<Node>& nodes, QVector<int>& groupChildren, const Clause& cl);

  QVector<Node> m_nodes;
  int m_root = -1;
  QString m_freeText;
  QStringList m_unknown;
  QDate m_today;
  QSet<QString> m_newIds;
  QSet<QString> m_blocked;
  QSet<QString> m_doneIds{QStringLiteral("done")};
  QSet<QString> m_meNames;
  QSet<QString> m_statusIds;
  bool m_isQuery = false;
  bool m_usesBlocked = false;
  bool m_asksArchived = false;
};

// The fields a clause may name, for the UI to hint with. Sorted.
QStringList queryFields();

// Search text as it is compared: lower case, «ё» read as «е».
QString foldSearch(const QString& text);

// Does the haystack hold all space-separated words of `freeText` (in any order)?
// A whole ticket key ("sd-105") is matched with digit boundary ("sd-1050" does
// not match it).
bool textMatches(const QString& haystack, const QString& freeText);

// Exact contiguous phrase match with ticket-key boundary protection when the
// phrase itself is a single ticket key.
bool phraseMatches(const QString& haystack, const QString& phrase);

// Ids of the tasks some open card blocks ("blocks" links whose source is
// neither done nor archived). `isDone` says what done means on this board.
QSet<QString> openlyBlockedIds(const QVector<Task>& tasks, const std::function<bool(const Task&)>& isDone);

}  // namespace heap::query
