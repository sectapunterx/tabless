// An explicit conversation from a linked person. The directory is local.
// History lives only in the open dialog. A pin remembers a route, not a post.
#include "AppController.h"

#include "integrations/MattermostClient.h"

#include <QCryptographicHash>
#include <QJsonDocument>

#include <utility>

namespace {
using Client = heap::integrations::MattermostClient;

QString addressKey(const QJsonArray& address) {
  return QString::fromLatin1(
      QCryptographicHash::hash(QJsonDocument(address).toJson(QJsonDocument::Compact), QCryptographicHash::Sha256).toHex());
}

QVariantMap uniqueDestination(const QVariantList& choices, const QString& id) {
  QVariantMap match;
  for(const auto& item : choices) {
    const auto target = item.toMap();
    if(target.value("id").toString() == id) {
      if(!match.isEmpty()) {
        return {};
      }
      match = target;
    }
  }
  return match;
}
}  // namespace

QVariantList AppController::mattermostTargets(const QString& personId) const {
  QVariantList out;
  const auto row = m_people.indexOfId(personId);
  if(row < 0 || personId.isEmpty()) {
    return out;
  }
  const auto& person = m_people.items().at(row);
  const auto pins = person.extra.value("mmThreads").toObject();
  const auto addresses = person.extra.value("questionPeers").toArray();
  const auto cfg = settingsMap().value("integrations").toMap().value("mattermost").toMap();
  const auto configured = Client::normalizeHost(cfg.value("host").toString());
  const auto contacts = QJsonDocument::fromJson(m_docsState.toUtf8()).object().value("contacts").toArray();
  for(const auto& v : contacts) {
    const auto c = v.toObject();
    if(c.value("source").toString() != QLatin1String("mattermost")) {
      continue;
    }
    const auto host = c.value("mmHost").toString();
    const auto owner = c.value("mmOwner").toString();
    const auto peer = c.value("mmId").toString();
    const QJsonObject address{{"host", host}, {"owner", owner}, {"peer", peer}};
    if(person.extra.contains("captureHandle") ? !addresses.contains(address) : c.value("personId").toString() != personId) {
      continue;
    }
    auto login = c.value("mm").toObject().value("mattermost").toString();
    if(login.startsWith('@')) {
      login.remove(0, 1);
    }
    QString reason;
    if(host.isEmpty() || owner.isEmpty() || peer.isEmpty() || login.isEmpty()) {
      reason = "refresh";
    } else if(!cfg.value("connected").toBool() || !cfg.value("enabled", true).toBool()) {
      reason = "offline";
    } else if(host != configured || cfg.value("profileId").toString() != m_activeProfileId) {
      reason = "changed";
    }
    auto channels = c.value("mmChannels").toArray();
    bool direct = false;
    for(const auto& channel : std::as_const(channels)) {
      if(channel.toObject().value("type").toString() == QLatin1String("D")) {
        direct = true;
      }
    }
    if(!direct) {
      channels.prepend(QJsonObject{{"type", "D"}});
    }
    for(const auto& channel : std::as_const(channels)) {
      auto target = channel.toObject().toVariantMap();
      const auto channelId = target.value("channel").toString();
      const auto type = target.value("type").toString();
      const auto team = target.value("team").toString();
      if(type.isEmpty() || (channelId.isEmpty() && type != QLatin1String("D"))) {
        continue;
      }
      const auto id = addressKey({m_activeProfileId, host, owner, peer, team, channelId, type});
      target["id"] = id;
      target["personId"] = personId;
      target["contactPersonId"] = c.value("personId").toString();
      target["profileId"] = m_activeProfileId;
      target["host"] = host;
      target["peer"] = peer;
      target["owner"] = owner;
      target["login"] = login;
      target["reason"] = reason;
      target["pins"] = pins.value(id).toArray().toVariantList();
      out.append(target);
    }
  }
  return out;
}

void AppController::closeMattermost() {
  ++m_mattermostGeneration;
  m_mattermostView.clear();
  const QString pending = std::exchange(m_mattermostPending, QString());
  if(!pending.isEmpty()) {
    emit mattermostFinished(pending, {{"code", "uncertain"}});
  }
}

void AppController::requestMattermost(const QString& personId, const QString& targetId, const QString& action, const QVariantMap& options) {
  const auto refuse = [this, &targetId](const QString& code) {
    emit mattermostFinished(targetId, {{"code", code}});
  };
  if(!m_mattermostPending.isEmpty()) {
    refuse("busy");
    return;
  }
  const auto target = uniqueDestination(mattermostTargets(personId), targetId);
  if(target.isEmpty()) {
    refuse("changed");
    return;
  }
  const auto reason = target.value("reason").toString();
  if(!reason.isEmpty()) {
    refuse(reason);
    return;
  }
  const bool write = action == QLatin1String("send");
  const bool open = action == QLatin1String("direct");
  if(!write && !open && action != QLatin1String("read")) {
    refuse("changed");
    return;
  }
  auto* client = directoryClient("mattermost");
  if(!client || !client->isConfigured()) {
    refuse("offline");
    return;
  }
  Client::Chat chat;
  if(write) {
    chat.action = Client::ChatAction::Post;
  } else {
    chat.action = open ? Client::ChatAction::OpenDirect : Client::ChatAction::Read;
  }
  chat.host = target.value("host").toString();
  chat.owner = target.value("owner").toString();
  chat.peer = target.value("peer").toString();
  chat.login = target.value("login").toString();
  chat.team = target.value("team").toString();
  chat.name = target.value("name").toString();
  chat.channel = target.value("channel").toString();
  chat.type = target.value("type").toString();
  chat.root = options.value("root").toString();
  chat.before = options.value("before").toString();
  chat.consent = options.value("consent").toBool();
  if(write) {
    // A read of some other user, server, profile or thread is never consent.
    if(m_mattermostView.value("personId").toString() != personId || m_mattermostView.value("id").toString() != targetId ||
       m_mattermostView.value("root").toString() != chat.root || m_mattermostView.value("login").toString() != chat.login ||
       m_mattermostView.value("name").toString() != chat.name) {
      refuse("changed");
      return;
    }
    chat.rootVersion = m_mattermostView.value("version").toString();
    chat.message = options.value("message").toString();
  } else {
    m_mattermostView.clear();
  }
  const auto serial = ++m_mattermostGeneration;
  m_mattermostPending = targetId;
  chat.current = [this, serial, target, targetId, personId, client] {
    if(serial != m_mattermostGeneration || m_directoryClients.value("mattermost") != client) {
      return false;
    }
    const auto current = uniqueDestination(mattermostTargets(personId), targetId);
    return !current.isEmpty() && current.value("reason").toString().isEmpty() && current.value("name") == target.value("name") &&
           current.value("login") == target.value("login");
  };
  chat.finished = [this, serial, targetId, personId, root = chat.root, target, current = chat.current](const QVariantMap& result) {
    if(serial != m_mattermostGeneration) {
      return;
    }
    m_mattermostPending.clear();
    const auto code = result.value("code").toString();
    if(!current()) {
      m_mattermostView.clear();
      const bool possiblySent = code == "opened" || code == "sent" || code == "uncertain";
      emit mattermostFinished(targetId, {{"code", possiblySent ? "uncertain" : "changed"}});
      return;
    }
    if(code == "read") {
      m_mattermostView = {{"id", targetId},
                          {"personId", personId},
                          {"root", root},
                          {"login", target.value("login")},
                          {"name", target.value("name")},
                          {"version", result.value("rootVersion")}};
    } else if(code == "opened") {
      // Only a verified channel ID is imported. Starting a conversation is
      // separate from posting and does not change the local question.
      const auto channel = result.value("channel").toString();
      auto docs = QJsonDocument::fromJson(m_docsState.toUtf8()).object();
      auto contacts = docs.value("contacts").toArray();
      for(int i = 0; i < contacts.size(); ++i) {
        auto c = contacts.at(i).toObject();
        if(c.value("source").toString() != QLatin1String("mattermost") ||
           c.value("personId").toString() != target.value("contactPersonId").toString() ||
           c.value("mmId").toString() != target.value("peer").toString() ||
           c.value("mmHost").toString() != target.value("host").toString() ||
           c.value("mmOwner").toString() != target.value("owner").toString()) {
          continue;
        }
        auto channels = c.value("mmChannels").toArray();
        channels.prepend(QJsonObject{{"channel", channel}, {"type", "D"}, {"name", ""}, {"team", ""}});
        c.insert("mmChannels", channels);
        contacts.replace(i, c);
        docs.insert("contacts", contacts);
        setDocsState(QString::fromUtf8(QJsonDocument(docs).toJson(QJsonDocument::Compact)));
        scheduleSave();
        break;
      }
    } else if(code != "sent") {
      m_mattermostView.clear();
    }
    emit mattermostFinished(targetId, result);
  };
  client->conversation(chat);
}

bool AppController::pinMattermostThread(const QString& personId, const QString& targetId, const QString& root, bool pin) {
  if(root.isEmpty() || !m_mattermostPending.isEmpty()) {
    return false;
  }
  const auto row = m_people.indexOfId(personId);
  if(row < 0 || uniqueDestination(mattermostTargets(personId), targetId).isEmpty()) {
    return false;
  }
  if(pin && (m_mattermostView.value("personId").toString() != personId || m_mattermostView.value("id").toString() != targetId ||
             m_mattermostView.value("root").toString() != root)) {
    return false;
  }
  auto person = m_people.items().at(row);
  auto pins = person.extra.value("mmThreads").toObject();
  auto roots = pins.value(targetId).toArray();
  if(pin == roots.contains(root)) {
    return true;
  }
  if(pin) {
    roots.prepend(root);
  } else {
    for(int i = 0; i < roots.size(); ++i) {
      if(roots.at(i).toString() == root) {
        roots.removeAt(i);
        break;
      }
    }
  }
  if(roots.isEmpty()) {
    pins.remove(targetId);
  } else {
    pins.insert(targetId, roots);
  }
  const UndoScope scope(this, tr_("person.editUndone").arg(person.name));
  person.extra.insert("mmThreads", pins);
  m_people.upsert(person);
  scheduleSave();
  return true;
}
