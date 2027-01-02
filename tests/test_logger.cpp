#include "Logger.h"

#include "platform/Paths.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QMessageLogger>
#include <QRegularExpression>
#include <QStringList>
#include <QTemporaryDir>

#include <gtest/gtest.h>

#include <chrono>
#include <filesystem>
#include <mutex>
#include <thread>

namespace {

using namespace heap::logging;
namespace fs = std::filesystem;

std::mutex consoleLock;
QByteArray console;
bool unsafeContext = false;

void capture(QtMsgType, const QMessageLogContext& context, const QString& text) {
  const std::lock_guard lock(consoleLock);
  if(context.file || context.function || context.line || !context.category || qstrcmp(context.category, "tabless") != 0) {
    unsafeContext = true;
  }
  console += text.toUtf8() + '\n';
}

QByteArray readLog(const QString& path) {
  QFile file(path);
  if(!file.open(QIODevice::ReadOnly)) {
    return {};
  }
  return file.readAll();
}

void seed(const QString& path, const QByteArray& contents) {
  QFile file(path);
  ASSERT_TRUE(file.open(QIODevice::WriteOnly));
  ASSERT_EQ(file.write(contents), contents.size());
}

QByteArray waitForLogLine(const QString& path, qint64 offset) {
  const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
  while(std::chrono::steady_clock::now() < deadline) {
    QFile file(path);
    if(file.open(QIODevice::ReadOnly) && file.seek(offset)) {
      const auto bytes = file.readAll();
      if(bytes.endsWith('\n')) {
        return bytes;
      }
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
  return {};
}

class LoggerTest : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(dir.isValid());
    heap::paths::setDataDir(dir.path());
    console.clear();
    unsafeContext = false;
    previous = qInstallMessageHandler(capture);
  }

  void TearDown() override {
    closeFileLogger();
    EXPECT_EQ(qInstallMessageHandler(previous), &capture);
    EXPECT_FALSE(unsafeContext);
    EXPECT_FALSE(console.contains("PRIVATE"));
  }

  static QtMessageHandler activeHandler() {
    const auto current = qInstallMessageHandler(capture);
    qInstallMessageHandler(current);
    return current;
  }

  QTemporaryDir dir;
  QtMessageHandler previous = nullptr;
};

TEST_F(LoggerTest, FiltersBeforeAndAfterTheFileSessionAndNeverForwardsQtContext) {
  {
    const ScopedMessageFilter outer;
    const auto handler = activeHandler();
    ASSERT_NE(handler, &capture);
    const QMessageLogContext privateContext("PRIVATE.qml", 42, "PRIVATE()", "PRIVATE");
    handler(QtWarningMsg, privateContext, QStringLiteral("PRIVATE ticket"));
    {
      const ScopedMessageFilter nested;
      installFileLogger();
      installFileLogger();
      EXPECT_EQ(activeHandler(), handler);
      handler(QtInfoMsg, privateContext, QStringLiteral("perf: startup first-frame 32 ms"));
      QMessageLogger("PRIVATE.qml", 42, "PRIVATE()", "qml").warning("PRIVATE title: https://PRIVATE");
      closeFileLogger();
      closeFileLogger();
    }
    EXPECT_EQ(activeHandler(), handler);
    handler(QtCriticalMsg, privateContext, QStringLiteral("PRIVATE response"));
  }
  EXPECT_EQ(activeHandler(), &capture);
  EXPECT_EQ(console, QByteArray("qt.message\nqt.message\nqt.qml\nqt.message\n"));
  const auto file = readLog(logFilePath());
  EXPECT_EQ(file.count('\n'), 2);
  EXPECT_EQ(file.count("qt.message"), 1);
  EXPECT_EQ(file.count("qt.qml"), 1);
  EXPECT_FALSE(file.contains("PRIVATE"));
  EXPECT_EQ(logTail().toUtf8(), file);
}

TEST_F(LoggerTest, AcceptsOnlyCompleteTechnicalRecordsAndKeepsWholeTailLines) {
  installFileLogger();
  const auto handler = activeHandler();
  ASSERT_NE(handler, &capture);
  const QMessageLogContext context("PRIVATE.cpp", 99, "PRIVATE()", "default");
  const auto info = [&](const QString& text) {
    handler(QtInfoMsg, context, text);
  };
  info(QStringLiteral("perf: smoke view board, 123 tasks"));
  info(QStringLiteral("perf: startup first-frame 12 ms"));
  info(QStringLiteral("smoke: OK (0 problem(s))"));
  info(QStringLiteral("perf: smoke view PRIVATE, 123 tasks"));
  info(QStringLiteral("perf: startup first-frame 13 ms\n"));
  info(QStringLiteral("perf: startup first-frame 14 ms\0PRIVATE"));
  info(QStringLiteral("perf: startup first-frame 15 ms\nsmoke: OK (0 problem(s))"));
  info(QStringLiteral("perf: startup first-frame 1234567890 ms"));
  info(QStringLiteral("smoke: OK (0 problem(s)) PRIVATE"));
  info(QStringLiteral("Authorization: Bearer PRIVATE"));
  info(QString(128 * 1024LL, QLatin1Char('x')) + QStringLiteral("PRIVATE"));
  handler(QtCriticalMsg, context, QStringLiteral("smoke: missing-font"));
  const auto immediate = logTail().toUtf8();
  ASSERT_TRUE(immediate.endsWith("CRIT  smoke: missing-font\n"));
  EXPECT_EQ(immediate.count('\n'), 12);
  EXPECT_EQ(immediate.count("qt.message"), 8);
  EXPECT_EQ(immediate.count("perf: smoke view board, 123 tasks"), 1);
  EXPECT_EQ(immediate.count("perf: startup first-frame 12 ms"), 1);
  EXPECT_EQ(immediate.count("smoke: OK (0 problem(s))"), 1);
  EXPECT_FALSE(immediate.contains("PRIVATE"));
  const auto lastLine = immediate.mid(immediate.lastIndexOf('\n', -2) + 1);
  EXPECT_EQ(logTail(static_cast<int>(lastLine.size())).toUtf8(), lastLine);
  EXPECT_TRUE(logTail(static_cast<int>(lastLine.size()) - 1).isEmpty());
  EXPECT_TRUE(logTail(0).isEmpty());
  EXPECT_TRUE(logTail(-1).isEmpty());
  closeFileLogger();
  EXPECT_EQ(readLog(logFilePath()), immediate);
  EXPECT_TRUE(console.contains("perf: startup first-frame 12 ms\n"));
  EXPECT_EQ(console.count("qt.message"), 8);
}

TEST_F(LoggerTest, AcceptsOnlyExactApplicationWarningCodes) {
  const QStringList warnings = {QStringLiteral("tracker.push-failed"),
                                QStringLiteral("tracker.refresh-failed"),
                                QStringLiteral("storage.quarantine-failed"),
                                QStringLiteral("storage.read-failed"),
                                QStringLiteral("storage.restore-failed"),
                                QStringLiteral("sync.paused-http-500"),
                                QStringLiteral("sync.paused-command"),
                                QStringLiteral("storage.unwritable")};
  installFileLogger();
  const auto handler = activeHandler();
  ASSERT_NE(handler, &capture);
  for(const auto& warning : warnings) {
    handler(QtWarningMsg, {}, warning);
    handler(QtWarningMsg, {}, QStringLiteral("PRIVATE ") + warning);
    handler(QtWarningMsg, {}, warning + QStringLiteral(": PRIVATE"));
    handler(QtWarningMsg, {}, warning + QStringLiteral("\0PRIVATE"));
    handler(QtInfoMsg, {}, warning);
  }
  closeFileLogger();
  const auto file = readLog(logFilePath());
  EXPECT_EQ(logTail().toUtf8(), file);
  EXPECT_FALSE(file.contains("PRIVATE"));
  EXPECT_EQ(file.count("qt.message"), 4 * warnings.size());
  for(const auto& warning : warnings) {
    EXPECT_EQ(file.count("WARN  " + warning.toUtf8() + '\n'), 1);
    EXPECT_EQ(console.count(warning.toUtf8() + '\n'), 1);
  }
}

TEST_F(LoggerTest, InvalidHttpStatusOrDynamicFieldsNeverReachEitherSink) {
  installFileLogger();
  const auto handler = activeHandler();
  ASSERT_NE(handler, &capture);
  for(const auto* raw :
      {"sync.paused-http-099", "sync.paused-http-600", "sync.paused-http-2001", "sync.paused-http-200\n", "sync.paused-http-200 PRIVATE"}) {
    handler(QtWarningMsg, {}, QString::fromLatin1(raw));
  }
  handler(QtInfoMsg, {}, QStringLiteral("sync.probe PRIVATE"));
  handler(QtInfoMsg, {}, QStringLiteral("git.checkout-missing"));
  closeFileLogger();
  const auto file = readLog(logFilePath());
  EXPECT_EQ(logTail().toUtf8(), file);
  EXPECT_EQ(file.count("qt.message"), 6);
  EXPECT_EQ(console.count("qt.message"), 6);
  EXPECT_TRUE(file.contains("git.checkout-missing"));
  EXPECT_FALSE(file.contains("PRIVATE"));
  EXPECT_FALSE(console.contains("PRIVATE"));
}

TEST_F(LoggerTest, NoLegacyOrPreviousSessionBytesInReportEvenAfterReinstallation) {
  ASSERT_EQ(logDirPath(), dir.filePath(QStringLiteral("logs/technical")));
  const QString legacy = dir.filePath(QStringLiteral("logs/tabless.log"));
  const QString current = dir.filePath(QStringLiteral("logs/technical/tabless.log"));
  ASSERT_EQ(logFilePath(), current);
  seed(legacy, "PRIVATE old logs\n");
  seed(current, "PRIVATE preexisting file\n");
  installFileLogger();
  EXPECT_TRUE(logTail().isEmpty());
  const QMessageLogContext context;
  activeHandler()(QtInfoMsg, context, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(readLog(legacy), QByteArray("PRIVATE old logs\n"));
  EXPECT_TRUE(readLog(current).startsWith("PRIVATE preexisting file\n"));
  EXPECT_TRUE(logTail().contains(QStringLiteral("app.start")));
  EXPECT_FALSE(logTail().contains(QStringLiteral("PRIVATE")));
  installFileLogger();
  EXPECT_TRUE(logTail().isEmpty());
  activeHandler()(QtInfoMsg, context, QStringLiteral("storage.legacy-moved"));
  closeFileLogger();
  EXPECT_FALSE(logTail().contains(QStringLiteral("app.start")));
  EXPECT_FALSE(logTail().contains(QStringLiteral("PRIVATE")));
  EXPECT_TRUE(logTail().contains(QStringLiteral("storage.legacy-moved")));
  const QTemporaryDir other;
  ASSERT_TRUE(other.isValid());
  heap::paths::setDataDir(other.path());
  installFileLogger();
  EXPECT_TRUE(logTail().isEmpty());
  activeHandler()(QtInfoMsg, context, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(logTail().toUtf8(), readLog(logFilePath()));
  EXPECT_NE(current, logFilePath());
}

TEST_F(LoggerTest, RejectsHardLinkedLogBeforeAppend) {
  const auto other = dir.filePath(QStringLiteral("private.txt"));
  seed(other, "PRIVATE");
  std::error_code error;
  fs::create_hard_link(QFileInfo(other).filesystemFilePath(), QFileInfo(logFilePath()).filesystemFilePath(), error);
  if(error) {
    GTEST_SKIP() << "Hard links unavailable";
  }
  EXPECT_TRUE(logDirPath().isEmpty());
  EXPECT_TRUE(logFilePath().isEmpty());
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 1u);
  EXPECT_EQ(readLog(other), "PRIVATE");
}

TEST_F(LoggerTest, ALogAliasMustNotCreateTheLinkedFile) {
  const auto other = dir.filePath(QStringLiteral("private.txt"));
  const auto path = logFilePath();
  std::error_code error;
  fs::create_symlink(QFileInfo(other).filesystemFilePath(), QFileInfo(path).filesystemFilePath(), error);
  if(error) {
    GTEST_SKIP() << "Symbolic links unavailable";
  }
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 1u);
  EXPECT_TRUE(logDirPath().isEmpty());
  EXPECT_FALSE(QFileInfo::exists(other));
}

TEST_F(LoggerTest, RejectsRedirectedLogDirectoriesBeforeCreatingAnyChildren) {
  const auto other = dir.filePath(QStringLiteral("private"));
  ASSERT_TRUE(QDir().mkdir(other));
  for(const bool inner : {false, true}) {
    const auto profile = dir.filePath(inner ? QStringLiteral("second") : QStringLiteral("first"));
    const auto link = QDir(profile).filePath(inner ? QStringLiteral("logs/technical") : QStringLiteral("logs"));
    ASSERT_TRUE(QDir().mkpath(QFileInfo(link).absolutePath()));
    std::error_code error;
    fs::create_directory_symlink(QFileInfo(other).filesystemFilePath(), QFileInfo(link).filesystemFilePath(), error);
    if(error) {
      GTEST_SKIP() << "Directory links unavailable";
    }
    heap::paths::setDataDir(profile);
    installFileLogger();
    activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
    closeFileLogger();
    EXPECT_EQ(droppedMessageCount(), 1u);
    EXPECT_TRUE(logDirPath().isEmpty());
    EXPECT_TRUE(logFilePath().isEmpty());
    EXPECT_TRUE(QDir(other).isEmpty(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot));
  }
}

TEST_F(LoggerTest, AcceptsARedirectedParentOfTheDataDirectory) {
  const auto actual = dir.filePath(QStringLiteral("actual"));
  const auto alias = dir.filePath(QStringLiteral("alias"));
  ASSERT_TRUE(QDir().mkdir(actual));
  std::error_code error;
  fs::create_directory_symlink(QFileInfo(actual).filesystemFilePath(), QFileInfo(alias).filesystemFilePath(), error);
  if(error) {
    GTEST_SKIP() << "Directory links unavailable";
  }
  heap::paths::setDataDir(alias + "/profile");
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 0u);
  EXPECT_TRUE(readLog(actual + "/profile/logs/technical/tabless.log").endsWith("app.start\n"));
}

TEST_F(LoggerTest, RotationRefusesAnAliasSubstitutedForTheLiveFile) {
  const auto path = logFilePath();
  const QByteArray old(1024 * 1024 - 64, 'x');
  seed(path, old);
  installFileLogger();
  const auto handler = activeHandler();
  handler(QtInfoMsg, {}, QStringLiteral("app.start"));
  ASSERT_TRUE(waitForLogLine(path, old.size()).endsWith("app.start\n"));
  if(!QFile::rename(path, dir.filePath(QStringLiteral("existing.log")))) {
    GTEST_SKIP() << "Cannot rename an open file";
  }
  const auto other = dir.filePath(QStringLiteral("private.txt"));
  const auto privateBytes = QByteArray(1024LL * 1024, 'x') + "PRIVATE";
  seed(other, privateBytes);
  std::error_code error;
  fs::create_symlink(QFileInfo(other).filesystemFilePath(), QFileInfo(path).filesystemFilePath(), error);
  if(error) {
    GTEST_SKIP() << "Symbolic links unavailable";
  }
  handler(QtWarningMsg, {}, QStringLiteral("storage.write-failed"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 1u);
  EXPECT_TRUE(QFileInfo(path).isSymLink());
  EXPECT_EQ(readLog(other), privateBytes);
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 1u);
  EXPECT_EQ(readLog(other), privateBytes);
}

TEST_F(LoggerTest, RotatesBeforeWritingTheNextBatchAndKeepsFiveGenerations) {
  const QByteArray full(1024 * 1024LL, 'x');
  seed(logFilePath(), full);
  const QString stamp = logFilePath() + QStringLiteral(".20261231-235959123");
  seed(stamp, "previous\n");
  for(int n = 1; n <= 4; ++n) {
    seed(stamp + QStringLiteral("-%1").arg(n), "previous\n");
  }
  const QStringList personal = {logFilePath() + QStringLiteral(".backup"),
                                stamp + QStringLiteral("-1.txt"),
                                stamp + QStringLiteral("-0"),
                                logFilePath() + QStringLiteral(".20260231-235959123"),
                                logFilePath() + QStringLiteral(".20261231-256099123")};
  for(const auto& path : personal) {
    seed(path, "PRIVATE copy\n");
  }
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  const auto current = readLog(logFilePath());
  EXPECT_EQ(current, logTail().toUtf8());
  EXPECT_TRUE(current.endsWith("INFO  app.start\n"));
  const QDir folder(logDirPath());
  const auto copies = folder.entryList({QStringLiteral("tabless.log.*")}, QDir::Files);
  EXPECT_EQ(copies.size(), 5 + personal.size());
  for(const auto& path : personal) {
    EXPECT_EQ(readLog(path), QByteArray("PRIVATE copy\n"));
  }
  bool keptLatest = false;
  for(const auto& name : copies) {
    if(readLog(folder.filePath(name)) == full) {
      keptLatest = true;
    }
  }
  EXPECT_TRUE(keptLatest);
}

TEST_F(LoggerTest, ReportKeepsOnlyCurrentSessionLinesAcrossRotation) {
  const QString path = logFilePath();
  // Enough room for one line. Wait for its batch to land before the next
  // message so the two records are on opposite sides of the rotation.
  const QByteArray old = QByteArray(1024 * 1024 - 64, 'x') + "PRIVATE\n";
  seed(path, old);
  installFileLogger();
  const auto handler = activeHandler();
  handler(QtInfoMsg, {}, QStringLiteral("app.start"));
  const auto first = waitForLogLine(path, old.size());
  ASSERT_TRUE(first.endsWith("INFO  app.start\n"));
  handler(QtWarningMsg, {}, QStringLiteral("storage.write-failed"));
  closeFileLogger();
  const auto second = readLog(path);
  EXPECT_EQ(second.count('\n'), 1);
  EXPECT_TRUE(second.endsWith("WARN  storage.write-failed\n"));
  EXPECT_EQ(logTail().toUtf8(), first + second);
}

TEST_F(LoggerTest, ConcurrentProducersAreAccountedForAndDrainOnFatal) {
  installFileLogger();
  const auto handler = activeHandler();
  ASSERT_NE(handler, &capture);
  constexpr int each = 2000;
  const auto produce = [handler] {
    const QMessageLogContext context("PRIVATE.cpp", 45, "PRIVATE()", "PRIVATE");
    for(int i = 0; i < each; ++i) {
      handler(QtInfoMsg, context, QStringLiteral("PRIVATE ticket"));
    }
  };
  std::thread other(produce);
  produce();
  other.join();
  // Call the handler directly to exercise the pre-abort drain without
  // invoking Qt's qFatal(), which terminates the entire test process.
  handler(QtFatalMsg, {}, QStringLiteral("PRIVATE fault"));
  EXPECT_EQ(activeHandler(), &capture);
  const auto file = readLog(logFilePath());
  EXPECT_TRUE(file.contains("FATAL qt.message\n"));
  EXPECT_FALSE(file.contains("PRIVATE"));
  EXPECT_EQ(static_cast<quint64>(file.count("INFO  qt.message")) + droppedMessageCount(), 2 * each);
  const QRegularExpression drops(QStringLiteral("logger\\.dropped ([0-9]+)"));
  const QString text = QString::fromUtf8(file);
  auto matches = drops.globalMatch(text);
  quint64 reported = 0;
  while(matches.hasNext()) {
    reported += matches.next().captured(1).toULongLong();
  }
  EXPECT_EQ(reported, droppedMessageCount());
  EXPECT_EQ(console.count("qt.message"), 2 * each + 1);
}

TEST_F(LoggerTest, FileFailureIsCountedAndDoesNotContaminateTheNextSession) {
  seed(dir.filePath(QStringLiteral("logs")), "file instead of directory\n");
  installFileLogger();
  activeHandler()(QtWarningMsg, {}, QStringLiteral("PRIVATE"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 1u);
  EXPECT_TRUE(logTail().isEmpty());
  const QTemporaryDir other;
  ASSERT_TRUE(other.isValid());
  heap::paths::setDataDir(other.path());
  installFileLogger();
  activeHandler()(QtInfoMsg, {}, QStringLiteral("app.start"));
  closeFileLogger();
  EXPECT_EQ(droppedMessageCount(), 0u);
  EXPECT_EQ(logTail().toUtf8(), readLog(logFilePath()));
}

}  // namespace
