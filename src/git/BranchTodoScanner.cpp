#include "git/BranchTodoScanner.h"

#include <QRegularExpression>

namespace heap::git {

QVector<BranchTodo> parseAddedTodosFromDiff(const QString& diff) {
  static const QRegularExpression hunkRx(QStringLiteral("^@@\\s+-[0-9,]+\\s+\\+(\\d+)(?:,\\d+)?\\s+@@"));
  static const QRegularExpression todoRx(QStringLiteral("\\b(TODO|FIXME|HACK|XXX)\\b\\s*[:\\-]?(.*)$"));
  QVector<BranchTodo> out;
  QString curFile;
  int curLine = 0;
  bool inHunk = false;

  const QStringList lines = diff.split(QLatin1Char('\n'));
  for(const QString& raw : lines) {
    QString line = raw;
    if(line.endsWith(QLatin1Char('\r'))) {
      line.chop(1);
    }
    if(line.startsWith(QLatin1String("+++ b/"))) {
      curFile = line.mid(6).trimmed();
      inHunk = false;
      continue;
    }
    if(line.startsWith(QLatin1String("+++ /dev/null"))) {
      curFile.clear();
      inHunk = false;
      continue;
    }
    if(const auto hm = hunkRx.match(line); hm.hasMatch()) {
      curLine = hm.captured(1).toInt();
      inHunk = true;
      continue;
    }
    if(!inHunk || curFile.isEmpty()) {
      continue;
    }
    if(line.startsWith(QLatin1Char('+')) && !line.startsWith(QLatin1String("+++"))) {
      const QString body = line.mid(1);
      if(const auto tm = todoRx.match(body); tm.hasMatch()) {
        QString text = tm.captured(2).trimmed();
        if(text.endsWith(QStringLiteral("*/"))) {
          text.chop(2);
          text = text.trimmed();
        }
        if(text.endsWith(QStringLiteral("-->"))) {
          text.chop(3);
          text = text.trimmed();
        }
        out.append({.file = curFile, .line = curLine, .tag = tm.captured(1), .text = text});
      }
      ++curLine;
    } else if(line.startsWith(QLatin1Char(' '))) {
      ++curLine;
    }
  }
  return out;
}

}  // namespace heap::git
