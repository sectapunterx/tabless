#include "markdown/LogSyntax.h"
#include "markdown/TerminalText.h"

#include <QRegularExpression>

#include <algorithm>
#include <utility>

namespace heap::md {

bool isLogLanguage(const QString& language) {
  const QString l = language.trimmed().toLower();
  return l == QLatin1String("log") || l == QLatin1String("logs") || l == QLatin1String("stderr") || l == QLatin1String("stdout") ||
         l == QLatin1String("trace");
}

bool looksLikeLog(const QString& text) {
  const auto prefix = QStringView(text).left(16384);
  QString plain;
  QStringView sample = prefix;
  if(prefix.contains(QChar(0x1b))) {
    plain = prefix.toString();
    heap::terminal::stripFormatting(plain);
    sample = plain;
  }
  if(!sample.contains(QLatin1Char('\n'))) {
    return false;
  }
  // Repeated record prefixes, not a severity word anywhere in a sentence.
  // Accept a stack trace after the first record, but not a single
  // "ERROR" followed by prose. Never scan a whole pasted file per line.
  static const QRegularExpression record(QStringLiteral(
      R"(^(?:\[[A-Za-z0-9._:-]+\]\s*)?\[?(?:ERROR|ERR|FATAL|CRITICAL|CRIT|PANIC|WARN(?:ING)?|WRN|INFO|INF|DEBUG|DBG|TRACE|TRC|NOTICE|VERBOSE)\b)"
      R"(|^[EWIDV]/[\w.]+|^Traceback \(most recent call last\):)"
      R"(|^(?:\[|level=)(?i:error|fatal|warn(?:ing)?|debug|info|trace)\b)"
      R"(|^[A-Z][a-z]{2}\s+\d{1,2} \d\d:\d\d:\d\d \S+ [\w.-]+(?:\[\d+\])?:)"
      R"rx(|^\{[^}]*"(?i:level|severity|lvl)"\s*:\s*"(?i:error|warn(?:ing)?|debug|info|trace|fatal)")rx"));
  static const QRegularExpression time(
      QStringLiteral(R"(^(?:\[?(?:(?:\d{4}-)?\d\d-\d\d[T ]\d\d:\d\d:\d\d|\d\d:\d\d:\d\d[.,]\d+)|\[\s*\d+\.\d+\]))"));
  static const QRegularExpression timedLevel(
      QStringLiteral(R"(^\[?\d{1,2}:\d\d:\d\d\]?\s+\[?(?:INFO|WARN(?:ING)?|DEBUG|ERROR|TRACE|FATAL)\b)"),
      QRegularExpression::CaseInsensitiveOption);
  int lines = 0;
  int matches = 0;
  int frames = 0;
  for(qsizetype pos = 0; pos < sample.size() && lines < 32;) {
    const qsizetype end = sample.indexOf(QLatin1Char('\n'), pos);
    const auto line = sample.sliced(pos, (end < 0 ? sample.size() : end) - pos).left(256).trimmed();
    pos = end < 0 ? sample.size() : end + 1;
    if(line.isEmpty()) {
      continue;
    }
    ++lines;
    if(record.matchView(line).hasMatch() || time.matchView(line).hasMatch() || timedLevel.matchView(line).hasMatch()) {
      ++matches;
    } else if(line.startsWith(QLatin1String("at ")) || line.startsWith(QLatin1String("File \"")) ||
              line.startsWith(QLatin1String("Caused by:"))) {
      ++frames;
    }
  }
  return (matches >= 2 || (matches == 1 && frames >= 2)) && (matches + frames) * 2 >= lines;
}

QString logMarkdown(QString text, bool literal) {
  heap::terminal::stripFormatting(text);
  text.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
  text.replace(QLatin1Char('\r'), QLatin1Char('\n'));
  static const QRegularExpression fence(QStringLiteral("^[ \\t]*(?:```|~~~)"), QRegularExpression::MultilineOption);
  if(text.isEmpty() || text.contains(QChar::Null) || (!literal && text.contains(fence))) {
    return {};
  }
  if(!text.endsWith(QLatin1Char('\n'))) {
    text += QLatin1Char('\n');
  }
  qsizetype longest = 2;
  if(literal) {
    qsizetype run = 0;
    for(const QChar ch : std::as_const(text)) {
      run = ch == QLatin1Char('`') ? run + 1 : 0;
      longest = std::max(longest, run);
    }
  }
  const QString marker(longest + 1, QLatin1Char('`'));
  return marker + QStringLiteral("log\n") + text + marker;
}

QList<LogSpan> logSpans(const QString& line) {
  struct Rule {
    QRegularExpression rx;
    LogKind kind;
  };

  // Earlier rules win where two would cover the same characters: a quote
  // and a file name ("sinr-error-data.cc") before the levels.
  static const QList<Rule> rules = {
      {QRegularExpression(QStringLiteral("^\\s*E/")), LogKind::Error},
      {QRegularExpression(QStringLiteral("^\\s*W/")), LogKind::Warn},
      {QRegularExpression(QStringLiteral("^\\s*[IDV]/")), LogKind::Quiet},
      {QRegularExpression(QStringLiteral(R"rx((?i)"(?:level|severity|lvl)"\s*:\s*"\K(?:error|fatal|critical|panic)(?="))rx")),
       LogKind::Error},
      {QRegularExpression(QStringLiteral(R"rx((?i)"(?:level|severity|lvl)"\s*:\s*"\Kwarn(?:ing)?(?="))rx")), LogKind::Warn},
      {QRegularExpression(QStringLiteral(R"rx((?i)"(?:level|severity|lvl)"\s*:\s*"\K(?:info|debug|trace)(?="))rx")), LogKind::Quiet},
      {QRegularExpression(QStringLiteral("\"(?:[^\"\\\\]|\\\\.)*\"")), LogKind::Quoted},
      {QRegularExpression(
           QStringLiteral("(?:[A-Za-z]:\\\\|/|\\.{1,2}/)?(?:[\\w.-]+[/\\\\])+[\\w.-]+(?::\\d+)?|"
                          "\\b[\\w-]+\\.(?:c|cc|cpp|cxx|h|hpp|py|js|ts|go|rs|java|kt|qml|log|txt|json|yaml|yml|xml|sh)(?::\\d+)?\\b")),
       LogKind::Path},
      {QRegularExpression(QStringLiteral("\\b(?:ERROR|ERR|FATAL|CRITICAL|CRIT|PANIC|FAIL(?:ED|URE)?|SEVERE|ALERT|EMERG)\\b|"
                                         "\\bTraceback\\b|\\bException\\b|\\bterminate called\\b"),
                          QRegularExpression::CaseInsensitiveOption),
       LogKind::Error},
      {QRegularExpression(QStringLiteral("\\b(?:WARN(?:ING)?|WRN)\\b"), QRegularExpression::CaseInsensitiveOption), LogKind::Warn},
      {QRegularExpression(QStringLiteral("\\b(?:INFO|INF|DEBUG|DBG|TRACE|TRC|VERBOSE|NOTICE)\\b"),
                          QRegularExpression::CaseInsensitiveOption),
       LogKind::Quiet},
      {QRegularExpression(QStringLiteral("\\b\\d{4}-\\d{2}-\\d{2}(?:[T ]\\d{2}:\\d{2}(?::\\d{2}(?:[.,]\\d+)?)?(?:Z|[+-]\\d{2}:?\\d{2})?)?|"
                                         "\\b\\d{1,2}:\\d{2}:\\d{2}(?:[.,]\\d+)?\\b|[+]\\d+(?:\\.\\d+)?s\\b|\\[\\s*\\d+\\.\\d+\\]")),
       LogKind::Time},
  };
  QList<LogSpan> out;
  // Keep the expensive path/quote matches bounded for long JSON payloads.
  const auto prefix = QStringView(line).left(4096);
  QList<bool> taken(prefix.size(), false);
  for(const Rule& r : rules) {
    for(auto it = r.rx.globalMatchView(prefix); it.hasNext();) {
      const auto m = it.next();
      const qsizetype s = m.capturedStart();
      const qsizetype e = m.capturedEnd();
      if(e <= s || std::any_of(taken.begin() + s, taken.begin() + e, [](bool b) {
           return b;
         })) {
        continue;
      }
      std::fill(taken.begin() + s, taken.begin() + e, true);
      out.append({static_cast<int>(s), static_cast<int>(e - s), r.kind});
    }
  }
  std::sort(out.begin(), out.end(), [](const LogSpan& a, const LogSpan& b) {
    return a.start < b.start;
  });
  // After the level, "failed" and "no error" are message text. Keep
  // additional explicit uppercase markers in compound log records.
  bool seenLevel = false;
  out.removeIf([&](const LogSpan& span) {
    if(span.kind != LogKind::Error && span.kind != LogKind::Warn && span.kind != LogKind::Quiet) {
      return false;
    }
    if(seenLevel) {
      return !prefix.sliced(span.start, span.length).isUpper();
    }
    seenLevel = true;
    return false;
  });
  return out;
}

}  // namespace heap::md
