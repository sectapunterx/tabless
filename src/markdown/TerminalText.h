#pragma once

#include <QString>
#include <QStringView>

namespace heap::terminal {

namespace detail {
// Position immediately after a complete CSI or OSC sequence. A broken
// sequence leaves its ESC intact and must not hide a later valid one.
inline qsizetype controlEnd(QStringView text, qsizetype start) {
  if(start + 1 >= text.size()) {
    return start;
  }
  auto at = start + 2;
  if(text[start + 1] == QLatin1Char('[')) {
    while(at < text.size() && text[at] >= QLatin1Char('0') && text[at] <= QLatin1Char('?')) {
      ++at;
    }
    while(at < text.size() && text[at] >= QLatin1Char(' ') && text[at] <= QLatin1Char('/')) {
      ++at;
    }
    if(at < text.size() && text[at] >= QLatin1Char('@') && text[at] <= QLatin1Char('~')) {
      return at + 1;
    }
  } else if(text[start + 1] == QLatin1Char(']')) {
    for(; at < text.size(); ++at) {
      const auto c = text[at];
      if(c == QChar(7)) {
        return at + 1;
      }
      if(c == QChar(0x1b)) {
        return at + 1 < text.size() && text[at + 1] == QLatin1Char('\\') ? at + 2 : start;
      }
      if(c == QLatin1Char('\n') || c == QLatin1Char('\r')) {
        break;
      }
    }
  }
  return start;
}
}  // namespace detail

// Only change the readable copy. Compact it in place so a single color
// code in a large terminal log does not allocate another entire document.
inline void stripFormatting(QString& text) {
  const auto first = text.indexOf(QChar(0x1b));
  if(first < 0) {
    return;
  }
  auto* data = text.data();
  const QStringView input(text);
  auto out = first;
  for(auto at = first; at < input.size();) {
    if(input[at] == QChar(0x1b)) {
      const auto end = detail::controlEnd(input, at);
      if(end > at) {
        at = end;
        continue;
      }
    }
    data[out++] = input[at++];
  }
  text.resize(out);
}

}  // namespace heap::terminal
