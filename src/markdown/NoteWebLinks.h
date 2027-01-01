#pragma once

#include "markdown/MdDocument.h"

#include <QObject>
#include <QQmlEngine>
#include <QStringList>
#include <QVariantList>

namespace heap::notes {

// One scan of a note's Markdown for web links and task keys. Only a page
// of URLs crosses into QML. Task addresses are resolved against live profiles.
class NoteWebLinks : public QObject {
  Q_OBJECT
  QML_ELEMENT
  Q_PROPERTY(QVariantList rows READ rows NOTIFY changed)
  Q_PROPERTY(int total READ total NOTIFY changed)
  Q_PROPERTY(int matches READ matches NOTIFY changed)
  Q_PROPERTY(int offset READ offset NOTIFY changed)
  Q_PROPERTY(int pageSize READ pageSize CONSTANT)
  Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY filterChanged)
  Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
  Q_PROPERTY(QStringList taskKeys READ taskKeys NOTIFY taskKeysChanged)

 public:
  explicit NoteWebLinks(QObject* parent = nullptr) : QObject(parent) {
  }

  Q_INVOKABLE void update(const QString& profile, const QString& note, const QString& source, heap::md::MdDocument* document);
  Q_INVOKABLE void clear();
  Q_INVOKABLE void step(int direction);

  int total() const {
    return static_cast<int>(m_links.size());
  }

  int matches() const {
    return static_cast<int>(m_matches.size());
  }

  int offset() const {
    return m_offset;
  }

  int pageSize() const {
    return 12;
  }

  QString filter() const {
    return m_filter;
  }

  QVariantList rows() const;

  bool busy() const {
    return m_busy;
  }

  QStringList taskKeys() const {
    return m_taskKeys;
  }

  void setFilter(const QString& text);

 signals:
  void changed();
  void filterChanged();
  void busyChanged();
  void taskKeysChanged();

 private:
  struct WebLink {
    QString url;
    QString label;
    QString title;
    bool operator==(const WebLink&) const = default;
  };

  static QVector<WebLink> collect(const heap::md::MdAst& ast);
  void start();
  void refresh();
  void setTaskKeys(QStringList keys);

  // Keep the latest request only. An in-flight job holds its own immutable
  // source or shared AST, never a pointer back into a live editor.
  QString m_profile;
  QString m_note;
  QString m_source;
  heap::md::MdAst m_cached;
  QString m_filter;
  QVector<WebLink> m_links;
  QStringList m_taskKeys;
  QVector<int> m_matches;
  quint64 m_revision = 0;
  bool m_busy = false;
  int m_offset = 0;
};

}  // namespace heap::notes
