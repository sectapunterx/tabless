#include "markdown/LogSyntax.h"
#include "markdown/TerminalText.h"

#include <QRegularExpression>
#include <QVarLengthArray>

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
  // Bound work on a single JSON payload even if it is many megabytes.
  const auto prefix = QStringView(line).left(4096);
  if(prefix.isEmpty()) {
    return {};
  }

  QList<LogSpan> out;
  QVarLengthArray<bool, 256> taken(prefix.size());
  std::fill(taken.begin(), taken.end(), false);
  // Preserve precedence independently of the order of tokens in the line.
  // A quoted file name such as "sinr-error-data.cc" owns the whole match.
  const auto scan = [&](const QRegularExpression& rx, LogKind kind) {
    for(auto it = rx.globalMatchView(prefix); it.hasNext();) {
      const auto m = it.next();
      const qsizetype s = m.capturedStart();
      const qsizetype e = m.capturedEnd();
      if(e <= s || std::any_of(taken.begin() + s, taken.begin() + e, [](bool b) {
           return b;
         })) {
        continue;
      }
      std::fill(taken.begin() + s, taken.begin() + e, true);
      // The three severity patterns have disjoint alternatives, ordered as
      // (error), (warning), quiet. This keeps one pass for all level words.
      LogKind matched = kind;
      if(kind == LogKind::Quiet) {
        if(m.capturedStart(1) >= 0) {
          matched = LogKind::Error;
        } else if(m.capturedStart(2) >= 0) {
          matched = LogKind::Warn;
        }
      }
      out.append({static_cast<int>(s), static_cast<int>(e - s), matched});
    }
  };

  const bool slash = prefix.contains(QLatin1Char('/'));
  if(slash) {
    static const QRegularExpression android(QStringLiteral(R"(^\s*(?:(E)|(W)|[IDV])/)"));
    scan(android, LogKind::Quiet);
  }
  if(prefix.contains(QLatin1Char('"'))) {
    static const QRegularExpression jsonLevel(QStringLiteral(
        R"rx((?i)"(?:level|severity|lvl)"\s*:\s*"\K(?:(error|fatal|critical|panic)|(warn(?:ing)?)|info|debug|trace)(?="))rx"));
    static const QRegularExpression quoted(QStringLiteral(R"rx("(?:[^"\\]|\\.)*")rx"));
    scan(jsonLevel, LogKind::Quiet);
    scan(quoted, LogKind::Quoted);
  }

  // Without a separator there can only be a bare file name. Avoid trying a
  // directory match at every position in a timestamp, request ID or blob.
  static const QString fileName =
      QStringLiteral(R"(\b[\w-]+\.(?:c|cc|cpp|cxx|h|hpp|py|js|ts|go|rs|java|kt|qml|log|txt|json|yaml|yml|xml|sh)(?::\d+)?\b)");
  if(slash || prefix.contains(QLatin1Char('\\'))) {
    // A component starts at a boundary or immediately after the previous
    // match (\G), e.g. after the line number in "src/a.cc:2x/y.js:10".
    static const QRegularExpression path(QStringLiteral(R"((?:[A-Za-z]:\\|/|\.{1,2}/|\G|(?<![\w.-]))(?:[\w.-]+[/\\])+[\w.-]+(?::\d+)?|)") +
                                         fileName);
    scan(path, LogKind::Path);
  } else {
    // All supported extensions start with a lower-case ASCII letter.
    // Fractional seconds and dotted version numbers need no filename scan.
    for(qsizetype pos = prefix.indexOf(QLatin1Char('.')); pos >= 0 && pos + 1 < prefix.size();
        pos = prefix.indexOf(QLatin1Char('.'), pos + 1)) {
      if(const QChar first = prefix.at(pos + 1); first >= QLatin1Char('a') && first <= QLatin1Char('z')) {
        static const QRegularExpression file(fileName);
        scan(file, LogKind::Path);
        break;
      }
    }
  }

  static const QRegularExpression level(
      QStringLiteral(
          R"(\b(?:(ERROR|ERR|FATAL|CRITICAL|CRIT|PANIC|FAIL(?:ED|URE)?|SEVERE|ALERT|EMERG|Traceback|Exception|terminate called)|)"
          R"((WARN(?:ING)?|WRN)|INFO|INF|DEBUG|DBG|TRACE|TRC|VERBOSE|NOTICE)\b)"),
      QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression time(
      QStringLiteral(R"(\b\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2}(?:[.,]\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?|)"
                     R"(\b\d{1,2}:\d{2}:\d{2}(?:[.,]\d+)?\b|[+]\d+(?:\.\d+)?s\b|\[\s*\d+\.\d+\])"));
  scan(level, LogKind::Quiet);
  if(prefix.contains(QLatin1Char(':')) || prefix.contains(QLatin1Char('-')) || prefix.contains(QLatin1Char('+')) ||
     prefix.contains(QLatin1Char('['))) {
    scan(time, LogKind::Time);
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
