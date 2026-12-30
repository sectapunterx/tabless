#include "ReviewIndex.h"

#include "platform/Paths.h"

#include <QCryptographicHash>
#include <QJsonDocument>
#include <QQmlEngine>
#include <QQuickTextDocument>
#include <QRegularExpression>
#include <QStringView>
#include <QTextBlock>
#include <QTextBlockFormat>
#include <QTextCursor>
#include <QTextDocument>

#include <algorithm>
#include <limits>

// Make space for the active discussion in the read-only patch. A block
// margin keeps all UTF-16 offsets intact, including selections across the
// discussion, and does not inject blank lines into search or the clipboard.
void ReviewIndex::spaceAfter(QObject* target, int offset, int height) const {
  auto* quick = qobject_cast<QQuickTextDocument*>(target);
  auto* doc = quick != nullptr ? quick->textDocument() : nullptr;
  if(doc == nullptr || offset < 0 || offset >= doc->characterCount() || height < 0) {
    return;
  }
  const auto block = doc->findBlock(offset);
  if(!block.isValid() || qRound(block.blockFormat().bottomMargin()) == height) {
    return;
  }
  const bool fresh = !doc->isUndoAvailable() && !doc->isRedoAvailable();
  QTextBlockFormat format;
  format.setBottomMargin(height);
  QTextCursor cursor(block);
  cursor.mergeBlockFormat(format);
  if(fresh) {
    doc->clearUndoRedoStacks();
  }
}

ReviewText::ReviewText(const QString& patch) {
  if(patch.isEmpty()) {
    return;
  }
  static const QRegularExpression header(QStringLiteral(R"(^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@)"));
  m_code.reserve(patch.size());
  const QStringView source(patch);
  int left = 0;
  int right = 0;
  int group = 0;
  bool changing = false;
  const auto advance = [](int& number) {
    // Invalid ranges cannot become addresses for comments.
    if(number < 1 || number == std::numeric_limits<int>::max()) {
      number = 0;
      return 0;
    }
    return number++;
  };
  for(qsizetype pos = 0; pos <= source.size();) {
    const auto next = source.indexOf(u'\n', pos);
    auto line = source.mid(pos, next < 0 ? -1 : next - pos);
    if(line.endsWith(u'\r') && next >= 0) {
      line.chop(1);
    }
    if(pos > 0) {
      m_code += u'\n';
    }
    Row row{static_cast<int>(m_code.size()), group, 0, 0, {}};
    if(line.startsWith(u"@@ ")) {
      const auto match = header.matchView(line);
      if(match.hasMatch()) {
        left = match.capturedView(1).toInt();
        right = match.capturedView(2).toInt();
        row.group = ++group;
      } else {
        left = right = 0;
      }
    } else if(group && !line.isEmpty()) {
      // Unchanged lines have two coordinates. They may carry a thread,
      // but following it must never start a new comment on a changed line.
      if(line.front() == u'+') {
        row.newNumber = advance(right);
        ++m_added;
      } else if(line.front() == u'-') {
        row.oldNumber = advance(left);
        ++m_removed;
      } else if(line.front() == u' ') {
        row.oldNumber = advance(left);
        row.newNumber = advance(right);
      }
      if(row.oldNumber || row.newNumber) {
        row.prefix = line.front();
        line = line.mid(1);
      }
    }
    const bool changed = row.prefix == u'+' || row.prefix == u'-';
    if(changed && !changing) {
      m_changes.push_back(length());
    }
    changing = changed;
    m_highest = std::max({m_highest, row.oldNumber, row.newNumber});
    m_rows.push_back(row);
    m_code += line;
    if(next < 0) {
      break;
    }
    pos = next + 1;
  }
}

int ReviewText::offset(int index) const {
  if(index < 0) {
    return 0;
  }
  return index < length() ? m_rows.at(index).pos : static_cast<int>(m_code.size());
}

int ReviewText::lineAt(int pos) const {
  const auto it = std::upper_bound(m_rows.cbegin(), m_rows.cend(), pos, [](int value, const Row& row) {
    return value < row.pos;
  });
  return static_cast<int>(it - m_rows.cbegin()) - 1;
}

int ReviewText::changeAt(int index) const {
  const auto it = std::upper_bound(m_changes.cbegin(), m_changes.cend(), index);
  return static_cast<int>(it - m_changes.cbegin()) - 1;
}

int ReviewText::changeRow(int change) const {
  return m_changes.value(change, -1);
}

int ReviewText::anchor(const QString& side, int number) const {
  const bool left = side == QLatin1String("LEFT");
  if(number <= 0 || (!left && side != QLatin1String("RIGHT"))) {
    return -1;
  }
  for(int i = 0; i < length(); ++i) {
    const auto& r = m_rows.at(i);
    if((left ? r.oldNumber : r.newNumber) == number) {
      return i;
    }
  }
  return -1;
}

QVariantMap ReviewText::row(int index) const {
  if(index < 0 || index >= length()) {
    return {};
  }
  const auto& r = m_rows.at(index);
  QString side;
  int line = 0;
  if(r.prefix == u'+') {
    side = QStringLiteral("RIGHT");
    line = r.newNumber;
  } else if(r.prefix == u'-') {
    side = QStringLiteral("LEFT");
    line = r.oldNumber;
  }
  QString text = slice(index, index + 1);
  if(!r.prefix.isNull()) {
    text.prepend(r.prefix);
  }
  return {{QStringLiteral("text"), text},
          {QStringLiteral("side"), side},
          {QStringLiteral("line"), line},
          {QStringLiteral("oldNumber"), r.oldNumber},
          {QStringLiteral("newNumber"), r.newNumber},
          {QStringLiteral("group"), r.group}};
}

QString ReviewText::slice(int first, int end) const {
  if(first < 0 || first >= length() || end <= first) {
    return {};
  }
  const int begin = offset(first);
  const int until = offset(end) - (end < length() ? 1 : 0);
  return m_code.mid(begin, until - begin);
}

ReviewText* ReviewIndex::parse(const QString& patch) const {
  auto* index = new ReviewText(patch);
  QQmlEngine::setObjectOwnership(index, QQmlEngine::JavaScriptOwnership);
  return index;
}

namespace {
QString readingKey(const QString& value) {
  return QString::fromLatin1(QCryptographicHash::hash(value.toUtf8(), QCryptographicHash::Sha256).toHex());
}
}  // namespace

void ReviewReading::openRevision(const QString& address, bool persist) {
  const QString key = address.isEmpty() ? QString() : readingKey(address);
  if(m_key == key && m_persist == persist) {
    return;
  }
  m_key = key;
  m_persist = persist;
  m_state = {};
  if(persist && !key.isEmpty()) {
    if(!m_prefs) {
      m_prefs = std::make_unique<QSettings>(heap::paths::dataDir() + QStringLiteral("/review-reading.ini"), QSettings::IniFormat);
    }
    m_state = QJsonDocument::fromJson(m_prefs->value(key).toByteArray()).object();
  }
  ++m_revision;
  emit changed();
}

void ReviewReading::leave() {
  openRevision({}, false);
}

void ReviewReading::store() {
  if(!m_persist || !m_prefs || m_key.isEmpty()) {
    return;
  }
  auto recent = m_prefs->value(QStringLiteral("recent")).toStringList();
  recent.removeAll(m_key);
  recent.prepend(m_key);
  while(recent.size() > 48) {
    const auto old = recent.takeLast();
    if(old.size() == 64 && !old.contains(u'/')) {
      m_prefs->remove(old);
    }
  }
  m_prefs->setValue(QStringLiteral("recent"), recent);
  m_prefs->setValue(m_key, QJsonDocument(m_state).toJson(QJsonDocument::Compact));
}

int ReviewReading::page() const {
  return std::max(1, m_state.value(QStringLiteral("page")).toInt(1));
}

int ReviewReading::lastFile(const QStringList& paths) const {
  const auto last = m_state.value(QStringLiteral("last")).toString();
  if(!last.isEmpty()) {
    for(int i = 0; i < paths.size(); ++i) {
      if(readingKey(paths.at(i)) == last) {
        return i;
      }
    }
  }
  return -1;
}

bool ReviewReading::viewed(const QString& path) const {
  return !path.isEmpty() && m_state.value(readingKey(path)).toObject().value(QStringLiteral("viewed")).toBool();
}

void ReviewReading::toggle(const QString& path) {
  if(m_key.isEmpty() || path.isEmpty()) {
    return;
  }
  const auto key = readingKey(path);
  auto entry = m_state.value(key).toObject();
  entry.insert(QStringLiteral("viewed"), !entry.value(QStringLiteral("viewed")).toBool());
  m_state.insert(key, entry);
  store();
  ++m_revision;
  emit changed();
}

QVariantMap ReviewReading::place(const QString& path) const {
  return m_state.value(readingKey(path)).toObject().value(QStringLiteral("position")).toObject().toVariantMap();
}

void ReviewReading::remember(const QString& path, int page, const QVariantMap& cursor) {
  if(m_key.isEmpty() || path.isEmpty() || page < 1) {
    return;
  }
  const auto key = readingKey(path);
  auto entry = m_state.value(key).toObject();
  QJsonObject position;
  for(const auto& field : {QStringLiteral("row"), QStringLiteral("delta"), QStringLiteral("cursor"), QStringLiteral("x")}) {
    if(cursor.contains(field)) {
      position.insert(field, cursor.value(field).toDouble());
    }
  }
  if(!position.isEmpty()) {
    entry.insert(QStringLiteral("position"), position);
    m_state.insert(key, entry);
  }
  m_state.insert(QStringLiteral("last"), key);
  const bool moved = this->page() != page;
  m_state.insert(QStringLiteral("page"), page);
  store();
  if(moved) {
    emit changed();
  }
}
