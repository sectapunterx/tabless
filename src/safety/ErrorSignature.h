#pragma once

#include <QDateTime>
#include <QString>
#include <QStringList>
#include <QVector>

#include <atomic>

// "You've seen this before" (APP-159): when what was pasted or typed into
// quick capture, a task description or search looks like an error or a stack
// trace, its gist is looked up in the user's own notes, docs and tasks, and a
// quiet hint names the place it came up before. Local text only, nothing sent
// anywhere, nothing done beyond showing the hint.
//
// Three pure steps, each tested on its own:
//   looksLikeError  — is this an error at all (a heuristic, tuned to stay
//                     quiet on prose that merely mentions "error");
//   signatureOf     — its gist: the error type and the words of its message,
//                     with numbers, addresses, paths and times stripped, so
//                     the same failure on another day or line still matches;
//   rankIncidents   — which candidate and line mention that gist.
namespace heap::safety {

struct ErrorSignature {
  QString type;       // "nullpointerexception", "typeerror", "panic", "error" …
  QStringList words;  // normalized message words, in order, no repeats

  bool isEmpty() const {
    return type.isEmpty() && words.isEmpty();
  }

  bool operator==(const ErrorSignature&) const = default;
};

bool looksLikeError(const QString& text);

ErrorSignature signatureOf(const QString& text);

// Lower-case words of `text` with paths, hex addresses, numbers, times and
// short or common words removed — the vocabulary signatures are compared in.
QStringList normalizedWords(const QString& text);

struct SeenCandidate {
  QString kind;  // "note" | "docPage" | "task"
  QString id;
  QString title;
  QString profileId;
  QDateTime when;
  QString text;
  QString section = {};
};

struct IncidentMatch {
  qsizetype candidate = -1;
  double score = 0;
  qsizetype offset = -1;  // In the original UTF-16 source. A title has no body offset.
  int words = 0;
  bool exact = false;
};

// One ranked result per document or task section. Ambient hints require
// stronger evidence than an explicit search. Accept literal text only when
// the caller deliberately supplied an empty signature.
QVector<IncidentMatch> rankIncidents(const ErrorSignature& signature,
                                     const QString& query,
                                     const QVector<SeenCandidate>& candidates,
                                     bool hint,
                                     const std::atomic_bool* cancelled = nullptr);

}  // namespace heap::safety
