#include "diag/Trace.h"
#include "markdown/MdHtml.h"
#include "markdown/MdParser.h"
#include "markdown/NoteWebLinks.h"
#include "notes/NoteLinks.h"

#include <QHash>
#include <QThread>
#include <QUrl>

#include <algorithm>
#include <memory>
#include <utility>

namespace heap::notes {

static bool mayHaveWebLinks(const QString& source) {
  return source.contains(QStringLiteral("http"), Qt::CaseInsensitive) || source.contains(QStringLiteral("www."), Qt::CaseInsensitive);
}

QVector<NoteWebLinks::WebLink> NoteWebLinks::collect(const heap::md::MdAst& ast) {
  QVector<WebLink> out;
  QHash<QString, qsizetype> seen;
  for(const auto& item : ast.inlines) {
    if(item.type != heap::md::InlineType::Link) {
      continue;
    }
    const QUrl url(item.href);
    if(!url.isValid() || url.host().isEmpty() || (url.scheme() != QLatin1String("https") && url.scheme() != QLatin1String("http"))) {
      continue;
    }
    heap::md::MdBlock body;
    body.inlines = item.children;
    const auto text = heap::md::inlinePlainText(ast, body).simplified();
    WebLink link{item.href, text.isEmpty() ? item.href : text, item.title};
    const auto earlier = seen.constFind(item.href);
    if(earlier != seen.cend()) {
      // Prefer a name the author supplied over an earlier bare address.
      auto& first = out[*earlier];
      if(first.label == first.url && link.label != link.url) {
        first = std::move(link);
      }
    } else {
      seen.insert(item.href, out.size());
      out.append(std::move(link));
    }
  }
  return out;
}

void NoteWebLinks::clear() {
  update({}, {}, {}, nullptr);
}

void NoteWebLinks::update(const QString& profile, const QString& note, const QString& source, heap::md::MdDocument* document) {
  const bool switching = m_note != note || m_profile != profile;
  if(!switching && m_source == source) {
    return;
  }
  ++m_revision;
  m_profile = profile;
  m_note = note;
  // Avoid launching a worker for ordinary short notes. Leave larger scans to the worker.
  const bool skip = source.size() <= 16384 && !mayHaveWebLinks(source) && !mayHaveTaskReferences(source);
  m_source = skip ? QString{} : source;
  m_cached = {};
  if(switching || m_source.isEmpty()) {
    setTaskKeys({});
  }
  if(switching || (m_source.isEmpty() && !m_links.isEmpty())) {
    m_links.clear();
    m_matches.clear();
    m_offset = 0;
    if(!m_filter.isEmpty()) {
      m_filter.clear();
      emit filterChanged();
    }
    emit changed();
  }
  if(m_source.isEmpty()) {
    return;
  }
  if(document) {
    m_cached = document->cachedAstFor(source);
  }
  if(!m_busy) {
    m_busy = true;
    emit busyChanged();
    start();
  }
}

void NoteWebLinks::start() {
  const auto revision = m_revision;

  struct Result {
    QVector<WebLink> links;
    QStringList keys;
  };

  const auto result = std::make_shared<Result>();
  auto* worker = QThread::create([result, cached = std::exchange(m_cached, {}), source = m_source]() mutable {
    const heap::trace::Span linkTime(heap::trace::Step::NoteLinks);
    if(cached.isValid() || mayHaveWebLinks(source)) {
      if(!cached.isValid()) {
        cached = heap::md::parse(source);
      }
      result->links = collect(cached);
    }
    result->keys = taskReferences(source, cached);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, revision, result]() {
    if(m_revision == revision) {
      setTaskKeys(std::move(result->keys));
    }
    if(m_revision == revision && m_links != result->links) {
      m_links = std::move(result->links);
      if(total() <= pageSize() && !m_filter.isEmpty()) {
        m_filter.clear();
        emit filterChanged();
      }
      refresh();
    }
    if(m_revision != revision && !m_source.isEmpty()) {
      start();
      return;
    }
    m_busy = false;
    emit busyChanged();
  });
  worker->start(QThread::LowPriority);
}

void NoteWebLinks::setTaskKeys(QStringList keys) {
  if(keys != m_taskKeys) {
    m_taskKeys = std::move(keys);
    emit taskKeysChanged();
  }
}

void NoteWebLinks::setFilter(const QString& text) {
  if(text == m_filter) {
    return;
  }
  m_filter = text;
  m_offset = 0;
  emit filterChanged();
  refresh();
}

void NoteWebLinks::refresh() {
  m_matches.clear();
  const auto needle = m_filter.trimmed();
  for(int i = 0; i < total(); ++i) {
    const auto& link = m_links.at(i);
    if(needle.isEmpty() || link.label.contains(needle, Qt::CaseInsensitive) || link.title.contains(needle, Qt::CaseInsensitive) ||
       link.url.contains(needle, Qt::CaseInsensitive)) {
      m_matches.append(i);
    }
  }
  m_offset = std::min(m_offset, std::max(0, matches() - 1) / pageSize() * pageSize());
  emit changed();
}

QVariantList NoteWebLinks::rows() const {
  QVariantList result;
  for(int i = m_offset; i < matches() && i < m_offset + pageSize(); ++i) {
    const auto& link = m_links.at(m_matches.at(i));
    result.append(
        QVariantMap{{QStringLiteral("url"), link.url}, {QStringLiteral("label"), link.label}, {QStringLiteral("title"), link.title}});
  }
  return result;
}

void NoteWebLinks::step(int direction) {
  if(!direction) {
    return;
  }
  const int next = m_offset + (direction > 0 ? pageSize() : -pageSize());
  if(next >= 0 && next < matches()) {
    m_offset = next;
    emit changed();
  }
}

}  // namespace heap::notes
