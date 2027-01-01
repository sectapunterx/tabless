#include "diag/IssueReport.h"

#include <QDir>
#include <QRegularExpression>
#include <QStringList>
#include <QtGlobal>

namespace heap::diag {

QString platformFamily() {
#if defined(Q_OS_WIN)
  return QStringLiteral("Windows");
#elif defined(Q_OS_MACOS)
  return QStringLiteral("macOS");
#elif defined(Q_OS_LINUX)
  return QStringLiteral("Linux");
#else
  return QStringLiteral("Other");
#endif
}

QString scrubPersonalPaths(const QString& text, const QString& homePath, const QString& userName) {
  QString out = text;
  QString home = QDir::fromNativeSeparators(homePath);
  while(home.endsWith(QChar('/'))) {
    home.chop(1);
  }
  if(home.size() > 1) {
    // Both spellings of the same folder: C:/Users/x and C:\Users\x.
    const QString native = QString(home).replace(QChar('/'), QChar('\\'));
    out.replace(home, QStringLiteral("~"), Qt::CaseInsensitive);
    out.replace(native, QStringLiteral("~"), Qt::CaseInsensitive);
  }
  if(userName.size() >= 3) {
    const QRegularExpression word(QStringLiteral("(?<![\\w.])") + QRegularExpression::escape(userName) + QStringLiteral("(?![\\w])"),
                                  QRegularExpression::CaseInsensitiveOption | QRegularExpression::UseUnicodePropertiesOption);
    out.replace(word, QStringLiteral("<user>"));
  }
  return out;
}

QString scrubDiagnostics(const QString& text, const QString& homePath, const QString& userName) {
  QString out = scrubPersonalPaths(text, homePath, userName);
  // A corporate error can contain signed links, authorization headers and
  // mailbox names. The preview remains editable for other sensitive text.
  static const QRegularExpression header(
      QStringLiteral(R"(\b(?:authorization|proxy-authorization|cookie|set-cookie|private-token|x-api-key)\s*:[^\r\n]*)"),
      QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression credential(
      QStringLiteral(
          R"(\b(?:access_token|refresh_token|password|passwd|token|secret|api[_-]?key)\b["']?\s*[:=]\s*(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s,;]+))"),
      QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression url(QStringLiteral(R"(\b(?:https?|ssh|ftp|file)://[^\s<>"']+)"),
                                      QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression mail(QStringLiteral(R"([\w.+-]+@[\w.-]+)"));
  out.replace(header, QStringLiteral("<private>"));
  out.replace(url, QStringLiteral("<url>"));
  out.replace(credential, QStringLiteral("<private>"));
  out.replace(mail, QStringLiteral("<email>"));
  return out;
}

QUrl issueDraftUrl(const QString& body) {
  // Encode '+' and '%' literally too. QUrlQuery permits a literal '+',
  // which a form decoder reads as space, changing pasted C++ snippets.
  constexpr qsizetype maxBytes = 2000;
  if(body.size() > maxBytes) {
    return {};
  }
  QByteArray encoded("https://github.com/sectapunterx/tabless/issues/new");
  if(!body.isEmpty()) {
    encoded += "?body=";
    encoded += QUrl::toPercentEncoding(body);
  }
  return encoded.size() > maxBytes ? QUrl{} : QUrl::fromEncoded(encoded, QUrl::StrictMode);
}

QString tailLines(const QString& text, int maxLines, int maxChars) {
  QStringList lines = text.split(QChar('\n'));
  while(!lines.isEmpty() && lines.constLast().trimmed().isEmpty()) {
    lines.removeLast();
  }
  if(maxLines >= 0 && lines.size() > maxLines) {
    lines = lines.mid(lines.size() - maxLines);
  }
  QString out = lines.join(QChar('\n'));
  if(maxChars >= 0 && out.size() > maxChars) {
    out = out.right(maxChars);
    const qsizetype nl = out.indexOf(QChar('\n'));
    if(nl >= 0 && nl + 1 < out.size()) {
      out = out.mid(nl + 1);
    }
  }
  return out;
}

QString currentUserName() {
  QString name = qEnvironmentVariable("USERNAME");
  if(name.isEmpty()) {
    name = qEnvironmentVariable("USER");
  }
  return name;
}

}  // namespace heap::diag
