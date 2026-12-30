#include "devtools/DevUtils.h"

#include <QDate>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QScopedValueRollback>
#include <QTime>
#include <QTimeZone>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <optional>
#include <utility>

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
  const auto decoded = QByteArray::fromBase64Encoding(seg.toLatin1(), QByteArray::AbortOnBase64DecodingErrors);
  if(!decoded || decoded.decoded.toBase64() != seg.toLatin1()) {
    return {};
  }
  return decoded.decoded;
}

void tryUuid(const QString& q, QVector<DevUtilResult>& out) {
  if(q.compare(QLatin1String("uuid"), Qt::CaseInsensitive) == 0) {
    const QString id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    out.append(
        {.kind = QStringLiteral("uuid"), .title = QStringLiteral("UUID v4"), .value = id, .subtitle = QStringLiteral("Enter copies")});
  }
}

void failure(QVector<DevUtilResult>& out, const QString& reason) {
  out.append({.kind = QStringLiteral("error"), .title = QStringLiteral("devtools.error.") + reason, .value = {}, .subtitle = {}});
}

QString unixSeconds(qint64 ms) {
  if(ms % 1000 == 0) {
    return QString::number(ms / 1000);
  }
  return (ms < 0 ? QStringLiteral("-") : QString()) + QString::number(std::abs(ms / 1000)) + QLatin1Char('.') +
         QString::number(std::abs(ms % 1000)).rightJustified(3, QLatin1Char('0'));
}

// A named UTC zone is formatted as +00:00 on some Qt builds. Normalize
// the representation of UTC, keeping the local offset on the other row.
QString isoUtc(const QDateTime& value, Qt::DateFormat format) {
  QString text = value.toUTC().toString(format);
  if(text.endsWith(QLatin1String("+00:00"))) {
    text.chop(6);
    text.append(QLatin1Char('Z'));
  }
  return text;
}

void tryTimestamp(const QString& q, const QDateTime& now, QVector<DevUtilResult>& out) {
  const auto unixTime = [&](const QDateTime& stamp) {
    const qint64 ms = stamp.toMSecsSinceEpoch();
    const auto format = ms % 1000 == 0 ? Qt::ISODate : Qt::ISODateWithMs;
    const auto local = stamp.toLocalTime();
    out.append({.kind = QStringLiteral("timestamp"),
                .title = QStringLiteral("Unix (s)"),
                .value = unixSeconds(ms),
                .subtitle = isoUtc(stamp, format)});
    out.append({.kind = QStringLiteral("timestamp"),
                .title = QStringLiteral("Unix (ms)"),
                .value = QString::number(ms),
                .subtitle = local.toOffsetFromUtc(local.offsetFromUtc()).toString(format)});
  };
  if(q.compare("now", Qt::CaseInsensitive) == 0 || q.compare("epoch", Qt::CaseInsensitive) == 0 ||
     q.compare("ts", Qt::CaseInsensitive) == 0) {
    unixTime(now);
    return;
  }
  static const QRegularExpression date(
      QStringLiteral(R"(^(?:ts\s+)?(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2}(?::\d{2}(?:\.\d{1,3})?)?)(Z|[+-]\d{2}:\d{2})?)?$)"),
      QRegularExpression::CaseInsensitiveOption);
  if(const auto match = date.match(q); match.hasMatch()) {
    const auto day = QDate::fromString(match.captured(1), Qt::ISODate);
    const auto dt =
        match.captured(2).isEmpty()
            ? day.startOfDay()
            : QDateTime::fromString(match.captured(1) + "T" + match.captured(2) + match.captured(3).toUpper(), Qt::ISODateWithMs);
    if(!day.isValid() || !dt.isValid() || dt.date() != day) {
      failure(out, "date");
    } else {
      unixTime(dt);
    }
    return;
  }
  static const QRegularExpression epoch(QStringLiteral(R"(^(?:(ts|epoch)\s+)?(-?)(\d{1,15})(?:[.,](\d{1,3}))?\s*(ms|s)?$)"),
                                        QRegularExpression::CaseInsensitiveOption);
  const auto match = epoch.match(q);
  if(!match.hasMatch()) {
    return;
  }
  const auto number = match.captured(3);
  const auto fraction = match.captured(4);
  const auto unit = match.captured(5).toLower();
  if(match.captured(1).isEmpty() && unit.isEmpty() && number.size() != 10 && number.size() != 13 && q != "0") {
    return;
  }
  const bool ms = unit.isEmpty() ? number.size() == 13 : unit == "ms";
  const auto raw = number.toLongLong();
  if((ms && !fraction.isEmpty()) || (!ms && raw > 253402300799LL) || (ms && raw > 253402300799999LL)) {
    failure(out, "date");
    return;
  }
  const auto value = ms ? raw : raw * 1000 + fraction.leftJustified(3, '0').toInt();
  const auto utc = QDateTime::fromMSecsSinceEpoch(match.captured(2).isEmpty() ? value : -value, QTimeZone::utc());
  if(!utc.isValid() || utc.date().year() < 1 || utc.date().year() > 9999) {
    failure(out, "date");
    return;
  }
  const auto local = utc.toLocalTime();
  const auto format = ms || !fraction.isEmpty() ? Qt::ISODateWithMs : Qt::ISODate;
  out.append({.kind = QStringLiteral("timestamp"),
              .title = QStringLiteral("Local time"),
              .value = local.toOffsetFromUtc(local.offsetFromUtc()).toString(format),
              .subtitle = local.timeZoneAbbreviation()});
  out.append({.kind = QStringLiteral("timestamp"),
              .title = QStringLiteral("UTC ISO"),
              .value = isoUtc(utc, format),
              .subtitle = ms ? QStringLiteral("ms epoch") : QStringLiteral("s epoch")});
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
    const auto expiry = payload.value(QStringLiteral("exp"));
    if(!expiry.isDouble() || expiry.toDouble() < -62135596800. || expiry.toDouble() > 253402300799.) {
      failure(out, "date");
      return;
    }
    const auto exp = static_cast<qint64>(expiry.toDouble());
    const QDateTime expDt = QDateTime::fromSecsSinceEpoch(exp, QTimeZone::utc());
    const qint64 diff = now.secsTo(expDt);
    expNote = (expDt <= now ? QStringLiteral("EXPIRED ") : QStringLiteral("expires ")) + formatDelta(diff);
    out.append(
        {.kind = QStringLiteral("jwt"), .title = QStringLiteral("JWT exp"), .value = expDt.toString(Qt::ISODate), .subtitle = expNote});
  }
  out.prepend({.kind = QStringLiteral("jwt"),
               .title = QStringLiteral("JWT payload (unverified)"),
               .value = compact,
               .subtitle = meta.isEmpty() ? expNote : meta.join(QStringLiteral(" · "))});
}

void tryBase64(const QString& q, const QString& input, QVector<DevUtilResult>& out) {
  // For explicit text commands only the first separator belongs to the command.
  // Leading/trailing spaces and newlines after it are part of the payload.
  static const QRegularExpression encRx(QStringLiteral(R"(^\s*b64e?\s(.+)\z)"),
                                        QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
  static const QRegularExpression decRx(QStringLiteral("^b64(?:d|:)\\s*(\\S+)$"), QRegularExpression::CaseInsensitiveOption);
  if(const auto m = decRx.match(q); m.hasMatch()) {
    const QString raw = m.captured(1).trimmed();
    QString decoded;
    const auto binary = decodeBase64Url(raw);
    if(looksPrintableUtf8(binary, &decoded)) {
      out.append({.kind = QStringLiteral("base64"),
                  .title = QStringLiteral("Base64 decode"),
                  .value = decoded,
                  .subtitle = QStringLiteral("%1 bytes").arg(decoded.toUtf8().size())});
    } else {
      failure(out, binary.isEmpty() ? "base64" : "binary");
    }
    return;
  }
  if(const auto m = encRx.match(input); m.hasMatch()) {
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
    const QByteArray bytes = decodeBase64Url(q);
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
      if(secs < 0) {
        out.append({.kind = QStringLiteral("diff"),
                    .title = QStringLiteral("Across midnight"),
                    .value = formatDurationSecs(secs + 86400),
                    .subtitle = QStringLiteral("%1 s").arg(secs + 86400)});
      }
    } else {
      failure(out, "time");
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
    } else {
      failure(out, "date");
    }
  }
}

void tryBytes(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression rx(QStringLiteral("^(\\d+(?:[.,]\\d+)?)\\s*(B|bytes?|байт(?:а|ов)?|KB|MB|GB|TB|KiB|MiB|GiB|TiB)$"),
                                     QRegularExpression::CaseInsensitiveOption);
  const auto m = rx.match(q);
  if(!m.hasMatch()) {
    return;
  }
  bool ok = false;
  const double n = m.captured(1).replace(QLatin1Char(','), QLatin1Char('.')).toDouble(&ok);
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
  if(!ok || !std::isfinite(bytes) || bytes > 9007199254740991.) {
    failure(out, "bytes");
    return;
  }
  const auto scaled = [bytes](double factor, const QStringList& units) {
    int i = 0;
    double display = bytes;
    while(i + 1 < units.size() && display >= factor) {
      display /= factor;
      ++i;
    }
    if(i == 0 && units.size() > 1) {
      i = 1;
      display /= factor;
    }
    const auto value = display >= 0.1 ? QString::number(display, 'f', 2) : QString::number(display, 'g', 6);
    return value + QLatin1Char(' ') + units.at(i);
  };
  const auto iec = scaled(1024, {"B", "KiB", "MiB", "GiB", "TiB", "PiB"});
  const auto si = scaled(1000, {"B", "kB", "MB", "GB", "TB", "PB"});
  const auto raw = (std::abs(bytes - std::round(bytes)) < 0.0000001 ? QString::number(qRound64(bytes)) : QString::number(bytes, 'g', 15)) +
                   QStringLiteral(" B");
  out.append(
      {.kind = QStringLiteral("bytes"), .title = QStringLiteral("Bytes"), .value = raw, .subtitle = iec + QStringLiteral(" · ") + si});
  out.append({.kind = QStringLiteral("bytes"), .title = QStringLiteral("Size (IEC)"), .value = iec, .subtitle = QStringLiteral("× 1024")});
  out.append({.kind = QStringLiteral("bytes"), .title = QStringLiteral("Size (SI)"), .value = si, .subtitle = QStringLiteral("× 1000")});
}

void tryUrl(const QString& q, const QString& input, QVector<DevUtilResult>& out) {
  static const QRegularExpression command(QStringLiteral(R"(^\s*(url|form)(d?)\s(.+)\z)"),
                                          QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
  static const QRegularExpression pct(QStringLiteral("%[0-9A-Fa-f]{2}"));
  static const QRegularExpression broken(QStringLiteral("%(?![0-9A-Fa-f]{2})"));
  const auto m = command.match(input);
  if(!m.hasMatch() && (q.contains(' ') || !pct.match(q).hasMatch() || q.at(0).isDigit())) {
    return;
  }
  const bool form = m.captured(1).compare("form", Qt::CaseInsensitive) == 0;
  auto source = m.hasMatch() ? m.captured(3) : q;
  if(m.hasMatch() && m.captured(2).isEmpty()) {
    auto encoded = QString::fromLatin1(QUrl::toPercentEncoding(source));
    if(form) {
      encoded.replace("%20", "+");
    }
    out.append({.kind = QStringLiteral("url"),
                .title = form ? QStringLiteral("Form encode") : QStringLiteral("URL encode"),
                .value = encoded,
                .subtitle = QStringLiteral("UTF-8")});
    return;
  }
  if(form) {
    source.replace('+', ' ');
  }
  QString plain;
  if(broken.match(source).hasMatch() || !looksPrintableUtf8(QByteArray::fromPercentEncoding(source.toUtf8()), &plain)) {
    if(m.hasMatch()) {
      failure(out, "url");
    }
    return;
  }
  out.append({.kind = QStringLiteral("url"),
              .title = form ? QStringLiteral("Form decode") : QStringLiteral("URL decode"),
              .value = plain,
              .subtitle = QStringLiteral("UTF-8")});
}

// A timestamp in nanoseconds already exceeds a double's exact integer range.
// Keep a signed fraction until display, including across /, % and parentheses.
// Decimal digits keep this portable to MSVC without a wide-integer dependency.
// Bound every operand, including intermediate results, for live evaluation.
constexpr qsizetype kMathDigits = 384;
using Digits = QByteArray;

void trimZeros(Digits& value) {
  qsizetype start = 0;
  while(start + 1 < value.size() && value.at(start) == '0') {
    ++start;
  }
  value.remove(0, start);
}

bool lessThan(const Digits& a, const Digits& b) {
  return a.size() == b.size() ? a < b : a.size() < b.size();
}

// For a subtraction the caller has put the greater magnitude first.
Digits combine(const Digits& a, const Digits& b, bool subtract) {
  Digits result(std::max(a.size(), b.size()) + 1, '0');
  int carry = 0;
  for(qsizetype i = 1; i < result.size(); ++i) {
    const int x = i <= a.size() ? a.at(a.size() - i) - '0' : 0;
    const int y = i <= b.size() ? b.at(b.size() - i) - '0' : 0;
    const int sum = x + (subtract ? -y : y) + carry;
    result[result.size() - i] = static_cast<char>('0' + (sum + 10) % 10);
    carry = sum < 0 ? -1 : sum / 10;
  }
  result[0] = static_cast<char>('0' + carry);
  trimZeros(result);
  return result;
}

Digits product(const Digits& a, const Digits& b) {
  if(a == "1" || b == "0") {
    return b;
  }
  if(b == "1" || a == "0") {
    return a;
  }
  Digits result(a.size() + b.size(), '0');
  for(qsizetype i = a.size(); i-- > 0;) {
    int carry = 0;
    for(qsizetype j = b.size(); j-- > 0;) {
      const auto pos = i + j + 1;
      const int total = (a.at(i) - '0') * (b.at(j) - '0') + (result.at(pos) - '0') + carry;
      result[pos] = static_cast<char>('0' + total % 10);
      carry = total / 10;
    }
    result[i] = static_cast<char>('0' + carry);
  }
  trimZeros(result);
  return result;
}

// One long-division step. Remainder was below divisor, so at most 9
// subtractions are needed, regardless of the size of the input numbers.
char divideDigit(Digits& remainder, const Digits& divisor, char digit) {
  if(remainder == "0") {
    remainder.clear();
  }
  remainder.append(digit);
  char result = '0';
  while(!lessThan(remainder, divisor)) {
    remainder = combine(remainder, divisor, true);
    ++result;
  }
  return result;
}

struct MathValue {
  Digits numerator;
  Digits denominator{"1"};
  bool negative = false;

  bool apply(QChar op, const MathValue& right) {
    if(op == '*' || op == '/') {
      if(op == '/' && right.numerator == "0") {
        return false;
      }
      numerator = product(numerator, op == '*' ? right.numerator : right.denominator);
      denominator = product(denominator, op == '*' ? right.denominator : right.numerator);
      negative = negative != right.negative;
    } else {
      Digits other = right.numerator;
      if(denominator != right.denominator) {
        numerator = product(numerator, right.denominator);
        other = product(other, denominator);
        denominator = product(denominator, right.denominator);
      }
      if(op == '%') {
        if(other == "0") {
          return false;
        }
        Digits remainder("0");
        for(const char digit : std::as_const(numerator)) {
          divideDigit(remainder, other, digit);
        }
        numerator = remainder;
      } else {
        const bool subtract = negative != (right.negative != (op == '-'));
        if(subtract && lessThan(numerator, other)) {
          numerator.swap(other);
          negative = !negative;
        }
        numerator = combine(numerator, other, subtract);
      }
    }
    if(numerator == "0") {
      negative = false;
      denominator = "1";
    } else if(numerator == denominator) {
      numerator = denominator = "1";
    } else {
      while(numerator.endsWith('0') && denominator.endsWith('0')) {
        numerator.chop(1);
        denominator.chop(1);
      }
    }
    return true;
  }

  QString formatted(bool& approximate) const {
    const auto sign = negative && numerator != "0" ? QStringLiteral("-") : QString();
    if(denominator == "1") {
      return sign + QString::fromLatin1(numerator);
    }
    Digits whole;
    Digits fraction;
    Digits remainder("0");
    for(const char digit : numerator) {
      whole.append(divideDigit(remainder, denominator, digit));
    }
    trimZeros(whole);
    // A terminating decimal has at most log2(denominator) fractional
    // digits. Beyond that point it repeats. Round only for display.
    const auto limit = denominator.size() * 4 + 16;
    while(remainder != "0" && fraction.size() < limit) {
      fraction.append(divideDigit(remainder, denominator, '0'));
    }
    if(remainder != "0") {
      approximate = true;
      qsizetype keep = 12;
      while(keep + 1 < fraction.size() && fraction.at(keep - 12) == '0') {
        ++keep;
      }
      const bool up = fraction.at(keep) >= '5';
      fraction.truncate(keep);
      if(up) {
        fraction = combine(fraction, "1", false).rightJustified(keep, '0');
        if(fraction.size() > keep) {
          whole = combine(whole, "1", false);
          fraction.clear();
        }
      }
      while(fraction.endsWith('0')) {
        fraction.chop(1);
      }
    }
    return sign + QString::fromLatin1(fraction.isEmpty() ? whole : whole + '.' + fraction);
  }
};

class MathParser {
 public:
  explicit MathParser(QString s) : m_s(std::move(s)) {
  }

  bool overflow() const {
    return m_overflow;
  }

  std::optional<MathValue> parse(bool* sawOp) {
    m_pos = 0;
    m_sawOp = false;
    const auto v = parseExpr();
    skipWs();
    if(!v || m_pos != m_s.size()) {
      return std::nullopt;
    }
    if(sawOp != nullptr) {
      *sawOp = m_sawOp;
    }
    return v;
  }

 private:
  bool withinLimit(const MathValue& v) {
    m_overflow = v.numerator.size() > kMathDigits || v.denominator.size() > kMathDigits;
    return !m_overflow;
  }

  void skipWs() {
    while(m_pos < m_s.size() && m_s.at(m_pos).isSpace()) {
      ++m_pos;
    }
  }

  std::optional<MathValue> parseExpr() {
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
      if(!right || !left->apply(op, *right) || !withinLimit(*left)) {
        return std::nullopt;
      }
    }
    return left;
  }

  std::optional<MathValue> parseTerm() {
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
      if(op == QLatin1Char('%')) {
        ++m_pos;
        m_sawOp = true;
        skipWs();
        if(m_pos < m_s.size() && (m_s.at(m_pos).isDigit() || m_s.at(m_pos) == '(')) {
          const auto divisor = parseFactor();
          if(!divisor || !left->apply(op, *divisor)) {
            return std::nullopt;
          }
        } else if(!left->apply('/', MathValue{"100"})) {
          return std::nullopt;
        }
        if(!withinLimit(*left)) {
          return std::nullopt;
        }
        continue;
      }
      if(op != QLatin1Char('*') && op != QLatin1Char('/')) {
        break;
      }
      ++m_pos;
      m_sawOp = true;
      const auto right = parseFactor();
      if(!right || !left->apply(op, *right) || !withinLimit(*left)) {
        return std::nullopt;
      }
    }
    return left;
  }

  std::optional<MathValue> parseFactor() {
    if(m_depth >= 64) {
      return std::nullopt;
    }
    const QScopedValueRollback<int> restore(m_depth, m_depth + 1);
    skipWs();
    if(m_pos >= m_s.size()) {
      return std::nullopt;
    }
    if(m_s.at(m_pos) == QLatin1Char('-')) {
      ++m_pos;
      auto v = parseFactor();
      if(v && v->numerator != "0") {
        v->negative = !v->negative;
      }
      return v;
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
    if(m_s.at(m_pos) == '0' && m_pos + 1 < m_s.size()) {
      const auto radix = m_s.at(m_pos + 1).toLower();
      if(radix == 'x' || radix == 'b') {
        m_pos += 2;
        const auto start = m_pos;
        while(m_pos < m_s.size() && m_s.at(m_pos).isLetterOrNumber()) {
          ++m_pos;
        }
        bool ok = false;
        const auto value = m_s.mid(start, m_pos - start).toULongLong(&ok, radix == 'x' ? 16 : 2);
        if(!ok) {
          return std::nullopt;
        }
        return MathValue{Digits::number(value)};
      }
    }
    const qsizetype start = m_pos;
    qsizetype dot = -1;
    while(m_pos < m_s.size()) {
      const QChar ch = m_s.at(m_pos);
      if(ch >= '0' && ch <= '9') {
        ++m_pos;
      } else if(ch == QLatin1Char('.') && dot < 0) {
        dot = m_pos;
        ++m_pos;
      } else {
        break;
      }
    }
    if(m_pos == start) {
      return std::nullopt;
    }
    MathValue value{m_s.mid(start, m_pos - start).toLatin1()};
    if(dot >= 0) {
      value.numerator.remove(dot - start, 1);
      value.denominator.append(Digits(m_pos - dot - 1, '0'));
    }
    if(value.numerator.isEmpty() || !withinLimit(value)) {
      return std::nullopt;
    }
    trimZeros(value.numerator);
    return value;
  }

  QString m_s;
  qsizetype m_pos = 0;
  int m_depth = 0;
  bool m_sawOp = false;
  bool m_overflow = false;
};

void tryMath(const QString& q, QVector<DevUtilResult>& out) {
  static const QRegularExpression allowed(QStringLiteral(R"(^[0-9a-fA-FxX+\-*/().,%\s]+$)"));
  static const QRegularExpression operation(QStringLiteral(R"(\d\s*[-+*/%])"));
  static const QRegularExpression date(QStringLiteral(R"(^\d{4}-\d{2}-\d{2})"));
  if(!operation.match(q).hasMatch() && !q.startsWith('(') && !q.startsWith("0x") && !q.startsWith("0b")) {
    return;
  }
  if(date.match(q).hasMatch()) {
    failure(out, "date");
    return;
  }
  if(!allowed.match(q).hasMatch()) {
    return;
  }
  bool sawOp = false;
  MathParser parser(QString(q).replace(',', '.'));
  const auto val = parser.parse(&sawOp);
  if(!val) {
    failure(out, parser.overflow() ? "mathSize" : "math");
    return;
  }
  if(!sawOp) {
    return;
  }
  bool approximate = false;
  const auto formatted = val->formatted(approximate);
  out.append({.kind = QStringLiteral("math"),
              .title = QStringLiteral("Result"),
              .value = formatted,
              .subtitle = approximate ? QStringLiteral("≈") : QString()});
}

}  // namespace

QVector<DevUtilResult> evaluate(const QString& rawInput, const QDateTime& now) {
  const QString q = rawInput.trimmed();
  if(q.isEmpty()) {
    return {};
  }
  QVector<DevUtilResult> out;
  if(rawInput.size() > 65536) {
    failure(out, "long");
    return out;
  }
  const QDateTime tsNow = now.isValid() ? now : QDateTime::currentDateTime();
  tryUuid(q, out);
  tryTimestamp(q, tsNow, out);
  tryJwt(q, tsNow, out);
  if(out.isEmpty()) {
    tryBase64(q, rawInput, out);
  }
  tryRadix(q, out);
  tryDiff(q, out);
  tryBytes(q, out);
  if(out.isEmpty()) {
    tryUrl(q, rawInput, out);
  }
  if(out.isEmpty()) {
    tryMath(q, out);
  }
  return out;
}

}  // namespace heap::devtools
