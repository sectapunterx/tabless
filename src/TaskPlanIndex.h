#pragma once

#include "plan/Dependencies.h"

#include <QObject>
#include <QPointer>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>

class AppController;
Q_MOC_INCLUDE("AppController.h")

// Lightweight projection of the active profile, shared by the board, list
// and document. A card asks only about its neighbours. We walk the upstream
// chain only on explicit inspection, never in every delegate.
class TaskPlanIndex : public QObject {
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

  Q_INVOKABLE QVariantMap summary(const QString& id) const;
  Q_INVOKABLE QVariantMap inspect(const QString& id) const;
  Q_INVOKABLE QVariantList released(const QStringList& completed) const;

 signals:
  void changed();

 private:
  void invalidate();
  const Task* task(const QString& id) const;
  const heap::plan::Dependencies& graph() const;
  QVariantMap describe(const QString& id) const;
  void numberSteps() const;
  QVariantList diagram(const QString& focus) const;
  QPointer<AppController> m_controller;
  mutable heap::plan::Dependencies m_graph;
  mutable QHash<QString, int> m_steps;
  mutable bool m_dirty = true;
  int m_revision = 0;
};
