#pragma once

#include "notes/MdVault.h"

#include <QVariantMap>

#include <utility>

namespace heap::notes {

// Keep the catalogue on the C++ side. The view requests only rows on screen,
// and changing one checkbox never rebuilds the list or re-reads the folder.
class VaultImportSelection {
 public:
  void append(const QString& path, VaultAction action, int tasks, const QStringList& attachments, const QStringList& warnings = {}) {
    const auto index = m_files.size();
    m_visible.append(index);
    m_byPath.insert(path, index);
    m_files.append(File{path, action, tasks, attachments, false});
    if(!warnings.isEmpty()) {
      m_warnings.emplaceBack(index, warnings);
    }
    setChecked(m_files.last(), true);
    ++m_checkedMatches;
  }

  bool includes(const QString& path) const {
    const auto index = m_byPath.value(path, -1);
    return index >= 0 && m_files.at(index).checked;
  }

  bool empty() const {
    return m_checked == 0;
  }

  QVariantMap row(int visibleIndex) const {
    if(visibleIndex < 0 || visibleIndex >= m_visible.size()) {
      return {};
    }
    const File& file = m_files.at(m_visible.at(visibleIndex));
    return {{"path", file.path}, {"checked", file.checked}, {"action", actionName(file.action)}};
  }

  // A filter alone never changes the selection. Only an explicit "only"
  // replaces it. Use exact relative paths, not a row number from a previous
  // filter or a case-folded filename shared by two project directories.
  void edit(QString filter, const QString& operation, const QString& path) {
    filter = filter.trimmed().replace(QLatin1Char('\\'), QLatin1Char('/'));
    if(filter != m_filter) {
      m_filter = filter;
      m_checkedMatches = 0;
      m_visible.clear();
      for(qsizetype i = 0; i < m_files.size(); ++i) {
        const File& file = m_files.at(i);
        if(matches(file)) {
          m_visible.append(i);
          m_checkedMatches += file.checked ? 1 : 0;
        }
      }
    }
    if(operation.isEmpty()) {
      return;
    }
    if(operation == "check" || operation == "uncheck") {
      const auto i = m_byPath.value(path, -1);
      if(i >= 0 && matches(m_files.at(i))) {
        m_checkedMatches += setChecked(m_files[i], operation == "check");
      }
      return;
    }
    const bool all = operation == "all";
    const bool only = operation == "only" && !m_visible.isEmpty();
    if(all || only || operation == "none") {
      for(File& file : m_files) {
        setChecked(file, all || (only && matches(file)));
      }
      m_checkedMatches = all || only ? static_cast<int>(m_visible.size()) : 0;
    } else if(operation == "add" || operation == "remove") {
      for(const auto i : std::as_const(m_visible)) {
        m_checkedMatches += setChecked(m_files[i], operation == "add");
      }
    }
  }

  QVariantMap summary() const {
    QStringList warnings;
    for(const auto& entry : m_warnings) {
      if(m_files.at(entry.first).checked) {
        warnings.append(entry.second);
      }
    }
    return {{"total", static_cast<int>(m_files.size())},
            {"selected", m_checked},
            {"matches", static_cast<int>(m_visible.size())},
            {"checkedMatches", m_checkedMatches},
            {"attachments", static_cast<int>(m_references.size())},
            {"checklists", m_checklists},
            {"checklistItems", m_tasks},
            {"imported", m_counts.value(VaultAction::Create)},
            {"updated", m_counts.value(VaultAction::Update)},
            {"unchanged", m_counts.value(VaultAction::Unchanged)},
            {"kept", m_counts.value(VaultAction::KeepLocal)},
            {"conflicts", m_counts.value(VaultAction::Conflict)},
            {"warnings", warnings}};
  }

 private:
  struct File {
    QString path;
    VaultAction action;
    int tasks;
    QStringList attachments;
    bool checked;
  };

  bool matches(const File& file) const {
    return m_filter.isEmpty() || file.path.contains(m_filter, Qt::CaseInsensitive);
  }

  // An attachment referenced by several notes is copied once and counts once.
  int setChecked(File& file, bool checked) {
    if(file.checked == checked) {
      return 0;
    }
    file.checked = checked;
    const int delta = checked ? 1 : -1;
    m_checked += delta;
    m_counts[file.action] += delta;
    if(file.tasks > 0) {
      m_checklists += delta;
      m_tasks += delta * file.tasks;
    }
    for(const auto& id : std::as_const(file.attachments)) {
      if((m_references[id] += delta) == 0) {
        m_references.remove(id);
      }
    }
    return delta;
  }

  static QString actionName(VaultAction action) {
    switch(action) {
      case VaultAction::Create:
        return QStringLiteral("create");
      case VaultAction::Update:
        return QStringLiteral("update");
      case VaultAction::Conflict:
        return QStringLiteral("conflict");
      case VaultAction::KeepLocal:
        return QStringLiteral("keep");
      case VaultAction::Unchanged:
        return QStringLiteral("unchanged");
    }
    return {};
  }

  QVector<File> m_files;
  QHash<QString, qsizetype> m_byPath;
  QVector<qsizetype> m_visible;
  QVector<QPair<qsizetype, QStringList>> m_warnings;
  QHash<VaultAction, int> m_counts;
  QHash<QString, int> m_references;
  QString m_filter;
  int m_checkedMatches = 0;
  int m_checked = 0;
  int m_tasks = 0;
  int m_checklists = 0;
};

}  // namespace heap::notes
