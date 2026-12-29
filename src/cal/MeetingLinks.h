#pragma once

#include "Models.h"

#include <QRegularExpression>
#include <QUrl>

namespace heap::cal {

// A calendar URL is often an agenda, not a way to join. Never promote
// arbitrary links in imported notes to the one-click Join action.
inline QString webMeetingUrl(const QString& text) {
  const QUrl url(text.trimmed(), QUrl::StrictMode);
  if(!url.isValid() || url.host().isEmpty() || !url.userInfo().isEmpty() ||
     (url.scheme() != QLatin1String("http") && url.scheme() != QLatin1String("https"))) {
    return {};
  }
  return text.trimmed();
}

inline QString firstMeetingUrl(const QString& location, const QString& body) {
  static const QRegularExpression kUrl(QStringLiteral(R"(https?://[^\s<>"'\]\)]+)"), QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression host(QStringLiteral(R"((^|\.)(meet|teams|talk|zoom|jitsi|webex|telemost|meetings|calls?|video)\.)"),
                                       QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression path(QStringLiteral(R"((^|/)(join|meet|meetup-join|j|conference|calls?|jitsi|rooms?)/)"),
                                       QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression label(QStringLiteral(R"((join|подключиться|войти во встречу)\s*:?\s*$)"),
                                        QRegularExpression::CaseInsensitiveOption);
  for(const QString* text : {&location, &body}) {
    auto links = kUrl.globalMatch(*text);
    while(links.hasNext()) {
      const auto match = links.next();
      QString url = match.captured();
      while(url.endsWith(QLatin1Char('.')) || url.endsWith(QLatin1Char(',')) || url.endsWith(QLatin1Char(';'))) {
        url.chop(1);
      }
      const QUrl parsed(url);
      if(!webMeetingUrl(url).isEmpty() && (host.match(parsed.host()).hasMatch() || path.match(parsed.path()).hasMatch() ||
                                           label.match(text->left(match.capturedStart()).right(32)).hasMatch())) {
        return url;
      }
    }
  }
  return {};
}

inline QString meetingLink(const CalEvent& event) {
  const QString explicitLink = webMeetingUrl(event.conferenceUrl);
  if(!explicitLink.isEmpty()) {
    return explicitLink;
  }
  if(!event.invitation.contains("uid") && !webMeetingUrl(event.url).isEmpty()) {
    return webMeetingUrl(event.url);  // Typed in Call, or extracted by Outlook.
  }
  const QString call = firstMeetingUrl(event.url, event.location);
  return call.isEmpty() ? firstMeetingUrl({}, event.notes) : call;
}

inline bool isMeeting(const CalEvent& event) {
  return !event.allDay && event.type != QLatin1String("focus") && event.response != QLatin1String("declined");
}

// A task mentioned in a meeting can still need its own work time.
// Only a focus reservation or the meeting created alongside its mirror
// task can represent that slot, and only at the same local start time.
inline bool representsTaskSlot(const CalEvent& event) {
  return !event.profileId.isEmpty() && !event.taskId.isEmpty() && !event.allDay && event.response != QLatin1String("declined") &&
         event.transparency.compare(QLatin1String("TRANSPARENT"), Qt::CaseInsensitive) != 0 &&
         (event.type == QLatin1String("focus") || event.extra.value("capturePair").toBool());
}

}  // namespace heap::cal
