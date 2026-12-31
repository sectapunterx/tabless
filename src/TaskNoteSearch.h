#pragma once

#include "Models.h"

#include <QFutureWatcher>

// A filtered projection of personal task notes. No detached Note objects,
// tracker descriptions, or pending comments are part of this collection.
class TaskNoteSearch : public QObject {
  Q_OBJECT
  QML_ELEMENT

 public:
  using QObject::QObject;
  ~TaskNoteSearch() override;
  Q_INVOKABLE void search(TaskModel* tasks, const QString& profile, const QString& query);
  Q_INVOKABLE void cancel();

 signals:
  void ready(const QVariantList& rows);

 private:
  QFutureWatcher<QVariantList>* m_current = nullptr;
};
