#pragma once

#include <QJsonObject>
#include <QObject>
#include <QSettings>
#include <QString>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>
#include <QVector>

#include <memory>

// A single immutable index for the code reader, thread anchors and line
// drafts. Positions are UTF-16 offsets, as in QQuickTextEdit. Only rows
// actually requested by the viewport are materialised in the JS engine.
class ReviewText final : public QObject {
  Q_OBJECT
  QML_ANONYMOUS
  Q_PROPERTY(int length READ length CONSTANT)
  Q_PROPERTY(int chars READ chars CONSTANT)
  Q_PROPERTY(int highest READ highest CONSTANT)
  Q_PROPERTY(int added READ added CONSTANT)
  Q_PROPERTY(int removed READ removed CONSTANT)
  Q_PROPERTY(int changeCount READ changeCount CONSTANT)
  Q_PROPERTY(QString code READ code CONSTANT)

 public:
  explicit ReviewText(const QString& patch);

  int length() const {
    return static_cast<int>(m_rows.size());
  }

  int chars() const {
    return static_cast<int>(m_code.size());
  }

  int highest() const {
    return m_highest;
  }

  int added() const {
    return m_added;
  }

  int removed() const {
    return m_removed;
  }

  int changeCount() const {
    return static_cast<int>(m_changes.size());
  }

  const QString& code() const {
    return m_code;
  }

  Q_INVOKABLE int offset(int index) const;
  Q_INVOKABLE int lineAt(int pos) const;
  Q_INVOKABLE int changeAt(int index) const;
  Q_INVOKABLE int changeRow(int change) const;
  Q_INVOKABLE int anchor(const QString& side, int number) const;
  Q_INVOKABLE QVariantMap row(int index) const;
  Q_INVOKABLE QString slice(int first, int end) const;

 private:
  struct Row {
    int pos;
    int group;
    int oldNumber;
    int newNumber;
    QChar prefix;
  };

  QVector<Row> m_rows;
  QVector<int> m_changes;
  QString m_code;
  int m_highest = 0;
  int m_added = 0;
  int m_removed = 0;
};

class ReviewIndex : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON

 public:
  using QObject::QObject;
  Q_INVOKABLE ReviewText* parse(const QString& patch) const;
  Q_INVOKABLE void spaceAfter(QObject* target, int offset, int height) const;
};

// Local reading state, scoped to a specific account, request and comparison.
// No review text, file names or source code go to disk or to the provider.
class ReviewReading : public QObject {
  Q_OBJECT
  QML_ELEMENT
  Q_PROPERTY(int revision READ revision NOTIFY changed)
  Q_PROPERTY(int page READ page NOTIFY changed)

 public:
  using QObject::QObject;

  int revision() const {
    return m_revision;
  }

  int page() const;
  Q_INVOKABLE void openRevision(const QString& address, bool persist);
  Q_INVOKABLE void leave();
  Q_INVOKABLE int lastFile(const QStringList& paths) const;
  Q_INVOKABLE bool viewed(const QString& path) const;
  Q_INVOKABLE void toggle(const QString& path);
  Q_INVOKABLE QVariantMap place(const QString& path) const;
  Q_INVOKABLE void remember(const QString& path, int page, const QVariantMap& cursor);

 signals:
  void changed();

 private:
  void store();
  std::unique_ptr<QSettings> m_prefs;
  QString m_key;
  int m_revision = 0;
  bool m_persist = false;
  QJsonObject m_state;
};
