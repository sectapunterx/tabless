#pragma once

#include "Models.h"

#include <QRegularExpression>
#include <QString>
#include <QUrl>
#include <QUrlQuery>

// Canonical extraction of a video-call join link from a calendar event.
//
// Priority:
//   1. Explicit conference property (X-GOOGLE-CONFERENCE / RFC 7986 CONFERENCE;VALUE=URI)
//   2. Known video-call domains found in `location`, then `notes`
//      (meet.google.com, *.zoom.us/j/, teams.microsoft.com/l/meetup-join,
//       teams.live.com, meet.jit.si, *.webex.com, telemost.yandex.ru,
//       *.ktalk.ru, app.gather.town, whereby.com, discord.gg, cal.com/video)
//   3. Fallback to explicit `event.url` (skipping SafeLinks / banner junk)
namespace heap::cal {

namespace detail {

inline QString trimUrlTail(QString url) {
  while(!url.isEmpty() && (url.endsWith(QLatin1Char('.')) || url.endsWith(QLatin1Char(',')) || url.endsWith(QLatin1Char(';')) ||
                           url.endsWith(QLatin1Char(')')) || url.endsWith(QLatin1Char(']')) || url.endsWith(QLatin1Char('>')))) {
    url.chop(1);
  }
  return url;
}

inline bool isSafeLinkHost(const QString& host) {
  const QString h = host.toLower();
  return h.endsWith(QLatin1String(".safelinks.protection.outlook.com")) || h == QLatin1String("safelinks.protection.outlook.com");
}

inline bool isHttpUrl(const QUrl& u) {
  if(!u.isValid() || u.host().isEmpty()) {
    return false;
  }
  const QString scheme = u.scheme().toLower();
  return scheme == QLatin1String("https") || scheme == QLatin1String("http");
}

inline bool isKnownVideoCallUrl(const QUrl& u) {
  if(!isHttpUrl(u)) {
    return false;
  }
  const QString host = u.host().toLower();
  const QString path = u.path().toLower();
  if(host == QLatin1String("meet.google.com")) {
    return path.size() > 1;
  }
  if((host == QLatin1String("zoom.us") || host.endsWith(QLatin1String(".zoom.us"))) && path.contains(QLatin1String("/j/"))) {
    return true;
  }
  if(host == QLatin1String("teams.microsoft.com") && path.contains(QLatin1String("/l/meetup-join"))) {
    return true;
  }
  if(host == QLatin1String("teams.live.com")) {
    return true;
  }
  if(host == QLatin1String("meet.jit.si")) {
    return path.size() > 1;
  }
  if(host == QLatin1String("webex.com") || host.endsWith(QLatin1String(".webex.com"))) {
    return path.size() > 1;
  }
  if(host == QLatin1String("telemost.yandex.ru")) {
    return path.size() > 1;
  }
  if(host == QLatin1String("ktalk.ru") || host.endsWith(QLatin1String(".ktalk.ru"))) {
    return true;
  }
  if(host == QLatin1String("app.gather.town")) {
    return true;
  }
  if(host == QLatin1String("whereby.com")) {
    return path.size() > 1;
  }
  if(host == QLatin1String("discord.gg")) {
    return path.size() > 1;
  }
  if(host == QLatin1String("cal.com") && path.startsWith(QLatin1String("/video"))) {
    return true;
  }
  // Self-hosted corporate video room URLs (e.g. Talk/Zoom clones: https://talk.corp.ru/j/42).
  if(path.contains(QLatin1String("/j/")) && !isSafeLinkHost(host)) {
    return true;
  }
  return false;
}

// Unwrap an Outlook SafeLinks URL only when its inner target is a known video call.
inline QString unwrapVideoSafeLink(const QUrl& u) {
  if(!isSafeLinkHost(u.host())) {
    return {};
  }
  const QUrlQuery q(u);
  const QString inner = q.queryItemValue(QStringLiteral("url"), QUrl::FullyDecoded).trimmed();
  if(inner.isEmpty()) {
    return {};
  }
  const QUrl innerUrl(inner);
  return isKnownVideoCallUrl(innerUrl) ? inner : QString();
}

inline QString firstKnownVideoUrlIn(const QString& text) {
  if(text.isEmpty()) {
    return {};
  }
  static const QRegularExpression kUrl(QStringLiteral("https?://[^\\s<>\"'\\]\\)]+"), QRegularExpression::CaseInsensitiveOption);
  auto it = kUrl.globalMatch(text);
  while(it.hasNext()) {
    const QString candidate = trimUrlTail(it.next().captured(0));
    const QUrl u(candidate);
    if(isKnownVideoCallUrl(u)) {
      return candidate;
    }
    const QString unwrapped = unwrapVideoSafeLink(u);
    if(!unwrapped.isEmpty()) {
      return unwrapped;
    }
  }
  return {};
}

inline bool isLikelyNoiseUrl(const QUrl& u) {
  if(isSafeLinkHost(u.host())) {
    return true;
  }
  const QString path = u.path().toLower();
  if(path.endsWith(QLatin1String(".png")) || path.endsWith(QLatin1String(".jpg")) || path.endsWith(QLatin1String(".jpeg")) ||
     path.endsWith(QLatin1String(".gif")) || path.endsWith(QLatin1String(".svg")) || path.endsWith(QLatin1String(".ico"))) {
    return true;
  }
  return path.contains(QLatin1String("unsubscribe")) || path.contains(QLatin1String("privacy")) ||
         path.contains(QLatin1String("terms-of-use")) || path.contains(QLatin1String("help.outlook")) ||
         path.contains(QLatin1String("support.microsoft.com/office"));
}

}  // namespace detail

inline QString extractMeetingLink(const QString& conferenceUrl,
                                  const QString& location,
                                  const QString& notes,
                                  const QString& fallbackUrl = {}) {
  // 1. Explicit conference property (X-GOOGLE-CONFERENCE / RFC 7986 CONFERENCE;VALUE=URI).
  const QString conf = detail::trimUrlTail(conferenceUrl.trimmed());
  if(!conf.isEmpty()) {
    const QUrl u(conf);
    if(detail::isHttpUrl(u)) {
      const QString unwrapped = detail::unwrapVideoSafeLink(u);
      return !unwrapped.isEmpty() ? unwrapped : conf;
    }
  }
  // 2. Known video-call domains (or corporate /j/ rooms) in location, then notes.
  if(const QString inLoc = detail::firstKnownVideoUrlIn(location); !inLoc.isEmpty()) {
    return inLoc;
  }
  if(const QString inNotes = detail::firstKnownVideoUrlIn(notes); !inNotes.isEmpty()) {
    return inNotes;
  }
  // 2b. Any non-noise http(s) URL explicitly placed in the Location field.
  if(!location.isEmpty()) {
    static const QRegularExpression kLocUrl(QStringLiteral("https?://[^\\s<>\"'\\]\\)]+"), QRegularExpression::CaseInsensitiveOption);
    auto it = kLocUrl.globalMatch(location);
    while(it.hasNext()) {
      const QString candidate = detail::trimUrlTail(it.next().captured(0));
      const QUrl u(candidate);
      if(detail::isHttpUrl(u) && !detail::isLikelyNoiseUrl(u)) {
        return candidate;
      }
    }
  }
  // 3. Explicit URL fallback (skipping SafeLinks / banner junk).
  const QString rawUrl = detail::trimUrlTail(fallbackUrl.trimmed());
  if(!rawUrl.isEmpty()) {
    const QUrl u(rawUrl);
    if(detail::isHttpUrl(u)) {
      if(const QString unwrapped = detail::unwrapVideoSafeLink(u); !unwrapped.isEmpty()) {
        return unwrapped;
      }
      if(!detail::isLikelyNoiseUrl(u)) {
        return rawUrl;
      }
    }
  }
  return {};
}

inline QString extractMeetingLink(const CalEvent& e) {
  return extractMeetingLink(e.conferenceUrl, e.location, e.notes, e.url);
}

}  // namespace heap::cal
