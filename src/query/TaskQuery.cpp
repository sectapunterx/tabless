#include "board/ColumnCategory.h"
#include "chrono/ChronoParser.h"
#include "local/Effective.h"
#include "query/TaskQuery.h"

#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>

namespace heap::query {

namespace {

const QSet<QString>& knownFields() {
  static const QSet<QString> f = {QStringLiteral("status"),
                                  QStringLiteral("priority"),
                                  QStringLiteral("deadline"),
                                  QStringLiteral("due"),
                                  QStringLiteral("mention"),
                                  QStringLiteral("assignee"),
                                  QStringLiteral("author"),
                                  QStringLiteral("project"),
                                  QStringLiteral("type"),
                                  QStringLiteral("created"),
                                  QStringLiteral("updated"),
                                  QStringLiteral("tag"),
                                  QStringLiteral("is"),
                                  QStringLiteral("scheduled"),
                                  QStringLiteral("estimate"),
                                  QStringLiteral("branch"),
                                  QStringLiteral("has"),
                                  QStringLiteral("sprint"),
                                  QStringLiteral("source")};
  return f;
}

QString normalizeField(const QString& rawField) {
  const QString f = foldSearch(rawField);
  static const QHash<QString, QString> kAliases = {
      {QString::fromUtf8("статус"), QStringLiteral("status")},
      {QString::fromUtf8("приоритет"), QStringLiteral("priority")},
      {QString::fromUtf8("тег"), QStringLiteral("tag")},
      {QString::fromUtf8("метка"), QStringLiteral("tag")},
      {QString::fromUtf8("срок"), QStringLiteral("deadline")},
      {QString::fromUtf8("дедлайн"), QStringLiteral("deadline")},
      {QString::fromUtf8("исполнитель"), QStringLiteral("assignee")},
      {QString::fromUtf8("автор"), QStringLiteral("author")},
      {QString::fromUtf8("проект"), QStringLiteral("project")},
      {QString::fromUtf8("тип"), QStringLiteral("type")},
      {QString::fromUtf8("ветка"), QStringLiteral("branch")},
      {QString::fromUtf8("создано"), QStringLiteral("created")},
      {QString::fromUtf8("обновлено"), QStringLiteral("updated")},
      {QString::fromUtf8("спринт"), QStringLiteral("sprint")},
      {QString::fromUtf8("источник"), QStringLiteral("source")},
      {QString::fromUtf8("оценка"), QStringLiteral("estimate")},
      {QString::fromUtf8("план"), QStringLiteral("scheduled")},
  };
  const auto it = kAliases.constFind(f);
  return it != kAliases.constEnd() ? it.value() : f;
}

// Lexer token for the recursive-descent parser.
struct LexTok {
  enum class Kind { Word, LParen, RParen, Or, And };
  Kind kind = Kind::Word;
  QString text;
  bool quoted = false;  // standalone "..." phrase
  bool negate = false;  // leading '-'
};

QVector<LexTok> lex(const QString& text) {
  QVector<LexTok> out;
  int i = 0;
  const int n = static_cast<int>(text.size());
  while(i < n) {
    while(i < n && text.at(i).isSpace()) {
      ++i;
    }
    if(i >= n) {
      break;
    }
    const QChar c = text.at(i);
    if(c == QLatin1Char('(')) {
      out.append({LexTok::Kind::LParen, QStringLiteral("("), false, false});
      ++i;
      continue;
    }
    if(c == QLatin1Char(')')) {
      out.append({LexTok::Kind::RParen, QStringLiteral(")"), false, false});
      ++i;
      continue;
    }
    if(c == QLatin1Char('|')) {
      out.append({LexTok::Kind::Or, QStringLiteral("|"), false, false});
      ++i;
      continue;
    }
    if(c == QLatin1Char('-') && i + 1 < n && text.at(i + 1) == QLatin1Char('(')) {
      out.append({LexTok::Kind::LParen, QStringLiteral("-("), false, true});
      i += 2;
      continue;
    }

    // Standalone quoted phrase: "..." or -"..."
    if(c == QLatin1Char('"') || (c == QLatin1Char('-') && i + 1 < n && text.at(i + 1) == QLatin1Char('"'))) {
      bool neg = false;
      if(c == QLatin1Char('-')) {
        neg = true;
        ++i;
      }
      ++i;  // skip opening '"'
      QString cur;
      while(i < n && text.at(i) != QLatin1Char('"')) {
        cur.append(text.at(i));
        ++i;
      }
      if(i < n && text.at(i) == QLatin1Char('"')) {
        ++i;
      }
      if(!cur.isEmpty()) {
        out.append({LexTok::Kind::Word, cur, true, neg});
      }
      continue;
    }

    // Ordinary token, allowing embedded double quotes like status:"code review".
    QString cur;
    bool inQuote = false;
    while(i < n) {
      const QChar ch = text.at(i);
      if(ch == QLatin1Char('"')) {
        inQuote = !inQuote;
        ++i;
        continue;
      }
      if(!inQuote && (ch.isSpace() || ch == QLatin1Char('(') || ch == QLatin1Char(')') || ch == QLatin1Char('|'))) {
        break;
      }
      cur.append(ch);
      ++i;
    }
    if(cur.isEmpty()) {
      continue;
    }
    if(cur.compare(QLatin1String("OR"), Qt::CaseInsensitive) == 0) {
      out.append({LexTok::Kind::Or, cur, false, false});
    } else if(cur.compare(QLatin1String("AND"), Qt::CaseInsensitive) == 0) {
      out.append({LexTok::Kind::And, cur, false, false});
    } else {
      bool neg = false;
      if(cur.size() > 1 && cur.startsWith(QLatin1Char('-'))) {
        neg = true;
        cur = cur.mid(1);
      }
      out.append({LexTok::Kind::Word, cur, false, neg});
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

// Matches `field:value` including Unicode field names (for Russian aliases),
// excluding URLs ("https://…"), times ("10:30"), or lone colons.
bool looksLikeFieldToken(const QString& token, QString* field, QString* value) {
  static const QRegularExpression rx(QStringLiteral("^([\\p{L}]+):(.+)$"), QRegularExpression::UseUnicodePropertiesOption);
  const QRegularExpressionMatch m = rx.match(token);
  if(!m.hasMatch() || m.captured(2).startsWith(QStringLiteral("//"))) {
    return false;
  }
  *field = normalizeField(m.captured(1));
  *value = m.captured(2);
  return true;
}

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

QString shorthandWhen(const QString& token) {
  if(token.size() < 2 || !token.startsWith(QLatin1Char('@'))) {
    return {};
  }
  static const QHash<QString, QString> kWhen = {{QStringLiteral("week"), QStringLiteral("week")},
                                                {QString::fromUtf8("неделя"), QStringLiteral("week")},
                                                {QString::fromUtf8("неделе"), QStringLiteral("week")},
                                                {QStringLiteral("today"), QStringLiteral("today")},
                                                {QString::fromUtf8("сегодня"), QStringLiteral("today")},
                                                {QStringLiteral("tomorrow"), QStringLiteral("1d")},
                                                {QString::fromUtf8("завтра"), QStringLiteral("1d")}};
  return kWhen.value(token.mid(1).toLower());
}

QDate resolveDate(const QString& raw, const QDate& today, bool& ok) {
  ok = false;
  const QString v = raw.trimmed();
  if(v.isEmpty()) {
    return {};
  }
  static const QRegularExpression offset(QStringLiteral("^(-?\\d+)\\s*([dwm])$"), QRegularExpression::CaseInsensitiveOption);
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
  // Cache/reuse ChronoParser instead of recreating it per token.
  static const heap::chrono::ChronoParser parser;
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

int parseMinutes(const QString& raw) {
  static const QRegularExpression rx(QStringLiteral("^(\\d+(?:[.,]\\d+)?)\\s*(m|min|h|ч|м|мин)?$"),
                                     QRegularExpression::CaseInsensitiveOption);
  const QRegularExpressionMatch m = rx.match(raw.trimmed());
  if(!m.hasMatch()) {
    return -1;
  }
  const double n = QString(m.captured(1)).replace(QLatin1Char(','), QLatin1Char('.')).toDouble();
  const QString unit = m.captured(2).toLower();
  const bool hours = unit == QLatin1String("h") || unit == QString::fromUtf8("ч");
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

int priorityRank(const QString& p) {
  const QString l = p.toLower();
  if(l == QLatin1String("p0")) {
    return 0;
  }
  if(l == QLatin1String("p1")) {
    return 1;
  }
  if(l == QLatin1String("p2")) {
    return 2;
  }
  if(l == QLatin1String("p3")) {
    return 3;
  }
  return -1;
}

QString haystackOf(const Task& t) {
  QStringList parts{t.title,
                    t.id,
                    t.desc,
                    externalKeyOf(t),
                    t.assignee,
                    t.externalMeta.author,
                    t.externalMeta.issueType,
                    t.externalMeta.project,
                    t.externalMeta.milestone};
  for(const Label& l : t.labels) {
    parts << l.id;
  }
  for(const Attachment& a : t.attachments) {
    parts << a.name;
  }
  for(const LocalTag& l : t.local.tags) {
    parts << l.id;
  }
  for(const LocalCheckItem& ci : t.local.checklist) {
    parts << ci.text;
  }
  parts << t.local.notes << t.local.commentDraft;
  if(!t.branch.isEmpty()) {
    static const QRegularExpression kSep(QStringLiteral("[-_/.]+"));
    parts << t.branch << QString(t.branch).replace(kSep, QStringLiteral(" "));
  }
  return foldSearch(parts.join(QChar(' ')));
}

bool singleWordMatches(const QString& haystack, const QString& word) {
  if(word.isEmpty()) {
    return true;
  }
  qsizetype at = haystack.indexOf(word);
  if(at < 0) {
    return false;
  }
  static const QRegularExpression kKey(QStringLiteral("^[a-z][a-z0-9]*-\\d+$"));
  if(!kKey.match(word).hasMatch()) {
    return true;
  }
  while(at >= 0) {
    const qsizetype end = at + word.size();
    if(end >= haystack.size() || !haystack.at(end).isDigit()) {
      return true;
    }
    at = haystack.indexOf(word, at + 1);
  }
  return false;
}

}  // namespace

QString foldSearch(const QString& text) {
  QString out = text.toLower();
  out.replace(QChar(0x0451), QChar(0x0435));  // ё → е
  return out;
}

bool phraseMatches(const QString& haystack, const QString& phrase) {
  return singleWordMatches(haystack, phrase);
}

bool textMatches(const QString& haystack, const QString& freeText) {
  if(freeText.isEmpty()) {
    return true;
  }
  const QStringList words = freeText.split(QLatin1Char(' '), Qt::SkipEmptyParts);
  for(const QString& w : words) {
    if(!singleWordMatches(haystack, w)) {
      return false;
    }
  }
  return true;
}

bool TaskQuery::mergeSingleValued(QVector<Node>& nodes, QVector<int>& groupChildren, const Clause& cl) {
  if(cl.negate || (cl.op != Op::Eq && cl.op != Op::In) || !cl.special.isEmpty()) {
    return false;
  }
  if(cl.field != QLatin1String("priority") && cl.field != QLatin1String("status") && cl.field != QLatin1String("source")) {
    return false;
  }
  for(int childIdx : groupChildren) {
    Node& n = nodes[childIdx];
    if(n.kind != NodeKind::Clause) {
      continue;
    }
    Clause& prev = n.clause;
    if(prev.field != cl.field || prev.negate || (prev.op != Op::Eq && prev.op != Op::In) || !prev.special.isEmpty()) {
      continue;
    }
    for(const QString& v : cl.values) {
      if(!prev.values.contains(v)) {
        prev.values << v;
      }
    }
    prev.statusIds.unite(cl.statusIds);
    prev.op = prev.values.size() > 1 ? Op::In : Op::Eq;
    return true;
  }
  return false;
}

QStringList queryFields() {
  QStringList out(knownFields().cbegin(), knownFields().cend());
  // "deadline:" still parses as an alias for saved views, but UI offers "due:".
  out.removeAll(QStringLiteral("deadline"));
  out.sort();
  return out;
}

QSet<QString> TaskQuery::statusIds() const {
  return m_statusIds;
}

TaskQuery TaskQuery::compile(const QString& text,
                             const QDate& today,
                             const QVariantList& statuses,
                             const QStringList& newIds,
                             bool strictStatus,
                             int weekStart,
                             const QStringList& meNames) {
  TaskQuery q;
  q.m_today = today;
  q.m_newIds = QSet<QString>(newIds.cbegin(), newIds.cend());
  q.m_doneIds = heap::board::doneColumnIds(statuses);
  for(const QString& nm : meNames) {
    const QString f = foldSearch(nm.trimmed());
    if(!f.isEmpty()) {
      q.m_meNames.insert(f);
    }
  }
  const int ws = (weekStart >= 1 && weekStart <= 7) ? weekStart : 1;

  const QVector<LexTok> tokens = lex(text);
  if(tokens.isEmpty()) {
    return q;
  }

  bool sawOperator = false;
  bool sawParens = false;
  bool sawPhrase = false;
  bool sawNegation = false;
  bool sawClause = false;
  QStringList topWords;
  int pos = 0;

  const auto makeNode = [&q](Node n) -> int {
    const int idx = static_cast<int>(q.m_nodes.size());
    q.m_nodes.append(std::move(n));
    return idx;
  };

  auto parseWordOrClause = [&](const LexTok& tok) -> int {
    if(tok.quoted) {
      sawPhrase = true;
      q.m_isQuery = true;
      Node pn;
      pn.kind = NodeKind::Phrase;
      pn.text = foldSearch(tok.text);
      const int idx = makeNode(std::move(pn));
      if(tok.negate) {
        sawNegation = true;
        Node nn;
        nn.kind = NodeKind::Not;
        nn.children.append(idx);
        return makeNode(std::move(nn));
      }
      return idx;
    }

    QString token = tok.text;
    const bool negate = tok.negate;
    QString field;
    QString spec;
    static const QRegularExpression kPriority(QString::fromUtf8("^[pPзЗ][0-3](,[pPзЗ]?[0-3])*$"));
    static const QRegularExpression kIssueNo(QStringLiteral("^#\\d+$"));
    const QString when = shorthandWhen(token);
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
      const QString folded = foldSearch(token);
      Node wn;
      wn.kind = NodeKind::Word;
      wn.text = folded;
      const int idx = makeNode(std::move(wn));
      if(negate) {
        sawNegation = true;
        q.m_isQuery = true;
        Node nn;
        nn.kind = NodeKind::Not;
        nn.children.append(idx);
        return makeNode(std::move(nn));
      }
      topWords.append(folded);
      return idx;
    }

    const QString typed = (negate ? QStringLiteral("-") : QString()) + token;
    if(!knownFields().contains(field)) {
      q.m_unknown << typed;
      const QString folded = foldSearch(typed);
      topWords.append(folded);
      Node wn;
      wn.kind = NodeKind::Word;
      wn.text = folded;
      return makeNode(std::move(wn));
    }

    sawClause = true;
    q.m_isQuery = true;

    Clause cl;
    cl.field = field == QLatin1String("due") ? QStringLiteral("deadline") : field;
    cl.negate = negate;
    cl.op = takeOp(spec);
    for(const QString& raw : spec.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
      QString v = foldSearch(raw.trimmed());
      if((cl.field == QLatin1String("mention") || cl.field == QLatin1String("assignee") || cl.field == QLatin1String("author")) &&
         v.startsWith(QLatin1Char('@'))) {
        v = v.mid(1);
      }
      if(!v.isEmpty()) {
        cl.values << v;
      }
    }
    if(cl.values.isEmpty()) {
      q.m_unknown << typed;
      return -1;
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
          if(foldSearch(id) == v || foldSearch(name) == v || slug(name) == vs || slug(id) == vs) {
            cl.statusIds.insert(id);
            hit = true;
          }
        }
        if(statuses.isEmpty()) {
          cl.statusIds.insert(v);
          hit = true;
        }
        ok = ok && hit;
      }
      ok = ok && !cl.statusIds.isEmpty();
      q.m_statusIds.unite(cl.statusIds);
    } else if(cl.field == QLatin1String("priority")) {
      QStringList norm;
      if(cl.values.size() == 1 && cl.values.first() == QLatin1String("none")) {
        cl.special = QStringLiteral("none");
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
                                        QStringLiteral("local"),
                                        QStringLiteral("pr"),
                                        QStringLiteral("conflict")};
      for(const QString& v : cl.values) {
        ok = ok && kIs.contains(v);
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
                                         QStringLiteral("branch"),
                                         QStringLiteral("attachments"),
                                         QStringLiteral("pr")};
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
    } else if(cl.field == QLatin1String("deadline") || cl.field == QLatin1String("scheduled") || cl.field == QLatin1String("created") ||
              cl.field == QLatin1String("updated")) {
      const QString v = cl.values.first();
      if(v == QLatin1String("none")) {
        cl.special = QStringLiteral("none");
      } else if(v == QLatin1String("overdue")) {
        cl.special = QStringLiteral("overdue");
      } else if(v == QLatin1String("week") || v == QLatin1String("thisweek") || v == QLatin1String("this week")) {
        cl.special = QStringLiteral("range");
        const int offsetFromStart = (today.dayOfWeek() - ws + 7) % 7;
        cl.date = today;
        cl.dateTo = today.addDays(6 - offsetFromStart);
      } else {
        cl.date = resolveDate(v, today, ok);
      }
    }

    if(!ok) {
      q.m_unknown << typed;
      if(!(strictStatus && cl.field == QLatin1String("status"))) {
        return -1;
      }
    }

    Node cn;
    cn.kind = NodeKind::Clause;
    cn.clause = std::move(cl);
    return makeNode(std::move(cn));
  };

  std::function<int()> parseOr;
  std::function<int()> parseAnd;
  std::function<int()> parsePrimary;

  parsePrimary = [&]() -> int {
    if(pos >= tokens.size()) {
      return -1;
    }
    const LexTok& tok = tokens.at(pos);
    if(tok.kind == LexTok::Kind::LParen) {
      sawParens = true;
      q.m_isQuery = true;
      const bool negGroup = tok.negate;
      ++pos;
      const int inner = parseOr();
      if(pos < tokens.size() && tokens.at(pos).kind == LexTok::Kind::RParen) {
        ++pos;
      } else {
        q.m_unknown << QStringLiteral("(");
      }
      if(inner < 0) {
        return -1;
      }
      if(negGroup) {
        sawNegation = true;
        Node nn;
        nn.kind = NodeKind::Not;
        nn.children.append(inner);
        return makeNode(std::move(nn));
      }
      return inner;
    }
    if(tok.kind == LexTok::Kind::RParen) {
      return -1;
    }
    if(tok.kind == LexTok::Kind::Word) {
      ++pos;
      return parseWordOrClause(tok);
    }
    return -1;
  };

  parseAnd = [&]() -> int {
    QVector<int> children;
    while(pos < tokens.size()) {
      const LexTok::Kind k = tokens.at(pos).kind;
      if(k == LexTok::Kind::Or || k == LexTok::Kind::RParen) {
        break;
      }
      if(k == LexTok::Kind::And) {
        sawOperator = true;
        q.m_isQuery = true;
        ++pos;
        continue;
      }
      const int child = parsePrimary();
      if(child < 0) {
        continue;
      }
      if(q.m_nodes.at(child).kind == NodeKind::Clause && mergeSingleValued(q.m_nodes, children, q.m_nodes.at(child).clause)) {
        continue;
      }
      children.append(child);
    }
    if(children.isEmpty()) {
      return -1;
    }
    if(children.size() == 1) {
      return children.first();
    }
    Node an;
    an.kind = NodeKind::And;
    an.children = std::move(children);
    return makeNode(std::move(an));
  };

  parseOr = [&]() -> int {
    QVector<int> branches;
    while(pos < tokens.size()) {
      if(tokens.at(pos).kind == LexTok::Kind::RParen) {
        break;
      }
      if(tokens.at(pos).kind == LexTok::Kind::Or) {
        if(pos + 1 < tokens.size() && tokens.at(pos + 1).kind != LexTok::Kind::RParen) {
          sawOperator = true;
          q.m_isQuery = true;
        }
        ++pos;
        continue;
      }
      const int branch = parseAnd();
      if(branch >= 0) {
        branches.append(branch);
      }
    }
    if(branches.isEmpty()) {
      return -1;
    }
    if(branches.size() == 1) {
      return branches.first();
    }
    Node on;
    on.kind = NodeKind::Or;
    on.children = std::move(branches);
    return makeNode(std::move(on));
  };

  q.m_root = parseOr();
  // Catch stray closing parens.
  while(pos < tokens.size()) {
    if(tokens.at(pos).kind == LexTok::Kind::RParen) {
      q.m_unknown << QStringLiteral(")");
    }
    ++pos;
  }

  // Expose top-level unquoted words via freeText() only when there are no OR /
  // parens / phrases (keeping backwards compatibility with callers that match
  // freeText() separately via textMatches()). When exposed as freeText(),
  // drop those positive Word nodes from the top-level AND so matches() checks
  // clauses/negations only.
  const bool rootIsOr = (q.m_root >= 0 && q.m_nodes.at(q.m_root).kind == NodeKind::Or);
  if(!rootIsOr && !sawParens && !sawPhrase) {
    q.m_freeText = topWords.join(QLatin1Char(' '));
    if(!sawClause && !sawNegation && !sawOperator) {
      q.m_isQuery = false;
    } else if(q.m_root >= 0) {
      Node& root = q.m_nodes[q.m_root];
      if(root.kind == NodeKind::Word) {
        q.m_root = -1;
      } else if(root.kind == NodeKind::And) {
        QVector<int> kept;
        kept.reserve(root.children.size());
        for(int cid : std::as_const(root.children)) {
          if(q.m_nodes.at(cid).kind != NodeKind::Word) {
            kept.append(cid);
          }
        }
        root.children = std::move(kept);
        if(root.children.isEmpty()) {
          q.m_root = -1;
        }
      }
    }
  }
  return q;
}

bool TaskQuery::clauseMatches(const Clause& c, const Task& t, const QString& haystack) const {
  if(c.field == QLatin1String("sprint")) {
    const QJsonObject sprint = t.externalMeta.details.value(QStringLiteral("sprint")).toObject();
    const QString name = foldSearch(sprint.value(QStringLiteral("name")).toString());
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
  if(c.field == QLatin1String("status")) {
    return c.statusIds.contains(t.status) || c.statusIds.contains(t.status.toLower());
  }
  if(c.field == QLatin1String("priority")) {
    const QString eff = heap::local::effectivePriority(t);
    if(c.special == QLatin1String("none")) {
      return eff.isEmpty();
    }
    if(eff.isEmpty()) {
      return false;
    }
    if(c.op == Op::Eq || c.op == Op::In) {
      return c.values.contains(eff.toLower());
    }
    const int lhs = priorityRank(eff);
    const int rhs = priorityRank(c.values.constFirst());
    if(lhs < 0 || rhs < 0) {
      return false;
    }
    return compareInt(lhs, c.op, rhs);
  }
  if(c.field == QLatin1String("source")) {
    const QString provider = t.externalId.isEmpty() ? QString() : t.externalProvider.toLower();
    for(const QString& v : c.values) {
      if(v == QLatin1String("local") || v == QLatin1String("none") ? provider.isEmpty() : provider == v) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("assignee")) {
    const QString a = foldSearch(t.assignee);
    for(const QString& v : c.values) {
      if(v == QLatin1String("none")) {
        if(a.isEmpty()) {
          return true;
        }
      } else if(v == QLatin1String("me")) {
        if(!a.isEmpty() && (m_meNames.isEmpty() ? false : m_meNames.contains(a))) {
          return true;
        }
      } else if(!a.isEmpty() && a.contains(v)) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("author")) {
    const QString a = foldSearch(t.externalMeta.author);
    for(const QString& v : c.values) {
      if(v == QLatin1String("none")) {
        if(a.isEmpty()) {
          return true;
        }
      } else if(v == QLatin1String("me")) {
        if(!a.isEmpty() && (m_meNames.isEmpty() ? false : m_meNames.contains(a))) {
          return true;
        }
      } else if(!a.isEmpty() && a.contains(v)) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("project")) {
    const QString p = foldSearch(t.externalMeta.project);
    for(const QString& v : c.values) {
      if(v == QLatin1String("none") ? p.isEmpty() : (!p.isEmpty() && p.contains(v))) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("type")) {
    const QString ty = foldSearch(t.externalMeta.issueType);
    for(const QString& v : c.values) {
      if(v == QLatin1String("none") ? ty.isEmpty() : (!ty.isEmpty() && ty.contains(v))) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("tag")) {
    for(const Label& l : t.labels) {
      if(c.values.contains(foldSearch(l.id))) {
        return true;
      }
    }
    for(const LocalTag& l : t.local.tags) {
      if(c.values.contains(foldSearch(l.id))) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("branch")) {
    const QString b = foldSearch(t.branch);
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
        hit = !t.local.commentDraft.trimmed().isEmpty();
      } else if(v == QLatin1String("checklist")) {
        hit = !t.local.checklist.isEmpty();
      } else if(v == QLatin1String("links")) {
        hit = !t.local.related.isEmpty() || !t.links.isEmpty();
      } else if(v == QLatin1String("tags")) {
        hit = !t.local.tags.isEmpty() || !t.labels.isEmpty();
      } else if(v == QLatin1String("priority")) {
        hit = !heap::local::effectivePriority(t).isEmpty();
      } else if(v == QLatin1String("estimate")) {
        hit = t.estimateMinutes > 0;
      } else if(v == QLatin1String("deadline") || v == QLatin1String("due")) {
        hit = heap::local::effectiveDueAt(t).isValid();
      } else if(v == QLatin1String("branch")) {
        hit = !t.branch.trimmed().isEmpty();
      } else if(v == QLatin1String("attachments")) {
        hit = !t.attachments.isEmpty();
      } else if(v == QLatin1String("pr")) {
        hit = isReviewItem(t);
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
    return t.estimateMinutes > 0 && compareInt(t.estimateMinutes, c.op, c.minutes);
  }
  if(c.field == QLatin1String("mention")) {
    const QString a = foldSearch(t.assignee);
    const QString d = foldSearch(t.desc);
    const QString ti = foldSearch(t.title);
    for(const QString& v : c.values) {
      if(a == v || d.contains(QChar('@') + v) || ti.contains(QChar('@') + v)) {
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
        hit = !done && heap::local::effectiveDueAt(t).isValid() && heap::local::effectiveDueAt(t).date() < m_today;
      } else if(v == QLatin1String("recurring")) {
        hit = !t.recurrence.isEmpty();
      } else if(v == QLatin1String("undated")) {
        hit = !done && !t.archived && !t.someday && !t.scheduledAt.isValid() && !heap::local::effectiveDueAt(t).isValid();
      } else if(v == QLatin1String("new")) {
        hit = m_newIds.contains(t.id);
      } else if(v == QLatin1String("someday")) {
        hit = t.someday && !done && !t.archived;
      } else if(v == QLatin1String("unscheduled")) {
        hit = !done && !t.archived && !t.someday && !t.scheduledAt.isValid();
      } else if(v == QLatin1String("blocked")) {
        hit = !done && m_blocked.contains(t.id);
      } else if(v == QLatin1String("tracker")) {
        hit = !t.externalId.isEmpty();
      } else if(v == QLatin1String("local")) {
        hit = t.externalId.isEmpty();
      } else if(v == QLatin1String("pr")) {
        hit = isReviewItem(t);
      } else if(v == QLatin1String("conflict")) {
        hit = !t.externalMeta.conflicts.isEmpty();
      }
      if(hit) {
        return true;
      }
    }
    return false;
  }
  if(c.field == QLatin1String("deadline") || c.field == QLatin1String("scheduled") || c.field == QLatin1String("created") ||
     c.field == QLatin1String("updated")) {
    QDateTime at;
    if(c.field == QLatin1String("scheduled")) {
      at = t.scheduledAt;
    } else if(c.field == QLatin1String("created")) {
      at = t.externalMeta.createdAt;
    } else if(c.field == QLatin1String("updated")) {
      at = t.externalMeta.updatedAt.isValid() ? t.externalMeta.updatedAt : t.statusChangedAt;
    } else {
      at = heap::local::effectiveDueAt(t);
    }
    const QDate due = at.isValid() ? at.date() : QDate();
    if(c.special == QLatin1String("none")) {
      return !due.isValid();
    }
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

bool TaskQuery::evalNode(int idx, const Task& t, const QString& haystack) const {
  if(idx < 0 || idx >= m_nodes.size()) {
    return true;
  }
  const Node& n = m_nodes.at(idx);
  switch(n.kind) {
    case NodeKind::Clause: {
      const bool hit = clauseMatches(n.clause, t, haystack);
      return n.clause.negate ? !hit : hit;
    }
    case NodeKind::Word:
      return singleWordMatches(haystack, n.text);
    case NodeKind::Phrase:
      return phraseMatches(haystack, n.text);
    case NodeKind::Not:
      return n.children.isEmpty() ? true : !evalNode(n.children.first(), t, haystack);
    case NodeKind::And:
      for(int c : n.children) {
        if(!evalNode(c, t, haystack)) {
          return false;
        }
      }
      return true;
    case NodeKind::Or:
      for(int c : n.children) {
        if(evalNode(c, t, haystack)) {
          return true;
        }
      }
      return false;
  }
  return true;
}

bool TaskQuery::matches(const Task& t, const QString& haystack) const {
  if(!m_isQuery || m_root < 0) {
    return true;
  }
  QString built;
  const auto hay = [&]() -> const QString& {
    if(!haystack.isEmpty()) {
      return haystack;
    }
    if(built.isEmpty()) {
      built = haystackOf(t);
    }
    return built;
  };
  return evalNode(m_root, t, hay());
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
