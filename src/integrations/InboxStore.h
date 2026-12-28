#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

struct Task;
namespace heap::git {
struct TicketWaitReason;
}

namespace heap::integrations {

// One unified tracker notification / action item stored locally in
// `<dataDir>/inbox.json` (survives restarts, offline-first).
struct InboxItem {
  QString id;            // stable unique key, e.g. "gitlab:todo:42", "github:notif:123", "jira:mention:PROJ-9"
  QString source;        // "jira" | "gitlab" | "github" | "linear" | "ci" | "mr" | "mattermost"
  QString instanceId;    // provider instance key, e.g. "jira" or "jira@work"
  QString kind;          // "mention" | "review" | "assigned" | "ci" | "question" | "comment"
  QString title;         // issue/MR title or channel name
  QString snippet;       // preview text / comment snippet
  QString author;        // who triggered it
  QString externalId;    // "PROJ-123", "42", "!17"
  QString project;       // "owner/repo", "group/project", "PROJ"
  QString taskId;        // linked local Task id when known
  QString url;           // web link
  QString remoteId;      // GitLab todo id or GitHub thread id for remote mark-read
  QDateTime createdAt;   // when the event happened
  QDateTime updatedAt;   // newest update timestamp
  QDateTime snoozedUntil;
  bool read = false;
  bool resolved = false;  // disappeared from a complete upstream poll

  QJsonObject toJson() const;
  static InboxItem fromJson(const QJsonObject& obj);
  QVariantMap toVariantMap() const;
};

// Persistent local store for Unified Tracker Inbox items.
// Atomic saves via QSaveFile; deterministic merge/filter/snooze logic.
class InboxStore {
 public:
  InboxStore() = default;

  bool load(const QString& filePath);
  bool save(const QString& filePath) const;

  const QVector<InboxItem>& items() const {
    return m_items;
  }

  // Replace or insert an item while preserving local `read` and `snoozedUntil`
  // state when the same event has not been updated since.
  void upsert(const InboxItem& item);

  // Merge a batch fetched from `source` + `instanceId`. If `complete` is true,
  // existing unread items from the same source+instanceId not present in `batch`
  // are marked `resolved = true` so the inbox cleans itself.
  // Returns the number of newly added unread items.
  int mergeBatch(const QString& source, const QString& instanceId, const QVector<InboxItem>& batch, bool complete);

  bool markRead(const QString& id, bool read = true);
  int markAllRead(const QString& sourceFilter = QString());
  bool snooze(const QString& id, const QDateTime& until);
  bool clearSnooze(const QString& id);
  bool remove(const QString& id);

  // Last-seen watermark per task id (used by TicketWaits::judgeTicketWait).
  QDateTime lastSeen(const QString& taskId) const;
  void setLastSeen(const QString& taskId, const QDateTime& when);

  // Remove resolved/read items older than `maxAgeDays`.
  int prune(const QDateTime& now, int maxAgeDays = 30);

  // Return active (unread, unresolved, not currently snoozed) items filtered by
  // source ("all" or empty = any) and kind ("all" or empty = any), newest first.
  QVector<InboxItem> filtered(const QString& sourceFilter,
                              const QString& kindFilter,
                              const QDateTime& now,
                              bool includeRead = false) const;

  int unreadCount(const QDateTime& now) const;

  // Convert local ticket-wait evaluation (`git/TicketWaits.h`) into an InboxItem.
  static InboxItem fromTicketWait(const Task& task, const heap::git::TicketWaitReason& wait);

 private:
  int indexOf(const QString& id) const;

  QVector<InboxItem> m_items;
  QHash<QString, QDateTime> m_seenByTask;
};

// ── Pure remote inbox parsers (unit-tested with canned JSON) ──

// GitLab `GET /api/v4/todos?state=pending`
QVector<InboxItem> parseGitlabTodos(const QByteArray& json, const QString& instanceId = QStringLiteral("gitlab"));

// GitHub `GET /notifications`
QVector<InboxItem> parseGithubNotifications(const QByteArray& json, const QString& instanceId = QStringLiteral("github"));

// Jira secondary inbox search (`comment ~ currentUser()`, watched, assigned).
QVector<InboxItem> parseJiraInboxIssues(const QByteArray& json,
                                        const QString& baseUrl,
                                        const QStringList& myHandles,
                                        const QString& instanceId = QStringLiteral("jira"));

// Mattermost `POST /api/v4/teams/{id}/posts/search` response for @mentions.
QVector<InboxItem> parseMattermostMentions(const QByteArray& json,
                                           const QString& host,
                                           const QString& teamName,
                                           const QString& myUserId,
                                           const QString& instanceId = QStringLiteral("mattermost"));

}  // namespace heap::integrations
