#pragma once

#include <QObject>
#include <QtQml/qqmlregistration.h>
#include <QUrl>
#include <QVariantMap>

#include <chrono>
#include <memory>

class QTimer;
struct DiagnosticRecording;

// One explicit, local recording. No member is persisted in the profile.
// Saving a finished recording is the only way its events leave memory.
class Diagnostics : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON
  Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)
  Q_PROPERTY(bool hasData READ hasData NOTIFY hasDataChanged)
  Q_PROPERTY(bool saving READ saving NOTIFY savingChanged)
  Q_PROPERTY(int remainingSeconds READ remainingSeconds NOTIFY remainingSecondsChanged)

 public:
  explicit Diagnostics(QObject* parent = nullptr);
  ~Diagnostics() override;
  bool recording() const;
  bool hasData() const;
  bool saving() const;
  int remainingSeconds() const;
  Q_INVOKABLE bool start();
  Q_INVOKABLE void stop();
  Q_INVOKABLE void clear();
  Q_INVOKABLE QVariantMap summary() const;
  Q_INVOKABLE bool save(const QUrl& file);
  bool startFor(std::chrono::milliseconds duration);

 signals:
  void recordingChanged();
  void hasDataChanged();
  void savingChanged();
  void remainingSecondsChanged();
  void saved(bool ok);

 private:
  void tick();
  QTimer* m_timer = nullptr;
  std::shared_ptr<DiagnosticRecording> m_session;
  bool m_saving = false;
  int m_seconds = 0;
};
