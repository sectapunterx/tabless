#pragma once

#include "markdown/MdDocument.h"

#include <QObject>
#include <QQmlEngine>
#include <QVariantList>

namespace heap::notes {

// A view over all web links in one note. Only a page crosses into QML.
// Read the same Markdown tree as the editor, including reference links.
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

  void setFilter(const QString& text);

 signals:
  void changed();
  void filterChanged();
  void busyChanged();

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

  // Keep the latest request only. An in-flight job holds its own immutable
  // source or shared AST, never a pointer back into a live editor.
  QString m_profile;
  QString m_note;
  QString m_source;
  heap::md::MdAst m_cached;
  QString m_filter;
  QVector<WebLink> m_links;
  QVector<int> m_matches;
  quint64 m_revision = 0;
  bool m_busy = false;
  int m_offset = 0;
};

}  // namespace heap::notes
