#pragma once

#include "Models.h"

#include <QUuid>

#include <algorithm>

namespace heap::notes {

// Short legacy ids remain valid. A 32-bit prefix can collide in an ordinary
// multi-year vault, and NoteModel::upsert would then overwrite the old note.
inline QString newNoteId() {
  return QStringLiteral("note-") + QUuid::createUuid().toString(QUuid::WithoutBraces);
}

inline QString unusedNoteId(const QVector<Note>& existing) {
  QString id;
  do {
    id = newNoteId();
  } while(std::any_of(existing.cbegin(), existing.cend(), [&](const Note& item) {
    return item.id == id;
  }));
  return id;
}

}  // namespace heap::notes
