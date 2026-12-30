#include "board/ColumnCategory.h"
#include "chrono/ChronoParser.h"
#include "local/DisplayDates.h"
#include "local/Effective.h"
#include "query/ExpressionSyntax.h"
#include "query/TaskQuery.h"

#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QUrl>

namespace heap::query {

namespace {

const QSet<QString>& knownFields() {
  static const QSet<QString> f = {QStringLiteral("status"),
                                  QStringLiteral("id"),
                                  QStringLiteral("remote"),
                                  QStringLiteral("priority"),
                                  QStringLiteral("deadline"),
                                  QStringLiteral("due"),
                                  QStringLiteral("profile"),
                                  QStringLiteral("mention"),
                                  QStringLiteral("tag"),
                                  QStringLiteral("is"),
                                  QStringLiteral("scheduled"),
                                  QStringLiteral("estimate"),
                                  QStringLiteral("branch"),
                                  QStringLiteral("has"),
                                  QStringLiteral("sprint"),
                                  QStringLiteral("source"),
                                  QStringLiteral("sort"),
                                  QStringLiteral("limit")};
  return f;
}

// Whitespace-separated tokens, except that a double-quoted run stays one token
// including its quotes, so "OR" can still mean the literal word.
QStringList tokenize(const QString& text, bool& unclosedQuote) {
  QStringList out;
  QString cur;
  bool quoted = false;
  // Brackets delimit groups at word boundaries. Keep function names,
  // URLs, ordinary prose and quoted names such as "QA (staging)" intact.
  static const QRegularExpression kBool(QStringLiteral(R"((?:^|\s)(?:AND|OR|И|ИЛИ|\|)(?:\s|$))"),
                                        QRegularExpression::CaseInsensitiveOption);
  const bool grouped = (text.contains(QLatin1Char('(')) || text.contains(QLatin1Char(')'))) &&
                       (text.contains(QLatin1Char(':')) || text.contains(QLatin1Char('=')) || kBool.match(text).hasMatch());
  int depth = 0;
  int literal = 0;
  auto finish = [&] {
    if(!cur.isEmpty()) {
      out << cur;
      cur.clear();
    }
    literal = 0;
  };
  for(const QChar c : text) {
    if(c == QLatin1Char('"')) {
      quoted = !quoted;
    } else if(!quoted) {
      if(c.isSpace()) {
        finish();
        continue;
      }
      if(grouped && c == QLatin1Char('(')) {
        if(cur.isEmpty() || cur == QLatin1String("-")) {
          out << (cur + c);
          cur.clear();
          ++depth;
          continue;
        }
        ++literal;
      } else if(grouped && c == QLatin1Char(')')) {
        if(literal > 0) {
          --literal;
        } else if(depth > 0 || !cur.contains(QLatin1String("://"))) {
          finish();
          out << QString(c);
          --depth;
          continue;
        }
      }
    }
    cur.append(c);
  }
  finish();
  unclosedQuote = quoted;
  // Saved filters and command-palette queries can bypass TopBar. Accept
  // Jira's common status = "On Hold" syntax here too, without rewriting
  // quoted free text. Equality names the tracker, ':' the local column.
  if(text.contains(QLatin1Char('='))) {
    static const QRegularExpression eq(QStringLiteral("^(-?)(?:status|статус)(?:=(.*))?$"), QRegularExpression::CaseInsensitiveOption);
    for(qsizetype i = 0; i < out.size(); ++i) {
      const auto m = eq.match(out.at(i));
      if(!m.hasMatch()) {
        continue;
      }
      qsizetype last = i;
      QString rhs = m.captured(2);
      if(m.capturedStart(2) < 0) {
        if(!out.value(i + 1).startsWith(QChar('='))) {
          continue;
        }
        rhs = out.at(++last).mid(1);
      }
      if(rhs.isEmpty() && last + 1 < out.size()) {
        rhs = out.at(++last);
      }
      out[i] = m.captured(1) + QStringLiteral("remote:") + rhs;
      if(last > i) {
        out.remove(i + 1, last - i);
      }
    }
  }
  return out;
}

// "Code Review" → "code-review": how a column name is typed without quotes.
QString slug(const QString& s) {
  QString out;
  for(const QChar c : s.toLower()) {
    out.append(c.isLetterOrNumber() ? c : QChar('-'));
  }
  static const QRegularExpression dashes(QStringLiteral("-+"));
  out.replace(dashes, QStringLiteral("-"));
  while(out.startsWith(QLatin1Char('-'))) {
    out.remove(0, 1);
  }
  while(out.endsWith(QLatin1Char('-'))) {
    out.chop(1);
  }
  return out;
}

// A token of the shape `field:value` with a word for a field — as opposed to a
// URL ("https://…"), a time ("10:30") or a lone colon.
bool looksLikeFieldToken(const QString& token, QString* field, QString* value) {
  static const QRegularExpression rx(QStringLiteral("^([A-Za-zА-Яа-яЁё]+):(.+)$"));
  const QRegularExpressionMatch m = rx.match(token);
  if(!m.hasMatch() || m.captured(2).startsWith(QStringLiteral("//"))) {
    return false;
  }
  *field = m.captured(1).toLower();
  static const QHash<QString, QString> aliases{{QStringLiteral("статус"), QStringLiteral("status")},
                                               {QStringLiteral("колонка"), QStringLiteral("status")},
                                               {QStringLiteral("column"), QStringLiteral("status")},
                                               {QStringLiteral("план"), QStringLiteral("scheduled")},
                                               {QStringLiteral("оценка"), QStringLiteral("estimate")},
                                               {QStringLiteral("задачи"), QStringLiteral("is")},
                                               {QStringLiteral("tasks"), QStringLiteral("is")},
                                               {QStringLiteral("есть"), QStringLiteral("has")},
                                               {QStringLiteral("ветка"), QStringLiteral("branch")},
                                               {QStringLiteral("спринт"), QStringLiteral("sprint")},
                                               {QStringLiteral("профиль"), QStringLiteral("profile")},
                                               {QStringLiteral("лимит"), QStringLiteral("limit")},
                                               {QStringLiteral("сортировка"), QStringLiteral("sort")},
                                               {QStringLiteral("упоминает"), QStringLiteral("mention")},
                                               {QStringLiteral("приоритет"), QStringLiteral("priority")},
                                               {QStringLiteral("трекер"), QStringLiteral("remote")},
                                               {QStringLiteral("метка"), QStringLiteral("tag")},
                                               {QStringLiteral("источник"), QStringLiteral("source")},
                                               {QStringLiteral("срок"), QStringLiteral("due")}};
  *field = aliases.value(*field, *field);
  *value = m.captured(2);
  return true;
}

// Strip a leading comparison operator from `spec`.
Op takeOp(QString& spec) {
  if(spec.startsWith(QLatin1String("<="))) {
    spec = spec.mid(2);
    return Op::Le;
  }
  if(spec.startsWith(QLatin1String(">="))) {
    spec = spec.mid(2);
    return Op::Ge;
  }
  if(spec.startsWith(QLatin1Char('<'))) {
    spec = spec.mid(1);
    return Op::Lt;
  }
  if(spec.startsWith(QLatin1Char('>'))) {
    spec = spec.mid(1);
    return Op::Gt;
  }
  return Op::Eq;
}

// Resolve a `deadline:` value to a date. Accepts what the app's own date
// parser accepts ("friday", "tomorrow", "in 2 days", "2026-09-24") plus the
// bare "3d" shorthand a query language is expected to have.
// "@week", "@today", "@tomorrow" and their Russian words: the plan they name,
// as a scheduled: value; empty for any other token.
QString shorthandWhen(const QString& token) {
  if(token.size() < 2 || !token.startsWith(QLatin1Char('@'))) {
    return {};
  }
  static const QHash<QString, QString> kWhen = {{QStringLiteral("week"), QStringLiteral("week")},
                                                {QStringLiteral("неделя"), QStringLiteral("week")},
                                                {QStringLiteral("неделе"), QStringLiteral("week")},
                                                {QStringLiteral("today"), QStringLiteral("today")},
                                                {QStringLiteral("сегодня"), QStringLiteral("today")},
                                                {QStringLiteral("tomorrow"), QStringLiteral("1d")},
                                                {QStringLiteral("завтра"), QStringLiteral("1d")}};
  return kWhen.value(token.mid(1).toLower());
}

QDate resolveDate(const QString& raw, const QDate& today, bool& ok) {
  ok = false;
  const QString v = raw.trimmed();
  if(v.isEmpty()) {
    return {};
  }
  static const QRegularExpression offset(QStringLiteral("^(\\d+)\\s*([dwm])$"), QRegularExpression::CaseInsensitiveOption);
  const QRegularExpressionMatch m = offset.match(v);
  if(m.hasMatch()) {
    const int n = m.captured(1).toInt();
    const QChar unit = m.captured(2).at(0).toLower();
    ok = true;
    if(unit == QLatin1Char('d')) {
      return today.addDays(n);
    }
    if(unit == QLatin1Char('w')) {
      return today.addDays(n * 7);
    }
    return today.addMonths(n);
  }
  if(v.compare(QStringLiteral("today"), Qt::CaseInsensitive) == 0) {
    ok = true;
    return today;
  }
  const heap::chrono::ChronoParser parser;
  const heap::chrono::ParseResult r = parser.parse(v, QDateTime(today, QTime(0, 0)));
  if(r.ok && r.start.isValid()) {
    ok = true;
    return r.start.date();
  }
  return {};
}

bool compareDate(const QDate& lhs, Op op, const QDate& rhs) {
  switch(op) {
    case Op::Lt:
      return lhs < rhs;
    case Op::Le:
      return lhs <= rhs;
    case Op::Gt:
      return lhs > rhs;
    case Op::Ge:
      return lhs >= rhs;
    case Op::Eq:
    case Op::In:
      return lhs == rhs;
  }
  return false;
}

// "30m", "1.5h", "2ч", "45м", "90" (minutes) → minutes; -1 when unreadable.
int parseMinutes(const QString& raw) {
  static const QRegularExpression rx(QStringLiteral("^(\\d+(?:[.,]\\d+)?)\\s*(m|min|h|ч|м|мин)?$"),
                                     QRegularExpression::CaseInsensitiveOption);
  const QRegularExpressionMatch m = rx.match(raw.trimmed());
  if(!m.hasMatch()) {
    return -1;
  }
  const double n = QString(m.captured(1)).replace(QLatin1Char(','), QLatin1Char('.')).toDouble();
  const QString unit = m.captured(2).toLower();
  const bool hours = unit == QLatin1String("h") || unit == QStringLiteral("ч");
  return static_cast<int>(hours ? n * 60.0 + 0.5 : n + 0.5);
}

bool compareInt(int lhs, Op op, int rhs) {
  switch(op) {
    case Op::Lt:
      return lhs < rhs;
    case Op::Le:
      return lhs <= rhs;
    case Op::Gt:
      return lhs > rhs;
    case Op::Ge:
      return lhs >= rhs;
    case Op::Eq:
    case Op::In:
      return lhs == rhs;
  }
  return false;
}

}  // namespace

QString foldSearch(const QString& text) {
  QString out = text.toLower();
  out.replace(QChar(0x0451), QChar(0x0435));  // ё → е
  return out;
}

bool textMatches(const QString& haystack, const QString& freeText) {
  if(freeText.isEmpty()) {
    return true;
  }
  qsizetype at = haystack.indexOf(freeText);
  if(at < 0) {
    return false;
  }
  static const QRegularExpression kKey(QStringLiteral("^[a-z][a-z0-9]*-\\d+$"));
  if(!kKey.match(freeText).hasMatch()) {
    return true;
  }
  while(at >= 0) {
    const qsizetype end = at + freeText.size();
    if(end >= haystack.size() || !haystack.at(end).isDigit()) {
      return true;
    }
    at = haystack.indexOf(freeText, at + 1);
  }
  return false;
}

// Two clauses on a field a task holds one value of ("p0 p1", "status:todo
// status:prog") can never both match: in one group they read as either
// (A1-25). Returns whether `cl` was folded into an earlier clause.
bool TaskQuery::mergeSingleValued(Group& group, const Clause& cl) {
  if(cl.negate || (cl.op != Op::Eq && cl.op != Op::In) || !cl.special.isEmpty()) {
    return false;
  }
  if(cl.field != QLatin1String("priority") && cl.field != QLatin1String("status") && cl.field != QLatin1String("source") &&
     cl.field != QLatin1String("remote")) {
    return false;
  }
  for(qsizetype i = group.mergeStart; i < group.clauses.size(); ++i) {
    Clause& prev = group.clauses[i];
    if(prev.field != cl.field || prev.negate || (prev.op != Op::Eq && prev.op != Op::In) || !prev.special.isEmpty()) {
      continue;
    }
    for(const QString& v : cl.values) {
      if(!prev.values.contains(v)) {
        prev.values << v;
      }
    }
    prev.exactIds.unite(cl.exactIds);
    prev.op = prev.values.size() > 1 ? Op::In : Op::Eq;
    return true;
  }
  return false;
}

QStringList queryFields() {
  QStringList out(knownFields().cbegin(), knownFields().cend());
  // "deadline:" still reads (saved views use it), but 0.9.1 calls it Due
  // everywhere, so the list the filter field offers says due (EYE-28).
  out.removeAll(QStringLiteral("deadline"));
  out.sort();
  return out;
}

QSet<QString> TaskQuery::statusIds() const {
  QSet<QString> out;
  for(const Group& group : m_groups) {
    for(const Clause& c : group.clauses) {
      if(c.field == QLatin1String("status")) {
        out.unite(c.exactIds);
      }
    }
  }
  return out;
}

TaskQuery TaskQuery::compile(
    const QString& text, const QDate& today, const QVariantList& statuses, const QStringList& newIds, bool strictStatus) {
  TaskQuery q;
  q.m_today = today;
  // Done is a kind of column, not the id "done": is:open listed the cards of
  // a user's "Shipped" column (IDIOT-TASKS-10).
  q.m_doneIds = heap::board::doneColumnIds(statuses);
  // A group holds a conjunction. Alternatives and parentheses point to other
  // groups by index, so deeply nested filters never expand into a cross product.
  q.m_groups.append(Group{});
  QVector<QStringList> groupWords(1);
  QVector<int> parents;
  int group = 0;
  bool expectingTerm = true;
  QString lastOperator;
  const auto nextGroup = [&] {
    q.m_groups.append(Group{});
    groupWords.append(QStringList{});
    return static_cast<int>(q.m_groups.size() - 1);
  };
  const auto addWord = [&](const QString& w) {
    groupWords[group] << foldSearch(w);
  };
  const auto malformed = [&](const QString& token) {
    q.m_isQuery = true;
    q.m_malformed = true;
    if(!q.m_unknown.contains(token)) {
      q.m_unknown << token;
    }
  };
  bool unclosedQuote = false;
  const auto tokens = tokenize(text, unclosedQuote);
  if(unclosedQuote) {
    malformed(QStringLiteral("\""));
    return q;
  }
  for(QString token : tokens) {
    if(token == QLatin1String("(") || token == QLatin1String("-(")) {
      if(parents.size() >= 32) {
        malformed(token);
        return q;
      }
      q.m_isQuery = true;
      Clause nested;
      nested.negate = token.startsWith(QLatin1Char('-'));
      nested.nested = nextGroup();
      q.m_groups[group].clauses.append(nested);
      parents.append(group);
      group = nested.nested;
      expectingTerm = true;
      lastOperator.clear();
      continue;
    }
    if(token == QLatin1String(")")) {
      if(parents.isEmpty() || expectingTerm) {
        malformed(token);
        return q;
      }
      group = parents.takeLast();
      expectingTerm = false;
      lastOperator.clear();
      continue;
    }
    const bool either = isDisjunction(token);
    if(either || isConjunction(token)) {
      if(expectingTerm) {
        malformed(token);
        return q;
      }
      if(either) {
        q.m_isQuery = true;
        const int next = nextGroup();
        q.m_groups[group].next = next;
        group = next;
      } else {
        // Explicit AND between two single-valued fields is an intersection.
        // Keep the normal multi-select shorthand ("p0 p1") within each term.
        q.m_groups[group].mergeStart = q.m_groups.at(group).clauses.size();
      }
      lastOperator = token;
      expectingTerm = true;
      continue;
    }
    lastOperator.clear();
    expectingTerm = false;
    if(token.startsWith(QLatin1Char('"')) && token.endsWith(QLatin1Char('"'))) {
      const auto phrase = token.mid(1, token.size() - 2);
      if(phrase.trimmed().isEmpty()) {
        malformed(token);
        return q;
      }
      addWord(phrase.toLower());
      continue;
    }
    token.remove(QLatin1Char('"'));
    bool negate = false;
    if(token.size() > 1 && token.startsWith(QLatin1Char('-'))) {
      negate = true;
      token = token.mid(1);
    }
    QString field;
    QString spec;
    // The shorthands the filter's placeholder offers, as quick capture reads
    // them (PERSONA-14): "p1" is a priority, "@week" / "@неделя" a plan.
    // "p0,p1" is a list of priorities (A1-25); "з1" is "p1" typed in the
    // Russian layout (A4-21).
    static const QRegularExpression kPriority(QString::fromUtf8("^[pPзЗ][0-3](,[pPзЗ]?[0-3])*$"));
    const QString when = shorthandWhen(token);
    // "#infra" is a label; "#42" is an issue number, searched for as text.
    static const QRegularExpression kIssueNo(QStringLiteral("^#\\d+$"));
    if(kPriority.match(token).hasMatch()) {
      field = QStringLiteral("priority");
      spec = token.toLower().replace(QString::fromUtf8("з"), QStringLiteral("p"));
    } else if(!when.isEmpty()) {
      field = QStringLiteral("scheduled");
      spec = when;
    } else if(token.size() > 1 && token.startsWith(QLatin1Char('#')) && !kIssueNo.match(token).hasMatch()) {
      field = QStringLiteral("tag");
      spec = token.mid(1);
    } else if(!looksLikeFieldToken(token, &field, &spec)) {
      if(negate) {
        Clause negative;
        negative.negate = true;
        negative.field = QStringLiteral("text");
        negative.values << foldSearch(token);
        q.m_groups[group].clauses.append(negative);
        q.m_isQuery = true;
      } else {
        addWord(token.toLower());
      }
      continue;
    }
    const QString typed = (negate ? QStringLiteral("-") : QString()) + token;
    if(!knownFields().contains(field)) {
      // Not a field: searched for as typed, and said so.
      q.m_unknown << typed;
      addWord((negate ? QStringLiteral("-") : QString()) + token.toLower());
      continue;
    }
    // Recognised as a clause, so it is never also matched as a search word.
    q.m_isQuery = true;
    if(field == QLatin1String("sort") || field == QLatin1String("limit") || field == QLatin1String("profile")) {
      // A saved view's business, or meaningful only across profiles: parsed so
      // it is not substring-matched, and steers nothing on one board. A
      // profile cannot narrow one profile's board: said so rather than taken
      // in silence (A3-13).
      if(field == QLatin1String("profile")) {
        q.m_unknown << typed;
      }
      continue;
    }

    Clause cl;
    cl.field = field == QLatin1String("due") ? QStringLiteral("deadline") : field;
    cl.negate = negate;
    if(field == QLatin1String("id")) {
      // Log and reminder links can name many tasks. These are exact local
      // identifiers, including case, never substrings of descriptions.
      for(const auto& tokenId : spec.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        cl.exactIds.insert(QUrl::fromPercentEncoding(tokenId.trimmed().toUtf8()));
      }
      q.m_groups[group].clauses.append(std::move(cl));
      continue;
    }
    cl.op = takeOp(spec);
    for(const QString& raw : spec.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
      QString v = raw.trimmed().toLower();
      if(cl.field == QLatin1String("remote") && v.contains(QLatin1Char('%'))) {
        // QueryWords.statusWord escapes just the filter delimiters. Split
        // before decoding, and decode the percent sign last (one pass).
        v.replace(QStringLiteral("%2c"), QStringLiteral(","));
        v.replace(QStringLiteral("%22"), QStringLiteral("\""));
        v.replace(QStringLiteral("%3c"), QStringLiteral("<"));
        v.replace(QStringLiteral("%3e"), QStringLiteral(">"));
        v.replace(QStringLiteral("%25"), QStringLiteral("%"));
      }
      if(cl.field == QLatin1String("mention") && v.startsWith(QLatin1Char('@'))) {
        v = v.mid(1);
      }
      if(!v.isEmpty()) {
        cl.values << v;
      }
    }
    if(cl.values.isEmpty()) {
      q.m_unknown << typed;
      continue;
    }
    if(cl.op == Op::Eq && cl.values.size() > 1) {
      cl.op = Op::In;
    }

    bool ok = true;
    if(cl.field == QLatin1String("status")) {
      for(const QString& v : cl.values) {
        const QString vs = slug(v);
        bool hit = false;
        for(const QVariant& sv : statuses) {
          const QVariantMap m = sv.toMap();
          const QString id = m.value(QStringLiteral("id")).toString();
          const QString name = m.value(QStringLiteral("name")).toString();
          if(id.toLower() == v || name.toLower() == v || slug(name) == vs || slug(id) == vs) {
            cl.exactIds.insert(id);
            hit = true;
          }
        }
        if(statuses.isEmpty()) {
          cl.exactIds.insert(v);  // no catalog: ids as typed
          hit = true;
        }
        ok = ok && hit;
      }
      ok = ok && !cl.exactIds.isEmpty();
    } else if(cl.field == QLatin1String("priority")) {
      QStringList norm;
      if(cl.values.size() == 1 && cl.values.first() == QLatin1String("none")) {
        cl.special = QStringLiteral("none");  // no priority (A1-26)
        norm << cl.values.first();
      }
      for(const QString& v : cl.special.isEmpty() ? cl.values : QStringList()) {
        const QString p = v.startsWith(QLatin1Char('p')) ? v : QStringLiteral("p") + v;
        static const QRegularExpression kPri(QStringLiteral("^p[0-3]$"));
        if(!kPri.match(p).hasMatch()) {
          ok = false;
          continue;
        }
        norm << p;
      }
      cl.values = norm;
      ok = ok && !norm.isEmpty();
    } else if(cl.field == QLatin1String("is")) {
      static const QSet<QString> kIs = {QStringLiteral("open"),
                                        QStringLiteral("done"),
                                        QStringLiteral("closed"),
                                        QStringLiteral("archived"),
                                        QStringLiteral("overdue"),
                                        QStringLiteral("recurring"),
                                        QStringLiteral("undated"),
                                        QStringLiteral("new"),
                                        QStringLiteral("someday"),
                                        QStringLiteral("unscheduled"),
                                        QStringLiteral("blocked"),
                                        QStringLiteral("tracker"),
                                        QStringLiteral("local")};
      for(const QString& v : cl.values) {
        ok = ok && kIs.contains(v);
        // A first import may contain thousands of issues. Only views
        // filtering by `is:new` need an index of this batch.
        if(v == QLatin1String("new") && q.m_newIds.isEmpty()) {
          q.m_newIds = QSet<QString>(newIds.cbegin(), newIds.cend());
        }
        q.m_usesBlocked = q.m_usesBlocked || v == QLatin1String("blocked");
        q.m_asksArchived = q.m_asksArchived || (v == QLatin1String("archived") && !cl.negate);
      }
    } else if(cl.field == QLatin1String("has")) {
      static const QSet<QString> kHas = {QStringLiteral("notes"),
                                         QStringLiteral("draft"),
                                         QStringLiteral("checklist"),
                                         QStringLiteral("links"),
                                         QStringLiteral("tags"),
                                         QStringLiteral("priority"),
                                         QStringLiteral("estimate"),
                                         QStringLiteral("deadline"),
                                         QStringLiteral("due"),
                                         QStringLiteral("branch")};
      for(const QString& v : cl.values) {
        ok = ok && kHas.contains(v);
      }
    } else if(cl.field == QLatin1String("estimate")) {
      if(cl.values.first() == QLatin1String("none")) {
        cl.special = QStringLiteral("none");
      } else {
        cl.minutes = parseMinutes(cl.values.first());
        ok = cl.minutes >= 0;
        if(cl.op == Op::In) {
          cl.op = Op::Eq;
        }
      }
    } else if(cl.field == QLatin1String("deadline") || cl.field == QLatin1String("scheduled")) {
      const QString v = cl.values.first();
      if(v == QLatin1String("none")) {
        cl.special = QStringLiteral("none");
      } else if(v == QLatin1String("overdue")) {
        cl.special = QStringLiteral("overdue");
      } else if(v == QLatin1String("week") || v == QLatin1String("thisweek") || v == QLatin1String("this week")) {
        cl.special = QStringLiteral("range");
        cl.date = today;
        cl.dateTo = today.addDays(7 - today.dayOfWeek());  // through Sunday
      } else {
        cl.date = resolveDate(v, today, ok);
      }
    }
    if(!ok) {
      // A clause that cannot mean anything is dropped rather than matching
      // nothing — "deadline:banana" is a typo, not a request for an empty
      // board — and reported.
      q.m_unknown << typed;
      // A saved view's column that is gone is not a typo: its clause stays
      // and matches only the columns it still names (IDIOT-TASKS-11).
      if(!(strictStatus && cl.field == QLatin1String("status"))) {
        continue;
      }
    }
    auto& current = q.m_groups[group];
    if(!mergeSingleValued(current, cl)) {
      current.clauses.append(cl);
    }
  }
  if(!parents.isEmpty()) {
    malformed(QStringLiteral("("));
  }
  if(!lastOperator.isEmpty()) {
    // While typing, show the term already entered. Do not allow bulk edits
    // with an unfinished expression.
    q.m_unknown << lastOperator;
    if(group > 0 && q.m_groups[group].clauses.isEmpty() && groupWords[group].isEmpty()) {
      q.m_groups.removeLast();
      groupWords.removeLast();
      for(auto& part : q.m_groups) {
        if(part.next == group) {
          part.next = -1;
        }
      }
    }
  }
  if(q.m_groups.size() == 1) {
    q.m_freeText = groupWords.constFirst().join(QChar(' '));
    return q;
  }
  for(int i = 0; i < q.m_groups.size(); ++i) {
    if(!groupWords.at(i).isEmpty()) {
      Clause words;
      words.field = QStringLiteral("text");
      words.values << groupWords.at(i).join(QChar(' '));
      q.m_groups[i].clauses.append(words);
    } else if(q.m_groups.at(i).clauses.isEmpty()) {
      // An unknown condition must never turn an OR branch into "match all".
      q.m_malformed = true;
    }
  }
  return q;
}

bool TaskQuery::clauseMatches(const Clause& c, const Task& t, const QString& haystack) const {
  if(c.field == QLatin1String("sprint")) {
    // A Jira sprint as the last pull saw it (APP-255): "current" is the
    // active one, "none" no sprint, anything else a part of its name.
    const QJsonObject sprint = t.externalMeta.details.value(QStringLiteral("sprint")).toObject();
    const QString name = sprint.value(QStringLiteral("name")).toString().toLower();
    for(const QString& v : c.values) {
      if(v == QLatin1String("current") || v == QLatin1String("active")) {
        if(sprint.value(QStringLiteral("state")).toString() == QLatin1String("active")) {
          return true;
        }
      } else if(v == QLatin1String("none")) {
        if(name.isEmpty()) {
          return true;
        }
      } else if(!name.isEmpty() && name.contains(v)) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("text")) {
    return textMatches(haystack, c.values.constFirst());
  }
  if(c.field == QLatin1String("id")) {
    return c.exactIds.contains(t.id);
  }
  if(c.field == QLatin1String("status")) {
    return c.exactIds.contains(t.status) || c.exactIds.contains(t.status.toLower());
  }
  if(c.field == QLatin1String("priority")) {
    if(c.special == QLatin1String("none")) {
      return heap::local::effectivePriority(t).isEmpty();
    }
    return c.values.contains(heap::local::effectivePriority(t).toLower());
  }
  if(c.field == QLatin1String("remote")) {
    return !t.externalProvider.isEmpty() && c.values.contains(t.externalMeta.status.toLower());
  }
  if(c.field == QLatin1String("source")) {
    // The tracker a card came from (A1-26); "local" is a task of my own.
    const QString provider = t.externalId.isEmpty() ? QString() : t.externalProvider.toLower();
    for(const QString& v : c.values) {
      if(v == QLatin1String("local") || v == QLatin1String("none") ? provider.isEmpty() : provider == v) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("tag")) {
    for(const Label& l : t.labels) {
      if(c.values.contains(l.id.toLower())) {
        return true;
      }
    }
    // My own tags answer the same #tag, whatever tracker the card is from.
    for(const LocalTag& l : t.local.tags) {
      if(c.values.contains(l.id.toLower())) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("branch")) {
    const QString b = t.branch.toLower();
    for(const QString& v : c.values) {
      if(v == QLatin1String("none") ? b.isEmpty() : b.contains(v)) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("has")) {
    for(const QString& v : c.values) {
      bool hit = false;
      if(v == QLatin1String("notes")) {
        hit = !t.local.notes.trimmed().isEmpty();
      } else if(v == QLatin1String("draft")) {
        hit = heap::local::hasDraft(t.local);
      } else if(v == QLatin1String("checklist")) {
        hit = !t.local.checklist.isEmpty();
      } else if(v == QLatin1String("links")) {
        hit = !t.local.related.isEmpty() || !t.links.isEmpty();
      } else if(v == QLatin1String("tags")) {
        hit = !t.local.tags.isEmpty();
      } else if(v == QLatin1String("priority")) {
        hit = !heap::local::effectivePriority(t).isEmpty();
      } else if(v == QLatin1String("estimate")) {
        hit = t.estimateMinutes > 0;
      } else if(v == QLatin1String("deadline") || v == QLatin1String("due")) {
        hit = heap::local::effectiveDueAt(t).isValid();
      } else if(v == QLatin1String("branch")) {
        hit = !t.branch.trimmed().isEmpty();
      }
      if(hit) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("estimate")) {
    if(c.special == QLatin1String("none")) {
      return t.estimateMinutes <= 0;
    }
    // A task with no estimate satisfies no comparison, as with dates.
    return t.estimateMinutes > 0 && compareInt(t.estimateMinutes, c.op, c.minutes);
  }
  if(c.field == QLatin1String("mention")) {
    // Who it is about: the tracker's assignee, or an @name in the text.
    for(const QString& v : c.values) {
      if(t.assignee.toLower() == v || t.desc.toLower().contains(QChar('@') + v) || t.title.toLower().contains(QChar('@') + v)) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("is")) {
    const bool done = m_doneIds.contains(t.status);
    for(const QString& v : c.values) {
      bool hit = false;
      if(v == QLatin1String("open")) {
        hit = !done && !t.archived;
      } else if(v == QLatin1String("done") || v == QLatin1String("closed")) {
        hit = done;
      } else if(v == QLatin1String("archived")) {
        hit = t.archived;
      } else if(v == QLatin1String("overdue")) {
        hit = heap::local::overdueOn(t, m_today, done);
      } else if(v == QLatin1String("recurring")) {
        hit = !t.recurrence.isEmpty();
      } else if(v == QLatin1String("undated")) {
        // The link from Today's undated count excludes standalone reminders,
        // which already have a row of their own even after clearing the time.
        hit = !done && !t.archived && !t.someday && !t.local.reminder && !t.scheduledAt.isValid() &&
              !heap::local::effectiveDueAt(t).isValid();
      } else if(v == QLatin1String("new")) {
        hit = m_newIds.contains(t.id);
      } else if(v == QLatin1String("someday")) {
        hit = t.someday && !done && !t.archived;
      } else if(v == QLatin1String("unscheduled")) {
        // Open, not parked, and no "when" (a deadline alone is not a plan).
        hit = !done && !t.archived && !t.someday && !t.scheduledAt.isValid();
      } else if(v == QLatin1String("blocked")) {
        hit = !done && m_blocked.contains(t.id);
      } else if(v == QLatin1String("tracker")) {
        hit = !t.externalId.isEmpty();
      } else if(v == QLatin1String("local")) {
        hit = t.externalId.isEmpty();
      }
      if(hit) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("deadline") || c.field == QLatin1String("scheduled")) {
    const bool plan = c.field == QLatin1String("scheduled");
    if(!plan && c.special == QLatin1String("overdue")) {
      return heap::local::overdueOn(t, m_today, m_doneIds.contains(t.status));
    }
    const QDateTime at = plan ? heap::local::displayScheduledAt(t) : heap::local::displayDueAt(t);
    const QDate due = at.isValid() ? at.date() : QDate();
    if(c.special == QLatin1String("none")) {
      return !due.isValid();
    }
    // An undated task satisfies no comparison — it is not "before Friday",
    // it is simply not scheduled.
    if(!due.isValid()) {
      return false;
    }
    if(c.special == QLatin1String("overdue")) {
      return due < m_today && !m_doneIds.contains(t.status);
    }
    if(c.special == QLatin1String("range")) {
      return due >= c.date && due <= c.dateTo;
    }
    return compareDate(due, c.op, c.date);
  }
  return true;
}

bool TaskQuery::matches(const Task& t, const QString& haystack) const {
  // The caller's haystack when it has one (the model's cached search text,
  // which the free text is matched against too), else built here.
  QString built;
  const auto hay = [&]() -> const QString& {
    if(!haystack.isEmpty()) {
      return haystack;
    }
    if(built.isEmpty()) {
      built = TaskModel::searchTextOf(t);
    }
    return built;
  };
  if(m_malformed) {
    return false;
  }
  const auto anyOf = [&](const auto& self, int group) -> bool {
    for(int i = group; i >= 0; i = m_groups.at(i).next) {
      bool all = true;
      for(const Clause& c : m_groups.at(i).clauses) {
        const bool hit = c.nested >= 0 ? self(self, c.nested) : clauseMatches(c, t, c.field == QLatin1String("text") ? hay() : QString());
        if(hit == c.negate) {
          all = false;
          break;
        }
      }
      if(all) {
        return true;
      }
    }
    return false;
  };
  return m_groups.isEmpty() || anyOf(anyOf, 0);
}

QSet<QString> openlyBlockedIds(const QVector<Task>& tasks, const std::function<bool(const Task&)>& isDone) {
  QSet<QString> out;
  for(const Task& t : tasks) {
    if(t.links.isEmpty() || t.archived || isDone(t)) {
      continue;
    }
    for(const TaskLink& l : t.links) {
      if(l.type == QLatin1String("blocks")) {
        out.insert(l.targetId);
      }
    }
  }
  return out;
}

}  // namespace heap::query
