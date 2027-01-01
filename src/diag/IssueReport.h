#pragma once

#include <QString>
#include <QUrl>

namespace heap::diag {

// A diagnostic draft stays local until a person chooses to open GitHub.
// An invalid URL means the encoded body exceeds the hand-off limit.
QUrl issueDraftUrl(const QString& body);
QString platformFamily();
QString scrubDiagnostics(const QString& text, const QString& homePath, const QString& userName);

// `text` with the home directory replaced by "~" (either slash direction, any
// case, as Windows paths come) and any remaining whole-word occurrence of the
// user name replaced by "<user>". A user name shorter than three characters is
// left alone: replacing "al" would shred ordinary words.
QString scrubPersonalPaths(const QString& text, const QString& homePath, const QString& userName);

// The last `maxLines` whole lines of `text`, then cut to at most `maxChars`
// from the end on a line boundary where one exists.
QString tailLines(const QString& text, int maxLines, int maxChars);

// The login name of the current user, from the environment ("USERNAME" on
// Windows, "USER" elsewhere). Empty when neither is set.
QString currentUserName();

}  // namespace heap::diag
