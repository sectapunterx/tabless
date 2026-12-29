#include "git/BranchTodoScanner.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>

namespace heap::git {

namespace {
void appendTodo(QVector<BranchTodo>& out, const QString& curFile, int curLine, const QString& body) {
  static const QRegularExpression todoRx(QStringLiteral("\\b(TODO|FIXME|HACK|XXX)\\b\\s*[:\\-]?(.*)$"));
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
}
}  // namespace

QVector<BranchTodo> parseAddedTodosFromDiff(const QString& diff) {
  static const QRegularExpression hunkRx(QStringLiteral("^@@\\s+-[0-9,]+\\s+\\+(\\d+)(?:,\\d+)?\\s+@@"));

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
    if(line.startsWith(QLatin1String("diff --git "))) {
      inHunk = false;
      curFile.clear();
      continue;
    }
    if(!inHunk && line.startsWith(QLatin1String("+++ b/"))) {
      curFile = line.mid(6).trimmed();
      inHunk = false;
      continue;
    }
    if(!inHunk && line.startsWith(QLatin1String("+++ /dev/null"))) {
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
    if(line.startsWith(QLatin1Char('+'))) {
      appendTodo(out, curFile, curLine, line.mid(1));
      ++curLine;
    } else if(line.startsWith(QLatin1Char(' '))) {
      ++curLine;
    }
  }
  return out;
}

QVector<BranchTodo> untrackedTodos(const QString& root, const QByteArray& names, QStringList* skipped) {
  QVector<BranchTodo> result;
  const auto base = QFileInfo(root).canonicalFilePath();
  constexpr qint64 maxFile = 2LL * 1024 * 1024;
  qint64 budget = 16LL * 1024 * 1024;
  for(const auto& raw : names.split('\0')) {
    if(raw.isEmpty()) {
      continue;
    }
    const auto name = QString::fromUtf8(raw);
    const auto skip = [&] {
      if(skipped) {
        skipped->append(name);
      }
    };
    if(base.isEmpty() || name.toUtf8() != raw || QDir::isAbsolutePath(name) || name.contains('\n') || name.contains('\r') ||
       name.split('/').contains("..")) {
      skip();
      continue;
    }
    const QFileInfo info(QDir(base).filePath(name));
    const auto path = info.canonicalFilePath();
    if(!info.isFile() || info.isSymLink() || !path.startsWith(base + QLatin1Char('/')) || info.size() > qMin(budget, maxFile)) {
      skip();
      continue;
    }
    QFile file(path);
    if(!file.open(QIODevice::ReadOnly)) {
      skip();
      continue;
    }
    const auto bytes = file.read(qMin(budget, maxFile) + 1);
    budget -= bytes.size();
    if(budget < 0 || bytes.size() > maxFile || bytes.contains('\0') || file.error() != QFile::NoError || !file.atEnd()) {
      budget = qMax(qint64{0}, budget);
      skip();
      continue;
    }
    const auto text = QString::fromUtf8(bytes);
    if(text.toUtf8() != bytes) {
      skip();
      continue;
    }
    int row = 0;
    for(const auto& line : text.split('\n')) {
      appendTodo(result, name, ++row, line);
    }
  }
  return result;
}

}  // namespace heap::git
