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
  Q_INVOKABLE void search(TaskModel* tasks, const QString& profile, const QString& query, bool countOnly);
  Q_INVOKABLE void cancel();

 signals:
  void ready(const QVariantList& rows, int count);

 private:
  struct Result {
    QVariantList rows;
    int count = 0;
  };

  QFutureWatcher<Result>* m_current = nullptr;
};
