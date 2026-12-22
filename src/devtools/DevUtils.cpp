#include "devtools/DevUtils.h"

#include <QDate>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QTime>
#include <QTimeZone>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <optional>

namespace heap::devtools {

namespace {

QString formatDelta(qint64 secs) {
  const bool future = secs > 0;
  qint64 absS = std::abs(secs);
  if(absS < 5) {
    return QStringLiteral("now");
  }
  QString text;
  if(absS < 60) {
    text = QStringLiteral("%1s").arg(absS);
  } else if(absS < 3600) {
    text = QStringLiteral("%1m").arg(absS / 60);
  } else if(absS < 86400) {
    const qint64 h = absS / 3600;
    const qint64 m = (absS % 3600) / 60;
    text = m > 0 ? QStringLiteral("%1h %2m").arg(h).arg(m) : QStringLiteral("%1h").arg(h);
  } else {
    const qint64 d = absS / 86400;
    const qint64 h = (absS % 86400) / 3600;
    text = h > 0 ? QStringLiteral("%1d %2h").arg(d).arg(h) : QStringLiteral("%1d").arg(d);
  }
  return future ? QStringLiteral("in %1").arg(text) : QStringLiteral("%1 ago").arg(text);
}

QString formatDurationSecs(qint64 totalSecs) {
  const bool neg = totalSecs < 0;
  qint64 absS = std::abs(totalSecs);
  const qint64 h = absS / 3600;
  const qint64 m = (absS % 3600) / 60;
  const qint64 s = absS % 60;
  QStringList parts;
  if(h > 0) {
    parts << QStringLiteral("%1h").arg(h);
  }
  if(m > 0) {
    parts << QStringLiteral("%1m").arg(m);
  }
  if(s > 0 || parts.isEmpty()) {
    parts << QStringLiteral("%1s").arg(s);
  }
  return (neg ? QStringLiteral("-") : QString()) + parts.join(QLatin1Char(' '));
}

bool looksPrintableUtf8(const QByteArray& bytes, QString* out) {
  if(bytes.isEmpty()) {
    return false;
  }
  const QString decoded = QString::fromUtf8(bytes);
  if(decoded.toUtf8() != bytes) {
    return false;
  }
  int bad = 0;
  for(QChar ch : decoded) {
    if(ch == QLatin1Char('\n') || ch == QLatin1Char('\r') || ch == QLatin1Char('\t')) {
      continue;
    }
    if(ch.unicode() < 0x20 || ch == QChar::ReplacementCharacter) {
      ++bad;
    }
  }
  if(bad > 0) {
    return false;
  }
  if(out != nullptr) {
    *out = decoded;
  }
  return true;
}

QByteArray decodeBase64Url(QString seg) {
  seg.replace(QLatin1Char('-'), QLatin1Char('+'));
  seg.replace(QLatin1Char('_'), QLatin1Char('/'));
  while((seg.size() % 4) != 0) {
    seg.append(QLatin1Char('='));
  }
  return QByteArray::fromBase64(seg.toLatin1());
}

void tryUuid(const QString& q, QVector<DevUtilResult>& out) {
  if(q.compare(QLatin1String("uuid"), Qt::CaseInsensitive) == 0) {
    const QString id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    out.append(
        {.kind = QStringLiteral("uuid"), .title = QStringLiteral("UUID v4"), .value = id, .subtitle = QStringLiteral("Enter copies")});
  }
}

void tryTimestamp(const QString& q, const QDateTime& now, QVector<DevUtilResult>& out) {
  if(q.compare(QLatin1String("now"), Qt::CaseInsensitive) == 0 || q.compare(QLatin1String("epoch"), Qt::CaseInsensitive) == 0 ||
     q.compare(QLatin1String("ts"), Qt::CaseInsensitive) == 0) {
    const qint64 secs = now.toSecsSinceEpoch();
    const qint64 ms = now.toMSecsSinceEpoch();
    out.append({.kind = QStringLiteral("timestamp"),
                .title = QStringLiteral("Unix (s)"),
                .value = QString::number(secs),
                .subtitle = now.toUTC().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")) + QStringLiteral(" UTC")});
    out.append({.kind = QStringLiteral("timestamp"),
                .title = QStringLiteral("Unix (ms)"),
                .value = QString::number(ms),
                .subtitle = now.toLocalTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")) + QStringLiteral(" local")});
    return;
  }
  static const QRegularExpression rx(QStringLiteral("^(-?\\d{10}|-?\\d{13})$"));
  if(!rx.match(q).hasMatch()) {
    return;
  }
  bool ok = false;
  const qint64 raw = q.toLongLong(&ok);
  if(!ok) {
    return;
  }
  const bool isMs = q.size() >= 13;
  const QDateTime dtUtc =
      isMs ? QDateTime::fromMSecsSinceEpoch(raw, QTimeZone::utc()) : QDateTime::fromSecsSinceEpoch(raw, QTimeZone::utc());
  if(!dtUtc.isValid()) {
    return;
  }
  const QString localStr = dtUtc.toLocalTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss"));
  const QString utcStr = dtUtc.toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")) + QStringLiteral("Z");
  const QString delta = formatDelta(now.secsTo(dtUtc));
  out.append({.kind = QStringLiteral("timestamp"),
              .title = isMs ? QStringLiteral("Local (ms)") : QStringLiteral("Local time"),
              .value = localStr,
              .subtitle = delta});
  out.append({.kind = QStringLiteral("timestamp"),
              .title = QStringLiteral("UTC ISO"),
              .value = utcStr,
              .subtitle = isMs ? QStringLiteral("ms epoch") : QStringLiteral("s epoch")});
}

void tryJwt(const QString& q, const QDateTime& now, QVector<DevUtilResult>& out) {
  if(!q.startsWith(QLatin1String("eyJ"))) {
    return;
  }
  const QStringList parts = q.split(QLatin1Char('.'));
  if(parts.size() != 3) {
    return;
  }
  const QByteArray payloadBytes = decodeBase64Url(parts.at(1));
  QJsonParseError err{};
  const QJsonDocument doc = QJsonDocument::fromJson(payloadBytes, &err);
  if(err.error != QJsonParseError::NoError || !doc.isObject()) {
    return;
  }
  const QJsonObject payload = doc.object();
  const QString compact = QString::fromUtf8(doc.toJson(QJsonDocument::Compact));
  QStringList meta;
  if(payload.contains(QStringLiteral("sub"))) {
    meta << QStringLiteral("sub=%1").arg(payload.value(QStringLiteral("sub")).toVariant().toString());
  }
  if(payload.contains(QStringLiteral("iss"))) {
    meta << QStringLiteral("iss=%1").arg(payload.value(QStringLiteral("iss")).toVariant().toString());
  }
  QString expNote = QStringLiteral("no exp");
  if(payload.contains(QStringLiteral("exp"))) {
    const qint64 exp = static_cast<qint64>(payload.value(QStringLiteral("exp")).toDouble());
    const QDateTime expDt = QDateTime::fromSecsSinceEpoch(exp, QTimeZone::utc());
    const qint64 diff = now.secsTo(expDt);
    expNote = (diff < 0 ? QStringLiteral("EXPIRED ") : QStringLiteral("valid ")) + formatDelta(diff);
    out.append({.kind = QStringLiteral("jwt"),
                .title = QStringLiteral("JWT exp"),
                .value = expDt.toLocalTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss")),
                .subtitle = expNote});
  }
  out.prepend({.kind = QStringLiteral("jwt"),
               .title = QStringLiteral("JWT payload"),
               .value = compact,
               .subtitle = meta.isEmpty() ? expNote : meta.join(QStringLiteral(" · "))});
}

void tryBase64(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression encRx(QStringLiteral("^b64e?\\s+(.+)$"),
                                        QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
  static const QRegularExpression decRx(QStringLiteral("^b64(?:d|:)\\s*(\\S+)$"), QRegularExpression::CaseInsensitiveOption);
  if(const auto m = decRx.match(q); m.hasMatch()) {
    const QString raw = m.captured(1).trimmed();
    QString decoded;
    if(looksPrintableUtf8(decodeBase64Url(raw), &decoded)) {
      out.append({.kind = QStringLiteral("base64"),
                  .title = QStringLiteral("Base64 decode"),
                  .value = decoded,
                  .subtitle = QStringLiteral("%1 bytes").arg(decoded.toUtf8().size())});
    }
    return;
  }
  if(const auto m = encRx.match(q); m.hasMatch()) {
    const QString plain = m.captured(1);
    const QString enc = QString::fromLatin1(plain.toUtf8().toBase64());
    out.append({.kind = QStringLiteral("base64"),
                .title = QStringLiteral("Base64 encode"),
                .value = enc,
                .subtitle = QStringLiteral("%1 chars").arg(enc.size())});
    return;
  }
  static const QRegularExpression autoB64Rx(QStringLiteral("^[A-Za-z0-9+/]{6,}={1,2}$"));
  if(q.size() >= 8 && (q.size() % 4) == 0 && autoB64Rx.match(q).hasMatch()) {
    const QByteArray bytes = QByteArray::fromBase64(q.toLatin1());
    QString decoded;
    if(looksPrintableUtf8(bytes, &decoded)) {
      out.append({.kind = QStringLiteral("base64"),
                  .title = QStringLiteral("Base64 decode"),
                  .value = decoded,
                  .subtitle = QStringLiteral("auto-detected")});
    }
  }
}

void tryRadix(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression hexInRx(QStringLiteral("^0x([0-9a-fA-F]+)$"));
  static const QRegularExpression binInRx(QStringLiteral("^0b([01]+)$"));
  static const QRegularExpression hexCmdRx(QStringLiteral("^hex\\s+(\\d+)$"), QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression binCmdRx(QStringLiteral("^bin\\s+(\\d+)$"), QRegularExpression::CaseInsensitiveOption);
  bool ok = false;
  if(const auto m = hexInRx.match(q); m.hasMatch()) {
    const qulonglong v = m.captured(1).toULongLong(&ok, 16);
    if(ok) {
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Decimal"),
                  .value = QString::number(v),
                  .subtitle = QStringLiteral("from %1").arg(q)});
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Binary"),
                  .value = QStringLiteral("0b") + QString::number(v, 2),
                  .subtitle = QStringLiteral("base 2")});
    }
    return;
  }
  if(const auto m = binInRx.match(q); m.hasMatch()) {
    const qulonglong v = m.captured(1).toULongLong(&ok, 2);
    if(ok) {
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Decimal"),
                  .value = QString::number(v),
                  .subtitle = QStringLiteral("from %1").arg(q)});
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Hex"),
                  .value = QStringLiteral("0x") + QString::number(v, 16).toUpper(),
                  .subtitle = QStringLiteral("base 16")});
    }
    return;
  }
  if(const auto m = hexCmdRx.match(q); m.hasMatch()) {
    const qulonglong v = m.captured(1).toULongLong(&ok, 10);
    if(ok) {
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Hex"),
                  .value = QStringLiteral("0x") + QString::number(v, 16).toUpper(),
                  .subtitle = QStringLiteral("dec %1").arg(v)});
    }
    return;
  }
  if(const auto m = binCmdRx.match(q); m.hasMatch()) {
    const qulonglong v = m.captured(1).toULongLong(&ok, 10);
    if(ok) {
      out.append({.kind = QStringLiteral("radix"),
                  .title = QStringLiteral("Binary"),
                  .value = QStringLiteral("0b") + QString::number(v, 2),
                  .subtitle = QStringLiteral("dec %1").arg(v)});
    }
  }
}

void tryDiff(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression timeDiffRx(QStringLiteral("^(\\d{1,2}:\\d{2}(?::\\d{2})?)\\s*-\\s*(\\d{1,2}:\\d{2}(?::\\d{2})?)$"));
  if(const auto m = timeDiffRx.match(q); m.hasMatch()) {
    const auto parseT = [](const QString& s) {
      return QTime::fromString(s, s.count(QLatin1Char(':')) == 2 ? QStringLiteral("H:mm:ss") : QStringLiteral("H:mm"));
    };
    const QTime a = parseT(m.captured(1));
    const QTime b = parseT(m.captured(2));
    if(a.isValid() && b.isValid()) {
      const qint64 secs = b.secsTo(a);
      out.append({.kind = QStringLiteral("diff"),
                  .title = QStringLiteral("Time diff"),
                  .value = formatDurationSecs(secs),
                  .subtitle = QStringLiteral("%1 s").arg(secs)});
    }
    return;
  }
  static const QRegularExpression dateDiffRx(QStringLiteral("^(\\d{4}-\\d{2}-\\d{2})\\s*-\\s*(\\d{4}-\\d{2}-\\d{2})$"));
  if(const auto m = dateDiffRx.match(q); m.hasMatch()) {
    const QDate a = QDate::fromString(m.captured(1), Qt::ISODate);
    const QDate b = QDate::fromString(m.captured(2), Qt::ISODate);
    if(a.isValid() && b.isValid()) {
      const qint64 days = b.daysTo(a);
      out.append({.kind = QStringLiteral("diff"),
                  .title = QStringLiteral("Date diff"),
                  .value = QStringLiteral("%1d").arg(days),
                  .subtitle = QStringLiteral("%1 h").arg(days * 24)});
    }
  }
}

void tryBytes(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression rx(QStringLiteral("^(\\d+(?:\\.\\d+)?)\\s*(B|KB|MB|GB|TB|KiB|MiB|GiB|TiB)$"),
                                     QRegularExpression::CaseInsensitiveOption);
  const auto m = rx.match(q);
  if(!m.hasMatch()) {
    return;
  }
  const double n = m.captured(1).toDouble();
  const QString unit = m.captured(2).toLower();
  double mult = 1.0;
  if(unit == QLatin1String("kb")) {
    mult = 1e3;
  } else if(unit == QLatin1String("mb")) {
    mult = 1e6;
  } else if(unit == QLatin1String("gb")) {
    mult = 1e9;
  } else if(unit == QLatin1String("tb")) {
    mult = 1e12;
  } else if(unit == QLatin1String("kib")) {
    mult = 1024.0;
  } else if(unit == QLatin1String("mib")) {
    mult = 1024.0 * 1024.0;
  } else if(unit == QLatin1String("gib")) {
    mult = 1024.0 * 1024.0 * 1024.0;
  } else if(unit == QLatin1String("tib")) {
    mult = 1024.0 * 1024.0 * 1024.0 * 1024.0;
  }
  const double bytes = n * mult;
  const QString mib = QString::number(bytes / (1024.0 * 1024.0), 'f', 2) + QStringLiteral(" MiB");
  const QString mb = QString::number(bytes / 1e6, 'f', 2) + QStringLiteral(" MB");
  const QString raw = QString::number(static_cast<qlonglong>(std::llround(bytes))) + QStringLiteral(" B");
  out.append(
      {.kind = QStringLiteral("bytes"), .title = QStringLiteral("Bytes"), .value = raw, .subtitle = mib + QStringLiteral(" · ") + mb});
  out.append({.kind = QStringLiteral("bytes"),
              .title = QStringLiteral("Size (IEC)"),
              .value = mib,
              .subtitle = QString::number(bytes / 1024.0, 'f', 1) + QStringLiteral(" KiB")});
}

void tryUrl(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression encRx(QStringLiteral("^url\\s+(.+)$"), QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression decRx(QStringLiteral("^urld\\s+(.+)$"), QRegularExpression::CaseInsensitiveOption);
  if(const auto m = decRx.match(q); m.hasMatch()) {
    const QString decoded = QUrl::fromPercentEncoding(m.captured(1).toUtf8());
    out.append(
        {.kind = QStringLiteral("url"), .title = QStringLiteral("URL decode"), .value = decoded, .subtitle = QStringLiteral("decoded")});
    return;
  }
  if(const auto m = encRx.match(q); m.hasMatch()) {
    const QString encoded = QString::fromUtf8(QUrl::toPercentEncoding(m.captured(1)));
    out.append(
        {.kind = QStringLiteral("url"), .title = QStringLiteral("URL encode"), .value = encoded, .subtitle = QStringLiteral("encoded")});
    return;
  }
  static const QRegularExpression pctRx(QStringLiteral("%[0-9A-Fa-f]{2}"));
  if(pctRx.match(q).hasMatch() && !q.contains(QLatin1Char(' '))) {
    const QString decoded = QUrl::fromPercentEncoding(q.toUtf8());
    if(decoded != q) {
      out.append({.kind = QStringLiteral("url"),
                  .title = QStringLiteral("URL decode"),
                  .value = decoded,
                  .subtitle = QStringLiteral("auto-detected")});
    }
  }
}

class MathParser {
 public:
  explicit MathParser(QString s) : m_s(std::move(s)) {
  }

  std::optional<double> parse(bool* sawOp) {
    m_pos = 0;
    m_sawOp = false;
    const auto v = parseExpr();
    skipWs();
    if(!v || m_pos != m_s.size() || !std::isfinite(*v)) {
      return std::nullopt;
    }
    if(sawOp != nullptr) {
      *sawOp = m_sawOp;
    }
    return v;
  }

 private:
  void skipWs() {
    while(m_pos < m_s.size() && m_s.at(m_pos).isSpace()) {
      ++m_pos;
    }
  }

  std::optional<double> parseExpr() {
    auto left = parseTerm();
    if(!left) {
      return std::nullopt;
    }
    while(true) {
      skipWs();
      if(m_pos >= m_s.size()) {
        break;
      }
      const QChar op = m_s.at(m_pos);
      if(op != QLatin1Char('+') && op != QLatin1Char('-')) {
        break;
      }
      ++m_pos;
      m_sawOp = true;
      const auto right = parseTerm();
      if(!right) {
        return std::nullopt;
      }
      left = (op == QLatin1Char('+')) ? (*left + *right) : (*left - *right);
    }
    return left;
  }

  std::optional<double> parseTerm() {
    auto left = parseFactor();
    if(!left) {
      return std::nullopt;
    }
    while(true) {
      skipWs();
      if(m_pos >= m_s.size()) {
        break;
      }
      const QChar op = m_s.at(m_pos);
      if(op != QLatin1Char('*') && op != QLatin1Char('/')) {
        break;
      }
      ++m_pos;
      m_sawOp = true;
      const auto right = parseFactor();
      if(!right) {
        return std::nullopt;
      }
      if(op == QLatin1Char('/')) {
        if(std::abs(*right) < 1e-18) {
          return std::nullopt;
        }
        left = *left / *right;
      } else {
        left = *left * *right;
      }
    }
    return left;
  }

  std::optional<double> parseFactor() {
    skipWs();
    if(m_pos >= m_s.size()) {
      return std::nullopt;
    }
    if(m_s.at(m_pos) == QLatin1Char('-')) {
      ++m_pos;
      const auto v = parseFactor();
      return v ? std::optional<double>(-*v) : std::nullopt;
    }
    if(m_s.at(m_pos) == QLatin1Char('(')) {
      ++m_pos;
      const auto v = parseExpr();
      skipWs();
      if(!v || m_pos >= m_s.size() || m_s.at(m_pos) != QLatin1Char(')')) {
        return std::nullopt;
      }
      ++m_pos;
      return v;
    }
    const qsizetype start = m_pos;
    bool dot = false;
    while(m_pos < m_s.size()) {
      const QChar ch = m_s.at(m_pos);
      if(ch.isDigit()) {
        ++m_pos;
      } else if(ch == QLatin1Char('.') && !dot) {
        dot = true;
        ++m_pos;
      } else {
        break;
      }
    }
    if(m_pos == start) {
      return std::nullopt;
    }
    bool ok = false;
    const double val = m_s.mid(start, m_pos - start).toDouble(&ok);
    return ok ? std::optional<double>(val) : std::nullopt;
  }

  QString m_s;
  qsizetype m_pos = 0;
  bool m_sawOp = false;
};

void tryMath(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression allowed(QStringLiteral("^[0-9+\\-*/().\\s]+$"));
  if(!allowed.match(q).hasMatch()) {
    return;
  }
  bool sawOp = false;
  MathParser parser(q);
  const auto val = parser.parse(&sawOp);
  if(!val || !sawOp) {
    return;
  }
  QString formatted = QString::number(*val, 'g', 12);
  out.append({.kind = QStringLiteral("math"), .title = QStringLiteral("Result"), .value = formatted, .subtitle = q});
}

}  // namespace

QVector<DevUtilResult> evaluate(const QString& rawInput, const QDateTime& now) {
  const QString q = rawInput.trimmed();
  if(q.isEmpty()) {
    return {};
  }
  QVector<DevUtilResult> out;
  const QDateTime tsNow = now.isValid() ? now : QDateTime::currentDateTime();
  tryUuid(q, out);
  tryTimestamp(q, tsNow, out);
  tryJwt(q, tsNow, out);
  tryBase64(q, out);
  tryRadix(q, out);
  tryDiff(q, out);
  tryBytes(q, out);
  tryUrl(q, out);
  if(out.isEmpty()) {
    tryMath(q, out);
  }
  return out;
}

}  // namespace heap::devtools
