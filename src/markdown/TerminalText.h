#pragma once

#include <QRegularExpression>
#include <QString>

namespace heap::terminal {

// Remove display attributes and terminal hyperlinks from the readable copy.
// Retain their labels, literal brackets and incomplete sequences. Never run
// these controls or allow an unterminated OSC to eat the following lines.
inline void stripFormatting(QString& text) {
  if(!text.contains(QChar(0x1b))) {
    return;
  }
  static const QRegularExpression controls(QStringLiteral(R"(\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07\x1B\r\n]*(?:\x07|\x1B\\))"));
  text.remove(controls);
}

}  // namespace heap::terminal
