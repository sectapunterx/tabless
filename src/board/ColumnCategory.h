#pragma once

#include <QHash>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

// A column's stage (APP-259): what kind of work sits in it, independent of
// its name and colour. It decides the shape of the status mark (StatusRing)
// and where "Done" (d) sends a task. The seven stages are the seven built-in
// columns; a column of the user's own picks one (by default "todo") and is
// never guessed from its name.
namespace heap::board {

inline const QStringList& columnCategories() {
  static const QStringList kCategories = {QStringLiteral("backlog"),
                                          QStringLiteral("todo"),
                                          QStringLiteral("prog"),
                                          QStringLiteral("half"),
                                          QStringLiteral("blocked"),
                                          QStringLiteral("review"),
                                          QStringLiteral("done")};
  return kCategories;
}

inline bool isColumnCategory(const QString& category) {
  return columnCategories().contains(category);
}

// A built-in column's own stage; any other column starts at "todo".
inline QString defaultCategoryFor(const QString& column_id) {
  return isColumnCategory(column_id) ? column_id : QStringLiteral("todo");
}

// Resolve the workflow of the profile that owns a task. Column ids can
// mean different things in different profiles, including built-in ids.
struct ColumnStage {
  QString category;
  bool doing = false;
};

inline QHash<QString, ColumnStage> columnStages(const QVariantList& statuses) {
  QHash<QString, ColumnStage> stages;
  for(const auto& item : statuses) {
    const auto column = item.toMap();
    const auto id = column.value(QStringLiteral("id")).toString();
    const auto stored = column.value(QStringLiteral("category")).toString();
    const auto category = isColumnCategory(stored) ? stored : defaultCategoryFor(id);
    const bool doing =
        category != QLatin1String("done") &&
        (category == QLatin1String("prog") || column.value(QStringLiteral("doing")).toBool() || stored == QLatin1String("doing"));
    stages.insert(id, {category, doing});
  }
  return stages;
}

inline ColumnStage stageFor(const QHash<QString, ColumnStage>& stages, const QString& id) {
  const auto it = stages.constFind(id);
  if(it != stages.cend()) {
    return *it;
  }
  return {defaultCategoryFor(id), id == QLatin1String("prog")};
}

// Reopening and repeating both need an open destination. The built-in
// "todo" id can be removed or reassigned, and Done can be the first column.
inline QString firstOpenColumn(const QVariantList& statuses, const QString& preferred = {}) {
  QString first;
  QString todo;
  for(const auto& item : statuses) {
    const auto column = item.toMap();
    const auto id = column.value(QStringLiteral("id")).toString();
    const auto stored = column.value(QStringLiteral("category")).toString();
    const auto category = isColumnCategory(stored) ? stored : defaultCategoryFor(id);
    if(id.isEmpty() || category == QLatin1String("done")) {
      continue;
    }
    if(id == preferred) {
      return id;
    }
    if(todo.isEmpty() && category == QLatin1String("todo")) {
      todo = id;
    }
    if(first.isEmpty()) {
      first = id;
    }
  }
  return todo.isEmpty() ? first : todo;
}

// The ids of a board's columns of the Done kind ([{id, category}]). "done"
// counts unless the board gives that id another stage, so a task left on a
// deleted Done column, or a board that names no columns, still reads as
// finished. A user's "Shipped" column of the Done kind counts too
// (IDIOT-CAL-4): "done" was a literal column id in too many places.
inline QSet<QString> doneColumnIds(const QVariantList& statuses) {
  QSet<QString> out{QStringLiteral("done")};
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    const QString id = m.value(QStringLiteral("id")).toString();
    const QString c = m.value(QStringLiteral("category")).toString();
    if((isColumnCategory(c) ? c : defaultCategoryFor(id)) == QStringLiteral("done")) {
      out.insert(id);
    } else {
      out.remove(id);
    }
  }
  return out;
}

}  // namespace heap::board
