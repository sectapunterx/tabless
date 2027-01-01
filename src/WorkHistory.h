#pragma once

#include <QJsonArray>
#include <QObject>
#include <QPointer>
#include <QSettings>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>

#include <memory>

class AppController;
Q_MOC_INCLUDE("AppController.h")

// Device-only navigation marks. The document, draft, review reading position
// and inbox remain authoritative. No copy of their text is kept here.
class WorkHistory : public QObject {
  Q_OBJECT
  QML_ELEMENT
  Q_PROPERTY(AppController* controller READ controller WRITE setController REQUIRED)
  Q_PROPERTY(int revision READ revision NOTIFY changed)
 public:
  using QObject::QObject;

  AppController* controller() const;
  void setController(AppController* app);

  int revision() const {
    return m_revision;
  }

  Q_INVOKABLE QString fingerprint(const QString& value) const;
  Q_INVOKABLE QVariantMap identify(const QString& kind, const QString& id) const;
  Q_INVOKABLE QVariantMap read(const QString& kind, const QString& id);
  Q_INVOKABLE QVariantMap reviewFrom(const QVariantMap& task);
  Q_INVOKABLE QVariantList recent(int limit);
  Q_INVOKABLE QVariantList draftTasks(int limit) const;
  Q_INVOKABLE bool remember(const QVariantMap& ref, const QVariantMap& position, bool promote = true);
  Q_INVOKABLE void observe(const QVariantMap& ref, const QVariantList& reviews = {});
  Q_INVOKABLE bool forget(const QVariantMap& ref);
  Q_INVOKABLE QVariantMap facts(const QVariantMap& ref) const;
  Q_INVOKABLE bool valid(const QVariantMap& ref) const;

 signals:
  void changed();

 private:
  void load();
  void store();
  int index(const QVariantMap& ref) const;
  void retain(int previous, const QJsonObject& next, bool promote);
  QVariantMap resolve(const QJsonObject& record) const;

  QPointer<AppController> m_controller;
  std::unique_ptr<QSettings> m_prefs;
  QString m_owner;
  QJsonArray m_records;
  int m_revision = 0;
};
