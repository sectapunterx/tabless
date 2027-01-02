// Files attached to tasks and linked from notes. The store itself — ids,
// hashing, the folder — is storage/Attachments.h; this is the part that knows
// about tasks, notes, undo and the UI. Kept out of AppController.cpp, which is
// long enough; these are ordinary members.

#include "AppController.h"

#include "markdown/LogSyntax.h"
#include "markdown/TableImport.h"
#include "markdown/TablePaste.h"
#include "markdown/TableText.h"
#include "markdown/TerminalText.h"
#include "markdown/Xlsx.h"
#include "notes/FindMatches.h"
#include "notes/NoteId.h"
#include "notify/NotificationCenter.h"
#include "storage/AttachmentPages.h"
#include "storage/Attachments.h"

#include <QBuffer>
#include <QByteArrayView>
#include <QClipboard>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QHash>
#include <QImage>
#include <QJsonObject>
#include <QMimeData>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QStringDecoder>
#include <QThread>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <memory>
#include <optional>
#include <utility>

namespace att = heap::attachments;

#ifdef Q_OS_LINUX
namespace heap::notify {
std::unique_ptr<NotificationCenter> createLinuxDBus(QObject* parent);
}
#endif

namespace {

struct AttText {
  const char* en;
  const char* ru;
};

// The feature's own strings, in the UI language. Kept here rather than in the
// shared table so this file can be read, and merged, on its own.
const QHash<QString, AttText>& attTable() {
  static const QHash<QString, AttText> table = {
      {"attached.one", {"Attached %1 to %2", "«%1» прикреплён к %2"}},
      {"attached.many", {"Attached %1 files to %2", "К %2 прикреплено файлов: %1"}},
      {"attached.undo", {"Undid attaching the file · %1", "Прикрепление файла отменено · %1"}},
      {"removed", {"Detached %1 from %2", "«%1» откреплён от %2"}},
      {"removed.undo", {"Reattached %1 to %2", "«%1» снова прикреплён к %2"}},
      {"open.failed",
       {"Couldn’t open the file. Check file permissions and the default app for this file type.",
        "Не удалось открыть файл. Проверьте права доступа и приложение для этого типа файлов."}},
      {"reveal.failed",
       {"Couldn’t show this file. Check whether its folder is accessible.",
        "Не удалось открыть папку с файлом. Проверьте, доступна ли она."}},
      {"missing", {"%1 is no longer in the attachments folder", "«%1» больше нет в папке вложений"}},
      {"pasted", {"pasted-%1.png", "вставка-%1.png"}},
      {"export.omitted",
       {"Exported without attachments: %1 files (%2) are over the %3 export limit. Copy the attachments folder from Tabless's data "
        "folder next to the file, or export the notes as a folder.",
        "Экспорт без вложений: %1 файлов (%2) больше предела %3. Скопируйте папку attachments из папки данных Tabless рядом с "
        "файлом или экспортируйте заметки папкой."}},
      {"import.problems", {"Some attachments were not imported: %1", "Часть вложений не импортирована: %1"}},
      {"cleanup.done", {"Deleted unused attachments · Files · %1 (%2)", "Неиспользуемые вложения удалены · Файлов — %1 (%2)"}},
      {"cleanup.none", {"No unused attachments", "Неиспользуемых вложений нет"}},
      {"table.cut",
       {"%1 · Inserted the first %2 of %3 rows. Open the link below the table for the entire file.",
        "%1 · Вставлены первые %2 из %3 строк. Весь файл доступен по ссылке под таблицей."}},
      {"table.tooLarge", {"Table files over 64 MiB can only be attached", "Таблицы больше 64 МиБ можно только прикрепить"}},
      {"table.format",
       {"Tabless could not recognize an XLSX workbook. Check the file format or export it again.",
        "Не удалось распознать книгу XLSX. Проверьте формат файла или выгрузите его заново."}},
      {"table.damaged",
       {"Tabless could not unpack the XLSX workbook. Try another copy of the file.",
        "Не удалось распаковать книгу XLSX. Попробуйте другую копию файла."}},
      {"table.noSheets",
       {"The XLSX workbook has no readable sheets. Check the sheets before exporting it again.",
        "В книге XLSX нет доступных для чтения листов. Проверьте листы перед повторной выгрузкой."}},
      {"table.expanded",
       {"Filling in short rows would make the Markdown table larger than 64 MiB. Attach the original file instead.",
        "После выравнивания строк таблица Markdown превысит 64 МиБ. Прикрепите исходный файл."}},
      {"table.unreadable", {"Couldn’t read “%1” as a table. %2", "Не удалось прочитать таблицу «%1». %2"}},
      {"table.lines",
       {"Some cells in “%1” contain line breaks. The preview uses spaces. The attachment keeps the line breaks.",
        "В ячейках таблицы «%1» есть переносы строк. В тексте заметки они заменены пробелами. Во вложении они сохранены."}},
      {"table.shortened",
       {"%1 is too large to insert in full. Open the attachment for all cells.",
        "Таблица «%1» слишком велика для вставки целиком. Все ячейки доступны во вложении."}},
      {"import.task", {"Preparing attachments for %1…", "Подготавливаем вложения для %1…"}},
      {"import.busy", {"Files are still being prepared. Try again when ready.", "Файлы ещё обрабатываются. Повторите после завершения."}},
      {"import.changed", {"The destination has changed. Attach the files again.", "Место вставки изменилось. Прикрепите файлы ещё раз."}},
      {"log.preview", {"%1 · Showing part of the log. The full file is attached.", "%1 · Показана часть лога. Полный файл во вложении."}},
      {"log.gap", {"Preview shortened. The full log is attached.", "Показана часть лога. Полный файл во вложении."}},
      {"log.link",
       {"%1 · Preview unavailable. The original file is attached.", "%1 · Предпросмотр недоступен. Исходный файл во вложении."}},
  };
  return table;
}

// What the app shows itself rather than handing to another program (APP-315).
enum class FileKind { Other, Delimited, Workbook, Text, Log };

FileKind kindOf(const QString& name) {
  const QString ext = QFileInfo(name).suffix().toLower();
  if(ext == QLatin1String("csv") || ext == QLatin1String("tsv")) {
    return FileKind::Delimited;
  }
  if(ext == QLatin1String("xlsx")) {
    return FileKind::Workbook;
  }
  static const QRegularExpression rotated(QStringLiteral(R"(\.log\.[0-9]+$)"), QRegularExpression::CaseInsensitiveOption);
  if(ext == QLatin1String("log") || ext == QLatin1String("out") || ext == QLatin1String("trace") || rotated.match(name).hasMatch()) {
    return FileKind::Log;
  }
  if(ext == QLatin1String("txt")) {
    return FileKind::Text;
  }
  return FileKind::Other;
}

// PowerShell and Windows applications also write UTF-16/32 logs. A BOM
// determines the encoding for the whole file, including the tail excerpt.
using TextEncoding = QStringConverter::Encoding;

QString decodeText(const QByteArray& bytes, std::optional<TextEncoding> encoding = {}) {
  const auto codec = encoding ? encoding : QStringConverter::encodingForData(bytes);
  if(codec && *codec != QStringConverter::Utf8) {
    QStringDecoder wide(*codec, QStringDecoder::Flag::Stateless);
    return wide.decode(bytes);
  }
  QStringDecoder utf8(QStringDecoder::Utf8, QStringDecoder::Flag::Stateless);
  QString text = utf8.decode(bytes);
  if(!utf8.hasError() || codec) {
    return text;
  }
  // Old text exports without a BOM can use the system code page.
  text.clear();
  QStringDecoder system(QStringDecoder::System);
  return system.decode(bytes);
}

// Reserve room for the end of the run: CI errors often occur after many
// thousands of progress lines. Keep the two excerpts separate in Markdown.
QString logPreview(QFile& file, const QString& gap, bool& clipped) {
  constexpr qint64 kBytes = 256LL * 1024;
  constexpr qsizetype kLines = 2000;
  constexpr qsizetype kLineChars = 4096;
  if(!file.open(QIODevice::ReadOnly)) {
    return {};
  }
  const auto decode = [](const QByteArray& bytes, std::optional<TextEncoding> encoding = {}) {
    auto text = decodeText(bytes, encoding);
    heap::terminal::stripFormatting(text);
    return text.replace(QStringLiteral("\r\n"), QStringLiteral("\n")).replace(QLatin1Char('\r'), QLatin1Char('\n'));
  };
  QString start;
  QString end;
  bool split = file.size() > kBytes;
  if(split) {
    auto head = file.read(kBytes / 2);
    if(!file.seek(file.size() - kBytes / 2)) {
      return {};
    }
    auto tail = file.read(kBytes / 2);
    if(head.size() != kBytes / 2 || tail.size() != kBytes / 2) {
      return {};
    }
    const auto encoding = QStringConverter::encodingForData(head);
    if(encoding && *encoding != QStringConverter::Utf8) {
      // The byte budget is a multiple of four. Use character boundaries,
      // not a byte search for 0x0a inside a multibyte character.
      const bool utf32 = *encoding == QStringConverter::Utf32LE || *encoding == QStringConverter::Utf32BE;
      if(file.size() % (utf32 ? 4 : 2) != 0) {
        return {};
      }
      start = decode(head, encoding);
      end = decode(tail, encoding);
      if(const auto last = start.lastIndexOf(QLatin1Char('\n')); last >= 0) {
        start.truncate(last + 1);
      } else if(!start.isEmpty() && (start.back().isHighSurrogate() || start.back() == QChar::ReplacementCharacter)) {
        start.chop(1);
      }
      if(const auto first = end.indexOf(QLatin1Char('\n')); first >= 0 && first + 1 < end.size()) {
        end.remove(0, first + 1);
      } else if(!end.isEmpty() && (end.front().isLowSurrogate() || end.front() == QChar::ReplacementCharacter)) {
        end.remove(0, 1);
      }
    } else {
      if(const auto last = head.lastIndexOf('\n'); last >= 0) {
        head.truncate(last + 1);
      } else {
        // Discard the boundary codepoint if it can be incomplete.
        qsizetype i = head.size() - 1;
        while(i > 0 && (static_cast<unsigned char>(head.at(i)) & 0xc0) == 0x80) {
          --i;
        }
        if(static_cast<unsigned char>(head.at(i)) >= 0xc0) {
          head.truncate(i);
        }
      }
      const auto first = tail.indexOf('\n');
      if(first >= 0 && first + 1 < tail.size()) {
        tail.remove(0, first + 1);
      } else {
        qsizetype i = 0;
        while(i < tail.size() && (static_cast<unsigned char>(tail.at(i)) & 0xc0) == 0x80) {
          ++i;
        }
        tail.remove(0, i);
      }
      start = decode(head);
      end = decode(tail);
    }
  } else {
    start = decode(file.read(kBytes));
    split = start.count(QLatin1Char('\n')) + (start.endsWith(QLatin1Char('\n')) ? 0 : 1) > kLines;
    if(split) {
      end = start;
    }
  }
  if(file.error() != QFile::NoError) {
    return {};
  }
  QStringView prefix(start);
  QStringView suffix(end);
  if(split) {
    // Find only the visible boundaries. With short lines a 256 KiB sample
    // can contain far more records than the two excerpts will show.
    if(suffix.endsWith(QLatin1Char('\n'))) {
      suffix.chop(1);
    }
    qsizetype front = -1;
    for(qsizetype i = 0; i < kLines / 2; ++i) {
      front = prefix.indexOf(QLatin1Char('\n'), front + 1);
      if(front < 0) {
        break;
      }
    }
    if(front >= 0) {
      prefix = prefix.left(front);
    }
    qsizetype back = suffix.size();
    for(qsizetype i = 0; i < kLines / 2; ++i) {
      back = suffix.left(back).lastIndexOf(QLatin1Char('\n'));
      if(back < 0) {
        break;
      }
    }
    if(back >= 0) {
      suffix = suffix.sliced(back + 1);
    }
  }
  clipped = split;
  const auto block = [&](QStringView text) {
    QString preview;
    preview.reserve(text.size());
    bool first = true;
    for(const QStringView line : text.tokenize(QLatin1Char('\n'))) {
      if(!first) {
        preview += QLatin1Char('\n');
      }
      first = false;
      if(line.size() <= kLineChars) {
        preview += line;
      } else {
        clipped = true;
        const qsizetype n = kLineChars / 2;
        preview += line.left(n - (line.at(n - 1).isHighSurrogate() ? 1 : 0));
        preview += QStringLiteral(" … ");
        preview += line.right(n - (line.at(line.size() - n).isLowSurrogate() ? 1 : 0));
      }
    }
    return heap::md::logMarkdown(std::move(preview), true);
  };
  const QString first = block(prefix);
  if(first.isEmpty()) {
    return {};
  }
  const QString marker = QStringLiteral("\n\n*") + gap + QStringLiteral("*");
  if(!split) {
    return clipped ? first + marker : first;
  }
  const QString last = block(suffix);
  return last.isEmpty() ? first + marker : first + marker + QStringLiteral("\n\n") + last;
}

// The rows of a .csv / .tsv / .xlsx: one sheet for delimited text, the
// workbook's sheets for .xlsx. `error` says why there are none.
QList<heap::md::XlsxSheet> tableSheets(
    const QString& path, const QString& name, int maxRows, QString* error, QByteArray* original = nullptr) {
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    *error = f.errorString();
    return {};
  }
  // A viewer and a paste, not a database: past this the file opens outside.
  constexpr qint64 kMaxBytes = 64LL * 1024 * 1024;
  if(f.size() > kMaxBytes) {
    *error = QStringLiteral("table.tooLarge");
    return {};
  }
  const QByteArray data = f.read(kMaxBytes);
  if(f.error() != QFileDevice::NoError || !f.atEnd()) {
    *error = f.errorString();
    return {};
  }
  if(original != nullptr) {
    *original = data;
  }
  if(kindOf(name) == FileKind::Workbook) {
    auto sheets = heap::md::readXlsx(data, maxRows, error);
    if(sheets.isEmpty()) {
      // The reader reports ZIP diagnostics, and can also return no sheets
      // without a diagnostic. Keep a reason in the reusable import snapshot.
      if(error->isEmpty()) {
        *error = QStringLiteral("table.noSheets");
      } else if(*error == QLatin1String("not a zip archive") || *error == QLatin1String("not an xlsx workbook")) {
        *error = QStringLiteral("table.format");
      } else {
        *error = QStringLiteral("table.damaged");
      }
    }
    return sheets;
  }
  const QString text = decodeText(data);
  const QChar sep = QFileInfo(name).suffix().toLower() == QLatin1String("tsv") ? QLatin1Char('\t') : heap::md::guessSeparator(text);
  heap::md::XlsxSheet sheet;
  sheet.name = QFileInfo(name).completeBaseName();
  sheet.rows = heap::md::parseDelimited(text, sep);
  if(maxRows > 0 && sheet.rows.size() > maxRows) {
    sheet.rows = sheet.rows.mid(0, maxRows);
  }
  return {sheet};
}

QString localPathOf(const QVariant& v) {
  const QUrl url = v.toUrl();
  if(url.isValid() && url.isLocalFile()) {
    return url.toLocalFile();
  }
  const QString s = v.toString();
  if(s.startsWith(QStringLiteral("file:"), Qt::CaseInsensitive)) {
    return QUrl(s).toLocalFile();
  }
  return s;
}

QString attachmentLabel(const QString& key, bool ru) {
  const auto it = attTable().constFind(key);
  if(it == attTable().constEnd()) {
    return key;
  }
  return QString::fromUtf8(ru ? it->ru : it->en);
}

QString tableErrorText(const QString& error, bool ru) {
  return error.startsWith(QLatin1String("table.")) ? attachmentLabel(error, ru) : error;
}

}  // namespace

QString AppController::attText(const char* key) const {
  return attachmentLabel(key, m_language == QStringLiteral("ru"));
}

QString AppController::attachmentsDir() const {
  return dataDir() + QStringLiteral("/attachments");
}

QString AppController::formatBytes(double bytes) const {
  return att::formatSize(static_cast<qint64>(bytes), m_language == QStringLiteral("ru"));
}

void AppController::toastAddFailure(const QString& name, int error) {
  emit toast(att::errorText(static_cast<att::AddResult::Error>(error), name, m_language == QStringLiteral("ru")),
             QStringLiteral("warning"));
}

namespace {

QVariantList describeFiles(const att::Store& store, const QVariantList& attachments, bool ru) {
  QVariantList out;
  for(const ::Attachment& a : att::fromVariantList(attachments)) {
    QVariantMap m;
    m["id"] = a.id;
    m["name"] = a.name.isEmpty() ? a.id : a.name;
    const qint64 onDisk = store.sizeOf(a.id);
    m["exists"] = onDisk >= 0;
    m["size"] = static_cast<double>(onDisk >= 0 ? onDisk : a.size);
    m["sizeText"] = att::formatSize(onDisk >= 0 ? onDisk : a.size, ru);
    m["mime"] = a.mime;
    m["isImage"] = att::isDisplayableImage(a.mime);
    m["ref"] = att::markdownRef(a);
    m["url"] = onDisk >= 0 ? QUrl::fromLocalFile(store.pathFor(a.id)) : QUrl();
    out.append(m);
  }
  return out;
}

}  // namespace

QVariantList AppController::describeAttachments(const QVariantList& attachments) const {
  return describeFiles(att::Store(attachmentsDir()), attachments, m_language == QStringLiteral("ru"));
}

QString AppController::saveTerminalLog(const QString& profileId, const QString& title, const QString& body, const QDateTime& now) {
  const int index = profileIndexOf(profileId);
  if(index < 0 || body.isEmpty() || storageState() != QLatin1String("ok")) {
    return {};
  }
  Note note;
  note.id = heap::notes::unusedNoteId(profileId == m_activeProfileId ? m_notes.items() : m_profiles.at(index).notes);
  note.created = note.updated = now;
  note.title = title;
  note.body = body;
  // Don't select the new note, switch profiles or redirect quick capture.
  if(profileId == m_activeProfileId) {
    m_notes.upsert(note);
  } else {
    m_profiles[index].notes.append(note);
    emit profilesChanged();
  }
  scheduleSave();
  flushSave();
  if(storageState() != QLatin1String("ok")) {
    // The CLI keeps the spool for a retry. Don't let a later recovery save
    // the same unconfirmed note from a stale model or profile snapshot.
    if(profileId == m_activeProfileId) {
      m_notes.removeById(note.id);
    }
    if(const int owner = profileIndexOf(profileId); owner >= 0) {
      m_profiles[owner].notes.removeIf([&](const Note& item) {
        return item.id == note.id;
      });
      emit profilesChanged();
    }
    return {};
  }
  if(immersion() || inQuietHours(now)) {
    return note.id;
  }
  const QString saved = m_language == QLatin1String("ru") ? QStringLiteral("Лог сохранён") : QStringLiteral("Log saved");
  const bool desktop = settingsMap().value("notifications").toMap().value("desktopNotif", true).toBool();
  heap::notify::Notification n;
  n.id = heap::notify::routingId(QStringLiteral("terminalLog"), heap::notify::taskRef(profileId, note.id));
  n.title = saved;
  n.body = title;
  n.category = QStringLiteral("terminalLog");
  if(!s_headless) {
    if(desktop && m_notifier && QGuiApplication::applicationState() != Qt::ApplicationActive) {
      m_notifier->post(n);
    } else {
      emit terminalLogSaved(saved + QStringLiteral(" · ") + title, profileId, note.id);
    }
  }
#ifdef Q_OS_LINUX
  else if(desktop && !QStandardPaths::isTestModeEnabled()) {
    // No QApplication in CLI mode. Use only the session bus, never a tray.
    if(auto notifier = heap::notify::createLinuxDBus(nullptr)) {
      notifier->post(n);
    }
  }
#endif
  return note.id;
}

namespace {

QStringList attachmentPaths(const QVariantList& urls) {
  QStringList out;
  for(const QVariant& url : urls) {
    const QString path = localPathOf(url);
    if(!path.isEmpty()) {
      out << path;
    }
  }
  return out;
}

struct AttachmentBatch {
  QVariantList files;
  QStringList warnings;
};

AttachmentBatch prepareAttachments(
    const QString& dir, const QStringList& paths, bool intoText, bool forceLog, bool ru, const QString& expected = {}) {
  AttachmentBatch batch;
  const auto attText = [ru](const char* key) {
    return attachmentLabel(key, ru);
  };
  const att::Store store(dir);
  QVector<::Attachment> stored;
  for(const QString& path : paths) {
    if(path.isEmpty()) {
      continue;
    }
    const auto name = QFileInfo(path).fileName();
    // The viewer may be opened from just a Markdown reference. Keep an
    // unambiguous log suffix on disk for explicit text imports and numeric
    // rotations. The original display name and the bytes remain intact.
    const auto kind = kindOf(name);
    const bool logSuffix = (forceLog && kind == FileKind::Text) || (kind == FileKind::Log && QFileInfo(name).suffix().at(0).isDigit());
    auto r = store.addFile(path, logSuffix ? name + QStringLiteral(".log") : name, att::kMaxFileBytes, expected);
    r.attachment.name = name;
    if(!r.ok()) {
      batch.warnings << att::errorText(r.error, QFileInfo(path).fileName(), ru);
      continue;
    }
    stored.append(r.attachment);
  }
  QVariantList& out = batch.files;
  out = describeFiles(store, att::toVariantList(stored), ru);
  if(intoText) {
    // A .csv / .tsv / .xlsx goes into the text as its table (APP-315), the
    // file linked under it: the text holds what it can, the file the rest.
    for(QVariant& v : out) {
      QVariantMap m = v.toMap();
      const QString name = m.value(QStringLiteral("name")).toString();
      const FileKind kind = forceLog ? FileKind::Log : kindOf(name);
      if(kind == FileKind::Log) {
        // Keep a byte-for-byte copy, even when only a preview fits comfortably
        // in the note. Don't load a multi-megabyte log into the editor.
        QFile log(store.pathFor(m.value(QStringLiteral("id")).toString()));
        bool clipped = false;
        const QString block = logPreview(log, attText("log.gap"), clipped);
        m[QStringLiteral("previewClipped")] = clipped || block.isEmpty();
        if(block.isEmpty()) {
          v = m;
          batch.warnings << (attText("log.link").arg(name));
          continue;
        }
        m[QStringLiteral("ref")] = block + QStringLiteral("\n\n") + m.value(QStringLiteral("ref")).toString();
        v = m;
        if(clipped) {
          batch.warnings << (attText("log.preview").arg(name));
        }
        continue;
      }
      if(kind != FileKind::Delimited && kind != FileKind::Workbook) {
        continue;
      }
      constexpr int kRowsIntoText = 200;
      constexpr qsizetype kMaxTableChars = 1024LL * 1024;
      qsizetype available = kMaxTableChars;
      bool abbreviated = false;
      bool multiline = false;
      QString error;
      const QList<heap::md::XlsxSheet> sheets = tableSheets(store.pathFor(m.value(QStringLiteral("id")).toString()), name, 0, &error);
      if(sheets.isEmpty()) {
        batch.warnings << attText("table.unreadable").arg(name, tableErrorText(error, ru));
        continue;
      }
      QStringList parts;
      for(const heap::md::XlsxSheet& sheet : sheets) {
        if(sheet.rows.isEmpty()) {
          continue;
        }
        // Preserve complete cells. A huge row becomes a link to the original
        // instead of an apparently editable but silently shortened value.
        qsizetype rows = 0;
        qsizetype width = 0;
        qsizetype cost = 0;
        for(const auto& row : sheet.rows) {
          const auto columns = std::max(width, row.size());
          qsizetype add = (columns - width) * (rows + 1) * 6 + columns * 3 + 3;
          for(const auto& cell : row) {
            add += cell.size() * 4;
            multiline = multiline || cell.contains(QLatin1Char('\n')) || cell.contains(QLatin1Char('\r'));
          }
          if(rows >= kRowsIntoText + 1 || cost + add > available) {
            abbreviated = abbreviated || rows < kRowsIntoText + 1;
            break;
          }
          ++rows;
          width = columns;
          cost += add;
        }
        if(rows < 2 && sheet.rows.size() >= 2) {
          abbreviated = true;
          continue;
        }
        if(rows > 0) {
          available -= cost;
          if(sheets.size() > 1) {
            parts << QStringLiteral("#### ") + sheet.name;
          }
          parts << heap::md::markdownTable(sheet.rows.mid(0, rows), kRowsIntoText, 0);
        }
        const qsizetype records = sheet.rows.size() - 1;
        if(records > kRowsIntoText && rows == kRowsIntoText + 1) {
          batch.warnings << (attText("table.cut")
                                 .arg(sheets.size() > 1 ? name + QStringLiteral(" / ") + sheet.name : name)
                                 .arg(kRowsIntoText)
                                 .arg(records));
        }
      }
      if(multiline) {
        batch.warnings << attText("table.lines").arg(name);
      }
      if(abbreviated) {
        batch.warnings << attText("table.shortened").arg(name);
      }
      if(parts.isEmpty()) {
        continue;
      }
      parts << m.value(QStringLiteral("ref")).toString();
      m[QStringLiteral("ref")] = parts.join(QStringLiteral("\n\n"));
      v = m;
    }
  }
  return batch;
}

// The socket accepts only an opaque spool token. Resolve and check it when
// the worker starts, not when it joins the queue. A mismatched digest must
// never publish bytes into the attachment store or create a note.
QVariantMap prepareCapture(const QString& root, const QString& spool, const QString& expected, bool ru) {
  static const QRegularExpression token(QStringLiteral("\\A\\.stdin-[A-Za-z0-9]{6}\\z"));
  if(!token.match(spool).hasMatch()) {
    return {};
  }
  const QDir folder(QDir(root).filePath(spool));
  const QFileInfo log(folder.filePath(QStringLiteral("terminal.log")));
  const QFileInfo directory(folder.path());
  if(directory.isSymLink() || directory.isJunction() || directory.isAlias() || !directory.isDir() || log.isSymLink() || !log.isFile() ||
     log.size() <= 0) {
    return {};
  }
  const auto batch = prepareAttachments(QDir(root).filePath(QStringLiteral("attachments")), {log.filePath()}, true, true, ru, expected);
  return batch.files.isEmpty() ? QVariantMap{} : batch.files.first().toMap();
}

}  // namespace

QVariantMap AppController::prepareTerminalCapture(const QString& spool, const QString& expected) {
  return prepareCapture(dataDir(), spool, expected, m_language == QStringLiteral("ru"));
}

void AppController::queueTerminalCapture(const QString& spool, const QString& expected, std::function<void(QVariantMap)> complete) {
  // A burst of finishing jobs should not start a matching burst of 100 MiB
  // copies. Queue independently of the editor and commit each on its owner.
  if(m_pendingTerminalCaptures.size() >= 16) {
    complete({{"busy", true}});
    return;
  }
  auto start = [this, spool, expected, complete = std::move(complete)] {
    m_terminalCaptureBusy = true;
    const auto file = std::make_shared<QVariantMap>();
    auto* worker = QThread::create([file, spool, expected, root = dataDir(), ru = m_language == QStringLiteral("ru")] {
      *file = prepareCapture(root, spool, expected, ru);
    });
    connect(worker, &QThread::finished, worker, &QObject::deleteLater);
    connect(worker, &QThread::finished, this, [this, file, complete] {
      complete(*file);
      m_terminalCaptureBusy = false;
      if(!m_pendingTerminalCaptures.isEmpty()) {
        auto next = m_pendingTerminalCaptures.takeFirst();
        next();
      }
    });
    worker->start(QThread::LowPriority);
  };
  if(m_terminalCaptureBusy) {
    m_pendingTerminalCaptures.append(std::move(start));
  } else {
    start();
  }
}

bool AppController::deferAttachmentImport(const QVariantList& urls) const {
  if(urls.size() > 4) {
    return true;
  }
  qint64 bytes = 0;
  for(const QString& path : attachmentPaths(urls)) {
    if(path.startsWith(QLatin1String("//")) || kindOf(path) == FileKind::Workbook) {
      return true;
    }
    bytes += QFileInfo(path).size();
    if(bytes > 256LL * 1024) {
      return true;
    }
  }
  return false;
}

void AppController::publishAttachmentResult(const QVariantList& files, const QStringList& warnings, bool intoText) {
  if(intoText) {
    for(const auto& file : files) {
      m_attachmentsLinkedThisSession.insert(file.toMap().value(QStringLiteral("id")).toString());
    }
  }
  for(const auto& warning : warnings) {
    emit toast(warning, QStringLiteral("warning"));
  }
}

QVariantList AppController::importAttachments(const QVariantList& urls, bool intoText, bool forceLog) {
  const auto batch = prepareAttachments(attachmentsDir(), attachmentPaths(urls), intoText, forceLog, m_language == QStringLiteral("ru"));
  publishAttachmentResult(batch.files, batch.warnings, intoText);
  return batch.files;
}

QString AppController::requestAttachmentImport(const QVariantList& urls, bool intoText, bool forceLog, const QString& taskId) {
  if(m_attachmentImportBusy) {
    emit toast(attText("import.busy"), QStringLiteral("warning"));
    return {};
  }
  const int row = m_tasks.indexOfId(taskId);
  const auto paths = attachmentPaths(urls);
  if(paths.isEmpty() || (!taskId.isEmpty() && row < 0)) {
    return {};
  }
  const QString owner = m_activeProfileId;
  const auto token = QUuid::createUuid().toString(QUuid::WithoutBraces);
  const QPersistentModelIndex position(taskId.isEmpty() ? QModelIndex{} : m_tasks.index(row, 0));
  const Task destination = taskId.isEmpty() ? Task{} : m_tasks.items().at(row);
  if(!taskId.isEmpty()) {
    emit toast(attText("import.task").arg(taskId));
  }
  m_attachmentImportBusy = true;
  const auto batch = std::make_shared<AttachmentBatch>();
  auto* worker = QThread::create([batch, paths, dir = attachmentsDir(), ru = m_language == QStringLiteral("ru"), intoText, forceLog] {
    *batch = prepareAttachments(dir, paths, intoText, forceLog, ru);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, batch, token, intoText, owner, taskId, destination, position] {
    m_attachmentImportBusy = false;
    const auto sameTask = [&] {
      const auto i = m_tasks.indexOfId(taskId);
      if(i < 0 || !position.isValid() || position.row() != i) {
        return false;
      }
      const auto& current = m_tasks.items().at(i);
      return current.externalId == destination.externalId && current.externalProvider == destination.externalProvider &&
             current.externalUrl == destination.externalUrl && current.title == destination.title;
    };
    if(m_activeProfileId != owner || (!taskId.isEmpty() && !sameTask())) {
      emit toast(attText("import.changed"), QStringLiteral("warning"));
      emit attachmentImportReady(token, QVariantList());
      return;
    }
    publishAttachmentResult(batch->files, batch->warnings, intoText);
    if(!taskId.isEmpty()) {
      attachPreparedFiles(taskId, batch->files);
    }
    emit attachmentImportReady(token, batch->files);
  });
  worker->start(QThread::LowPriority);
  return token;
}

int AppController::attachFilesToTask(const QString& taskId, const QVariantList& urls, bool deferLarge) {
  if(m_tasks.indexOfId(taskId) < 0) {
    return 0;
  }
  if(deferLarge && deferAttachmentImport(urls)) {
    return requestAttachmentImport(urls, false, false, taskId).isEmpty() ? 0 : static_cast<int>(urls.size());
  }
  return attachPreparedFiles(taskId, importAttachments(urls));
}

int AppController::attachPreparedFiles(const QString& taskId, const QVariantList& added) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || added.isEmpty()) {
    return 0;
  }
  ::Task t = m_tasks.items().at(row);
  QStringList names;
  for(const ::Attachment& a : att::fromVariantList(added)) {
    const bool already = std::any_of(t.attachments.cbegin(), t.attachments.cend(), [&](const ::Attachment& x) {
      return x.id == a.id;
    });
    if(!already) {
      t.attachments.append(a);
    }
    names << a.name;
  }
  if(t == m_tasks.items().at(row)) {
    // Every file was attached already: nothing to record, but say so rather
    // than swallow the drop.
    emit toast(names.size() == 1 ? attText("attached.one").arg(names.first(), taskId)
                                 : attText("attached.many").arg(names.size()).arg(taskId));
    return static_cast<int>(names.size());
  }
  {
    const UndoScope scope(this, attText("attached.undo").arg(taskId));
    m_tasks.upsert(t);
    emit undoableToast(
        names.size() == 1 ? attText("attached.one").arg(names.first(), taskId) : attText("attached.many").arg(names.size()).arg(taskId), 5);
  }
  scheduleSave();
  return static_cast<int>(names.size());
}

bool AppController::removeTaskAttachment(const QString& taskId, const QString& attachmentId) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return false;
  }
  ::Task t = m_tasks.items().at(row);
  const auto it = std::find_if(t.attachments.begin(), t.attachments.end(), [&](const ::Attachment& a) {
    return a.id == attachmentId;
  });
  if(it == t.attachments.end()) {
    return false;
  }
  const QString name = it->name.isEmpty() ? it->id : it->name;
  t.attachments.erase(it);
  {
    // Detaching only drops the entry: the file stays in the store, so undo is
    // the task's list coming back and nothing else.
    const UndoScope scope(this, attText("removed.undo").arg(name, taskId));
    m_tasks.upsert(t);
    emit undoableToast(attText("removed").arg(name, taskId), 5);
  }
  scheduleSave();
  return true;
}

QVariantList AppController::taskAttachments(const QString& taskId) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  return describeAttachments(att::toVariantList(m_tasks.items().at(row).attachments));
}

QVariantList AppController::markdownAttachments(const QString& markdown) const {
  const att::Store store(attachmentsDir());
  QSet<QString> seen;
  QVector<::Attachment> xs;
  for(const auto& link : att::inlineFileLinks(markdown)) {
    const auto& id = link.id;
    if(seen.contains(id)) {
      continue;
    }
    seen.insert(id);
    ::Attachment a;
    a.id = id;
    a.name = link.label;
    a.size = qMax<qint64>(0, store.sizeOf(id));
    a.mime = att::mimeFor(a.name.isEmpty() ? id : a.name);
    // The id keeps the real extension; a label may have none.
    if(a.mime == QStringLiteral("application/octet-stream")) {
      a.mime = att::mimeFor(id);
    }
    xs.append(a);
  }
  return describeAttachments(att::toVariantList(xs));
}

QVariantMap AppController::attachmentRemoval(const QString& markdown, const QString& id) const {
  if(!att::isValidId(id)) {
    return {};
  }
  // One replacement covering all real occurrences means one editor Undo.
  qsizetype from = -1;
  qsizetype to = -1;
  int count = 0;
  QString between;
  for(const auto& link : att::inlineFileLinks(markdown)) {
    if(link.id != id) {
      continue;
    }
    if(from == -1) {
      from = link.start;
    } else {
      between += QStringView(markdown).mid(to, link.start - to);
    }
    to = link.end;
    // Drop a paragraph break only for a line occupied by the link alone.
    // Never join the neighbouring lines when removing a trailing link.
    if(link.start == 0 || markdown.at(link.start - 1) == QLatin1Char('\n')) {
      if(QStringView(markdown).mid(to, 2) == QLatin1String("\r\n")) {
        to += 2;
      } else if(to < markdown.size() && markdown.at(to) == QLatin1Char('\n')) {
        ++to;
      }
    }
    ++count;
  }
  if(!count) {
    return {};
  }
  return {{"from", static_cast<int>(from)}, {"to", static_cast<int>(to)}, {"text", between}, {"count", count}};
}

QString AppController::openAttachment(const QString& id, bool confirmed, bool outside) {
  const att::Store store(attachmentsDir());
  if(!att::isValidId(id)) {
    return QStringLiteral("invalid");
  }
  if(!store.contains(id)) {
    emit toast(attText("missing").arg(id), QStringLiteral("warning"));
    return QStringLiteral("missing");
  }
  // Viewing a log (including .out and .trace) never invokes the shell.
  // An explicit external open goes through the same gate from every menu.
  if(!outside && kindOf(id) != FileKind::Other) {
    return QStringLiteral("view");
  }
  if(!confirmed && att::needsOpenConfirmation(id)) {
    return QStringLiteral("confirm");
  }
  if(!att::shell(store.pathFor(id), false)) {
    emit toast(attText("open.failed"), QStringLiteral("warning"));
    return QStringLiteral("failed");
  }
  return QStringLiteral("opened");
}

QVariantMap AppController::findTextWindow(const QString& text, const QString& query, bool sensitive, int anchor, int ordinal) const {
  heap::notes::FindMatches index;
  index.reset(text, query, sensitive);
  return index.window(text, anchor, ordinal).fields();
}

namespace {

// Keep one decoded snapshot for searching and bookmarks. Holding the entire
// input alongside it used to cost another 100 MiB for a full-sized log.
constexpr qsizetype kTextChunk = 256LL * 1024;

std::optional<QString> readAttachmentText(QFile& file, const QString& id, bool verify, bool ru, QVariantMap& info) {
  const qint64 size = file.size();
  const auto failed = [&]() -> std::optional<QString> {
    info["error"] = file.error() == QFileDevice::NoError ? att::errorText(att::AddResult::Unreadable, id, ru) : file.errorString();
    return std::nullopt;
  };
  if(size > att::kMaxFileBytes) {
    info["error"] = att::errorText(att::AddResult::TooLarge, id, ru);
    return std::nullopt;
  }
  if(size < 0) {
    return failed();
  }
  if(size > kTextChunk) {
    std::optional<QCryptographicHash> hash;
    if(verify) {
      hash.emplace(QCryptographicHash::Sha256);
    }
    const auto codec = QStringConverter::encodingForData(file.peek(4)).value_or(QStringConverter::Utf8);
    const bool utf32 = codec == QStringConverter::Utf32LE || codec == QStringConverter::Utf32BE;
    const int wideUnit = utf32 ? 4 : 2;
    const int unit = codec == QStringConverter::Utf8 ? 1 : wideUnit;
    // At most one UTF-16 unit per UTF-8 byte or two per UTF-32 character.
    // Include space for a code point carried across a buffer boundary.
    QString text;
    text.reserve(size / std::min(unit, 2) + 8);
    QStringDecoder decoder(codec);
    QByteArray buffer(kTextChunk, Qt::Uninitialized);
    qint64 left = size;
    while(left > 0) {
      const auto count = file.read(buffer.data(), std::min<qint64>(left, buffer.size()));
      if(count <= 0) {
        return failed();
      }
      const QByteArrayView bytes(buffer.constData(), count);
      if(hash) {
        hash->addData(bytes);
      }
      text += decoder.decode(bytes);
      left -= count;
      if(decoder.hasError()) {
        break;
      }
    }
    // Stateful decoders can retain a partial character at EOF. Finish with
    // one complete NUL, never appended to the displayed text. A clean stream
    // has exactly that one character left to decode.
    const QString tail = decoder.decode(QByteArrayView("\0\0\0\0", unit));
    if(left == 0 && !decoder.hasError() && tail.size() == 1 && tail.front() == QChar::Null && size % unit == 0) {
      if(file.error() != QFileDevice::NoError || !file.atEnd()) {
        return failed();
      }
      if(hash && att::idFor(hash->result(), id) != id) {
        info["sourceChanged"] = true;
      }
      return text;
    }
    // Invalid UTF-8 without a BOM can be a legacy system code page. Drop
    // the partial snapshot and use the exact same whole-file fallback as
    // the importer, including its treatment of malformed wide characters.
    if(!file.seek(0)) {
      return failed();
    }
  }
  const auto bytes = file.read(size);
  if(bytes.size() != size || !file.atEnd() || file.error() != QFileDevice::NoError) {
    return failed();
  }
  if(verify && att::idFor(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256), id) != id) {
    info["sourceChanged"] = true;
  }
  return decodeText(bytes);
}

att::AttachmentPages readAttachment(const QString& dir, const QString& id, bool ru, bool verify = false) {
  att::AttachmentPages pages;
  auto& out = pages.info;
  const att::Store store(dir);
  if(!att::isValidId(id) || !store.contains(id)) {
    out["error"] = attachmentLabel("missing", ru).arg(id);
    return pages;
  }
  const QString path = store.pathFor(id);
  const FileKind kind = kindOf(id);
  out["name"] = QFileInfo(path).fileName();
  if(kind == FileKind::Delimited || kind == FileKind::Workbook) {
    QString error;
    auto sheets = tableSheets(path, id, 0, &error);
    if(sheets.isEmpty()) {
      out["error"] = tableErrorText(error, ru);
    } else {
      pages.setTable(std::move(sheets));
    }
  } else if(att::isDisplayableImage(att::mimeFor(path))) {
    out["kind"] = QStringLiteral("image");
    out["url"] = QUrl::fromLocalFile(path).toString();
  } else if(kind == FileKind::Text || kind == FileKind::Log) {
    QFile f(path);
    if(!f.open(QIODevice::ReadOnly)) {
      out["error"] = f.errorString();
      return pages;
    }
    auto text = readAttachmentText(f, id, verify, ru, out);
    if(!text) {
      return pages;
    }
    // Detection already inspects a bounded view of the first records.
    const auto log = kind == FileKind::Log || heap::md::looksLikeLog(*text);
    if(log) {
      heap::terminal::stripFormatting(*text);
    }
    pages.setText(std::move(*text), log);
  }
  return pages;
}

}  // namespace

QVariantMap AppController::attachmentPreview(const QString& id) const {
  return readAttachment(attachmentsDir(), id, m_language == QStringLiteral("ru")).page({});
}

struct AppController::AttachmentSession {
  QString owner;
  QString id;
  bool ready = false;
  bool busy = false;
  bool pending = false;
  QVariantMap next;
  att::AttachmentPages pages;
};

QString AppController::openAttachmentSession(const QString& id, const QVariantMap& options) {
  const QString token = QUuid::createUuid().toString(QUuid::WithoutBraces);
  auto session = std::make_shared<AttachmentSession>();
  session->owner = m_activeProfileId;
  session->id = id;
  m_attachmentSessions.insert(token, session);
  requestAttachmentPage(token, options);
  return token;
}

QString AppController::saveAttachmentIncident(const QString& token, const QString& fileName, int offset, const QString& selected) {
  const auto session = m_attachmentSessions.value(token);
  if(!session || !session->ready || session->busy || session->owner != m_activeProfileId ||
     !devToolsSettings().value(QStringLiteral("errorMemory"), true).toBool() || !att::Store(attachmentsDir()).contains(session->id)) {
    return {};
  }
  const auto symptom = selected.trimmed();
  const auto pos = session->pages.selection(offset, selected);
  if(pos.line <= 0 || symptom.isEmpty() || session->pages.info.value("sourceChanged").toBool()) {
    return {};
  }
  const auto start = session->pages.selection(offset + static_cast<int>(selected.indexOf(symptom)), symptom);
  Attachment source;
  source.id = session->id;
  source.name = QFileInfo(QDir::fromNativeSeparators(fileName)).fileName().simplified();
  if(source.name.isEmpty()) {
    source.name = source.id;
  }
  QString link = att::markdownRef(source);
  link.chop(1);
  link += QStringLiteral("#L%1C%2) · L%1").arg(start.line).arg(start.column);
  return recordIncident(source.name, {}, {}, link, symptom, {}, {});
}

void AppController::requestAttachmentPage(const QString& token, const QVariantMap& options) {
  const auto session = m_attachmentSessions.value(token);
  if(!session || session->owner != m_activeProfileId) {
    return;
  }
  // Serialize work per document. New searches replace any queued search,
  // and a completed older search cannot move a newer result underneath it.
  if(session->busy) {
    session->pending = true;
    session->next = options;
    return;
  }
  session->busy = true;
  auto result = std::make_shared<QVariantMap>();
  auto* worker =
      QThread::create([session, options, result, load = !session->ready, dir = attachmentsDir(), ru = m_language == QStringLiteral("ru")] {
        if(load) {
          session->pages = readAttachment(dir, session->id, ru, options.contains("line"));
        }
        *result = session->pages.page(options);
        if(options.contains("query")) {
          result->insert("query", options.value("query"));
          result->insert("sensitive", options.value("sensitive"));
        }
      });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, token, session, result] {
    if(session != m_attachmentSessions.value(token) || session->owner != m_activeProfileId) {
      m_attachmentSessions.remove(token);
      return;
    }
    session->busy = false;
    session->ready = true;
    if(session->pending) {
      session->pending = false;
      requestAttachmentPage(token, std::exchange(session->next, QVariantMap{}));
      return;
    }
    emit attachmentPageReady(token, *result);
  });
  worker->start(QThread::LowPriority);
}

QVariantMap AppController::attachmentCell(const QString& token, int sheet, int row, int column, int part, bool copy) {
  const auto session = m_attachmentSessions.value(token);
  if(!session || !session->ready || session->owner != m_activeProfileId) {
    return {};
  }
  const QString value = session->pages.cell(sheet, row, column);
  if(copy) {
    copyToClipboard(value);
    return {};
  }
  return att::AttachmentPages::cellPage(value, part);
}

void AppController::closeAttachmentSession(const QString& token) {
  m_attachmentSessions.remove(token);
}

bool AppController::revealAttachment(const QString& id) {
  const att::Store store(attachmentsDir());
  if(!store.contains(id)) {
    if(att::isValidId(id)) {
      emit toast(attText("missing").arg(id), QStringLiteral("warning"));
    }
    return false;
  }
  if(!att::shell(store.pathFor(id), true)) {
    emit toast(attText("reveal.failed"), QStringLiteral("warning"));
    return false;
  }
  return true;
}

QString AppController::attachmentPath(const QString& id) const {
  const att::Store store(attachmentsDir());
  return store.contains(id) ? QDir::toNativeSeparators(store.pathFor(id)) : QString();
}

QUrl AppController::attachmentUrl(const QString& id) const {
  const att::Store store(attachmentsDir());
  return store.contains(id) ? QUrl::fromLocalFile(store.pathFor(id)) : QUrl();
}

namespace {

// Local files on the clipboard (copied in a file manager), or nothing.
QStringList clipboardFiles(const QMimeData* mime) {
  QStringList out;
  if(mime == nullptr || !mime->hasUrls()) {
    return out;
  }
  for(const QUrl& u : mime->urls()) {
    if(!u.isLocalFile() || !QFileInfo(u.toLocalFile()).isFile()) {
      return {};
    }
    out << u.toLocalFile();
  }
  return out;
}

// A picture on the clipboard is what a paste means, even with text beside
// it: a browser, Office and the messengers always put its address or name
// there too, and the text won (dogfood 2026-10-30; Ctrl+Shift+V still pastes
// the text). Except a spreadsheet's cells: they come with a picture of
// themselves, and the cells are what is meant.
bool clipboardImageWins(const QMimeData* mime) {
  if(mime == nullptr || !mime->hasImage()) {
    return false;
  }
  const QString text = mime->hasText() ? mime->text() : QString();
  if(text.size() > 256 * 1024) {
    return true;
  }
  const QString html = mime->hasHtml() ? mime->html() : QString();
  if(html.contains(QLatin1String("<table"), Qt::CaseInsensitive) ||
     html.contains(QLatin1String("urn:schemas-microsoft-com:office:excel"), Qt::CaseInsensitive)) {
    return false;
  }
  return heap::md::tableMarkdownForPaste(html, text).isEmpty();
}

}  // namespace

bool AppController::clipboardHasAttachment() const {
  const QClipboard* cb = QGuiApplication::clipboard();
  const QMimeData* mime = cb != nullptr ? cb->mimeData() : nullptr;
  return !clipboardFiles(mime).isEmpty() || clipboardImageWins(mime);
}

QVariantMap AppController::clipboardNotePaste() const {
  const QClipboard* cb = QGuiApplication::clipboard();
  const QMimeData* mime = cb != nullptr ? cb->mimeData() : nullptr;
  if(mime == nullptr || !clipboardFiles(mime).isEmpty()) {
    return {};
  }
  // Keep the text used for detection and the original text undo restores
  // together. A delayed clipboard provider may render each request afresh.
  const QString text = mime->hasText() ? mime->text() : QString();
  const QString table = heap::md::looksLikeLog(text) ? QString() : heap::md::tableMarkdownFromClipboard(*mime, text);
  return {{QStringLiteral("text"), text}, {QStringLiteral("table"), table}};
}

QString AppController::clipboardPlainText() const {
  const QClipboard* cb = QGuiApplication::clipboard();
  return cb != nullptr ? cb->text() : QString();
}

// ── Notes → Import → a table (dogfood 2026-10-23 #9) ──────────────────────

namespace {

// What an import source holds, read once for the preview and the import.
struct ImportSource {
  QByteArray original;
  QStringList skipped;
  QString name;                       // file name, or "" for the clipboard
  QList<heap::md::XlsxSheet> sheets;  // .xlsx / .csv / .tsv
  QString text;                       // anything else: plain text
  bool isText = false;
  QString error;
};

ImportSource readImportFile(const QString& path) {
  ImportSource src;
  src.name = QFileInfo(path).fileName();
  const FileKind kind = kindOf(path);
  const auto size = QFileInfo(path).size();
  if(size > 64LL * 1024 * 1024 && size <= att::kMaxFileBytes) {
    // The viewer's conversion limit is lower than the attachment limit.
    // Preserve the exact bytes for an explicit file-only import.
    QFile file(path);
    src.error = QStringLiteral("table.tooLarge");
    if(file.open(QIODevice::ReadOnly)) {
      const auto bytes = file.read(att::kMaxFileBytes);
      if(file.atEnd() && file.error() == QFileDevice::NoError) {
        src.original = bytes;
      }
    }
    return src;
  }
  if(kind == FileKind::Workbook || kind == FileKind::Delimited) {
    src.sheets = tableSheets(path, src.name, 0, &src.error, &src.original);
    return src;
  }
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    src.error = f.errorString();
    return src;
  }
  constexpr qint64 kMaxBytes = 64LL * 1024 * 1024;
  if(f.size() > kMaxBytes) {
    src.error = QStringLiteral("table.tooLarge");
    return src;
  }
  src.original = f.read(kMaxBytes);
  if(f.error() != QFileDevice::NoError || !f.atEnd()) {
    src.error = f.errorString();
    return src;
  }
  src.text = decodeText(src.original);
  src.isText = true;
  return src;
}

ImportSource readImportSource(const QVariant& source) {
  if(source.metaType() == QMetaType::fromType<ImportSource>()) {
    return source.value<ImportSource>();
  }
  if(source.toString() == QLatin1String("clipboard")) {
    const QClipboard* cb = QGuiApplication::clipboard();
    ImportSource src;
    src.text = cb != nullptr ? cb->text() : QString();
    src.isText = true;
    return src;
  }
  return readImportFile(localPathOf(source));
}

heap::md::TextTableOptions textOptions(const QVariantMap& o) {
  heap::md::TextTableOptions opt;
  opt.separator = heap::md::textSeparatorFromName(o.value(QStringLiteral("separator")).toString());
  const QString custom = o.value(QStringLiteral("custom")).toString();
  opt.custom = custom.isEmpty() ? QChar() : custom.at(0);
  opt.skipLinesWithout = o.value(QStringLiteral("skipLinesWithout"), true).toBool();
  opt.collapseRepeats = o.value(QStringLiteral("collapse"), false).toBool();
  opt.padRows = false;  // A single wide log line must not expand every row during preview.
  return opt;
}

// The rows to import, the header first: the source's own first row, or
// "A", "B", … when the first row is data.
QList<QStringList> withHeader(QList<QStringList> rows, int columns, bool firstRowIsHeader) {
  if(!firstRowIsHeader && columns > 0) {
    rows.prepend(heap::md::letterHeader(columns));
  }
  return rows;
}

constexpr int kSkippedPage = 100;
constexpr int kPreviewColumns = 40;

QString previewExcerpt(const QString& text) {
  constexpr int length = 256;
  if(text.size() <= length) {
    return text;
  }
  return text.left(text.at(length - 1).isHighSurrogate() ? length - 1 : length) + QChar(0x2026);
}

// Keep the full set of rows on the worker. A distant wide record cannot
// silently multiply a narrow log into an unbounded rows × columns matrix.
QVariantMap convertTable(ImportSource src, const QVariantMap& options, bool commit, const QString& dir, bool ru) {
  QVariantMap out{{"name", src.name}};
  const bool fileOnly = commit && options.value("fileOnly").toBool();
  const bool asText = commit && options.value("asText").toBool();
  const bool original = !src.original.isEmpty();
  out["canAttach"] = original;
  if(!src.error.isEmpty() && !(fileOnly && original)) {
    out["error"] = tableErrorText(src.error, ru);
    if(!commit) {
      out["snapshot"] = QVariant::fromValue(src);
    }
    return out;
  }
  if(asText && src.isText) {
    out["markdown"] = src.text;
    return out;
  }
  QList<QStringList> rows;
  int columns = 0;
  if(!fileOnly && src.isText) {
    auto t = heap::md::parseTextTable(src.text, textOptions(options));
    out["kind"] = QStringLiteral("text");
    out["separator"] = heap::md::textSeparatorName(t.separator);
    out["lines"] = t.lines;
    out["matched"] = t.matched;
    out["skipped"] = static_cast<int>(t.skipped.size());
    out["skippedPages"] = static_cast<int>((t.skipped.size() + kSkippedPage - 1) / kSkippedPage);
    out["isTable"] = t.isTable();
    rows = std::move(t.rows);
    columns = t.columns;
    src.skipped = std::move(t.skipped);
  } else if(!fileOnly) {
    QStringList names;
    for(const auto& item : std::as_const(src.sheets)) {
      names << item.name;
    }
    const int sheet = options.value("sheet").toInt();
    out["kind"] = QStringLiteral("sheets");
    out["sheets"] = names;
    out["sheet"] = sheet;
    if(sheet >= 0 && sheet < src.sheets.size()) {
      rows = src.sheets.at(sheet).rows;
      for(const auto& row : std::as_const(rows)) {
        columns = std::max(columns, static_cast<int>(row.size()));
      }
    }
    out["isTable"] = !rows.isEmpty() && columns >= 1;
  }
  const bool header = options.value("header", true).toBool();
  if(!fileOnly && static_cast<qint64>(rows.size() + 1) * columns * 3 > 64LL * 1024 * 1024) {
    out["isTable"] = false;
    out["error"] = attachmentLabel("table.expanded", ru);
  }
  if(commit) {
    QString markdown;
    if(!fileOnly) {
      if(!out.value("isTable").toBool()) {
        return out;
      }
      markdown = heap::md::markdownTable(withHeader(std::move(rows), columns, header));
    }
    if(fileOnly || (options.value("keepOriginal").toBool() && original)) {
      if(!original) {
        return out;
      }
      const auto added = att::Store(dir).addBytes(src.original, src.name);
      if(!added.ok()) {
        out["error"] = att::errorText(added.error, src.name, ru);
        return out;
      }
      out["attachmentId"] = added.attachment.id;
      if(!markdown.isEmpty()) {
        markdown += QStringLiteral("\n\n");
      }
      markdown += att::markdownRef(added.attachment);
    }
    out["markdown"] = markdown;
    return out;
  }

  out["snapshot"] = QVariant::fromValue(src);
  const int width = std::min(columns, kPreviewColumns);
  QVariantList shown;
  if(!header && width > 0) {
    shown << QVariant(heap::md::letterHeader(width));
  }
  int multiline = 0;
  for(qsizetype i = 0; i < rows.size(); ++i) {
    const auto& row = rows.at(i);
    const bool visible = shown.size() < 51;
    QStringList cells;
    for(qsizetype j = 0; j < row.size(); ++j) {
      const auto& cell = row.at(j);
      if(cell.contains(QLatin1Char('\n')) || cell.contains(QLatin1Char('\r'))) {
        if(++multiline == 1) {
          out["example"] = previewExcerpt(heap::md::markdownCellValue(cell));
          out["exampleRow"] = i + (header ? 1 : 2);
          out["exampleColumn"] = j + 1;
        }
      }
      if(visible && j < width) {
        cells << previewExcerpt(heap::md::markdownCellValue(cell));
      }
    }
    if(visible) {
      while(cells.size() < width) {
        cells << QString();
      }
      shown << QVariant(cells);
    }
  }
  out["multiline"] = multiline;
  out["columnsShown"] = width;
  out["rows"] = shown;
  out["total"] = std::max(0, static_cast<int>(rows.size()) - (header ? 1 : 0));
  out["columns"] = columns;
  return out;
}

}  // namespace

QVariantMap AppController::processTableImport(const QVariant& source, const QVariantMap& options, bool commit) {
  const auto token = QUuid::createUuid().toString(QUuid::WithoutBraces);
  const bool ru = m_language == QStringLiteral("ru");
  // Only the GUI thread accesses the clipboard, exactly once per dialog.
  const auto input = source.toString() == QLatin1String("clipboard") ? QVariant::fromValue(readImportSource(source)) : source;
  if(input.metaType() == QMetaType::fromType<ImportSource>()) {
    const auto snapshot = input.value<ImportSource>();
    if(snapshot.name.isEmpty() && snapshot.text.size() <= 16LL * 1024 && !options.value("fileOnly").toBool()) {
      return convertTable(snapshot, options, commit, {}, ru);
    }
  }
  auto result = std::make_shared<QVariantMap>();
  QThread* worker = QThread::create([input, options, commit, dir = attachmentsDir(), ru, result]() {
    *result = convertTable(readImportSource(input), options, commit, dir, ru);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, token, result, profile = m_activeProfileId]() {
    if(profile != m_activeProfileId) {
      emit tableImportReady(token, {{"error", attText("import.changed")}});
      return;
    }
    const auto id = result->value("attachmentId").toString();
    if(!id.isEmpty()) {
      m_attachmentsLinkedThisSession.insert(id);
    }
    emit tableImportReady(token, *result);
  });
  worker->start(QThread::LowPriority);
  return {{"request", token}};
}

QStringList AppController::skippedTableLines(const QVariant& snapshot, int page) const {
  const auto src = snapshot.value<ImportSource>();
  if(page < 0 || page > src.skipped.size() / kSkippedPage) {
    return {};
  }
  QStringList excerpts;
  for(auto i = page * kSkippedPage; i < src.skipped.size() && excerpts.size() < kSkippedPage; ++i) {
    excerpts << previewExcerpt(src.skipped.at(i));
  }
  return excerpts;
}

QVariantList AppController::clipboardAttachmentUrls() const {
  const QClipboard* cb = QGuiApplication::clipboard();
  const QMimeData* mime = cb != nullptr ? cb->mimeData() : nullptr;
  QVariantList urls;
  for(const QString& file : clipboardFiles(mime)) {
    urls << QUrl::fromLocalFile(file);
  }
  return urls;
}

QVariantList AppController::importClipboardAttachments() {
  const QClipboard* cb = QGuiApplication::clipboard();
  const QMimeData* mime = cb != nullptr ? cb->mimeData() : nullptr;
  const auto urls = clipboardAttachmentUrls();
  if(!urls.isEmpty()) {
    return importAttachments(urls, /*intoText=*/true);
  }
  if(!clipboardImageWins(mime)) {
    return {};
  }
  const QImage image = qvariant_cast<QImage>(mime->imageData());
  if(image.isNull()) {
    return {};
  }
  QByteArray png;
  QBuffer buf(&png);
  buf.open(QIODevice::WriteOnly);
  if(!image.save(&buf, "PNG")) {
    return {};
  }
  const QString name = attText("pasted").arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")));
  const att::AddResult r = att::Store(attachmentsDir()).addBytes(png, name, QStringLiteral("image/png"));
  if(!r.ok()) {
    toastAddFailure(name, r.error);
    return {};
  }
  m_attachmentsLinkedThisSession.insert(r.attachment.id);
  return describeAttachments(att::toVariantList({r.attachment}));
}

// ── What still points at a file ──

void AppController::trackAttachmentRefsInText() {
  const auto note = [this](const QString& text) {
    att::collectTextRefs(text, &m_attachmentsLinkedThisSession);
  };
  // Rows as they are inserted, changed or reset: that covers typing, undo,
  // imports and a profile switch alike.
  const auto watch = [this](auto* model, auto textOf) {
    const auto scan = [model, textOf, this](int first, int last) {
      const auto& items = model->items();
      for(int row = qMax(0, first); row <= last && row < items.size(); ++row) {
        att::collectTextRefs(textOf(items.at(row)), &m_attachmentsLinkedThisSession);
      }
    };
    connect(model, &QAbstractItemModel::dataChanged, this, [scan](const QModelIndex& from, const QModelIndex& to) {
      scan(from.row(), to.row());
    });
    connect(model, &QAbstractItemModel::rowsInserted, this, [scan](const QModelIndex&, int first, int last) {
      scan(first, last);
    });
    connect(model, &QAbstractItemModel::modelReset, this, [scan, model]() {
      scan(0, model->rowCount() - 1);
    });
  };
  watch(&m_events, [](const CalEvent& event) -> const QString& {
    return event.notes;
  });
  watch(&m_notes, [](const Note& n) -> const QString& {
    return n.body;
  });
  watch(&m_docPages, [](const DocPage& d) -> const QString& {
    return d.body;
  });
  watch(&m_tasks, [](const ::Task& t) -> const QString& {
    return t.desc;
  });
  connect(this, &AppController::notesStateChanged, this, [this, note]() {
    note(m_notesState);
  });
  connect(this, &AppController::docsStateChanged, this, [this, note]() {
    note(m_docsState);
  });
}
