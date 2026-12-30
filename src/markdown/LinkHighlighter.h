#pragma once

#include <QColor>
#include <QPointer>
#include <qqmlregistration.h>
#include <QQuickTextDocument>
#include <QSyntaxHighlighter>

// Qt's Markdown importer gives anchors a fixed blue foreground even when
// TextArea.palette.link is set. Keep the document, URL and selection intact
// and override just the rendered link style in the current block.
class LinkHighlighter : public QSyntaxHighlighter {
  Q_OBJECT
  QML_ELEMENT

  // As in SpanHighlighter, Qt 6.9's qmllint has no QQuickTextDocument type.
  Q_PROPERTY(QObject* target READ target WRITE setTarget NOTIFY targetChanged)
  Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY colorChanged)

 public:
  explicit LinkHighlighter(QObject* parent = nullptr);

  QObject* target() const {
    return m_target;
  }

  void setTarget(QObject* target);

  QColor color() const {
    return m_color;
  }

  void setColor(const QColor& color);

 signals:
  void targetChanged();
  void colorChanged();

 protected:
  void highlightBlock(const QString& text) override;

 private:
  QPointer<QQuickTextDocument> m_target;
  QColor m_color;
};
