#include "markdown/LinkHighlighter.h"

#include <QTextBlock>
#include <QTextCharFormat>
#include <QTextDocument>

LinkHighlighter::LinkHighlighter(QObject* parent) : QSyntaxHighlighter(parent) {
}

void LinkHighlighter::setTarget(QObject* target) {
  auto* next = qobject_cast<QQuickTextDocument*>(target);
  if(m_target == next) {
    return;
  }
  m_target = next;
  setDocument(next != nullptr ? next->textDocument() : nullptr);
  emit targetChanged();
}

void LinkHighlighter::setColor(const QColor& color) {
  if(m_color == color) {
    return;
  }
  m_color = color;
  if(document() != nullptr) {
    rehighlight();
  }
  emit colorChanged();
}

void LinkHighlighter::highlightBlock(const QString&) {
  if(!m_color.isValid()) {
    return;
  }
  const QTextBlock block = currentBlock();
  for(auto it = block.begin(); !it.atEnd(); ++it) {
    const QTextFragment fragment = it.fragment();
    const QTextCharFormat format = fragment.charFormat();
    if(!format.isAnchor() || format.anchorHref().isEmpty()) {
      continue;
    }
    QTextCharFormat link;
    link.setForeground(m_color);
    link.setFontUnderline(true);
    setFormat(fragment.position() - block.position(), fragment.length(), link);
  }
}
