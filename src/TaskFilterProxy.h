#pragma once

#include "Models.h"

#include "query/TaskQuery.h"

#include <QQmlEngine>
#include <QSortFilterProxyModel>
#include <QString>
#include <QStringList>

// One board column's view of the task model.
//
// The board used to give every status column the whole task model and let each
// card hide itself with `visible:` — so a profile with N tasks and C columns
// built N×C card delegates, each one a full component tree, and every card
// re-ran the filter in JS. Measured at 300 tasks and 7 columns: 3416 delegates.
//
// A proxy per column instantiates only the cards that belong to it. Roles pass
// through untouched, so the delegate keeps its named `required property`
// bindings and its live updates.
class TaskFilterProxy : public QSortFilterProxyModel {
  Q_OBJECT
  QML_ELEMENT

  // The column this proxy belongs to. Empty shows every status.
  Q_PROPERTY(QString status READ status WRITE setStatus NOTIFY filterChanged)
  Q_PROPERTY(bool showArchived READ showArchived WRITE setShowArchived NOTIFY filterChanged)
  // Only archived tasks — the archive view's feed. Implies showArchived.
  Q_PROPERTY(bool archivedOnly READ archivedOnly WRITE setArchivedOnly NOTIFY filterChanged)
  // What the user typed in the search box. Clauses it recognises
  // (`status:blocked priority:P0 deadline:<friday tag:infra mention:@ada`) are
  // applied as filters; whatever is left over is matched against the model's
  // prebuilt lowercase haystack, so a query and a search compose.
  Q_PROPERTY(QString searchText READ searchText WRITE setSearchText NOTIFY filterChanged)
  // The board's columns ([{id, name}]), so `status:"Code Review"` means the
  // column the user sees by that name, not only an internal id.
  Q_PROPERTY(QVariantList statuses READ statuses WRITE setStatuses NOTIFY filterChanged)
  // True when the text contained at least one clause — the search field uses
  // it to show that it is filtering structurally, not just by substring.
  Q_PROPERTY(bool isQuery READ isQuery NOTIFY filterChanged)
  // The priorities the filter bar has switched on ("P0", "P1", …). Empty means
  // no priority filter, which is not the same as "none pass".
  Q_PROPERTY(QStringList priorities READ priorities WRITE setPriorities NOTIFY filterChanged)
  // Row count after filtering — what the column header badge shows.
  Q_PROPERTY(int count READ count NOTIFY countChanged)
  // How the column is ordered. "manual" is the board's own rank, which is what
  // a drag writes; the others are read-only views over the same cards, so
  // switching back to manual restores the order the user arranged rather than
  // whatever the last sort left behind.
  //   manual | priority | due | updated | title
  Q_PROPERTY(QString sortMode READ sortMode WRITE setSortMode NOTIFY sortModeChanged)
  // The day `deadline:today` and friends are relative to. Bound to
  // AppController.today, so the board agrees with every other view and moves
  // at midnight; unset means the system date.
  Q_PROPERTY(QDate today READ today WRITE setToday NOTIFY filterChanged)
  // What `is:new` matches: bound to AppController.syncNewTaskIds (APP-180).
  Q_PROPERTY(QStringList newIds READ newIds WRITE setNewIds NOTIFY filterChanged)
  // The applied saved view's stored query (AppController.strictQuery): while
  // the search is exactly it, a `status:` on a deleted column matches nothing
  // (IDIOT-TASKS-11). A typed query stays typo-tolerant.
  Q_PROPERTY(QString strictQuery READ strictQuery WRITE setStrictQuery NOTIFY filterChanged)

 public:
  explicit TaskFilterProxy(QObject* parent = nullptr);
  void setSourceModel(QAbstractItemModel* source) override;

  QString status() const {
    return m_status;
  }

  void setStatus(const QString& v);

  bool showArchived() const {
    return m_showArchived;
  }

  void setShowArchived(bool v);

  bool archivedOnly() const {
    return m_archivedOnly;
  }

  void setArchivedOnly(bool v);

  QString searchText() const {
    return m_rawSearch;
  }

  void setSearchText(const QString& v);

  QVariantList statuses() const {
    return m_statuses;
  }

  void setStatuses(const QVariantList& v);

  QDate today() const {
    return m_today;
  }

  void setToday(const QDate& d);

  bool isQuery() const {
    return m_query.isQuery();
  }

  QStringList priorities() const {
    return m_priorities;
  }

  QStringList newIds() const {
    return m_newIds;
  }

  void setNewIds(const QStringList& v);

  QString strictQuery() const {
    return m_strictQuery;
  }

  void setStrictQuery(const QString& v);

  void setPriorities(const QStringList& v);

  QString sortMode() const {
    return m_sortMode;
  }

  void setSortMode(const QString& v);

  int count() const {
    return rowCount();
  }

  // Task ids in the order the column shows them. The column is a ListView
  // that only builds the cards on screen, so keyboard navigation and range
  // selection walk the model through this rather than the delegates.
  Q_INVOKABLE QStringList ids() const;

 signals:
  void filterChanged();
  void countChanged();
  void sortModeChanged();

 protected:
  bool filterAcceptsRow(int sourceRow, const QModelIndex& sourceParent) const override;
  // Rank, then id. Two cards that somehow share a rank must not swap places
  // between launches, and the default comparison would leave that to the
  // order the source model happens to be in.
  bool lessThan(const QModelIndex& left, const QModelIndex& right) const override;

 public:
  // Natural order of two task ids: "APP-9" < "APP-10" < "BUG-1". <0, 0, >0.
  static int compareTaskIds(const QString& a, const QString& b);

 private:
  // invalidateFilter() with the per-range countChanged() held back.
  void refilter();

  bool m_refiltering = false;
  bool m_blockRefreshPending = false;
  QList<QMetaObject::Connection> m_blockConnections;
  QString m_status;
  bool m_showArchived = false;
  bool m_archivedOnly = false;
  QVariantList m_statuses;
  QString m_rawSearch;             // exactly what the user typed
  QDate m_today;                   // invalid = QDate::currentDate()
  QString m_searchText;            // the free-text remainder, lowercased
  heap::query::TaskQuery m_query;  // compiled once per keystroke
  QStringList m_priorities;
  QStringList m_newIds;
  QString m_strictQuery;
  heap::query::TaskQuery recompile_(const QString& text) const;
  QString m_sortMode = QStringLiteral("manual");
};
