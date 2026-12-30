#pragma once

#include <QObject>
#include <qqmlregistration.h>
#include <QUrl>
#include <QVariantMap>

#include <memory>

class AppController;

namespace heap::storage {
struct SaveOutcome;
}

// Owned by one window controller. Only the exact preview the user accepted
// can be applied. No widget holds a parsed notebook or attachment bytes.
class ProfileTransfer : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_UNCREATABLE("Provided by AppController")
  Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
  Q_PROPERTY(bool applying READ applying NOTIFY busyChanged)

 public:
  explicit ProfileTransfer(AppController* owner);
  bool busy() const;
  bool applying() const;
  Q_INVOKABLE bool exportFile(const QUrl& file);
  Q_INVOKABLE bool preview(const QUrl& file);
  Q_INVOKABLE bool selectRecoveryProfile(const QString& profileId);
  Q_INVOKABLE bool apply(bool merge);
  Q_INVOKABLE void dismiss();

 signals:
  void busyChanged();
  void exported(bool ok);
  void reviewed(const QVariantMap& summary);
  void finished(const QString& error);

 private:
  friend class AppController;
  struct Operation;
  bool awaitingSnapshot() const;
  void afterSave(const heap::storage::SaveOutcome& outcome);
  void finish(const QString& error);
  bool matchesTarget();
  bool previewFile(const QUrl& file, const QString& expectedHash, const QString& recoveryId);
  void applyPrepared();
  AppController* m_app;
  std::shared_ptr<Operation> m_review;
  std::shared_ptr<Operation> m_pending;
  bool m_exporting = false;
  bool m_awaitingSnapshot = false;
};
