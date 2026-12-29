#pragma once

#include <QByteArray>
#include <QString>
#include <QStringList>
#include <QVector>

namespace heap::git {

struct BranchTodo {
  QString file;
  int line = 0;
  QString tag;   // "TODO" | "FIXME" | "HACK" | "XXX"
  QString text;  // trimmed line text after tag

  bool operator==(const BranchTodo&) const = default;
};

// Extracts newly added TODO / FIXME / HACK / XXX comments from a unified git
// diff (`git diff --unified=0 <base>...HEAD`). Removed lines and context lines
// are ignored.
QVector<BranchTodo> parseAddedTodosFromDiff(const QString& diff);
QVector<BranchTodo> untrackedTodos(const QString& root, const QByteArray& names, QStringList* skipped);

}  // namespace heap::git
