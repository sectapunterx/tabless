// Every key the QML asks I18n.t() for must exist in both dictionaries.
//
// A missing key renders as the key itself: the audit found
// "docs.cat.snippets.sub" printed under a heading in the Docs view, in both
// languages, with the whole QML suite green. This reads the sources, so a key
// added to a view without a translation fails here instead of on screen.

#include <QDir>
#include <QFile>
#include <QRegularExpression>
#include <QSet>
#include <QString>
#include <QStringList>

#include <gtest/gtest.h>

namespace {

QString readFile(const QString& path) {
  QFile f(path);
  if(!f.open(QFile::ReadOnly | QFile::Text)) {
    return {};
  }
  return QString::fromUtf8(f.readAll());
}

QSet<QString> keysIn(const QString& block) {
  static const QRegularExpression rx(QStringLiteral(R"re(^\s*"([^"]+)"\s*:)re"), QRegularExpression::MultilineOption);
  QSet<QString> out;
  auto it = rx.globalMatch(block);
  while(it.hasNext()) {
    out.insert(it.next().captured(1));
  }
  return out;
}

struct Dictionaries {
  QSet<QString> en;
  QSet<QString> ru;
};

Dictionaries loadDictionaries() {
  const QString enSrc = readFile(QStringLiteral(HEAP_QML_DIR "/../resources/i18n/en.json"));
  const QString ruSrc = readFile(QStringLiteral(HEAP_QML_DIR "/../resources/i18n/ru.json"));
  if(enSrc.isEmpty() || ruSrc.isEmpty()) {
    return {};
  }
  return {keysIn(enSrc), keysIn(ruSrc)};
}

}  // namespace

TEST(I18n, T_EveryKeyUsedInQml_ExistsInBothLanguages) {
  const Dictionaries dict = loadDictionaries();
  ASSERT_GT(dict.en.size(), 100) << "could not read qml/I18n.qml";
  static const QRegularExpression use(QStringLiteral(R"re(I18n\.t\("([^"]+)"\))re"));
  QStringList missing;
  const QDir dir(QStringLiteral(HEAP_QML_DIR));
  for(const QString& name : dir.entryList({QStringLiteral("*.qml"), QStringLiteral("*.js")}, QDir::Files)) {
    if(name == QStringLiteral("I18n.qml")) {
      continue;
    }
    auto it = use.globalMatch(readFile(dir.filePath(name)));
    while(it.hasNext()) {
      const QString key = it.next().captured(1);
      if(!dict.en.contains(key) || !dict.ru.contains(key)) {
        missing << name + QStringLiteral(": ") + key;
      }
    }
  }
  EXPECT_TRUE(missing.isEmpty()) << missing.join(QChar('\n')).toStdString();
}

TEST(I18n, Dict_EnglishAndRussian_HaveTheSameKeys) {
  const Dictionaries dict = loadDictionaries();
  ASSERT_GT(dict.en.size(), 100);
  QStringList onlyEn = (dict.en - dict.ru).values();
  QStringList onlyRu = (dict.ru - dict.en).values();
  onlyEn.sort();
  onlyRu.sort();
  EXPECT_TRUE(onlyEn.isEmpty()) << "missing in ru: " << onlyEn.join(QStringLiteral(", ")).toStdString();
  EXPECT_TRUE(onlyRu.isEmpty()) << "missing in en: " << onlyRu.join(QStringLiteral(", ")).toStdString();
}

// A key written twice in one table: the later one wins in a JS object
// literal, so saving a task with no title said "Give the event a title."
// (SHELL-5).
TEST(I18n, Dict_NoKeyIsWrittenTwice) {
  const QString enSrc = readFile(QStringLiteral(HEAP_QML_DIR "/../resources/i18n/en.json"));
  const QString ruSrc = readFile(QStringLiteral(HEAP_QML_DIR "/../resources/i18n/ru.json"));
  ASSERT_FALSE(enSrc.isEmpty());
  ASSERT_FALSE(ruSrc.isEmpty());
  static const QRegularExpression rx(QStringLiteral(R"re(^\s*"([^"]+)"\s*:)re"), QRegularExpression::MultilineOption);
  for(const QString& block : {enSrc, ruSrc}) {
    QSet<QString> seen;
    QStringList twice;
    auto it = rx.globalMatch(block);
    while(it.hasNext()) {
      const QString key = it.next().captured(1);
      if(seen.contains(key)) {
        twice.append(key);
      }
      seen.insert(key);
    }
    EXPECT_TRUE(twice.isEmpty()) << "written twice: " << twice.join(QStringLiteral(", ")).toStdString();
  }
}

// trIn_ checks the C++ tables first, then the application's dictionaries.
// A shared key must resolve in both languages. Include the controller's
// other translation units so moving a method cannot hide a missing string.
TEST(I18n, Tr_EveryKeyUsedInAppController_IsInTheTable) {
  const QString src = readFile(QStringLiteral(HEAP_SRC_DIR "/AppController.cpp"));
  ASSERT_FALSE(src.isEmpty());
  const qsizetype begin = src.indexOf(QStringLiteral("i18nTable() {"));
  const qsizetype end = src.indexOf(QStringLiteral("\n  };"), begin);
  ASSERT_GT(begin, 0);
  static const QRegularExpression entry(QStringLiteral(R"re(\{"([^"]+)",\s*\{)re"));
  QSet<QString> table;
  auto rows = entry.globalMatch(src.mid(begin, end - begin));
  while(rows.hasNext()) {
    table.insert(rows.next().captured(1));
  }
  // tr_ falls back to the integrations' own table (IntegrationI18n.cpp).
  static const QRegularExpression ownEntry(QStringLiteral(R"re(\{QStringLiteral\("([^"]+)"\),\s*\{)re"));
  auto own = ownEntry.globalMatch(readFile(QStringLiteral(HEAP_SRC_DIR "/integrations/IntegrationI18n.cpp")));
  while(own.hasNext()) {
    table.insert(own.next().captured(1));
  }
  const auto dict = loadDictionaries();
  ASSERT_FALSE(dict.en.isEmpty());
  ASSERT_FALSE(dict.ru.isEmpty());
  QSet<QString> shared = dict.en;
  table.unite(shared.intersect(dict.ru));
  static const QRegularExpression use(QStringLiteral(R"re(tr_\("([^"]+)"\))re"));
  QStringList missing;
  const QDir dir(QStringLiteral(HEAP_SRC_DIR));
  const auto controllers = dir.entryList({QStringLiteral("AppController*.cpp")}, QDir::Files);
  ASSERT_TRUE(controllers.contains(QStringLiteral("AppController.cpp")));
  for(const auto& file : controllers) {
    const auto code = readFile(dir.filePath(file));
    ASSERT_FALSE(code.isEmpty()) << file.toStdString();
    auto it = use.globalMatch(code);
    while(it.hasNext()) {
      const QString key = it.next().captured(1);
      if(!table.contains(key)) {
        missing << file + QStringLiteral(" / ") + key;
      }
    }
  }
  missing.removeDuplicates();
  EXPECT_TRUE(missing.isEmpty()) << missing.join(QStringLiteral(", ")).toStdString();
}
