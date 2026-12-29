#pragma once

#include <QMargins>
#include <QObject>
#include <QRect>
#include <QtQml/qqmlregistration.h>
#include <QVariantMap>
#include <QWindow>

class WindowPlacement : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON

 public:
  using QObject::QObject;

  Q_INVOKABLE QRect workArea(QWindow* window) const;
  Q_INVOKABLE void restore(QWindow* window, const QVariantMap& saved) const;

  // Logical desktop coordinates, including negative origins. First area
  // is the fallback when the display used last time is no longer present.
  static QRect fit(const QRect& requested, const QMargins& frame, const QList<QRect>& areas, bool positioned);
};
