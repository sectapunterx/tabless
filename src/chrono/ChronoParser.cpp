#include "ChronoLocale.h"
#include "ChronoParser.h"
#include "ChronoTokenizer.h"

#include "cal/ZoneNames.h"
#include "recur/RecurrenceEngine.h"

#include <QChar>
#include <QDate>
#include <QTime>
#include <QTimeZone>

#include <algorithm>
#include <functional>

namespace heap::chrono {

namespace {

bool hasCyrillic(const QString& s) {
  for(const QChar& c : s) {
    if(c.script() == QChar::Script_Cyrillic) {
      return true;
    }
  }
  return false;
}

int lookupHash(const QHash<QString, int>& h, const QString& k, bool* found) {
  auto it = h.constFind(k);
  if(it == h.cend()) {
    *found = false;
    return 0;
  }
  *found = true;
  return *it;
}

int lookupHashAny(const QString& k, const QHash<QString, int>& a, const QHash<QString, int>& b, bool* found) {
  bool f1 = false;
  const int v = lookupHash(a, k, &f1);
  if(f1) {
    *found = true;
    return v;
  }
  return lookupHash(b, k, found);
}

bool inListAny(const QString& k, const QStringList& a, const QStringList& b) {
  return a.contains(k) || b.contains(k);
}

}  // namespace

class ChronoParser::Impl {
 public:
  explicit Impl(const QLocale& loc) : m_loc(loc) {
  }

  ParseResult parse(const QString& input, const QDateTime& refIn) const {
    const QDateTime ref = refIn.isValid() ? refIn : QDateTime::currentDateTime();
    const bool cyr = hasCyrillic(input);
    const ChronoLocale* primary = cyr ? &russianLocale() : &englishLocale();
    const ChronoLocale* fallback = cyr ? &englishLocale() : &russianLocale();

    const ChronoTokenizer tk;
    auto toks = tk.tokenize(input);

    // A repeat the app cannot keep ("every 2 years", "every 900 days")
    // stays whole in the title: reading one word of it left a half-eaten
    // title and a date nobody asked for. "every other day", "every 2 weeks"
    // and "every mon, wed" are rules since B7 and are read.
    QVector<bool> blocked(toks.size(), false);
    for(int p = 0; p < toks.size(); ++p) {
      DateMatch readable;
      QString rule;
      if(tryEveryPhrase(toks, p, ref, primary, fallback, readable, rule) && !rule.isEmpty()) {
        p = qMax(p, readable.lastTok);
        continue;
      }
      const int last = unsupportedRepeatEnd(toks, p, primary, fallback);
      for(int k = p; k <= last; ++k) {
        blocked[k] = true;
      }
      if(last >= p) {
        p = last;
      }
    }

    // ── Primary pass ──
    // Left-to-right, take the first position that yields a date (with an
    // optional adjacent time) or a bare time. Behaviour here is identical to
    // the original single-pass parser, so every existing expression resolves
    // exactly as before.
    FromMatch best;
    for(int start = 0; start < toks.size(); ++start) {
      const Token& t = toks[start];
      if(t.kind == TokenKind::End) {
        break;
      }
      if(t.kind == TokenKind::Punct || blocked[start]) {
        continue;
      }
      const FromMatch m = tryFromEx(toks, start, ref, primary, fallback);
      if(m.ok) {
        best = m;
        break;
      }
    }
    if(!best.ok) {
      return {};
    }

    // ── Complementary pass ──
    // A date (weekday, "tomorrow", …) and a clock time are two orderable
    // halves the user may type in either order — "понедельник 13:00" or
    // "13:00 понедельник" — and a mention or connector can sit between them.
    // When the primary pass captured only one half, look for the other half
    // elsewhere in the token stream and fold it in. We only bridge a gap of
    // pure "noise" (punctuation, an at-connector like "в"/"at", or an
    // @handle) so real title words that merely sit between two far-apart
    // phrases are never swallowed.
    if(best.hasExplicitDate && !best.hasTime) {
      TimeMatch tm;
      int tFirst = -1;
      int tLast = -1;
      if(findTimeOutside(toks, blocked, best.dateFirst, best.dateLast, primary, fallback, tm, tFirst, tLast) &&
         gapIsNoise(toks, best.dateFirst, best.dateLast, tFirst, tLast, primary, fallback)) {
        best.hasTime = true;
        best.start = applyMeridiem(tm.time, tm.hasMeridiem, tm.pm);
        best.hasRange = tm.hasRange;
        if(tm.hasRange) {
          best.end = applyMeridiem(tm.endTime, tm.hasMeridiem, tm.pm);
        }
        best.timeFirst = tFirst;
        best.timeLast = tLast;
      }
    } else if(!best.hasExplicitDate && best.hasTime) {
      DateMatch dm;
      QString rec;
      int recF = -1;
      int recL = -1;
      if(findDateOutside(toks, blocked, best.timeFirst, best.timeLast, ref, primary, fallback, dm, rec, recF, recL) &&
         gapIsNoise(toks, best.timeFirst, best.timeLast, (recF >= 0 ? recF : dm.firstTok), dm.lastTok, primary, fallback)) {
        best.hasExplicitDate = true;
        best.date = dm.date;
        best.recurrence = rec;
        best.dateFirst = (recF >= 0 ? recF : dm.firstTok);
        best.dateLast = dm.lastTok;
      }
    }

    // "3pm EST", "19:00 UTC+3", "15:00 по мск": a zone said with the time.
    // The time is that zone's, shown in the local one; the zone left the
    // title as a word and the meeting landed hours off.
    if(best.hasTime && best.timeLast >= 0) {
      QTimeZone zone;
      const int zoneLast = zoneAt(toks, best.timeLast + 1, zone);
      if(zoneLast >= 0) {
        const QDateTime there(best.date, best.start, zone);
        const QDateTime here = ref.timeSpec() == Qt::LocalTime ? there.toLocalTime() : there.toTimeZone(ref.timeZone());
        if(best.hasRange) {
          const QDateTime endThere(best.end < best.start ? best.date.addDays(1) : best.date, best.end, zone);
          best.end = (ref.timeSpec() == Qt::LocalTime ? endThere.toLocalTime() : endThere.toTimeZone(ref.timeZone())).time();
        }
        best.date = here.date();
        best.start = here.time();
        best.timeLast = zoneLast;
        best.zone = QString::fromUtf8(zone.id());
      }
    }

    // A clock time with no date of its own means its next occurrence. "call
    // mom at 5" typed at 23:49 was today 05:00 — a task born overdue, with a
    // calendar block in the past. A recurring one ("every weekday 10:00"
    // after 10:00) starts at its next occurrence the same way. A date the user
    // named ("today at 9am") is taken as said.
    const QDateTime refMinute(ref.date(), QTime(ref.time().hour(), ref.time().minute()));
    if(best.hasTime && QDateTime(best.date, best.start) < refMinute) {
      if(!best.recurrence.isEmpty()) {
        const QDate next = heap::recur::nextOccurrence(best.recurrence, best.date);
        if(next.isValid()) {
          best.date = next;
        }
      } else if(!best.hasExplicitDate) {
        best.date = best.date.addDays(1);
      }
    }

    return assemble(input, toks, best);
  }

  QVector<ParseResult> parseAll(const QString& input, const QDateTime& refIn) const {
    QVector<ParseResult> out;
    QString remaining = input;
    const QDateTime ref = refIn.isValid() ? refIn : QDateTime::currentDateTime();
    int globalOffset = 0;

    while(!remaining.isEmpty()) {
      ParseResult r = parse(remaining, ref);
      if(!r.ok) {
        break;
      }
      r.startOffset += globalOffset;
      r.endOffset += globalOffset;
      out.push_back(r);
      // advance past consumed range
      const int adv = r.endOffset - globalOffset;
      if(adv <= 0) {
        break;
      }
      remaining = remaining.mid(adv);
      globalOffset += adv;
    }
    return out;
  }

 private:
  QLocale m_loc;

  struct DateMatch {
    QDate date;
    int firstTok = -1;
    int lastTok = -1;
  };

  struct TimeMatch {
    QTime time;
    QTime endTime;
    bool hasRange = false;
    bool hasMeridiem = false;
    bool pm = false;
    bool bare = false;   // true when first hour had no explicit marker
    bool clock = false;  // written as a 24-hour clock: "14:00", "9:30", "16h"
    int firstTok = -1;
    int lastTok = -1;
  };

  // One dispatcher outcome, kept as separable halves so the complementary
  // pass can fold in a missing date or time. Times are stored post-meridiem.
  struct FromMatch {
    bool ok = false;
    bool hasExplicitDate = false;  // a real date matched (not the ref-date default)
    bool hasTime = false;
    QDate date;
    QTime start{0, 0};
    QTime end;
    bool hasRange = false;
    QString recurrence;
    QString zone;                       // the zone the time was said in (A6-7), as CalEvent::tz keeps it
    int dateFirst = -1, dateLast = -1;  // token span of the date half
    int timeFirst = -1, timeLast = -1;  // token span of the time half
  };

  // ── Date cascade ─────────────────────────────────────────────────────
  // Runs the date sub-matchers in priority order. recFirst/recLast are set
  // only for a recurrence ("every monday"), otherwise left at -1.
  bool matchDate(const QVector<Token>& toks,
                 int i,
                 const QDateTime& ref,
                 const ChronoLocale* primary,
                 const ChronoLocale* fallback,
                 DateMatch& dm,
                 QString& recurrence,
                 int& recFirst,
                 int& recLast) const {
    recFirst = -1;
    recLast = -1;
    // Recurrence first ("every monday" — strongest signal).
    if(tryEveryPhrase(toks, i, ref, primary, fallback, dm, recurrence)) {
      recFirst = dm.firstTok;
      recLast = dm.lastTok;
      return true;
    }
    if(tryNumericDate(toks, i, ref, dm)) {
      return true;
    }
    if(tryMonthNameDate(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryAgoPhrase(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryEndOf(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryRelativeOffsetPhrase(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryNextWeekday(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryRelativeAdjective(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    if(tryOrdinalDay(toks, i, ref, dm)) {
      return true;
    }
    if(tryBareWeekday(toks, i, ref, primary, fallback, dm)) {
      return true;
    }
    return false;
  }

  // ── Top-level dispatcher ─────────────────────────────────────────────
  // Same grammar as before: a date with an optional adjacent time, or a bare
  // time. Result is returned as separable halves (see FromMatch).
  FromMatch tryFromEx(
      const QVector<Token>& toks, int i, const QDateTime& ref, const ChronoLocale* primary, const ChronoLocale* fallback) const {
    FromMatch out;
    // "in 2 hours" / "через 30 минут" name a moment, date and clock at once.
    // Without this, "через 2 часа" read as 02:00 today — in the past — and
    // left "через" in the title.
    {
      QDateTime at;
      int last = -1;
      if(tryRelativeClock(toks, i, ref, primary, fallback, at, last)) {
        out.ok = true;
        out.hasExplicitDate = true;
        out.hasTime = true;
        out.date = at.date();
        out.start = QTime(at.time().hour(), at.time().minute());
        out.dateFirst = i;
        out.dateLast = last;
        return out;
      }
    }
    DateMatch dm;
    QString recurrence;
    int recFirst = -1;
    int recLast = -1;
    const bool dateOk = matchDate(toks, i, ref, primary, fallback, dm, recurrence, recFirst, recLast);

    TimeMatch tm;
    bool timeOk = false;

    if(dateOk) {
      out.hasExplicitDate = true;
      out.date = dm.date;
      out.recurrence = recurrence;
      out.dateFirst = (recFirst >= 0 ? recFirst : dm.firstTok);
      out.dateLast = dm.lastTok;

      // Look for an optional time after the date.
      int j = dm.lastTok + 1;
      // Skip a connector (at / в / на / @).
      while(j < toks.size() && toks[j].kind == TokenKind::Punct) {
        ++j;
      }
      bool consumedAt = false;
      if(j < toks.size() && toks[j].kind == TokenKind::Word && inListAny(toks[j].lower, primary->atWords, fallback->atWords)) {
        consumedAt = true;
        ++j;
      }
      TimeMatch maybe;
      if(tryRangeOrSingleTime(toks, j, primary, fallback, /*allowBareHour=*/consumedAt, maybe, /*afterDate=*/true)) {
        tm = maybe;
        timeOk = true;
        out.timeFirst = tm.firstTok;
        out.timeLast = tm.lastTok;
      }
    } else {
      // Time-only expression (no date).
      int ti = i;
      bool consumedAtOnly = false;
      if(ti < toks.size() && toks[ti].kind == TokenKind::Word && inListAny(toks[ti].lower, primary->atWords, fallback->atWords)) {
        consumedAtOnly = true;
        ++ti;
      }
      if(tryFromToTime(toks, ti, primary, fallback, tm) || tryRangeOrSingleTime(toks,
                                                                                ti,
                                                                                primary,
                                                                                fallback,
                                                                                /*allowBareHour=*/consumedAtOnly,
                                                                                tm)) {
        timeOk = true;
        out.hasExplicitDate = false;
        out.date = ref.date();
        out.timeFirst = consumedAtOnly ? i : tm.firstTok;
        out.timeLast = tm.lastTok;
      }
    }

    if(!dateOk && !timeOk) {
      return out;  // ok == false
    }

    out.hasTime = timeOk;
    if(timeOk) {
      out.start = applyMeridiem(tm.time, tm.hasMeridiem, tm.pm);
      out.hasRange = tm.hasRange;
      if(tm.hasRange) {
        out.end = applyMeridiem(tm.endTime, tm.hasMeridiem, tm.pm);
      }
    }
    out.ok = true;
    return out;
  }

  // ── A time zone right after a clock time ──────────────────────────────
  // "EST", "PST", "UTC", "UTC+3", "GMT-5", "UTC+5:30", "CET", "MSK"/"мск",
  // "по мск", "по Москве", and a few cities ("New York", "London"). The
  // short names count in capitals only ("est" is a word), UTC/GMT/МСК in any
  // case. Returns the last token of the zone, or -1.
  //
  // A short name is the region it is said in, with its DST, exactly as the
  // zone picker reads it (cal::zoneAbbreviations): "15:00 EST" in October is
  // 15:00 in New York, which is what people mean, and "EST", "EDT" and "ET"
  // all land on the same hour (F1-new-3). Only an explicit offset ("UTC-5",
  // "+03:00") stays a fixed offset.
  static int zoneAt(const QVector<Token>& toks, int k, QTimeZone& zone) {
    if(k >= toks.size() || toks[k].kind != TokenKind::Word) {
      return -1;
    }
    // The short names read with a time; each resolves through the picker's
    // table. (GMT is read above as UTC; IST/SGT/KST are left as words.)
    static const QStringList kShort = {
        QStringLiteral("EST"),  QStringLiteral("EDT"), QStringLiteral("ET"),  QStringLiteral("CST"),  QStringLiteral("CDT"),
        QStringLiteral("CT"),   QStringLiteral("MST"), QStringLiteral("MDT"), QStringLiteral("MT"),   QStringLiteral("PST"),
        QStringLiteral("PDT"),  QStringLiteral("PT"),  QStringLiteral("CET"), QStringLiteral("CEST"), QStringLiteral("EET"),
        QStringLiteral("EEST"), QStringLiteral("BST"), QStringLiteral("WET"), QStringLiteral("JST"),  QStringLiteral("AEST"),
        QStringLiteral("AEDT"),
    };
    int i = k;
    // "по мск", "по Москве", "in London".
    const bool lead = toks[i].lower == QString::fromUtf8("по") || toks[i].lower == QStringLiteral("in");
    if(lead) {
      ++i;
      if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
        return -1;
      }
    }
    const QString& w = toks[i].lower;
    // Moscow by name rather than as a bare +3: the meeting then says
    // "Moscow", and it is the same hour all year.
    if(w == QString::fromUtf8("мск") || w == QStringLiteral("msk")) {
      zone = QTimeZone("Europe/Moscow");
      if(!zone.isValid()) {
        zone = QTimeZone(3 * 3600);
      }
      return i;
    }
    // The cities are the zone picker's (cal/ZoneNames.h): "New York",
    // "по Москве", "in London". Without "по"/"in" a city counts only
    // written as a name, so "15:00 boston office" keeps its words.
    const bool named = lead || (!toks[i].text.isEmpty() && toks[i].text.at(0).isUpper());
    if(named && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Word) {
      const QTimeZone city = heap::cal::cityZone(w + QLatin1Char(' ') + toks[i + 1].lower);
      if(city.isValid()) {
        zone = city;
        return i + 1;
      }
    }
    // "Нью-Йорк", "Лос-Анджелес": one name the tokenizer cut at the dash.
    if(named && i + 2 < toks.size() && toks[i + 1].kind == TokenKind::Dash && toks[i + 2].kind == TokenKind::Word &&
       adjacent(toks[i], toks[i + 1]) && adjacent(toks[i + 1], toks[i + 2])) {
      const QTimeZone city = heap::cal::cityZone(w + QLatin1Char('-') + toks[i + 2].lower);
      if(city.isValid()) {
        zone = city;
        return i + 2;
      }
    }
    if(const QTimeZone city = named ? heap::cal::cityZone(w) : QTimeZone(); city.isValid()) {
      zone = city;
      return i;
    }
    if(lead) {
      return -1;  // "по" / "in" before anything else is not a zone
    }
    if(w == QStringLiteral("utc") || w == QStringLiteral("gmt") || w == QStringLiteral("z")) {
      if(w == QStringLiteral("z") && toks[i].text != QStringLiteral("Z")) {
        return -1;
      }
      // "UTC+3", "GMT-5", "UTC+5:30", glued.
      const int s = i + 1;
      const bool sign = s + 1 < toks.size() && (toks[s].text == QStringLiteral("+") || toks[s].kind == TokenKind::Dash) &&
                        toks[s + 1].kind == TokenKind::Number && adjacent(toks[i], toks[s]) && adjacent(toks[s], toks[s + 1]);
      if(!sign) {
        zone = QTimeZone(0);
        return i;
      }
      const int hours = toks[s + 1].value;
      int minutes = 0;
      int last = s + 1;
      if(last + 2 < toks.size() && toks[last + 1].kind == TokenKind::Colon && toks[last + 2].kind == TokenKind::Number) {
        minutes = toks[last + 2].value;
        last += 2;
      }
      if(hours > 14 || minutes > 59) {
        return -1;
      }
      const int secs = (hours * 3600 + minutes * 60) * (toks[s].kind == TokenKind::Dash ? -1 : 1);
      zone = QTimeZone(secs);
      return last;
    }
    if(kShort.contains(toks[i].text)) {
      zone = QTimeZone(heap::cal::zoneAbbreviations().value(toks[i].text));
      return zone.isValid() ? i : -1;
    }
    return -1;
  }

  // The last token of a repeat the app has no rule for, starting at `i`, or
  // -1: "every other day/friday", "каждую вторую неделю", "every 2 weeks",
  // "каждые 3 дня", "every mon, wed", "каждый пн и ср".
  int unsupportedRepeatEnd(const QVector<Token>& toks, int i, const ChronoLocale* primary, const ChronoLocale* fallback) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return -1;
    }
    // "every 2 weeks on mon, wed", "раз в 2 недели по пн и ср": a list of
    // days after an interval has no rule, so the list goes with it and
    // nothing of it is read as a date or a repeat of its own (B7).
    const auto withDayList = [&](int u) {
      // "every other mon, wed": the list starts at the day itself.
      bool unitIsDay = false;
      lookupHashAny(toks[u].lower, primary->weekdayNames, fallback->weekdayNames, &unitIsDay);
      int m = unitIsDay ? u : u + 1;
      if(m < toks.size() && toks[m].kind == TokenKind::Word &&
         (toks[m].lower == QStringLiteral("on") || toks[m].lower == QString::fromUtf8("по") ||
          inListAny(toks[m].lower, primary->atWords, fallback->atWords))) {
        ++m;
      }
      bool isDay = false;
      if(m < toks.size() && toks[m].kind == TokenKind::Word) {
        lookupHashAny(toks[m].lower, primary->weekdayNames, fallback->weekdayNames, &isDay);
      }
      if(!isDay) {
        return u;
      }
      QVector<int> listed{0};
      bool ambiguous = false;
      const int last = dayListEnd(toks, m, primary, fallback, listed, ambiguous);
      return last > m ? last : u;
    };
    const auto isUnitWord = [&](int k) {
      if(k >= toks.size() || toks[k].kind != TokenKind::Word) {
        return false;
      }
      bool f = false;
      lookupHashAny(toks[k].lower, primary->unitToDays, fallback->unitToDays, &f);
      return f || primary->monthUnits.contains(toks[k].lower) || fallback->monthUnits.contains(toks[k].lower);
    };
    if(toks[i].lower == QString::fromUtf8("раз") && i + 3 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       (toks[i + 1].lower == QString::fromUtf8("в") || toks[i + 1].lower == QString::fromUtf8("во")) && intervalAt(toks, i + 2) > 1 &&
       isUnitWord(i + 3)) {
      const int end = withDayList(i + 3);
      return end > i + 3 ? end : -1;
    }
    if(!inListAny(toks[i].lower, primary->everyAdjectives, fallback->everyAdjectives)) {
      return -1;
    }
    const int j = i + 1;
    if(j + 1 >= toks.size()) {
      return -1;
    }
    static const QStringList kOther = {QStringLiteral("other"),
                                       QStringLiteral("second"),
                                       QString::fromUtf8("второй"),
                                       QString::fromUtf8("вторую"),
                                       QString::fromUtf8("второе"),
                                       QString::fromUtf8("вторые")};
    const auto isUnitOrDay = [&](int k) {
      if(k >= toks.size() || toks[k].kind != TokenKind::Word) {
        return false;
      }
      bool f = false;
      lookupHashAny(toks[k].lower, primary->unitToDays, fallback->unitToDays, &f);
      if(!f) {
        lookupHashAny(toks[k].lower, primary->weekdayNames, fallback->weekdayNames, &f);
      }
      return f;
    };
    if(toks[j].kind == TokenKind::Word && kOther.contains(toks[j].lower) && isUnitOrDay(j + 1)) {
      return withDayList(j + 1);
    }
    // "every 2 weeks" — but "every 15th" / "каждое 25 число" is a day of the month.
    if(toks[j].kind == TokenKind::Number && toks[j].value > 1 && isUnitOrDay(j + 1)) {
      bool day = false;
      lookupHashAny(toks[j + 1].lower, primary->weekdayNames, fallback->weekdayNames, &day);
      return day ? -1 : withDayList(j + 1);
    }
    // "every mon, wed [and fri]".
    bool isDay = false;
    lookupHashAny(toks[j].lower, primary->weekdayNames, fallback->weekdayNames, &isDay);
    if(toks[j].kind != TokenKind::Word || !isDay) {
      return -1;
    }
    int last = j;
    for(int k = j + 1; k + 1 < toks.size();) {
      const bool joiner =
          (toks[k].kind == TokenKind::Punct && toks[k].text == QStringLiteral(",")) ||
          (toks[k].kind == TokenKind::Word && (toks[k].lower == QStringLiteral("and") || toks[k].lower == QString::fromUtf8("и")));
      if(!joiner) {
        break;
      }
      int n = k + 1;
      if(n < toks.size() && toks[n].kind == TokenKind::Word &&
         (toks[n].lower == QStringLiteral("and") || toks[n].lower == QString::fromUtf8("и"))) {
        ++n;
      }
      bool next = false;
      if(n < toks.size() && toks[n].kind == TokenKind::Word) {
        lookupHashAny(toks[n].lower, primary->weekdayNames, fallback->weekdayNames, &next);
      }
      if(!next) {
        break;
      }
      last = n;
      k = n + 1;
    }
    return last > j ? last : -1;
  }

  // ── Assemble a ParseResult from a (possibly merged) FromMatch ──────────
  ParseResult assemble(const QString& input, const QVector<Token>& toks, const FromMatch& m) const {
    ParseResult r;
    r.ok = true;
    r.recurrence = m.recurrence;
    r.hasTime = m.hasTime;
    r.zone = m.zone;
    r.start = QDateTime(m.date, m.hasTime ? m.start : QTime(0, 0));
    // "22:00-01:00" ends the next morning; it used to end before it began
    // and the editor quietly made it an hour long (IDIOT-CAL-11). An end more
    // than half a day "after" that way ("11:00-10:00") is a slip, not an
    // overnight meeting: no end is read, and the length stays.
    const bool overnight = m.end < m.start && m.start.secsTo(m.end) + 24 * 3600 <= 12 * 3600;
    if(m.hasTime && m.hasRange && m.end != m.start && (m.end > m.start || overnight)) {
      r.end = QDateTime(overnight ? m.date.addDays(1) : m.date, m.end);
    }

    // Consumed span = union of the date and time halves. B (the time or the
    // complementary date) is always to the right of A here, but min/max keeps
    // this order-independent.
    int first = m.dateFirst;
    int last = m.dateLast;
    if(m.timeFirst >= 0) {
      first = (first < 0 ? m.timeFirst : std::min(first, m.timeFirst));
      last = std::max(last, m.timeLast);
    }
    // A preposition right before the date belongs to it ("ship on friday",
    // "отчёт к пятнице"): leaving it would end the title on a dangling "on".
    if(first > 0 && toks[first - 1].kind == TokenKind::Word &&
       inListAny(toks[first - 1].lower, englishLocale().leadWords, russianLocale().leadWords)) {
      --first;
    }
    const Token& firstT = toks[first];
    const Token& lastT = toks[last];
    r.startOffset = firstT.pos;
    r.endOffset = lastT.pos + lastT.len;
    r.consumed = input.mid(r.startOffset, r.endOffset - r.startOffset);
    return r;
  }

  // ── Complementary date search ─────────────────────────────────────────
  // Find a date anywhere outside [exclFirst, exclLast] (the already-matched
  // time span). Used to recover "13:00 понедельник" (time before date).
  bool findDateOutside(const QVector<Token>& toks,
                       const QVector<bool>& blocked,
                       int exclFirst,
                       int exclLast,
                       const QDateTime& ref,
                       const ChronoLocale* primary,
                       const ChronoLocale* fallback,
                       DateMatch& dm,
                       QString& rec,
                       int& recF,
                       int& recL) const {
    for(int p = 0; p < toks.size(); ++p) {
      const Token& t = toks[p];
      if(t.kind == TokenKind::End) {
        break;
      }
      if(t.kind == TokenKind::Punct) {
        continue;
      }
      if((p >= exclFirst && p <= exclLast) || blocked[p]) {
        continue;
      }
      DateMatch cand;
      QString r;
      int rf = -1;
      int rl = -1;
      if(!matchDate(toks, p, ref, primary, fallback, cand, r, rf, rl)) {
        continue;
      }
      const int cf = (rf >= 0 ? rf : cand.firstTok);
      if(cf <= exclLast && cand.lastTok >= exclFirst) {
        continue;  // overlaps the time
      }
      dm = cand;
      rec = r;
      recF = rf;
      recL = rl;
      return true;
    }
    return false;
  }

  // ── Complementary time search ─────────────────────────────────────────
  // Find a clock time anywhere outside [exclFirst, exclLast] (the matched date
  // span). Recovers "понедельник @el 13:00" where a mention breaks adjacency.
  bool findTimeOutside(const QVector<Token>& toks,
                       const QVector<bool>& blocked,
                       int exclFirst,
                       int exclLast,
                       const ChronoLocale* primary,
                       const ChronoLocale* fallback,
                       TimeMatch& out,
                       int& spanFirst,
                       int& spanLast) const {
    for(int p = 0; p < toks.size(); ++p) {
      const Token& t = toks[p];
      if(t.kind == TokenKind::End) {
        break;
      }
      if(t.kind == TokenKind::Punct) {
        continue;
      }
      if((p >= exclFirst && p <= exclLast) || blocked[p]) {
        continue;
      }
      int ti = p;
      bool consumedAt = false;
      if(toks[p].kind == TokenKind::Word && inListAny(toks[p].lower, primary->atWords, fallback->atWords)) {
        consumedAt = true;
        ti = p + 1;
      }
      if(ti >= exclFirst && ti <= exclLast) {
        continue;
      }
      TimeMatch tm;
      if(tryFromToTime(toks, ti, primary, fallback, tm) ||
         tryRangeOrSingleTime(toks, ti, primary, fallback, /*allowBareHour=*/consumedAt, tm)) {
        if(tm.firstTok <= exclLast && tm.lastTok >= exclFirst) {
          continue;  // overlaps the date
        }
        out = tm;
        spanFirst = p;  // include a leading at-connector
        spanLast = tm.lastTok;
        return true;
      }
    }
    return false;
  }

  // Every token strictly between the two spans must be "noise" — punctuation,
  // an at-connector, or an @handle word — so bridging two halves never eats a
  // real title word that happens to sit between two far-apart phrases.
  bool gapIsNoise(const QVector<Token>& toks,
                  int aFirst,
                  int aLast,
                  int bFirst,
                  int bLast,
                  const ChronoLocale* primary,
                  const ChronoLocale* fallback) const {
    int lo = 0;
    int hi = 0;
    if(aLast < bFirst) {
      lo = aLast + 1;
      hi = bFirst - 1;
    } else if(bLast < aFirst) {
      lo = bLast + 1;
      hi = aFirst - 1;
    } else {
      return true;  // adjacent or overlapping — no gap
    }
    for(int k = lo; k <= hi; ++k) {
      const Token& t = toks[k];
      // A bare number is content (a ticket id, quantity, version), never
      // noise — bridging across it would swallow it out of the title.
      if(t.kind == TokenKind::Number) {
        return false;
      }
      if(t.kind != TokenKind::Word) {
        continue;  // punctuation is always noise
      }
      if(inListAny(t.lower, primary->atWords, fallback->atWords)) {
        continue;
      }
      if(inListAny(t.lower, primary->fromWords, fallback->fromWords)) {
        continue;
      }
      if(inListAny(t.lower, primary->toWords, fallback->toWords)) {
        continue;
      }
      // An @handle: a word immediately preceded by a bare '@'.
      if(k > 0 && toks[k - 1].kind == TokenKind::Punct && toks[k - 1].text == QStringLiteral("@")) {
        continue;
      }
      return false;  // a real word — refuse to bridge
    }
    return true;
  }

  // ── Numeric date (ISO / DD.MM[.YYYY] / D/M[/Y]) ───────────────────────
  // A word after which "4.2" / "20.11" is a number, not a date: "section 4.2",
  // "node 20.11", "версия 2.1" (TASKS-8, audit 2026-09-30).
  static bool namesVersion(const QString& lower) {
    static const QStringList kWords = {
        QStringLiteral("v"),         QStringLiteral("ver"),       QStringLiteral("version"),    QStringLiteral("release"),
        QStringLiteral("rel"),       QStringLiteral("build"),     QStringLiteral("section"),    QStringLiteral("sec"),
        QStringLiteral("chapter"),   QStringLiteral("ch"),        QStringLiteral("part"),       QStringLiteral("step"),
        QStringLiteral("item"),      QStringLiteral("clause"),    QStringLiteral("node"),       QStringLiteral("qt"),
        QStringLiteral("python"),    QStringLiteral("py"),        QStringLiteral("java"),       QStringLiteral("go"),
        QStringLiteral("rust"),      QStringLiteral("gcc"),       QStringLiteral("clang"),      QStringLiteral("llvm"),
        QStringLiteral("cmake"),     QStringLiteral("kotlin"),    QStringLiteral("swift"),      QStringLiteral("ios"),
        QStringLiteral("android"),   QStringLiteral("macos"),     QStringLiteral("ubuntu"),     QStringLiteral("debian"),
        QStringLiteral("kernel"),    QStringLiteral("linux"),     QStringLiteral("api"),        QStringLiteral("sdk"),
        QStringLiteral("php"),        QStringLiteral("ruby"),      QStringLiteral("npm"),       QStringLiteral("pip"),
        QStringLiteral("pg"),         QStringLiteral("postgres"),  QStringLiteral("postgresql"), QStringLiteral("docker"),
        QStringLiteral("redis"),      QStringLiteral("nginx"),     QStringLiteral("react"),     QStringLiteral("vue"),
        QStringLiteral("ts"),         QStringLiteral("js"),        QStringLiteral("dotnet"),    QStringLiteral("cpp"),
        QString::fromUtf8("версия"),  QString::fromUtf8("версии"), QString::fromUtf8("версию"), QString::fromUtf8("версией"),
        QString::fromUtf8("релиз"),   QString::fromUtf8("релиза"), QString::fromUtf8("релизу"), QString::fromUtf8("релизе"),
        QString::fromUtf8("релизом"), QString::fromUtf8("сборка"), QString::fromUtf8("сборки"), QString::fromUtf8("сборке"),
        QString::fromUtf8("патч"),    QString::fromUtf8("патча"),  QString::fromUtf8("патчу"),  QString::fromUtf8("ветка"),
        QString::fromUtf8("ветки"),   QString::fromUtf8("ветке"),  QString::fromUtf8("раздел"), QString::fromUtf8("раздела"),
        QString::fromUtf8("разделе"), QString::fromUtf8("глава"),  QString::fromUtf8("главы"),  QString::fromUtf8("главе"),
        QString::fromUtf8("пункт"),   QString::fromUtf8("пункта"), QString::fromUtf8("пункте"), QString::fromUtf8("п"),
        QString::fromUtf8("шаг")};
    return kWords.contains(lower);
  }

  static bool adjacent(const Token& a, const Token& b) {
    return a.pos + a.len == b.pos;
  }

  bool tryNumericDate(const QVector<Token>& toks, int i, const QDateTime& ref, DateMatch& out) const {
    if(i + 4 < toks.size() && toks[i].kind == TokenKind::Number && toks[i + 1].kind == TokenKind::Dash &&
       toks[i + 2].kind == TokenKind::Number && toks[i + 3].kind == TokenKind::Dash && toks[i + 4].kind == TokenKind::Number) {
      const int a = toks[i].value;
      const int b = toks[i + 2].value;
      const int c = toks[i + 4].value;
      QDate d;
      if(toks[i].len == 4) {
        d = QDate(a, b, c);  // YYYY-MM-DD
      } else {
        d = makeSlashDate(a, b, c, /*dotted=*/true);  // fallback
      }
      if(d.isValid()) {
        out.date = d;
        out.firstTok = i;
        out.lastTok = i + 4;
        return true;
      }
    }

    // DD.MM[.YYYY]
    if(i + 2 < toks.size() && toks[i].kind == TokenKind::Number && toks[i + 1].kind == TokenKind::Dot &&
       toks[i + 2].kind == TokenKind::Number) {
      const int day = toks[i].value;
      const int month = toks[i + 2].value;
      int year = ref.date().year();
      int last = i + 2;
      // Dotted numbers are also versions and section numbers: "release 1.2.3"
      // set a due date in 2003 and "bump qt to 6.9.1" one in 2001, and the
      // number left the title (TASKS-8, audit 2026-09-30). A date's year is
      // two or four digits, a run of more than three parts is a version, the
      // tail of one ("2.3" in "1.2.3") is not a date of its own, a two-digit
      // year more than a year back is a version ("6.10.12"), and a day.month
      // right after "version" / "section" / "node" names that thing.
      bool version = i >= 2 && toks[i - 1].kind == TokenKind::Dot && toks[i - 2].kind == TokenKind::Number &&
                     adjacent(toks[i - 2], toks[i - 1]) && adjacent(toks[i - 1], toks[i]);
      // Line/port after colon ("file.cpp:12.4", ":80.80") or adjacent version
      // prefix ("v1.2", "rc1.2", "qt6.9") are never calendar dates.
      if(i >= 1 && adjacent(toks[i - 1], toks[i]) &&
         (toks[i - 1].kind == TokenKind::Colon || toks[i - 1].kind == TokenKind::Word)) {
        version = true;
      }
      bool twoDigitYear = false;
      if(i + 4 < toks.size() && toks[i + 3].kind == TokenKind::Dot && toks[i + 4].kind == TokenKind::Number) {
        const int yearLen = toks[i + 4].len;
        version = version || (yearLen != 2 && yearLen != 4);
        version = version || (i + 6 < toks.size() && toks[i + 5].kind == TokenKind::Dot && toks[i + 6].kind == TokenKind::Number &&
                              adjacent(toks[i + 4], toks[i + 5]));
        year = toks[i + 4].value;
        if(year < 100) {
          year += 2000;
          twoDigitYear = true;
        }
        last = i + 4;
      } else if(i >= 1 && toks[i - 1].kind == TokenKind::Word && namesVersion(toks[i - 1].lower)) {
        version = true;
      }
      const QDate d = nextIfPast(QDate(year, month, day), last == i + 2, ref);
      if(twoDigitYear && d.isValid() && d < ref.date().addYears(-1)) {
        version = true;
      }
      if(!version && d.isValid()) {
        out.date = d;
        out.firstTok = i;
        out.lastTok = last;
        return true;
      }
    }

    // D/M[/Y] — slashes
    if(i + 2 < toks.size() && toks[i].kind == TokenKind::Number && toks[i + 1].kind == TokenKind::Slash &&
       toks[i + 2].kind == TokenKind::Number) {
      const int a = toks[i].value;
      const int b = toks[i + 2].value;
      int year = ref.date().year();
      int last = i + 2;
      if(i + 4 < toks.size() && toks[i + 3].kind == TokenKind::Slash && toks[i + 4].kind == TokenKind::Number) {
        year = toks[i + 4].value;
        if(year < 100) {
          year += 2000;
        }
        last = i + 4;
      }
      const QDate d = nextIfPast(makeSlashDate(a, b, year, /*dotted=*/false), last == i + 2, ref);
      if(d.isValid()) {
        out.date = d;
        out.firstTok = i;
        out.lastTok = last;
        return true;
      }
    }
    return false;
  }

  // A day and month typed without a year mean the next such day: "25.10" on
  // New Year's Eve was born overdue (IDIOT-TASKS-6), while weekdays already
  // rolled forward.
  static QDate nextIfPast(const QDate& d, bool noYear, const QDateTime& ref) {
    if(!noYear || !d.isValid() || d >= ref.date()) {
      return d;
    }
    const QDate next = d.addYears(1);
    // Feb 29 has no next year of its own; addYears clamps it to the 28th.
    return next.isValid() ? next : d;
  }

  // "the 15th", "on the 3rd": the next such day of the month (IDIOT-TASKS-5).
  // "th" was read as Thursday, so "pay rent on the 15th" went to a Thursday.
  bool tryOrdinalDay(const QVector<Token>& toks, int i, const QDateTime& ref, DateMatch& out) const {
    int j = i;
    if(j < toks.size() && toks[j].kind == TokenKind::Word && toks[j].lower == QStringLiteral("the")) {
      ++j;
    }
    int end = -1;
    const int day = dayOfMonthAt(toks, j, /*needMarker=*/true, end);
    if(day <= 0 || end != j + 1 || !adjacent(toks[j], toks[end])) {
      return false;
    }
    const QDate today = ref.date();
    for(int k = 0; k < 13; ++k) {
      const QDate first = QDate(today.year(), today.month(), 1).addMonths(k);
      const QDate cand(first.year(), first.month(), day);
      if(cand.isValid() && cand >= today) {
        out.date = cand;
        out.firstTok = i;
        out.lastTok = end;
        return true;
      }
    }
    return false;
  }

  QDate makeSlashDate(int a, int b, int year, bool dotted) const {
    // dotted: D.M (European convention always)
    // slashed: M/D or D/M based on user locale
    int day = 0;
    int month = 0;
    if(a > 12) {
      day = a;
      month = b;
    } else if(b > 12) {
      month = a;
      day = b;
    } else if(dotted) {
      day = a;
      month = b;
    } else {
      const bool monthFirst = m_loc.dateFormat(QLocale::ShortFormat).startsWith(QLatin1Char('M'), Qt::CaseInsensitive);
      if(monthFirst) {
        month = a;
        day = b;
      } else {
        day = a;
        month = b;
      }
    }
    return QDate(year, month, day);
  }

  // ── Month-name date ("22 May" / "May 22" / "22 мая [2026]") ───────────
  bool tryMonthNameDate(const QVector<Token>& toks,
                        int i,
                        const QDateTime& ref,
                        const ChronoLocale* primary,
                        const ChronoLocale* fallback,
                        DateMatch& out) const {
    if(i >= toks.size()) {
      return false;
    }
    // "22 mayWord"
    if(toks[i].kind == TokenKind::Number && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Word) {
      bool found = false;
      const int m = lookupHashAny(toks[i + 1].lower, primary->monthNames, fallback->monthNames, &found);
      if(found) {
        const int day = toks[i].value;
        int year = ref.date().year();
        int last = i + 1;
        if(i + 2 < toks.size() && toks[i + 2].kind == TokenKind::Number) {
          year = toks[i + 2].value;
          if(year < 100) {
            year += 2000;
          }
          last = i + 2;
        }
        const QDate d = nextIfPast(QDate(year, m, day), last == i + 1, ref);
        if(d.isValid()) {
          out.date = d;
          out.firstTok = i;
          out.lastTok = last;
          return true;
        }
      }
    }
    // "mayWord 22 [2026]"
    if(toks[i].kind == TokenKind::Word && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Number) {
      bool found = false;
      const int m = lookupHashAny(toks[i].lower, primary->monthNames, fallback->monthNames, &found);
      if(found) {
        const int day = toks[i + 1].value;
        int year = ref.date().year();
        int last = i + 1;
        if(i + 2 < toks.size() && toks[i + 2].kind == TokenKind::Number && toks[i + 2].value >= 1000) {
          year = toks[i + 2].value;
          last = i + 2;
        }
        const QDate d = nextIfPast(QDate(year, m, day), last == i + 1, ref);
        if(d.isValid()) {
          out.date = d;
          out.firstTok = i;
          out.lastTok = last;
          return true;
        }
      }
    }
    return false;
  }

  // ── Relative offset ("in 3 days" / "через 2 недели") ──────────────────
  bool tryRelativeOffsetPhrase(const QVector<Token>& toks,
                               int i,
                               const QDateTime& ref,
                               const ChronoLocale* primary,
                               const ChronoLocale* fallback,
                               DateMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    if(!inListAny(toks[i].lower, primary->relPrefixes, fallback->relPrefixes)) {
      return false;
    }
    // "in 2 weeks", but also "in a week" and "через неделю": no number means one.
    int u = i + 1;
    int n = 1;
    if(u < toks.size() && toks[u].kind == TokenKind::Number) {
      n = toks[u].value;
      ++u;
    } else if(u < toks.size() && toks[u].kind == TokenKind::Word && inListAny(toks[u].lower, primary->articles, fallback->articles)) {
      ++u;
    }
    if(u >= toks.size() || toks[u].kind != TokenKind::Word) {
      return false;
    }
    bool foundUnit = false;
    const int days = lookupHashAny(toks[u].lower, primary->unitToDays, fallback->unitToDays, &foundUnit);
    if(!foundUnit) {
      return false;
    }

    const bool isMonth = primary->monthUnits.contains(toks[u].lower) || fallback->monthUnits.contains(toks[u].lower);
    const bool isYear = primary->yearUnits.contains(toks[u].lower) || fallback->yearUnits.contains(toks[u].lower);

    QDate d = ref.date();
    if(isYear) {
      d = d.addYears(n);
    } else if(isMonth) {
      d = d.addMonths(n);
    } else {
      d = d.addDays(days * n);
    }

    out.date = d;
    out.firstTok = i;
    out.lastTok = u;
    return true;
  }

  // ── "in 2 hours" / "через 30 минут" / "in an hour" / "через час" ───────
  bool tryRelativeClock(const QVector<Token>& toks,
                        int i,
                        const QDateTime& ref,
                        const ChronoLocale* primary,
                        const ChronoLocale* fallback,
                        QDateTime& at,
                        int& last) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word || !inListAny(toks[i].lower, primary->relPrefixes, fallback->relPrefixes)) {
      return false;
    }
    int u = i + 1;
    if(u + 1 < toks.size() && toks[u].lower == QStringLiteral("полтора") &&
       (primary->hourUnits.contains(toks[u + 1].lower) || fallback->hourUnits.contains(toks[u + 1].lower))) {
      at = QDateTime(ref.date(), QTime(ref.time().hour(), ref.time().minute()), ref.timeZone()).addSecs(90LL * 60);
      last = u + 1;
      return true;
    }
    // Half an hour: "через полчаса", "через пол часа", "in half an hour".
    {
      int h = u;
      bool half = false;
      if(h < toks.size() && toks[h].kind == TokenKind::Word) {
        const QString& w = toks[h].lower;
        if(w == QString::fromUtf8("полчаса") || w == QString::fromUtf8("полчасика")) {
          half = true;
        } else if(w == QString::fromUtf8("пол") || w == QStringLiteral("half")) {
          int k = h + 1;
          if(k < toks.size() && toks[k].kind == TokenKind::Word && inListAny(toks[k].lower, primary->articles, fallback->articles)) {
            ++k;
          }
          if(k < toks.size() && toks[k].kind == TokenKind::Word &&
             (primary->hourUnits.contains(toks[k].lower) || fallback->hourUnits.contains(toks[k].lower))) {
            half = true;
            h = k;
          }
        }
      }
      if(half) {
        at = QDateTime(ref.date(), QTime(ref.time().hour(), ref.time().minute()), ref.timeZone()).addSecs(30LL * 60);
        last = h;
        return true;
      }
    }
    int n = 1;
    if(u < toks.size() && toks[u].kind == TokenKind::Number) {
      n = toks[u].value;
      ++u;
    } else if(u < toks.size() && toks[u].kind == TokenKind::Word && inListAny(toks[u].lower, primary->articles, fallback->articles)) {
      ++u;
    }
    if(u >= toks.size() || toks[u].kind != TokenKind::Word) {
      return false;
    }
    const QString& unit = toks[u].lower;
    const bool hours = primary->hourUnits.contains(unit) || fallback->hourUnits.contains(unit);
    const bool minutes = primary->minuteUnits.contains(unit) || fallback->minuteUnits.contains(unit);
    if(!hours && !minutes) {
      return false;
    }
    const QDateTime base(ref.date(), QTime(ref.time().hour(), ref.time().minute()), ref.timeZone());
    qint64 seconds = static_cast<qint64>(n) * (hours ? 3600 : 60);
    last = u;
    if(hours) {
      int pos = u + 1;
      if(pos < toks.size() && (toks[pos].lower == "и" || toks[pos].lower == "and")) {
        ++pos;
      }
      if(pos + 1 < toks.size() && toks[pos].kind == TokenKind::Number && toks[pos + 1].kind == TokenKind::Word) {
        const auto& suffix = toks[pos + 1].lower;
        if(primary->minuteUnits.contains(suffix) || fallback->minuteUnits.contains(suffix) || suffix == "м" || suffix == "m") {
          seconds += static_cast<qint64>(toks[pos].value) * 60;
          last = pos + 1;
        }
      }
    }
    at = base.addSecs(seconds);
    return true;
  }

  // ── "end of week/month/year" / "конец недели/месяца" ──────────────────
  bool tryEndOf(const QVector<Token>& toks,
                int i,
                const QDateTime& ref,
                const ChronoLocale* primary,
                const ChronoLocale* fallback,
                DateMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word || !inListAny(toks[i].lower, primary->endWords, fallback->endWords)) {
      return false;
    }
    int u = i + 1;
    if(u < toks.size() && toks[u].kind == TokenKind::Word && inListAny(toks[u].lower, primary->ofWords, fallback->ofWords)) {
      ++u;
    }
    if(u < toks.size() && toks[u].kind == TokenKind::Word && inListAny(toks[u].lower, primary->thisAdjectives, fallback->thisAdjectives)) {
      ++u;
    }
    if(u >= toks.size() || toks[u].kind != TokenKind::Word) {
      return false;
    }
    const QString& unit = toks[u].lower;
    const QDate today = ref.date();
    QDate d;
    if(primary->weekUnits.contains(unit) || fallback->weekUnits.contains(unit)) {
      // The working week ends on Friday; past it, the next one does.
      const int dow = today.dayOfWeek();
      d = today.addDays(dow <= 5 ? 5 - dow : 12 - dow);
    } else if(primary->monthUnits.contains(unit) || fallback->monthUnits.contains(unit)) {
      d = QDate(today.year(), today.month(), today.daysInMonth());
    } else if(primary->yearUnits.contains(unit) || fallback->yearUnits.contains(unit)) {
      d = QDate(today.year(), 12, 31);
    } else {
      return false;
    }
    out.date = d;
    out.firstTok = i;
    out.lastTok = u;
    return true;
  }

  // ── Named time: "noon", "eod", "end of day", "конец дня" ──────────────
  bool tryNamedTime(const QVector<Token>& toks, int i, const ChronoLocale* primary, const ChronoLocale* fallback, TimeMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    // "in the evening" / "in the morning": the phrase, not just the noun.
    if(toks[i].lower == QStringLiteral("in") && i + 2 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       toks[i + 1].lower == QStringLiteral("the") && toks[i + 2].kind == TokenKind::Word) {
      bool dayPart = false;
      const int m = lookupHashAny(toks[i + 2].lower, primary->namedTimes, fallback->namedTimes, &dayPart);
      if(dayPart) {
        out = TimeMatch{};
        out.time = QTime(m / 60, m % 60);
        out.firstTok = i;
        out.lastTok = i + 2;
        return true;
      }
    }
    // Russian "к вечеру" -> evening (19:00), without promoting bare noun "вечеру" elsewhere.
    if(toks[i].lower == QString::fromUtf8("к") && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       toks[i + 1].lower == QString::fromUtf8("вечеру")) {
      out = TimeMatch{};
      out.time = QTime(19, 0);
      out.firstTok = i;
      out.lastTok = i + 1;
      return true;
    }
    bool found = false;
    int minutes = lookupHashAny(toks[i].lower, primary->namedTimes, fallback->namedTimes, &found);
    int last = i;
    if(!found && inListAny(toks[i].lower, primary->endWords, fallback->endWords)) {
      int u = i + 1;
      if(u < toks.size() && toks[u].kind == TokenKind::Word && inListAny(toks[u].lower, primary->ofWords, fallback->ofWords)) {
        ++u;
      }
      if(u < toks.size() && toks[u].kind == TokenKind::Word) {
        bool isUnit = false;
        const int days = lookupHashAny(toks[u].lower, primary->unitToDays, fallback->unitToDays, &isUnit);
        if(isUnit && days == 1) {
          found = true;
          minutes = 18 * 60;
          last = u;
        }
      }
    }
    if(!found) {
      return false;
    }
    out = TimeMatch{};
    out.time = QTime(minutes / 60, minutes % 60);
    out.firstTok = i;
    out.lastTok = last;
    return true;
  }

  // ── "N units ago" / "N единиц назад" ──────────────────────────────────
  bool tryAgoPhrase(const QVector<Token>& toks,
                    int i,
                    const QDateTime& ref,
                    const ChronoLocale* primary,
                    const ChronoLocale* fallback,
                    DateMatch& out) const {
    if(i + 2 >= toks.size()) {
      return false;
    }
    if(toks[i].kind != TokenKind::Number) {
      return false;
    }
    if(toks[i + 1].kind != TokenKind::Word) {
      return false;
    }
    if(toks[i + 2].kind != TokenKind::Word) {
      return false;
    }
    bool foundUnit = false;
    const int days = lookupHashAny(toks[i + 1].lower, primary->unitToDays, fallback->unitToDays, &foundUnit);
    if(!foundUnit) {
      return false;
    }
    if(!inListAny(toks[i + 2].lower, primary->suffixes, fallback->suffixes)) {
      return false;
    }

    const int n = toks[i].value;
    const bool isMonth = primary->monthUnits.contains(toks[i + 1].lower) || fallback->monthUnits.contains(toks[i + 1].lower);
    const bool isYear = primary->yearUnits.contains(toks[i + 1].lower) || fallback->yearUnits.contains(toks[i + 1].lower);

    QDate d = ref.date();
    if(isYear) {
      d = d.addYears(-n);
    } else if(isMonth) {
      d = d.addMonths(-n);
    } else {
      d = d.addDays(-days * n);
    }

    out.date = d;
    out.firstTok = i;
    out.lastTok = i + 2;
    return true;
  }

  // ── Relative adjective ("today"/"завтра") ─────────────────────────────
  bool tryRelativeAdjective(const QVector<Token>& toks,
                            int i,
                            const QDateTime& ref,
                            const ChronoLocale* primary,
                            const ChronoLocale* fallback,
                            DateMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    bool found = false;
    const int off = lookupHashAny(toks[i].lower, primary->relativeAdjectives, fallback->relativeAdjectives, &found);
    if(!found) {
      return false;
    }
    out.date = ref.date().addDays(off);
    out.firstTok = i;
    out.lastTok = i;
    return true;
  }

  // ── "next monday" / "след пн" / "след. понедельник" ───────────────────
  bool tryNextWeekday(const QVector<Token>& toks,
                      int i,
                      const QDateTime& ref,
                      const ChronoLocale* primary,
                      const ChronoLocale* fallback,
                      DateMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    if(!inListAny(toks[i].lower, primary->nextAdjectives, fallback->nextAdjectives)) {
      return false;
    }
    int j = i + 1;
    // Allow "след." (next + dot) idiom.
    if(j < toks.size() && toks[j].kind == TokenKind::Dot) {
      ++j;
    }
    if(j >= toks.size() || toks[j].kind != TokenKind::Word) {
      return false;
    }
    // "next week" / "на следующей неделе" is its Monday, "next month" its 1st,
    // "next year" its January 1st — the start of the span named.
    {
      const QString& unit = toks[j].lower;
      const QDate today = ref.date();
      QDate d;
      if(primary->weekUnits.contains(unit) || fallback->weekUnits.contains(unit)) {
        d = today.addDays(8 - today.dayOfWeek());
      } else if(primary->monthUnits.contains(unit) || fallback->monthUnits.contains(unit)) {
        d = QDate(today.year(), today.month(), 1).addMonths(1);
      } else if(primary->yearUnits.contains(unit) || fallback->yearUnits.contains(unit)) {
        d = QDate(today.year() + 1, 1, 1);
      }
      if(d.isValid()) {
        out.date = d;
        out.firstTok = i;
        out.lastTok = j;
        // "на следующей неделе в пн", "next week on friday": that day of it.
        if(primary->weekUnits.contains(unit) || fallback->weekUnits.contains(unit)) {
          int k = j + 1;
          if(k < toks.size() && toks[k].kind == TokenKind::Word &&
             (toks[k].lower == QStringLiteral("on") || inListAny(toks[k].lower, primary->atWords, fallback->atWords))) {
            ++k;
          }
          bool day = false;
          const int iso = k < toks.size() && toks[k].kind == TokenKind::Word
                              ? lookupHashAny(toks[k].lower, primary->weekdayNames, fallback->weekdayNames, &day)
                              : 0;
          if(day) {
            out.date = d.addDays(iso - 1);
            out.lastTok = k;
          }
        }
        return true;
      }
    }
    bool found = false;
    const int iso = lookupHashAny(toks[j].lower, primary->weekdayNames, fallback->weekdayNames, &found);
    if(!found) {
      return false;
    }
    const int curIso = ref.date().dayOfWeek();
    int delta = (iso - curIso + 7) % 7;
    if(delta == 0) {
      delta = 7;
    }
    out.date = ref.date().addDays(delta);
    out.firstTok = i;
    out.lastTok = j;
    return true;
  }

  // ── Bare weekday ("monday") — upcoming, today included ────────────────
  bool tryBareWeekday(const QVector<Token>& toks,
                      int i,
                      const QDateTime& ref,
                      const ChronoLocale* primary,
                      const ChronoLocale* fallback,
                      DateMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    // Glued to a number it is an ordinal's tail, "15th", not Thursday.
    if(i > 0 && toks[i - 1].kind == TokenKind::Number && adjacent(toks[i - 1], toks[i])) {
      return false;
    }
    // "this sat" is the weekday, "this" included: it stayed in the title
    // (IDIOT-TASKS-8).
    const bool withThis = inListAny(toks[i].lower, primary->thisAdjectives, fallback->thisAdjectives) && i + 1 < toks.size() &&
                          toks[i + 1].kind == TokenKind::Word;
    const int w = withThis ? i + 1 : i;
    bool found = false;
    const int iso = lookupHashAny(toks[w].lower, primary->weekdayNames, fallback->weekdayNames, &found);
    if(!found) {
      return false;
    }
    const int curIso = ref.date().dayOfWeek();
    const int delta = (iso - curIso + 7) % 7;
    out.date = ref.date().addDays(delta);
    out.firstTok = i;
    out.lastTok = w;
    return true;
  }

  // A day of the month at toks[i]: "15", "15th", "15-го", "15 число". With
  // `needMarker` the bare number is not enough (it could be a count).
  int dayOfMonthAt(const QVector<Token>& toks, int i, bool needMarker, int& end) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Number || toks[i].value < 1 || toks[i].value > 31) {
      return 0;
    }
    static const QStringList kMarkers = {QStringLiteral("st"),
                                         QStringLiteral("nd"),
                                         QStringLiteral("rd"),
                                         QStringLiteral("th"),
                                         QString::fromUtf8("го"),
                                         QString::fromUtf8("е"),
                                         QString::fromUtf8("ое"),
                                         QString::fromUtf8("число"),
                                         QString::fromUtf8("числа"),
                                         QString::fromUtf8("числам")};
    int k = i + 1;
    if(k + 1 < toks.size() && toks[k].kind == TokenKind::Dash && toks[k + 1].kind == TokenKind::Word) {
      ++k;  // "15-го"
    }
    if(k < toks.size() && toks[k].kind == TokenKind::Word && kMarkers.contains(toks[k].lower)) {
      end = k;
      // "1-е число", "15-го числа": the noun goes with its ordinal.
      if(k + 1 < toks.size() && toks[k + 1].kind == TokenKind::Word &&
         (toks[k + 1].lower == QString::fromUtf8("число") || toks[k + 1].lower == QString::fromUtf8("числа"))) {
        end = k + 1;
      }
      return toks[i].value;
    }
    if(needMarker) {
      return 0;
    }
    end = i;
    return toks[i].value;
  }

  // Monthly on `day`: the first such date from today on (clamped in a short
  // month), and the token RecurrenceEngine rolls forward.
  void monthlyOn(int day, const QDateTime& ref, QString& recurrence, DateMatch& out) const {
    const QDate today = ref.date();
    QDate d;
    for(int k = 0; k < 2 && !d.isValid(); ++k) {
      const QDate first = QDate(today.year(), today.month(), 1).addMonths(k);
      const QDate cand(first.year(), first.month(), qMin(day, first.daysInMonth()));
      if(cand >= today) {
        d = cand;
      }
    }
    recurrence = QStringLiteral("every:month:") + QString::number(day);
    out.date = d;
  }

  // What follows a plain repeat ("weekly", "раз в неделю", "every week",
  // "daily", "monthly"): its day and its start. "weekly on monday",
  // "еженедельно по понедельникам" and "раз в неделю в пятницу" repeat on
  // that weekday; "monthly on the 1st" on that day of the month; "daily from
  // tomorrow" / "ежедневно с завтра" starts then. Without this the repeat
  // took in only its own word: the day stayed in the title and the repeat
  // started today (REG-3). Returns true when anything after it was read.
  bool refineRepeat(const QVector<Token>& toks,
                    const QDateTime& ref,
                    const ChronoLocale* primary,
                    const ChronoLocale* fallback,
                    DateMatch& out,
                    QString& recurrence) const {
    bool read = false;
    const auto isWord = [&](int k) {
      return k < toks.size() && toks[k].kind == TokenKind::Word;
    };
    const auto isOnWord = [&](int k) {
      return isWord(k) && (toks[k].lower == QStringLiteral("on") || inListAny(toks[k].lower, primary->atWords, fallback->atWords));
    };
    // "weekly, monday": a comma between the two is still one phrase.
    const auto afterComma = [&](int k) {
      return k < toks.size() && toks[k].kind == TokenKind::Punct && toks[k].text == QStringLiteral(",") ? k + 1 : k;
    };

    const heap::recur::Rule asRule = heap::recur::parseRule(recurrence);
    if(asRule.unit == QStringLiteral("week")) {
      const int k = afterComma(out.lastTok + 1);
      // "по понедельникам", "every monday", "по пн и ср". Every n weeks
      // (B7) takes one day: "every 2 weeks on friday" is every:2:week from
      // the coming Friday; a list there has no token, so it stays words.
      // A list after an interval ("every 2 weeks on mon, wed") clears the
      // repeat: the caller then reads none of it rather than half.
      DateMatch dm;
      QString rec;
      bool weekdayRule = false;
      if(isWord(k) && tryEveryPhrase(toks, k, ref, primary, fallback, dm, rec)) {
        const heap::recur::Rule said = heap::recur::parseRule(rec);
        if(said.unit == QStringLiteral("days") && asRule.every > 1 && said.days.size() > 1) {
          recurrence.clear();
          return false;
        }
        weekdayRule = said.unit == QStringLiteral("days");
      }
      if(weekdayRule) {
        recurrence = asRule.every == 1 ? rec : recurrence;
        out.date = dm.date;
        out.lastTok = dm.lastTok;
        read = true;
      } else {
        // "on monday", "в пятницу", "monday", "on mon, wed".
        const int j = isOnWord(k) ? k + 1 : k;
        bool found = false;
        const int iso = isWord(j) ? lookupHashAny(toks[j].lower, primary->weekdayNames, fallback->weekdayNames, &found) : 0;
        if(found) {
          QVector<int> listed{iso};
          bool ambiguous = false;
          const int last = dayListEnd(toks, j, primary, fallback, listed, ambiguous);
          if(asRule.every > 1 && listed.size() > 1) {
            recurrence.clear();
            return false;
          }
          if(asRule.every == 1) {
            heap::recur::Rule days;
            days.unit = QStringLiteral("days");
            days.days = listed;
            std::sort(days.days.begin(), days.days.end());
            recurrence = heap::recur::formatRule(days);
            QDate first = ref.date();
            while(!days.days.contains(first.dayOfWeek())) {
              first = first.addDays(1);
            }
            out.date = first;
            out.lastTok = last;
          } else {
            out.date = ref.date().addDays((iso - ref.date().dayOfWeek() + 7) % 7);
            out.lastTok = j;
          }
          read = true;
        }
      }
    } else if(asRule.unit == QStringLiteral("month")) {
      int j = afterComma(out.lastTok + 1);
      bool lead = false;
      if(isOnWord(j)) {
        ++j;
        lead = true;
      }
      if(isWord(j) && toks[j].lower == QStringLiteral("the")) {
        ++j;
        lead = true;
      }
      int end = -1;
      const int day = dayOfMonthAt(toks, j, /*needMarker=*/!lead, end);
      if(day > 0) {
        // "every 2 months on the 15th", "раз в 2 месяца 15-го": the first
        // 15th from today, then every two months on it.
        monthlyOn(day, ref, recurrence, out);
        heap::recur::Rule kept = asRule;
        kept.monthDay = day;
        recurrence = heap::recur::formatRule(kept);
        out.lastTok = end;
        read = true;
      }
    }

    // The start: "from tomorrow", "starting monday", "с завтра", "начиная с
    // понедельника". Only a plain date counts, never another repeat.
    int j = out.lastTok + 1;
    bool lead = false;
    if(isWord(j) && (toks[j].lower == QStringLiteral("starting") || toks[j].lower == QString::fromUtf8("начиная"))) {
      ++j;
      lead = true;
    }
    if(isWord(j) && (inListAny(toks[j].lower, primary->fromWords, fallback->fromWords) ||
                     (lead && (toks[j].lower == QStringLiteral("on") || toks[j].lower == QStringLiteral("from"))))) {
      ++j;
      lead = true;
    }
    if(lead && j < toks.size()) {
      DateMatch dm;
      QString rec;
      int recF = -1;
      int recL = -1;
      // A lone number is a clock ("daily from 9 to 10"), not the 9th.
      const bool loneNumber = toks[j].kind == TokenKind::Number;
      if(matchDate(toks, j, ref, primary, fallback, dm, rec, recF, recL) && rec.isEmpty() && dm.date.isValid() &&
         !(loneNumber && dm.lastTok == j)) {
        const QDate start = dm.date;
        // A day or week rule, every n of them included, starts on the day
        // named; the others on their first day from it.
        // So does a month rule with no day of its own: "every 2 months from
        // 15 nov" is 15 Nov, then 15 Jan. Every n months on a day starts on
        // the first such day from the date: the one-month rule finds it.
        heap::recur::Rule said = heap::recur::parseRule(recurrence);
        const bool anchored = said.unit == QStringLiteral("day") || said.unit == QStringLiteral("week") ||
                              (said.unit == QStringLiteral("month") && said.monthDay == 0);
        said.every = 1;
        const QDate first = anchored ? start : heap::recur::nextOccurrence(heap::recur::formatRule(said), start.addDays(-1));
        out.date = first.isValid() ? first : start;
        out.lastTok = dm.lastTok;
        read = true;
      }
    }
    return read;
  }

  // The day said before its repeat (F1-new-5): "Gym mon and wed every week",
  // "mon wed weekly", "Pay rent 15th every 2 months", "15-го каждый месяц".
  // The same rule as with the day after it; the day used to be read as a
  // one-off date and the repeat left in the title. A day list before an
  // interval of weeks has no rule, as after one, and is not read here.
  bool tryDaysBeforeRule(const QVector<Token>& toks,
                         int i,
                         const QDateTime& ref,
                         const ChronoLocale* primary,
                         const ChronoLocale* fallback,
                         DateMatch& out,
                         QString& recurrence) const {
    if(i >= toks.size()) {
      return false;
    }
    QVector<int> listed;
    int monthDay = 0;
    int last = -1;
    if(toks[i].kind == TokenKind::Word && listableDay(toks[i].lower)) {
      bool isDay = false;
      const int iso = lookupHashAny(toks[i].lower, primary->weekdayNames, fallback->weekdayNames, &isDay);
      if(!isDay) {
        return false;
      }
      listed.append(iso);
      bool ambiguous = false;
      last = dayListEnd(toks, i, primary, fallback, listed, ambiguous);
      if(ambiguous) {
        return false;
      }
    } else if(toks[i].kind == TokenKind::Number) {
      monthDay = dayOfMonthAt(toks, i, /*needMarker=*/true, last);
      if(monthDay <= 0) {
        return false;
      }
    } else {
      return false;
    }
    const int r = last + 1;
    if(r >= toks.size() || toks[r].kind != TokenKind::Word) {
      return false;
    }
    DateMatch dm;
    QString rec;
    if(!tryEveryPhrase(toks, r, ref, primary, fallback, dm, rec) || rec.isEmpty() || dm.firstTok != r) {
      return false;
    }
    heap::recur::Rule rule = heap::recur::parseRule(rec);
    if(!listed.isEmpty()) {
      if(rule.unit != QStringLiteral("week") || (rule.every > 1 && listed.size() > 1)) {
        return false;
      }
      if(rule.every == 1) {
        heap::recur::Rule days;
        days.unit = QStringLiteral("days");
        days.days = listed;
        std::sort(days.days.begin(), days.days.end());
        recurrence = heap::recur::formatRule(days);
        QDate first = ref.date();
        while(!days.days.contains(first.dayOfWeek())) {
          first = first.addDays(1);
        }
        out.date = first;
      } else {
        recurrence = rec;
        out.date = ref.date().addDays((listed.first() - ref.date().dayOfWeek() + 7) % 7);
      }
    } else {
      if(rule.unit != QStringLiteral("month")) {
        return false;
      }
      monthlyOn(monthDay, ref, recurrence, out);
      rule.monthDay = monthDay;
      recurrence = heap::recur::formatRule(rule);
    }
    out.firstTok = i;
    out.lastTok = dm.lastTok;
    return true;
  }

  // ── "every monday" / "каждую среду" / "every weekday" / "every day" ──
  bool tryEveryPhrase(const QVector<Token>& toks,
                      int i,
                      const QDateTime& ref,
                      const ChronoLocale* primary,
                      const ChronoLocale* fallback,
                      DateMatch& out,
                      QString& recurrence) const {
    if(tryDayOfEveryMonth(toks, i, ref, primary, fallback, out, recurrence)) {
      return true;
    }
    if(tryDaysBeforeRule(toks, i, ref, primary, fallback, out, recurrence)) {
      return true;
    }
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    // "через день": every other day (B7) — the routine, not "in a day",
    // which is said "завтра". "через 2 дня" stays an offset.
    // "через день после релиза" is one day after something: a one-off.
    const bool afterSomething = i + 2 < toks.size() && toks[i + 2].kind == TokenKind::Word &&
                                (toks[i + 2].lower == QString::fromUtf8("после") || toks[i + 2].lower == QString::fromUtf8("от"));
    if(toks[i].lower == QString::fromUtf8("через") && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       toks[i + 1].lower == QString::fromUtf8("день") && !afterSomething) {
      recurrence = QStringLiteral("every:2:day");
      out.date = ref.date();
      out.firstTok = i;
      out.lastTok = i + 1;
      refineRepeat(toks, ref, primary, fallback, out, recurrence);
      return true;
    }
    // The English "daily" / "weekly" / "monthly" is an adjective before a
    // noun ("Fix daily standup bot", "weekly report"): a repeat only at the
    // end of the line, before a time or "at"/"on"/"from" (REG-1). The
    // Russian adverbs ("ежедневно") are a repeat wherever they stand.
    const bool englishAdjective =
        toks[i].lower == QStringLiteral("daily") || toks[i].lower == QStringLiteral("weekly") || toks[i].lower == QStringLiteral("monthly");
    // "on" / "from" / "starting" promise a day or a start; when none can be
    // read after them the whole phrase stays in the title, never half of it.
    bool needsMore = false;
    if(englishAdjective && i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Word) {
      static const QStringList kLeadIns = {QStringLiteral("at"), QStringLiteral("in")};
      static const QStringList kDayLeadIns = {QStringLiteral("on"), QStringLiteral("from"), QStringLiteral("starting")};
      // "daily from 9 to 10" is a clock range, read after the repeat.
      const bool clockNext = i + 2 < toks.size() && toks[i + 2].kind == TokenKind::Number;
      const bool dayLeadIn = kDayLeadIns.contains(toks[i + 1].lower);
      needsMore = dayLeadIn && !clockNext;
      if(!dayLeadIn && !kLeadIns.contains(toks[i + 1].lower)) {
        return false;
      }
    }
    // "monthly" / "ежемесячно": on this day of the month.
    // "daily" / "ежедневно", "weekly" / "еженедельно", from today.
    const bool monthWord = toks[i].lower == QStringLiteral("monthly") || toks[i].lower == QString::fromUtf8("ежемесячно");
    const bool dayWord = toks[i].lower == QStringLiteral("daily") || toks[i].lower == QString::fromUtf8("ежедневно");
    const bool weekWord = toks[i].lower == QStringLiteral("weekly") || toks[i].lower == QString::fromUtf8("еженедельно");
    if(monthWord || dayWord || weekWord) {
      if(monthWord) {
        monthlyOn(ref.date().day(), ref, recurrence, out);
      } else {
        recurrence = dayWord ? QStringLiteral("every:day") : QStringLiteral("every:week");
        out.date = ref.date();
      }
      out.firstTok = i;
      out.lastTok = i;
      const bool read = refineRepeat(toks, ref, primary, fallback, out, recurrence);
      if(needsMore && !read) {
        recurrence.clear();
        return false;
      }
      return true;
    }
    // "раз в 2 дня / недели / месяца": once every n of them (B7).
    if(toks[i].lower == QString::fromUtf8("раз") && i + 3 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       (toks[i + 1].lower == QString::fromUtf8("в") || toks[i + 1].lower == QString::fromUtf8("во")) && intervalAt(toks, i + 2) > 1 &&
       intervalRepeat(toks, i, intervalAt(toks, i + 2), i + 3, ref, primary, fallback, out, recurrence)) {
      return true;
    }
    // "раз в день / неделю / месяц": once a day, a week, a month.
    if(toks[i].lower == QString::fromUtf8("раз") && i + 2 < toks.size() && toks[i + 1].kind == TokenKind::Word &&
       (toks[i + 1].lower == QString::fromUtf8("в") || toks[i + 1].lower == QString::fromUtf8("во")) &&
       toks[i + 2].kind == TokenKind::Word) {
      const QString& unit = toks[i + 2].lower;
      bool isUnit = false;
      const int unitDays = lookupHashAny(unit, primary->unitToDays, fallback->unitToDays, &isUnit);
      if(primary->monthUnits.contains(unit) || fallback->monthUnits.contains(unit)) {
        monthlyOn(ref.date().day(), ref, recurrence, out);
      } else if(isUnit && (unitDays == 1 || unitDays == 7)) {
        recurrence = unitDays == 1 ? QStringLiteral("every:day") : QStringLiteral("every:week");
        out.date = ref.date();
      } else {
        return false;
      }
      out.firstTok = i;
      out.lastTok = i + 2;
      refineRepeat(toks, ref, primary, fallback, out, recurrence);
      return true;
    }
    if(!inListAny(toks[i].lower, primary->everyAdjectives, fallback->everyAdjectives)) {
      return false;
    }
    // "every 2 weeks", "every other day", "каждые 2 дня", "каждую вторую
    // неделю", "every other friday" (B7): an interval, counted from the
    // first date. A number that is not followed by a unit is a day of the
    // month, read below. "по 2 дня" is a share ("отпуск по 2 дня"), not a
    // repeat: "по" takes days of the week only.
    if(i + 2 < toks.size() && toks[i].lower != QString::fromUtf8("по")) {
      const int n = intervalAt(toks, i + 1);
      if(n > 0 && intervalRepeat(toks, i, n, i + 2, ref, primary, fallback, out, recurrence)) {
        return true;
      }
    }
    // "каждое 25 число" / "every 15th": a day of the month on its own.
    if(i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Number) {
      int end = -1;
      const int day = dayOfMonthAt(toks, i + 1, /*needMarker=*/true, end);
      if(day > 0) {
        // "every 15th of the month": the month goes with it.
        if(end + 3 < toks.size() && toks[end + 1].kind == TokenKind::Word && toks[end + 1].lower == QStringLiteral("of") &&
           toks[end + 2].kind == TokenKind::Word &&
           (toks[end + 2].lower == QStringLiteral("the") || toks[end + 2].lower == QStringLiteral("each")) &&
           toks[end + 3].kind == TokenKind::Word &&
           (primary->monthUnits.contains(toks[end + 3].lower) || fallback->monthUnits.contains(toks[end + 3].lower))) {
          end += 3;
        }
        monthlyOn(day, ref, recurrence, out);
        out.firstTok = i;
        out.lastTok = end;
        return true;
      }
      return false;
    }
    if(i + 1 >= toks.size() || toks[i + 1].kind != TokenKind::Word) {
      return false;
    }
    const QString w = toks[i + 1].lower;

    // "every month [on the 15th]" / "каждый месяц [15-го]".
    if(primary->monthUnits.contains(w) || fallback->monthUnits.contains(w)) {
      int last = i + 1;
      int day = ref.date().day();
      int j = i + 2;
      if(j < toks.size() && toks[j].kind == TokenKind::Word &&
         (toks[j].lower == QStringLiteral("on") || inListAny(toks[j].lower, primary->atWords, fallback->atWords))) {
        ++j;
      }
      if(j < toks.size() && toks[j].kind == TokenKind::Word && toks[j].lower == QStringLiteral("the")) {
        ++j;
      }
      int end = -1;
      const int named = dayOfMonthAt(toks, j, /*needMarker=*/false, end);
      if(named > 0) {
        day = named;
        last = end;
      }
      monthlyOn(day, ref, recurrence, out);
      out.firstTok = i;
      out.lastTok = last;
      return true;
    }

    // "every weekday" / "по будням" / "каждый будний (рабочий) день"
    static const QStringList kWeekdayWords = {QStringLiteral("weekday"),
                                              QStringLiteral("weekdays"),
                                              QStringLiteral("workday"),
                                              QStringLiteral("workdays"),
                                              QString::fromUtf8("будни"),
                                              QString::fromUtf8("будням"),
                                              QString::fromUtf8("будний"),
                                              QString::fromUtf8("будние"),
                                              QString::fromUtf8("рабочий"),
                                              QString::fromUtf8("рабочие"),
                                              QString::fromUtf8("рабочим")};
    if(kWeekdayWords.contains(w)) {
      const int curIso = ref.date().dayOfWeek();
      QDate d = ref.date();
      if(curIso > 5) {
        d = d.addDays(8 - curIso);  // Sat->Mon, Sun->Mon
      }
      recurrence = QStringLiteral("every:weekday");
      out.date = d;
      out.firstTok = i;
      out.lastTok = i + 1;
      // The adjective forms want their noun: "будний день", "рабочим дням".
      if(i + 2 < toks.size() && toks[i + 2].kind == TokenKind::Word) {
        bool isUnit = false;
        const int unitDays = lookupHashAny(toks[i + 2].lower, primary->unitToDays, fallback->unitToDays, &isUnit);
        if(isUnit && unitDays == 1) {
          out.lastTok = i + 2;
        }
      }
      return true;
    }
    // "every day" / "каждый день"
    bool foundUnit = false;
    const int days = lookupHashAny(w, primary->unitToDays, fallback->unitToDays, &foundUnit);
    if(foundUnit && (days == 1 || days == 7)) {
      recurrence = days == 1 ? QStringLiteral("every:day") : QStringLiteral("every:week");
      out.date = ref.date();
      out.firstTok = i;
      out.lastTok = i + 1;
      refineRepeat(toks, ref, primary, fallback, out, recurrence);
      return true;
    }
    // "every <weekday>"
    bool found = false;
    const int iso = lookupHashAny(w, primary->weekdayNames, fallback->weekdayNames, &found);
    if(!found) {
      return false;
    }
    // "every mon, wed", "каждый пн и ср", "по пн, ср, пт" (B7): more days
    // after a comma, "и" or "and". Only a weekday word joins the list, and
    // not a two-letter English one ("every mon and we sync").
    QVector<int> listed{iso};
    bool ambiguous = false;
    const int last = dayListEnd(toks, i + 1, primary, fallback, listed, ambiguous);
    // "every mon and we sync": "we" may be a day or a word, so the whole
    // phrase stays in the title, as it did before lists were read.
    if(ambiguous) {
      return false;
    }
    heap::recur::Rule rule;
    rule.unit = QStringLiteral("days");
    rule.days = listed;
    std::sort(rule.days.begin(), rule.days.end());
    recurrence = heap::recur::formatRule(rule);
    // The first of the days from today on, today included.
    QDate first = ref.date();
    while(!rule.days.contains(first.dayOfWeek())) {
      first = first.addDays(1);
    }
    out.date = first;
    out.firstTok = i;
    out.lastTok = last;
    return true;
  }

  // The last token of a list of weekdays whose first day is at `at`: more
  // days after a comma, "&", "и" or "and" go into `listed`. `ambiguous` is
  // set when the list stops at a joiner and a two-letter English day ("mon
  // and we sync"), which is as often a word.
  int dayListEnd(const QVector<Token>& toks,
                 int at,
                 const ChronoLocale* primary,
                 const ChronoLocale* fallback,
                 QVector<int>& listed,
                 bool& ambiguous) const {
    int last = at;
    ambiguous = false;
    for(int k = at + 1; k + 1 < toks.size();) {
      const Token& sep = toks[k];
      // "every mon wed fri": a day right after a day joins the list too
      // (F1-new-5). Only a listable one, so "every mon we sync" stays put.
      if(sep.kind == TokenKind::Word && listableDay(sep.lower)) {
        bool bare = false;
        const int d = lookupHashAny(sep.lower, primary->weekdayNames, fallback->weekdayNames, &bare);
        if(bare) {
          if(!listed.contains(d)) {
            listed.append(d);
          }
          last = k;
          k += 1;
          continue;
        }
      }
      const bool joins = (sep.kind == TokenKind::Punct && (sep.text == QStringLiteral(",") || sep.text == QStringLiteral("&"))) ||
                         (sep.kind == TokenKind::Word && (sep.lower == QString::fromUtf8("и") || sep.lower == QStringLiteral("and")));
      const Token& next = toks[k + 1];
      if(!joins || next.kind != TokenKind::Word) {
        break;
      }
      bool isDay = false;
      const int d = lookupHashAny(next.lower, primary->weekdayNames, fallback->weekdayNames, &isDay);
      if(!isDay) {
        break;
      }
      if(!listableDay(next.lower)) {
        ambiguous = next.lower.size() < 3 && next.lower.at(0).unicode() <= 0x7f;
        break;
      }
      if(!listed.contains(d)) {
        listed.append(d);
      }
      last = k + 1;
      k += 2;
    }
    return last;
  }

  // A weekday word that may join a list of days: not the weekend ("every
  // sat and weekend") and not a two-letter English abbreviation, which is
  // as often a word ("we", "th", "mo").
  static bool listableDay(const QString& lower) {
    if(lower == QStringLiteral("weekend") || lower == QString::fromUtf8("выходные") || lower == QString::fromUtf8("выходных")) {
      return false;
    }
    return lower.size() >= 3 || (!lower.isEmpty() && lower.at(0).unicode() > 0x7f);
  }

  // The interval a word or number says before a unit: "2", "two", "два",
  // "две", "other", "second", "вторую"; 0 when it says none.
  static int intervalAt(const QVector<Token>& toks, int k) {
    if(k >= toks.size()) {
      return 0;
    }
    if(toks[k].kind == TokenKind::Number) {
      return toks[k].value;
    }
    if(toks[k].kind != TokenKind::Word) {
      return 0;
    }
    static const QHash<QString, int> kWords = {
        {QStringLiteral("other"), 2},     {QStringLiteral("second"), 2},    {QStringLiteral("two"), 2},
        {QStringLiteral("three"), 3},     {QStringLiteral("four"), 4},      {QStringLiteral("five"), 5},
        {QStringLiteral("six"), 6},       {QString::fromUtf8("два"), 2},    {QString::fromUtf8("две"), 2},
        {QString::fromUtf8("три"), 3},    {QString::fromUtf8("четыре"), 4}, {QString::fromUtf8("пять"), 5},
        {QString::fromUtf8("шесть"), 6},  {QString::fromUtf8("второй"), 2}, {QString::fromUtf8("вторую"), 2},
        {QString::fromUtf8("второе"), 2}, {QString::fromUtf8("вторые"), 2}, {QString::fromUtf8("третий"), 3},
        {QString::fromUtf8("третью"), 3}, {QString::fromUtf8("третье"), 3},
    };
    return kWords.value(toks[k].lower, 0);
  }

  // "<n> days / weeks / months" from token `k` on, the repeat word at
  // `first`: every:<n>:day|week|month, or the plain rule for one. "every
  // other friday" is every two weeks from the coming Friday.
  bool intervalRepeat(const QVector<Token>& toks,
                      int first,
                      int n,
                      int k,
                      const QDateTime& ref,
                      const ChronoLocale* primary,
                      const ChronoLocale* fallback,
                      DateMatch& out,
                      QString& recurrence) const {
    if(n < 1 || n > heap::recur::kMaxInterval || k >= toks.size() || toks[k].kind != TokenKind::Word) {
      return false;
    }
    const QString& w = toks[k].lower;
    bool isUnit = false;
    const int unitDays = lookupHashAny(w, primary->unitToDays, fallback->unitToDays, &isUnit);
    const bool month = primary->monthUnits.contains(w) || fallback->monthUnits.contains(w);
    if(month || (isUnit && (unitDays == 1 || unitDays == 7))) {
      if(month && n == 1) {
        monthlyOn(ref.date().day(), ref, recurrence, out);
      } else {
        heap::recur::Rule rule;
        rule.every = n;
        rule.unit = month ? QStringLiteral("month") : unitDays == 1 ? QStringLiteral("day") : QStringLiteral("week");
        recurrence = heap::recur::formatRule(rule);
        out.date = ref.date();
      }
      out.firstTok = first;
      out.lastTok = k;
      refineRepeat(toks, ref, primary, fallback, out, recurrence);
      return !recurrence.isEmpty();
    }
    // "every other friday", but not "every 15th" (15, "th") or "every 2 th
    // tests": a two-letter English day is as often a word.
    bool isDay = false;
    const int iso = lookupHashAny(w, primary->weekdayNames, fallback->weekdayNames, &isDay);
    if(!isDay || n < 2 || !listableDay(w)) {
      return false;
    }
    QVector<int> listed{iso};
    bool ambiguous = false;
    if(dayListEnd(toks, k, primary, fallback, listed, ambiguous) > k || ambiguous) {
      return false;  // "every other mon, wed": no rule, stays words
    }
    heap::recur::Rule rule;
    rule.every = n;
    rule.unit = QStringLiteral("week");
    recurrence = heap::recur::formatRule(rule);
    out.date = ref.date().addDays((iso - ref.date().dayOfWeek() + 7) % 7);
    out.firstTok = first;
    out.lastTok = k;
    return true;
  }

  // "1st of every month", "the 15th of each month", "1-го числа каждого
  // месяца": a day of the month that repeats. "1st" alone was read as a
  // date and "of every month" stayed in the title, not repeating.
  bool tryDayOfEveryMonth(const QVector<Token>& toks,
                          int i,
                          const QDateTime& ref,
                          const ChronoLocale* primary,
                          const ChronoLocale* fallback,
                          DateMatch& out,
                          QString& recurrence) const {
    int j = i;
    if(j < toks.size() && toks[j].kind == TokenKind::Word && toks[j].lower == QStringLiteral("the")) {
      ++j;
    }
    int end = -1;
    const int day = dayOfMonthAt(toks, j, /*needMarker=*/true, end);
    if(day <= 0) {
      return false;
    }
    int k = end + 1;
    if(k < toks.size() && toks[k].kind == TokenKind::Word && inListAny(toks[k].lower, primary->ofWords, fallback->ofWords)) {
      ++k;
    }
    if(k + 1 >= toks.size() || toks[k].kind != TokenKind::Word || toks[k + 1].kind != TokenKind::Word ||
       !inListAny(toks[k].lower, primary->everyAdjectives, fallback->everyAdjectives) ||
       !(primary->monthUnits.contains(toks[k + 1].lower) || fallback->monthUnits.contains(toks[k + 1].lower))) {
      return false;
    }
    monthlyOn(day, ref, recurrence, out);
    out.firstTok = i;
    out.lastTok = k + 1;
    return true;
  }

  // ── Time-of-day (single) ──────────────────────────────────────────────
  bool tryTimeOfDay(const QVector<Token>& toks,
                    int i,
                    const ChronoLocale* primary,
                    const ChronoLocale* fallback,
                    bool allowBareHour,
                    TimeMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Number) {
      return false;
    }
    const int hour = toks[i].value;
    if(hour < 0 || hour > 23) {
      return false;
    }

    int last = i;
    int minute = 0;
    bool explicitMarker = false;
    bool hasMer = false;
    bool pm = false;

    // HH:MM. The minutes take two digits: "1:1" is a one-on-one, not 01:01.
    if(i + 2 < toks.size() && toks[i + 1].kind == TokenKind::Colon && toks[i + 2].kind == TokenKind::Number && toks[i + 2].len == 2) {
      minute = toks[i + 2].value;
      if(minute < 0 || minute > 59) {
        return false;
      }
      last = i + 2;
      explicitMarker = true;
    }
    // HH MM (space-separated; require 2-digit minute 0..59 so we don't
    // collide with "in 2 weeks" or "every 1 day").
    else if(i + 1 < toks.size() && toks[i + 1].kind == TokenKind::Number && toks[i + 1].len == 2 && toks[i + 1].value >= 0 &&
            toks[i + 1].value < 60) {
      minute = toks[i + 1].value;
      last = i + 1;
      explicitMarker = true;
    }

    const bool colon = explicitMarker;
    // The word before the hour, when it says a clock time follows: "в 2",
    // "at 2", "с 2 до 3". "на" is not one: "на 2ч" is for two hours.
    const bool clockWordBefore = i > 0 && toks[i - 1].kind == TokenKind::Word && toks[i - 1].lower != QString::fromUtf8("на") &&
                                 (inListAny(toks[i - 1].lower, primary->atWords, fallback->atWords) ||
                                  inListAny(toks[i - 1].lower, primary->fromWords, fallback->fromWords) ||
                                  inListAny(toks[i - 1].lower, primary->toWords, fallback->toWords));
    const auto meridiemAt = [&](int k, bool& isPm) {
      if(k >= toks.size() || toks[k].kind != TokenKind::Word) {
        return false;
      }
      const QString& w = toks[k].lower;
      const bool am = inListAny(w, primary->amWords, fallback->amWords);
      const bool pmw = inListAny(w, primary->pmWords, fallback->pmWords);
      if(!am && !pmw) {
        return false;
      }
      isPm = pmw;
      return true;
    };

    // Optional am/pm or hour-suffix word glued (e.g. "2pm", "14ч").
    if(last + 1 < toks.size() && toks[last + 1].kind == TokenKind::Word) {
      const QString& w = toks[last + 1].lower;
      if(!primary->amSuffix.isEmpty() && w == primary->amSuffix) {
        hasMer = true;
        pm = false;
        ++last;
      } else if(!primary->pmSuffix.isEmpty() && w == primary->pmSuffix) {
        hasMer = true;
        pm = true;
        ++last;
      } else if(!fallback->amSuffix.isEmpty() && w == fallback->amSuffix) {
        hasMer = true;
        pm = false;
        ++last;
      } else if(!fallback->pmSuffix.isEmpty() && w == fallback->pmSuffix) {
        hasMer = true;
        pm = true;
        ++last;
      } else if(inListAny(w, primary->hourSuffixes, fallback->hourSuffixes)) {
        // "2h" / "2ч" / "2 часа" is a length ("оценка 2ч"), not two at
        // night, unless "at" / "в" says so (IDIOT-TASKS-8) or the half of the
        // day follows ("2 часа дня"); "16h" and "14ч" stay clock times.
        bool ignored = false;
        if(hour <= 12 && !colon && !clockWordBefore && !meridiemAt(last + 2, ignored)) {
          return false;
        }
        explicitMarker = true;
        ++last;
      }
    }
    // "в 9 утра", "в 11 вечера", "в 3 часа ночи": the Russian half of the
    // day comes as a word after the hour. "ночи" and "дня" are plain words
    // too ("3 ночи в отеле"), so they need a connector or an hour word.
    if(!hasMer && hour <= 12) {
      bool isPm = false;
      if(meridiemAt(last + 1, isPm)) {
        const bool weak = inListAny(toks[last + 1].lower, primary->weakMeridiemWords, fallback->weakMeridiemWords);
        if(!weak || explicitMarker || clockWordBefore || allowBareHour) {
          hasMer = true;
          pm = isPm;
          ++last;
        }
      }
    }

    if(!explicitMarker && !hasMer && !allowBareHour) {
      return false;
    }
    // "на 2 помидора" is a length in tomatoes, not 02:00: a bare hour after
    // "на" is a time only when nothing but the end of the phrase follows.
    if(!explicitMarker && !hasMer && i > 0 && toks[i - 1].kind == TokenKind::Word && toks[i - 1].lower == QString::fromUtf8("на") &&
       last + 1 < toks.size() && toks[last + 1].kind == TokenKind::Word) {
      return false;
    }

    out.time = QTime(hour, minute);
    out.firstTok = i;
    out.lastTok = last;
    out.hasMeridiem = hasMer;
    out.pm = pm;
    out.hasRange = false;
    out.bare = (!explicitMarker && !hasMer);
    out.clock = colon || (explicitMarker && hour > 12) || (!hasMer && hour > 12);
    return true;
  }

  // ── Range or single ("9-10", "2-3pm", "14:00") ────────────────────────
  bool tryRangeOrSingleTime(const QVector<Token>& toks,
                            int i,
                            const ChronoLocale* primary,
                            const ChronoLocale* fallback,
                            bool allowBareHour,
                            TimeMatch& out,
                            bool afterDate = false) const {
    if(tryNamedTime(toks, i, primary, fallback, out)) {
      clockAfterDayPart(toks, primary, fallback, out.time.hour() * 60 + out.time.minute(), out);
      return true;
    }
    // Meeting labels and pasted calendar times use typographic dashes.
    // Keep them as punctuation everywhere else (ISO dates, offsets, titles).
    const auto rangeDash = [](const Token& t) {
      if(t.kind == TokenKind::Dash) {
        return true;
      }
      if(t.kind != TokenKind::Punct || t.text.size() != 1) {
        return false;
      }
      const auto c = t.text.front().unicode();
      return c >= 0x2010 && c <= 0x2014;
    };
    // A number inside a dashed run ("2026-13-01") is a date that failed to
    // validate, not a "13-01" time range.
    if(i >= 2 && rangeDash(toks[i - 1]) && toks[i - 2].kind == TokenKind::Number) {
      return false;
    }
    // A number glued to a word ("v1-2") or hanging off one by a glued dash
    // ("feature-12-3", "fix-2-4") is part of an identifier, not a time (DATA-4).
    if(i >= 1 && i < toks.size() && toks[i].kind == TokenKind::Number) {
      const auto glued = [&](int a, int b) {
        return toks[a].pos + toks[a].len == toks[b].pos;
      };
      if(toks[i - 1].kind == TokenKind::Word && glued(i - 1, i)) {
        return false;
      }
      if(i >= 2 && rangeDash(toks[i - 1]) && glued(i - 1, i) && glued(i - 2, i - 1) && toks[i - 2].kind != TokenKind::Punct) {
        return false;
      }
    }
    if(i + 4 < toks.size() && toks[i].kind == TokenKind::Number && rangeDash(toks[i + 1]) && toks[i + 2].kind == TokenKind::Number &&
       rangeDash(toks[i + 3]) && toks[i + 4].kind == TokenKind::Number) {
      return false;
    }
    // Try first time. For range form "N-M", allow bare hour.
    TimeMatch first;
    // Detect range "N - M[pm/am/:MM]" by lookahead.
    const bool isRangeShape =
        (i + 2 < toks.size() && toks[i].kind == TokenKind::Number && rangeDash(toks[i + 1]) && toks[i + 2].kind == TokenKind::Number);

    if(!tryTimeOfDay(toks, i, primary, fallback, /*allowBareHour=*/(allowBareHour || isRangeShape), first)) {
      return false;
    }

    // Range?
    if(first.lastTok + 1 < toks.size() && rangeDash(toks[first.lastTok + 1])) {
      TimeMatch second;
      if(tryTimeOfDay(toks,
                      first.lastTok + 2,
                      primary,
                      fallback,
                      /*allowBareHour=*/true,
                      second)) {
        // "steps 2–4" in a title is ambiguous. For two bare numbers with a
        // typographic dash require a date, an "at", or a standalone range.
        if(first.bare && second.bare && !afterDate && !allowBareHour && toks[first.lastTok + 1].kind != TokenKind::Dash &&
           (i != 0 || (second.lastTok + 1 < toks.size() && toks[second.lastTok + 1].kind != TokenKind::End))) {
          return false;
        }
        out = first;
        resolveRange(first, second, out);
        out.lastTok = second.lastTok;
        foldDayPart(toks, primary, fallback, out);
        return true;
      }
    }
    // Bare-hour first match only kept when caller permitted it.
    if(first.bare && !allowBareHour) {
      return false;
    }
    out = first;
    foldDayPart(toks, primary, fallback, out);
    return true;
  }

  // Both ends of a range, each with its own half of the day: "9am-5pm" is
  // 09:00-17:00, not 21:00 (the end's "pm" used to win for both). A start
  // with none takes the end's, unless that puts it after the end: "2-3pm" is
  // 14-15, "11-1pm" 11-13. Without any, "9-5" is a working day, 9-17; a
  // clock written in 24 hours ("22:00-01:00") is taken as written. Resolved
  // here, so the result carries no meridiem of its own.
  void resolveRange(const TimeMatch& first, const TimeMatch& second, TimeMatch& out) const {
    QTime s = applyMeridiem(first.time, first.hasMeridiem, first.pm);
    QTime e = applyMeridiem(second.time, second.hasMeridiem, second.pm);
    if(!first.hasMeridiem && second.hasMeridiem) {
      s = applyMeridiem(first.time, true, second.pm);
      if(s > e) {
        s = applyMeridiem(first.time, true, !second.pm);
      }
    } else if(!first.hasMeridiem && !second.hasMeridiem && !first.clock && !second.clock && e < s && e.hour() < 12) {
      const QTime later = e.addSecs(12 * 3600);
      if(later > s) {
        e = later;
      }
    }
    out.time = s;
    out.endTime = e;
    out.hasRange = true;
    out.hasMeridiem = false;
    out.pm = false;
  }

  // A named part of the day next to a clock time: the clock says when, the
  // part of the day only which half ("tonight 11pm", "tonight 11", "11pm
  // tonight", "вечером в 7"). The named time alone used to win, and the clock
  // stayed in the title.
  void foldDayPart(const QVector<Token>& toks, const ChronoLocale* primary, const ChronoLocale* fallback, TimeMatch& tm) const {
    if(tm.hasRange) {
      return;
    }
    const int k = tm.lastTok + 1;
    if(k >= toks.size() || toks[k].kind != TokenKind::Word) {
      return;
    }
    bool named = false;
    const int minutes = lookupHashAny(toks[k].lower, primary->namedTimes, fallback->namedTimes, &named);
    if(!named || tm.firstTok < 0 || toks[tm.firstTok].kind != TokenKind::Number) {
      return;
    }
    QTime t = applyMeridiem(tm.time, tm.hasMeridiem, tm.pm);
    if(!tm.hasMeridiem && !tm.clock && minutes >= 12 * 60 && t.hour() < 12) {
      t = t.addSecs(12 * 3600);
    }
    tm.time = t;
    tm.hasMeridiem = false;
    tm.pm = false;
    tm.bare = false;
    tm.lastTok = k;
  }

  // The other way round: "tonight 11pm", "вечером в 7".
  bool clockAfterDayPart(
      const QVector<Token>& toks, const ChronoLocale* primary, const ChronoLocale* fallback, int namedMinutes, TimeMatch& tm) const {
    int k = tm.lastTok + 1;
    bool at = false;
    if(k < toks.size() && toks[k].kind == TokenKind::Word && inListAny(toks[k].lower, primary->atWords, fallback->atWords)) {
      at = true;
      ++k;
    }
    TimeMatch clock;
    if(!tryTimeOfDay(toks, k, primary, fallback, /*allowBareHour=*/at, clock)) {
      return false;
    }
    QTime t = applyMeridiem(clock.time, clock.hasMeridiem, clock.pm);
    if(!clock.hasMeridiem && !clock.clock && namedMinutes >= 12 * 60 && t.hour() < 12) {
      t = t.addSecs(12 * 3600);
    }
    tm.time = t;
    tm.hasMeridiem = false;
    tm.pm = false;
    tm.bare = false;
    tm.lastTok = clock.lastTok;
    return true;
  }

  // ── "from X to Y" / "с X до Y" ────────────────────────────────────────
  bool tryFromToTime(const QVector<Token>& toks, int i, const ChronoLocale* primary, const ChronoLocale* fallback, TimeMatch& out) const {
    if(i >= toks.size() || toks[i].kind != TokenKind::Word) {
      return false;
    }
    if(!inListAny(toks[i].lower, primary->fromWords, fallback->fromWords)) {
      return false;
    }
    TimeMatch first;
    if(!tryTimeOfDay(toks, i + 1, primary, fallback, /*allowBareHour=*/true, first)) {
      return false;
    }
    const int j = first.lastTok + 1;
    if(j >= toks.size() || toks[j].kind != TokenKind::Word) {
      return false;
    }
    if(!inListAny(toks[j].lower, primary->toWords, fallback->toWords)) {
      return false;
    }
    TimeMatch second;
    if(!tryTimeOfDay(toks, j + 1, primary, fallback, /*allowBareHour=*/true, second)) {
      return false;
    }

    resolveRange(first, second, out);
    out.firstTok = i;
    out.lastTok = second.lastTok;
    return true;
  }

  QTime applyMeridiem(const QTime& t, bool hasMer, bool pm) const {
    if(!hasMer) {
      return t;
    }
    int h = t.hour();
    if(pm && h < 12) {
      h += 12;
    } else if(!pm && h == 12) {
      h = 0;
    }
    return QTime(h, t.minute());
  }
};

ChronoParser::ChronoParser(const QLocale& userLocale) : m_impl(std::make_unique<Impl>(userLocale)) {
}

ChronoParser::~ChronoParser() = default;

ParseResult ChronoParser::parse(const QString& text, const QDateTime& now) const {
  return m_impl->parse(text, now);
}

QVector<ParseResult> ChronoParser::parseAll(const QString& text, const QDateTime& now) const {
  return m_impl->parseAll(text, now);
}

}  // namespace heap::chrono
