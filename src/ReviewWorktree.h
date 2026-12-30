#pragma once

#include "git/ReviewTree.h"

#include <QObject>
#include <QPointer>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>

class AppController;

class ReviewWorktree : public QObject {
  Q_OBJECT
  QML_ELEMENT
  Q_PROPERTY(bool busy READ busy NOTIFY changed)
  Q_PROPERTY(QVariantMap plan READ plan NOTIFY changed)
 public:
  using QObject::QObject;
  ~ReviewWorktree() override;
  bool busy() const;
  QVariantMap plan() const;
  Q_INVOKABLE void inspect(
      QObject* controller, const QString& id, const QString& key, const QString& head, const QString& repo, const QString& parent);
  Q_INVOKABLE void execute(bool remove);
  Q_INVOKABLE void clear();
  Q_INVOKABLE bool reveal();
 signals:
  void changed();
  void finished(const QString& action);

 private:
  bool current() const;
  void launch(heap::git::TreeAction action);
  QPointer<AppController> m_controller;
  QString m_id;
  QString m_key;
  heap::git::ReviewTree m_tree;
  std::shared_ptr<std::atomic_bool> m_cancelled;
};
