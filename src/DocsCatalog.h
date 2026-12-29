#pragma once

#include <QObject>
#include <QtQml/qqmlregistration.h>
#include <QVariantList>

// Shared, read-only view over the profile's Docs JSON. Never migrate a profile
// just by opening the palette. Existing records keep any unrecognised fields.
class DocsCatalog : public QObject {
  Q_OBJECT
  QML_ELEMENT
  QML_SINGLETON

 public:
  using QObject::QObject;

  Q_INVOKABLE QString newItemId() const;

  Q_INVOKABLE QVariantList rows(const QString& state) const {
    return entries(state);
  }

  static QVariantList entries(const QString& state);
};
