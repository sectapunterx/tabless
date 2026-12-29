#include "WindowPlacement.h"

#include <QGuiApplication>
#include <QRegion>
#include <QScreen>

#include <algorithm>
#include <optional>

namespace {

// Settings can also arrive from a different machine. Bound coordinates
// before doing any arithmetic on the resulting QRect.
std::optional<int> coordinate(const QVariant& value) {
  bool ok = false;
  const int result = value.toInt(&ok);
  if(!ok || result < -1000000 || result > 1000000) {
    return std::nullopt;
  }
  return result;
}

}  // namespace

QRect WindowPlacement::workArea(QWindow* window) const {
  const auto* screen = window && window->screen() ? window->screen() : QGuiApplication::primaryScreen();
  return screen ? screen->availableGeometry() : QRect{};
}

QRect WindowPlacement::fit(const QRect& requested, const QMargins& frame, const QList<QRect>& areas, bool positioned) {
  if(areas.isEmpty()) {
    return requested;
  }
  auto target = areas.first();
  qint64 largest = 0;
  if(positioned) {
    // Don't undo a deliberate span over contiguous displays. A bounding
    // rectangle alone includes gaps between screens on a mixed-DPI desktop.
    QRegion outside(requested.marginsAdded(frame));
    for(const auto& area : areas) {
      outside -= area;
      if(outside.isEmpty()) {
        return requested;
      }
      const auto part = area.intersected(requested);
      const qint64 overlap = static_cast<qint64>(part.width()) * part.height();
      if(overlap > largest) {
        largest = overlap;
        target = area;
      }
    }
  }
  const auto available = target.marginsRemoved(frame);
  if(available.isEmpty()) {
    return requested;
  }
  QRect result(QPoint{}, requested.size().boundedTo(available.size()));
  if(largest == 0) {
    result.moveCenter(available.center());
  } else {
    result.moveLeft(std::clamp(requested.x(), available.x(), available.right() + 1 - result.width()));
    result.moveTop(std::clamp(requested.y(), available.y(), available.bottom() + 1 - result.height()));
  }
  return result;
}

void WindowPlacement::restore(QWindow* window, const QVariantMap& saved) const {
  if(!window) {
    return;
  }
  const auto first = workArea(window);
  if(first.isEmpty()) {
    return;
  }
  QList<QRect> areas{first};
  const auto screens = QGuiApplication::screens();
  for(const auto* screen : screens) {
    const auto area = screen->availableGeometry();
    if(!area.isEmpty() && area != first) {
      areas.append(area);
    }
  }

  // A hidden start need not have a native frame yet. Keep an accessible
  // title bar even if the old top edge was above the current display.
  auto frame = window->frameMargins();
  if(frame.top() <= 0 && !window->flags().testFlag(Qt::FramelessWindowHint)) {
    frame = QMargins(6, 32, 6, 6);
  }
  const auto x = coordinate(saved.value(QStringLiteral("x")));
  const auto y = coordinate(saved.value(QStringLiteral("y")));
  const int width = coordinate(saved.value(QStringLiteral("width"))).value_or(0);
  const int height = coordinate(saved.value(QStringLiteral("height"))).value_or(0);
  const QSize size(width > 0 ? width : window->width(), height > 0 ? height : window->height());
  const QRect wanted(QPoint(x.value_or(0), y.value_or(0)), size.expandedTo(window->minimumSize()));
  const auto adjusted = fit(wanted, frame, areas, x.has_value() && y.has_value());
  // A scaled laptop may offer fewer logical pixels than the usual
  // minimum. Otherwise the window manager can undo the resize on show.
  if(adjusted.width() < window->minimumWidth() || adjusted.height() < window->minimumHeight()) {
    window->setMinimumSize(window->minimumSize().boundedTo(adjusted.size()));
  }
  // Leave placement to the OS for a first launch that already fits.
  if((x.has_value() && y.has_value()) || adjusted.size() != window->size()) {
    window->setGeometry(adjusted);
  }
}
