#pragma once

#include "Models.h"

#include <QHash>
#include <QJsonObject>
#include <QUrl>

namespace heap::local {

// A Jira key is scoped to the instance, including the context path used by
// Data Center installations behind the same reverse proxy. Build once for
// all rows in the list. A filtered list must not make an ambiguous key unique.
class IssueIndex {
 public:
  explicit IssueIndex(const QVector<Task>& tasks) : m_tasks(tasks) {
    for(int row = 0; row < tasks.size(); ++row) {
      const auto& t = tasks.at(row);
      if(t.externalProvider.isEmpty() || t.externalId.isEmpty()) {
        continue;
      }
      const auto key = address(t.externalProvider, externalKeyOf(t), site(t.externalUrl));
      if(!key.isEmpty()) {
        m_rows.insert(key, m_rows.contains(key) ? -1 : row);
      }
    }
  }

  int resolve(const Task& source, const QJsonObject& issue) const {
    const auto key = issue.value("key").toString().trimmed();
    if(key.isEmpty()) {
      return -1;
    }
    const auto origin = site(source.externalUrl);
    const auto url = issue.value("url").toString();
    const auto target = url.isEmpty() ? origin : site(url);
    if((!source.externalUrl.isEmpty() && origin.isEmpty()) || (!url.isEmpty() && target.isEmpty()) ||
       (!origin.isEmpty() && target != origin)) {
      return -1;
    }
    if(source.externalProvider == "jira" && !url.isEmpty()) {
      const auto path = QUrl(url).path();
      const auto pos = path.lastIndexOf("/browse/", -1, Qt::CaseInsensitive);
      if(pos >= 0 && path.mid(pos + 8).section('/', 0, 0).compare(key, Qt::CaseInsensitive) != 0) {
        return -1;
      }
    }
    const auto row = m_rows.value(address(source.externalProvider, key, target), -1);
    if(row < 0) {
      return -1;
    }
    const auto& candidate = m_tasks.at(row);
    if(!candidate.externalUrl.isEmpty() && target.isEmpty()) {
      return -1;
    }
    return row;
  }

  // One Jira installation may live below a context path on a shared host.
  static QString site(const QString& raw) {
    QUrl url(raw.trimmed(), QUrl::StrictMode);
    if(!url.isValid() || url.host().isEmpty() || (url.scheme() != "https" && url.scheme() != "http")) {
      return {};
    }
    if(url.port() == (url.scheme() == "https" ? 443 : 80)) {
      url.setPort(-1);
    }
    auto path = url.adjusted(QUrl::NormalizePathSegments | QUrl::StripTrailingSlash).path();
    const auto at = path.lastIndexOf("/browse/", -1, Qt::CaseInsensitive);
    const auto api = path.lastIndexOf("/rest/api/", -1, Qt::CaseInsensitive);
    url.setPath(at >= 0 ? path.left(at) : api >= 0 ? path.left(api) : QString());
    return url.toString(QUrl::RemoveUserInfo | QUrl::RemoveQuery | QUrl::RemoveFragment);
  }

  // Human-readable disambiguation only. Keep the full task address for actions.
  static QString siteLabel(const QString& provider, const QString& raw) {
    QUrl url(provider == "jira" ? site(raw) : raw);
    url.setUserInfo({});
    return url.authority() + (provider == "jira" ? url.path() : QString());
  }

 private:
  static QString address(const QString& provider, const QString& key, const QString& site) {
    if(provider.isEmpty() || key.isEmpty()) {
      return {};
    }
    return provider + QChar(0x1f) + site + QChar(0x1f) + key.trimmed().toCaseFolded();
  }

  const QVector<Task>& m_tasks;
  QHash<QString, int> m_rows;
};

}  // namespace heap::local
