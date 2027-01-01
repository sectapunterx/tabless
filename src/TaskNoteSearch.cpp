#include "TaskNoteSearch.h"

#include "local/IssueIndex.h"
#include "notes/FindMatches.h"

#include <QPromise>
#include <QThreadPool>

#include <algorithm>
#include <memory>

namespace {

struct Entry {
  QString id;
  QString key;
  QString title;
  QString body;
  QString provider;
  QString url;
  QString externalKey;
  bool archived;
};

QString compactKey(const Entry& entry) {
  if(entry.provider == "github" || entry.provider == "gitlab") {
    return entry.key.section(QLatin1Char('/'), -1);
  }
  return entry.key;
}

// Keep source offsets in UTF-16. The editor normalizes CRLF, so navigate
// by line and column and verify the actual word once the card has opened.
void addMatch(QVariantMap& row, QStringView text, qsizetype at, qsizetype length) {
  const auto prefix = text.left(at);
  const auto lineStart = prefix.lastIndexOf(QLatin1Char('\n')) + 1;
  row["line"] = prefix.count(QLatin1Char('\n'));
  row["column"] = at - lineStart;
  auto anchor = text.mid(at, std::min<qsizetype>(length, 120));
  if(anchor.back().isHighSurrogate()) {
    anchor.chop(1);
  }
  row["anchor"] = anchor.toString();
  auto start = std::max(lineStart, at - 14);
  if(start > lineStart && text.at(start).isLowSurrogate()) {
    --start;
  }
  auto window = text.mid(start, 120);
  if(window.back().isHighSurrogate()) {
    window.chop(1);
  }
  row["excerpt"] = (start > lineStart ? QStringLiteral("…") : QString()) + window.toString().section(QLatin1Char('\n'), 0, 0).simplified();
}

QVariantList results(const QVector<Entry>& entries, const QString& profile, const QString& query, const QPromise<QVariantList>& job) {
  QVector<heap::notes::LiteralSearch> words;
  for(const auto& term : query.simplified().split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
    words.emplaceBack().reset(term, Qt::CaseInsensitive);
  }
  QHash<QString, int> counts;
  QHash<QString, int> compactCounts;
  QHash<QPair<QString, QString>, int> perInstance;
  for(const Entry& entry : entries) {
    ++counts[entry.key];
    ++compactCounts[compactKey(entry)];
  }
  for(const Entry& entry : entries) {
    if(counts.value(entry.key) > 1) {
      ++perInstance[{entry.key, heap::local::IssueIndex::siteLabel(entry.provider, entry.url)}];
    }
  }
  QVariantList rows;
  for(const Entry& entry : entries) {
    if(job.isCanceled()) {
      return {};
    }
    if(QStringView(entry.body).trimmed().isEmpty()) {
      continue;
    }
    const QString host =
        words.isEmpty() && counts.value(entry.key) == 1 ? QString() : heap::local::IssueIndex::siteLabel(entry.provider, entry.url);
    qsizetype at = -1;
    qsizetype length = 0;
    qsizetype titleAt = -1;
    qsizetype titleLength = 0;
    const bool matches = std::all_of(words.cbegin(), words.cend(), [&](const auto& word) {
      const auto pos = word.indexIn(entry.body);
      if(pos < 0) {
        const auto titlePos = word.indexIn(entry.title);
        if(titlePos >= 0 && titleAt < 0) {
          titleAt = titlePos;
          titleLength = word.size();
        }
        return titlePos >= 0 || word.indexIn(entry.key) >= 0 || word.indexIn(entry.id) >= 0 || word.indexIn(entry.provider) >= 0 ||
               word.indexIn(host) >= 0;
      }
      if(at < 0) {
        at = pos;
        length = word.size();
      }
      return true;
    });
    if(!matches) {
      continue;
    }
    QVariantMap row{{"kind", "taskNote"},
                    {"id", entry.id},
                    {"profile", profile},
                    {"key", entry.key},
                    {"title", entry.title},
                    {"provider", entry.provider},
                    {"url", entry.url},
                    {"externalKey", entry.externalKey},
                    {"archived", entry.archived}};
    const QString brief = compactKey(entry);
    if(brief != entry.key && compactCounts.value(brief) == 1) {
      row["shortKey"] = brief;
    }
    if(titleAt >= 0) {
      row["titleHit"] = entry.title.mid(titleAt, titleLength);
    }
    if(counts.value(entry.key) > 1) {
      row["instance"] = host.isEmpty() || perInstance.value({entry.key, host}) > 1 ? entry.id : host;
    }
    if(at >= 0) {
      addMatch(row, entry.body, at, length);
    } else {
      const auto excerpt = markdownExcerpt(entry.body);
      // Code-only notes and logs still need a recognizable preview.
      auto raw = QStringView(entry.body).trimmed().left(120);
      if(raw.back().isHighSurrogate()) {
        raw.chop(1);
      }
      row["excerpt"] = excerpt.isEmpty() ? raw.toString().simplified() : excerpt;
    }
    rows.append(row);
  }
  return rows;
}

}  // namespace

TaskNoteSearch::~TaskNoteSearch() {
  cancel();
}

void TaskNoteSearch::cancel() {
  if(m_current) {
    m_current->cancel();
    m_current->deleteLater();
    m_current = nullptr;
  }
}

void TaskNoteSearch::search(TaskModel* tasks, const QString& profile, const QString& query) {
  cancel();
  QVector<Entry> entries;
  if(tasks && !profile.isEmpty()) {
    for(const Task& t : tasks->items()) {
      if(!t.local.notes.isEmpty()) {
        const auto key = displayTicketKey(t);
        entries.append(
            {t.id, key.isEmpty() ? t.id : key, t.title, t.local.notes, t.externalProvider, t.externalUrl, externalKeyOf(t), t.archived});
      }
    }
  }
  if(entries.isEmpty()) {
    emit ready({});
    return;
  }
  // Pass only implicitly shared strings to the worker. Neither a large
  // paste nor searching the end of a log should hold up the text field.
  auto promise = std::make_shared<QPromise<QVariantList>>();
  auto* watcher = new QFutureWatcher<QVariantList>(this);
  m_current = watcher;
  connect(watcher, &QFutureWatcher<QVariantList>::finished, this, [this, watcher] {
    watcher->deleteLater();
    if(watcher != m_current) {
      return;
    }
    m_current = nullptr;
    emit ready(watcher->result());
  });
  promise->start();
  watcher->setFuture(promise->future());
  QThreadPool::globalInstance()->start(
      [promise, entries = std::move(entries), profile, query] {
        promise->addResult(results(entries, profile, query, *promise));
        promise->finish();
      },
      -1);
}
