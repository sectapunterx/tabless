#include "notes/FindMatches.h"
#include "safety/ErrorSignature.h"

#include <QRegularExpression>
#include <QSet>
#include <QStringTokenizer>

#include <algorithm>

namespace heap::safety {

namespace {

// A line that is an error on its own: a typed exception or error with its
// message, a Python traceback header, a Go panic, a compiler's "error:", a
// crash signal.
const QRegularExpression& strongRx() {
  static const QRegularExpression rx(
      QStringLiteral(R"((\b[A-Za-z_][\w.$]*(?:Exception|Error)\b\s*[:(])|(^\s*Traceback \(most recent call last\))|(\bpanic:)|)"
                     R"((\b(?:fatal )?error(?:\[[A-Z]?\d+\])?:\s)|(\bsegfault\b|\bsegmentation fault\b|\bSIG(?:SEGV|ABRT|BUS|ILL)\b)|)"
                     R"((\bUnhandled (?:exception|rejection)\b)|(?-i:\bERROR\b\]?[ \t]+\S))"),
      QRegularExpression::CaseInsensitiveOption | QRegularExpression::MultilineOption);
  return rx;
}

// Lines that only look like part of one: stack frames, file:line, addresses.
const QRegularExpression& weakRx() {
  static const QRegularExpression rx(
      QStringLiteral(R"((^\s*at\s+\S+.*[:(]\d+)|(^\s*File "[^"]+", line \d+)|((?<![^\s.])[^\s.]+\.[A-Za-z]{1,5}:\d+(?::\d+)?\b)|)"
                     R"((\b0x[0-9a-fA-F]{6,}\b)|(^\s*#\d+\s+0x))"),
      QRegularExpression::MultilineOption);
  return rx;
}

// The type of a typed error: "java.lang.NullPointerException: …" →
// "NullPointerException", "TypeError: …" → "TypeError". The strict form wants
// the colon, so "Exception in thread "main" java.lang.Foo: …" finds Foo; the
// loose one takes a bare "TypeError".
const QRegularExpression& typedRx() {
  static const QRegularExpression rx(QStringLiteral(R"(\b(?:[A-Za-z_][\w$]*\.)*([A-Za-z_][\w$]*(?:Exception|Error))\b\s*[:(]\s*(.*))"));
  return rx;
}

const QRegularExpression& looseTypedRx() {
  static const QRegularExpression rx(QStringLiteral(R"(\b(?:[A-Za-z_][\w$]*\.)*([A-Za-z_][\w$]*(?:Exception|Error))\b\s*(.*))"));
  return rx;
}

const QSet<QString>& stopWords() {
  static const QSet<QString> words = {
      QStringLiteral("the"),  QStringLiteral("and"),    QStringLiteral("for"),    QStringLiteral("not"),  QStringLiteral("was"),
      QStringLiteral("are"),  QStringLiteral("with"),   QStringLiteral("from"),   QStringLiteral("this"), QStringLiteral("that"),
      QStringLiteral("has"),  QStringLiteral("have"),   QStringLiteral("but"),    QStringLiteral("can"),  QStringLiteral("cannot"),
      QStringLiteral("line"), QStringLiteral("file"),   QStringLiteral("error"),  QStringLiteral("at"),   QStringLiteral("in"),
      QStringLiteral("of"),   QStringLiteral("to"),     QStringLiteral("is"),     QStringLiteral("an"),   QStringLiteral("on"),
      QStringLiteral("call"), QStringLiteral("most"),   QStringLiteral("recent"), QStringLiteral("last"), QStringLiteral("traceback"),
      QStringLiteral("при"),  QStringLiteral("для"),    QStringLiteral("это"),    QStringLiteral("что"),  QStringLiteral("как"),
      QStringLiteral("или"),  QStringLiteral("ошибка"),
  };
  return words;
}

}  // namespace

bool looksLikeError(const QString& text) {
  if(text.trimmed().size() < 8) {
    return false;
  }
  if(strongRx().match(text).hasMatch()) {
    return true;
  }
  // Two signs of a trace without a headline: frames, file:line, addresses.
  int weak = 0;
  auto it = weakRx().globalMatch(text);
  while(it.hasNext() && weak < 2) {
    it.next();
    ++weak;
  }
  return weak >= 2;
}

QStringList normalizedWords(const QString& text) {
  QString s = text.toLower();
  // Things that differ between two occurrences of the same failure.
  static const QRegularExpression urls(QStringLiteral(R"(\b[a-z][a-z0-9+.-]*://\S+)"));
  static const QRegularExpression paths(QStringLiteral(R"((?:[a-z]:)?[\w.~-]*[/\\][\w./\\~-]*)"));
  static const QRegularExpression hex(QStringLiteral(R"(\b0x[0-9a-f]+\b|\b[0-9a-f]{7,40}\b)"));
  static const QRegularExpression digits(QStringLiteral(R"(\d+)"));
  s.replace(urls, QStringLiteral(" "));
  s.replace(paths, QStringLiteral(" "));
  s.replace(hex, QStringLiteral(" "));
  s.replace(digits, QStringLiteral(" "));
  static const QRegularExpression nonWord(QStringLiteral(R"([^\p{L}_]+)"));
  QStringList out;
  QSet<QString> seen;
  for(const QString& w : s.split(nonWord, Qt::SkipEmptyParts)) {
    if(w.size() < 3 || stopWords().contains(w) || seen.contains(w)) {
      continue;
    }
    seen.insert(w);
    out << w;
  }
  return out;
}

ErrorSignature signatureOf(const QString& text) {
  ErrorSignature sig;
  if(!looksLikeError(text)) {
    return sig;
  }
  // The headline: the first line that is an error on its own; failing that,
  // the first line with any text.
  QStringView line;
  for(const QStringView l : QStringView(text).tokenize(QLatin1Char('\n'))) {
    if(strongRx().match(l.toString()).hasMatch()) {
      line = l;
      break;
    }
    if(line.isEmpty() && !l.trimmed().isEmpty()) {
      line = l;
    }
  }
  // A Python traceback names the error last: "ValueError: bad value".
  if(line.trimmed().startsWith(QStringLiteral("Traceback"), Qt::CaseInsensitive)) {
    for(const QStringView l : QStringView(text).tokenize(QLatin1Char('\n'))) {
      if(typedRx().match(l.toString()).hasMatch()) {
        line = l;
      }
    }
  }
  const QString headline = line.toString();
  QString message = headline;
  QRegularExpressionMatch typed = typedRx().match(headline);
  if(!typed.hasMatch()) {
    typed = looseTypedRx().match(headline);
  }
  if(typed.hasMatch()) {
    sig.type = typed.captured(1).toLower();
    message = typed.captured(2);
  } else {
    static const QRegularExpression keyword(
        QStringLiteral(R"(\b(panic|segfault|segmentation fault|sigsegv|sigabrt|fatal error|error)(?:\[[a-z]?\d+\])?:?\s*(.*))"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch k = keyword.match(headline);
    if(k.hasMatch()) {
      sig.type = k.captured(1).toLower();
      if(sig.type == QLatin1String("segmentation fault") || sig.type == QLatin1String("sigsegv")) {
        sig.type = QStringLiteral("segfault");
      }
      message = k.captured(2);
    }
  }
  // Signatures use the leading words only. Avoid tokenizing an entire payload
  // (e.g. a one-line JSON dump) just to select a dozen words.
  sig.words = normalizedWords(message.left(4096));
  // Enough to tell two failures apart; the tail of a long message is mostly
  // the specifics that change.
  constexpr qsizetype kMaxWords = 12;
  if(sig.words.size() > kMaxWords) {
    sig.words = sig.words.mid(0, kMaxWords);
  }
  return sig;
}

QVector<IncidentMatch> rankIncidents(const ErrorSignature& sig,
                                     const QString& query,
                                     const QVector<SeenCandidate>& candidates,
                                     bool hint,
                                     const std::atomic_bool* cancelled) {
  QVector<IncidentMatch> hits;
  if((query.isEmpty() && sig.isEmpty()) || (hint && sig.words.isEmpty())) {
    return hits;
  }
  notes::LiteralSearch literal;
  literal.reset(query, Qt::CaseInsensitive);
  const auto stopped = [cancelled]() {
    return cancelled && cancelled->load(std::memory_order_relaxed);
  };
  const auto typeAt = [&sig](QStringView text) {
    auto offset = text.indexOf(sig.type, 0, Qt::CaseInsensitive);
    if(offset < 0 && sig.type == QLatin1String("segfault")) {
      offset = text.indexOf(QLatin1String("segmentation fault"), 0, Qt::CaseInsensitive);
      if(offset < 0) {
        offset = text.indexOf(QLatin1String("SIGSEGV"), 0, Qt::CaseInsensitive);
      }
    }
    return offset;
  };
  for(qsizetype index = 0; index < candidates.size(); ++index) {
    if(stopped()) {
      return {};
    }
    const auto& c = candidates.at(index);
    const QStringView title = c.section == QLatin1String("localNotes") ? QStringView{} : QStringView(c.title);
    IncidentMatch best{.candidate = index};
    if(!query.isEmpty()) {
      best.offset = literal.indexIn(c.text);
      if(best.offset >= 0 || literal.indexIn(title) >= 0) {
        best.exact = true;
        best.score = 1.0;
        hits.append(best);
        continue;
      }
    }
    if(sig.isEmpty() || (!sig.type.isEmpty() && typeAt(c.text) < 0 && typeAt(title) < 0)) {
      continue;
    }
    // A type in one incident and common words in another do not constitute
    // a match. Rank each line independently, including the end of long logs.
    const auto rank = [&](QStringView line, qsizetype offset) {
      qsizetype pos = sig.type.isEmpty() ? -1 : typeAt(line);
      if(!sig.type.isEmpty() && pos < 0) {
        return;
      }
      int found = 0;
      for(const auto& word : sig.words) {
        qsizetype i = 0;
        while((i = line.indexOf(word, i, Qt::CaseInsensitive)) >= 0) {
          const auto isLetter = [&](qsizetype j) {
            return j >= 0 && j < line.size() && (line.at(j).isLetter() || line.at(j) == QLatin1Char('_'));
          };
          if(!isLetter(i - 1) && !isLetter(i + word.size())) {
            ++found;
            if(pos < 0) {
              pos = i;
            }
            break;
          }
          i += word.size();
        }
      }
      const double score = sig.words.isEmpty() ? 0.5 : static_cast<double>(found) / static_cast<double>(sig.words.size());
      if(score >= 0.45 && score > best.score && pos >= 0) {
        best.score = score;
        best.offset = offset < 0 ? -1 : offset + pos;
        best.words = found;
      }
    };
    qsizetype offset = 0;
    for(const QStringView line : QStringView(c.text).tokenize(QLatin1Char('\n'))) {
      if(stopped()) {
        return {};
      }
      rank(line, offset);
      if(best.score >= 1.0) {
        break;
      }
      offset += line.size() + 1;
    }
    if(best.score < 1.0) {
      rank(title, -1);
    }
    const bool enough = sig.words.size() <= 2 ? best.score >= 1.0 : best.score >= 0.6 && best.words >= 3;
    if(best.score > 0 && (!hint || enough)) {
      hits.append(best);
    }
  }
  std::stable_sort(hits.begin(), hits.end(), [&candidates](const IncidentMatch& a, const IncidentMatch& b) {
    if(a.exact != b.exact) {
      return a.exact;
    }
    if(a.score != b.score) {
      return a.score > b.score;
    }
    const auto report = [](const SeenCandidate& c) {
      return c.kind == QLatin1String("note") && c.text.endsWith(QStringLiteral("#postmortem #error-memory\n"));
    };
    const auto& first = candidates.at(a.candidate);
    const auto& second = candidates.at(b.candidate);
    if(report(first) != report(second)) {
      return report(first);
    }
    return first.when > second.when;
  });
  return hits;
}

}  // namespace heap::safety
