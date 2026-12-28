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

// A search-box query with its date literals resolved and its free text
// separated out, ready to test rows against.
//
// The grammar, as the board's search box reads it:
//
//   status:blocked            a column, by id, by name or by the name's slug —
//   status:"code review"      what the board shows, not only the internal id
//   status:in-progress
//   priority:P0,P1            comma = any of; "p0 p1" and "p0,p1" too —
//                             a task has one priority, so repeated
//                             priority:/status: clauses mean either (A1-25)
//   priority:none             no priority (A1-26)
//   tag:infra   #infra        a label
//   mention:@ada              the assignee, or an @name in the text
//   due:today  due:overdue    (deadline: is the same field) today, overdue,
//   due:week   due:<7d        this week, relative/absolute comparisons,
//   due:friday due:none       anything the date parser reads, or no date
//   is:open  is:done  is:archived  is:overdue  is:recurring
//   is:tracker  is:local      a tracker's card / my own task (A1-26)
//   source:jira               a card from that tracker
//   is:someday                parked for "someday"
//   is:unscheduled            open, not someday, with no "when"
//   is:blocked                an open card blocks it (APP-240)
//   scheduled:today           "when", read like due: (today, tomorrow, week,
//   scheduled:none            none, a date, <date, >date) (APP-250)
//   estimate:none             no estimate; estimate:<30m estimate:>2h
//   estimate:1.5h             (m / h / ч / м; a bare number is minutes)
//   branch:login              a part of the branch name; branch:none
//   has:notes has:draft       my notepad, a comment draft, a checklist,
//   has:checklist has:links   links drawn by hand (APP-236…241)
//   #tag also matches my own tags (APP-239)
//   sprint:current  sprint:none  sprint:14   a Jira sprint (APP-255): the
//                             active one, none, or a part of its name
//   -clause   -#tag  -word    negation
//   source:jira (p0 OR p1)    nested groups, AND binds more tightly than OR
//   a OR b    a | b           either side (clauses on each side are ANDed;
//                             a side's words are one of its clauses)
//
// Tokens that are not clauses stay free text, so `status:blocked login`
// narrows by status *and* by the word "login". A `word:word` token whose field
// is not one of the above is kept as text too (a URL, "note:foo"), but it is
// reported, as is a clause whose value cannot mean anything (an unknown column,
// P9, an unreadable date): unknownClauses() is what the search box shows, so a
// typo reads as a typo rather than as an empty board.
class TaskQuery {
 public:
  // `today` anchors relative dates ("friday", "3d"). `statuses` is the board's
  // column list ([{id, name}]) so a status can be named as the UI shows it;
  // without it only ids match.
  // `newIds` is what `is:new` matches: the cards the latest sync brought in
  // (APP-180). The caller owns that set; a CLI run has none.
  // `strictStatus` is for a saved view's stored query: a `status:` naming a
  // column that no longer exists matches nothing instead of being dropped, so
  // a view on a deleted column is empty rather than every task
  // (IDIOT-TASKS-11). It is reported in unknownClauses() either way.
  static TaskQuery compile(const QString& text,
                           const QDate& today,
                           const QVariantList& statuses = {},
                           const QStringList& newIds = {},
                           bool strictStatus = false);

  // True when at least one clause (or a negated word) was recognised. False
  // means the text was ordinary search terms and `freeText()` is all of it.
  bool isQuery() const {
    return m_isQuery;
  }

  // The tokens that were not clauses, lowercased and space-joined. Empty when
  // the whole input was clauses.
  QString freeText() const {
    return m_freeText;
  }

  // What the user typed that looks like a clause but means nothing — each
  // entry is the token as typed. Empty for a clean query.
  QStringList unknownClauses() const {
    return m_unknown;
  }

  // Does this task satisfy the query? A query with no clauses matches
  // everything, so free-text-only input leaves the caller to do its own
  // substring test. `haystack` is the task's lowercased search text (the
  // model's cached one); empty = built from the task. Search words are only
  // matched here when an OR split them into groups — otherwise they are all
  // in freeText().
  bool matches(const Task& t, const QString& haystack = QString()) const;

  // `is:blocked` needs to know which cards an open card blocks — a fact about
  // other rows. The caller hands the set over (openlyBlockedIds below) when
  // usesBlocked() says the query asks.
  bool usesBlocked() const {
    return m_usesBlocked;
  }

  void setBlockedIds(QSet<QString> ids) {
    m_blocked = std::move(ids);
  }

  // `is:archived` asks for the archived cards the callers otherwise drop
  // before the query sees them; the board lets them through (IDIOT-TASKS-9).
  bool asksArchived() const {
    return m_asksArchived;
  }

  // Is the task in a column of the Done kind, as `statuses` told compile()?
  bool isDone(const Task& t) const {
    return m_doneIds.contains(t.status);
  }

  // Every column id a `status:` clause named, negated ones included.
  QSet<QString> statusIds() const;

 private:
  struct Clause {
    QString field;
    Op op = Op::Eq;
    QStringList values;       // lowercased
    QSet<QString> exactIds;   // Exact column ids for `status`, or local task ids for `id`.
    QDate date;               // resolved for `deadline`; invalid otherwise
    QDate dateTo;             // `deadline:week`: the end of the range
    QString special;          // `deadline`: "none" | "overdue" | "range"
    int minutes = 0;          // `estimate`: the value compared against
    bool negate = false;
    int nested = -1;
  };

  struct Group {
    QVector<Clause> clauses;
    int next = -1;
    qsizetype mergeStart = 0;
  };

  bool clauseMatches(const Clause& c, const Task& t, const QString& haystack) const;
  static bool mergeSingleValued(Group& group, const Clause& cl);

  // OR of AND groups, with child groups in the same vector.
  QVector<Group> m_groups;
  bool m_malformed = false;
  QString m_freeText;
  QStringList m_unknown;
  QDate m_today;
  QSet<QString> m_newIds;
  QSet<QString> m_blocked;
  // The board's columns of the Done kind (IDIOT-TASKS-10).
  QSet<QString> m_doneIds{QStringLiteral("done")};
  bool m_isQuery = false;
  bool m_usesBlocked = false;
  bool m_asksArchived = false;
};

// The fields a clause may name, for the UI to hint with. Sorted.
QStringList queryFields();

// Search text as it is compared: lower case, «ё» read as «е» — most people
// type е for ё (A3-11). Both the haystacks and the typed words go through it.
QString foldSearch(const QString& text);

// Does the haystack hold the free text? A whole ticket key ("sd-105") is
// matched as a key: "SD-1050" does not answer it (A3-23).
bool textMatches(const QString& haystack, const QString& freeText);

// Ids of the tasks some open card blocks ("blocks" links whose source is
// neither done nor archived). `isDone` says what done means on this board.
QSet<QString> openlyBlockedIds(const QVector<Task>& tasks, const std::function<bool(const Task&)>& isDone);

}  // namespace heap::query
