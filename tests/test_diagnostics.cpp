#include "Diagnostics.h"
#include "FakeHttpServer.h"
#include "StateSerializer.h"

#include "diag/Trace.h"
#include "net/Network.h"

#include <QCoreApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QThread>

#include <gtest/gtest.h>

namespace {

using heap::trace::Result;
using heap::trace::Step;
using heap::trace::Timer;
using namespace std::chrono_literals;

QByteArray readAll(const QString& path) {
  QFile input(path);
  return input.open(QIODevice::ReadOnly) ? input.readAll() : QByteArray{};
}

TEST(DiagnosticSession, OffByDefaultAndOldOperationsNeverEnterANewRecording) {
  const Timer before;
  EXPECT_FALSE(before.active());
  Diagnostics log;
  EXPECT_FALSE(log.hasData());
  EXPECT_FALSE(log.recording());
  EXPECT_FALSE(log.startFor(11min));
  ASSERT_TRUE(log.start());
  EXPECT_EQ(log.remainingSeconds(), 600);
  EXPECT_TRUE(log.hasData());
  Diagnostics second;
  EXPECT_FALSE(second.start());
  const Timer past;
  ASSERT_TRUE(past.active());
  log.clear();
  EXPECT_TRUE(log.recording());
  log.stop();
  EXPECT_FALSE(log.start());
  EXPECT_EQ(log.summary().value("count").toInt(), 0);
  log.clear();
  ASSERT_TRUE(second.start());
  before.finish(Step::Task);
  past.finish(Step::Paste);
  Timer{}.finish(Step::Board);
  second.stop();
  EXPECT_EQ(second.summary().value("count").toInt(), 1);
  EXPECT_FALSE(Timer{}.active());
}

TEST(DiagnosticSession, AutoStopDoesNotEraseOrTransmitTheResult) {
  Diagnostics log;
  QSignalSpy stopped(&log, &Diagnostics::recordingChanged);
  ASSERT_TRUE(log.startFor(50ms));
  Timer{}.finish(Step::QuickNote);
  EXPECT_TRUE(log.summary().isEmpty());
  ASSERT_TRUE(stopped.wait(3000));
  EXPECT_FALSE(log.recording());
  EXPECT_TRUE(log.hasData());
  EXPECT_EQ(log.remainingSeconds(), 0);
  EXPECT_EQ(log.summary().value("count").toInt(), 1);
  EXPECT_EQ(log.findChildren<QNetworkAccessManager*>().size(), 0);
  log.clear();
  EXPECT_FALSE(log.hasData());
}

TEST(DiagnosticSession, WallDeadlineBlocksAResumedWorkerBeforeTheNextGuiTick) {
  Diagnostics log;
  ASSERT_TRUE(log.startFor(50ms));
  const auto append = heap::trace::detail::sink.load();
  ASSERT_NE(append, nullptr);
  // Simulate a steady clock that stood still while the laptop slept.
  // Leave the GUI timer unprocessed until the late event arrives.
  const auto beforeSleep = heap::trace::detail::now();
  QThread::msleep(100);
  ASSERT_TRUE(log.recording());
  append({Step::NetworkRead, Result::Completed, beforeSleep, 0});
  log.stop();
  EXPECT_EQ(log.summary().value("count").toInt(), 0);
}

TEST(DiagnosticSession, TheBoundCountsOverwrittenEventsAndALateWorkerCannotWriteAfterStop) {
  Diagnostics log;
  ASSERT_TRUE(log.start());
  constexpr int events = 5000;
  auto* worker = QThread::create([] {
    for(int i = 0; i < events; ++i) {
      Timer{}.finish(Step::NotesSearch);
    }
  });
  worker->start();
  const bool finished = worker->wait(10000);
  if(!finished) {
    worker->wait();
  }
  delete worker;
  ASSERT_TRUE(finished);
  Timer{}.finish(Step::NetworkSend, Result::Timeout, -1, 0, static_cast<int>(QNetworkReply::TimeoutError));
  Timer{}.finish(Step::NetworkRead, Result::Failed, -1, 503);
  Timer{}.finish(Step::NetworkRead, Result::Cancelled);
  const Timer request;
  log.stop();
  request.finish(Step::TrackerMerge);
  const auto summary = log.summary();
  const auto count = summary.value("count").toInt();
  EXPECT_LE(count, 4096);
  EXPECT_EQ(count + summary.value("dropped").toInt(), events + 3);
  const auto rows = summary.value("operations").toList();
  int failures = 0;
  double last = 1e9;
  for(const auto& row : rows) {
    const auto item = row.toMap();
    failures += item.value("failures").toInt();
    const double current = item.value("maxMs").toDouble();
    EXPECT_LE(current, last);
    last = current;
  }
  EXPECT_EQ(failures, 2);
}

TEST(DiagnosticSession, RealNetworkFailureAndProfileDataStayOutOfTheFile) {
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto path = tmp.filePath(QStringLiteral("private-name.json"));
  const QUrl file = QUrl::fromLocalFile(path);
  Diagnostics log;
  QSignalSpy written(&log, &Diagnostics::saved);
  ASSERT_TRUE(log.start());
  EXPECT_FALSE(log.save(file));
  EXPECT_FALSE(QFile::exists(path));
  heap::testing::FakeHttpServer server;
  server.route("GET /private-path", {403, "private-error-body", {}});
  auto* network = heap::net::Network::instance().createManager(&log);
  QNetworkRequest req(QUrl(server.base() + QStringLiteral("/private-path?project=private-query")));
  req.setRawHeader("Authorization", "Bearer private-token");
  auto* reply = network->get(req);
  QSignalSpy received(reply, &QNetworkReply::finished);
  ASSERT_TRUE(reply->isFinished() || received.wait(5000));
  ASSERT_EQ(reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt(), 403);
  Profile profile;
  profile.id = QStringLiteral("private-id");
  profile.name = QStringLiteral("private-workspace");
  Task t;
  t.id = QStringLiteral("private-key");
  t.title = QStringLiteral("private-title");
  t.desc = QStringLiteral("private-text");
  profile.tasks.append(t);
  const auto obj = heap::state::profileToJson(profile);
  EXPECT_EQ(heap::state::profileFromJson(obj).tasks.size(), 1);
  log.stop();
  EXPECT_FALSE(log.save(QUrl(QStringLiteral("https://example.invalid/private.json"))));
  EXPECT_FALSE(log.save(QUrl::fromLocalFile(tmp.filePath(QStringLiteral("bad.exe")))));
  ASSERT_TRUE(log.save(file));
  EXPECT_TRUE(log.saving());
  EXPECT_FALSE(log.save(file));
  log.clear();
  EXPECT_TRUE(log.hasData());
  ASSERT_TRUE(written.wait(5000));
  EXPECT_TRUE(written.takeFirst().first().toBool());
  EXPECT_FALSE(log.saving());
  const auto bytes = readAll(path);
  const auto report = QJsonDocument::fromJson(bytes).object();
  EXPECT_EQ(report.value("format").toString(), "tabless-diagnostics-1");
  EXPECT_GE(report.value("summary").toObject().value("count").toInt(), 3);
  EXPECT_FALSE(bytes.contains("private-"));
  EXPECT_FALSE(bytes.contains("127.0.0.1"));
  EXPECT_FALSE(bytes.contains("Authorization"));
  EXPECT_FALSE(bytes.contains(tmp.path().toUtf8()));
  EXPECT_TRUE(bytes.contains("profile.read"));
  EXPECT_TRUE(bytes.contains("profile.write"));
  EXPECT_TRUE(bytes.contains("http.read"));
  bool gotFailure = false;
  const auto events = report.value("events").toArray();
  for(const auto& row : events) {
    const auto item = row.toObject();
    if(item.value("httpStatus").toInt() == 403 && item.value("result").toString() == QLatin1String("failed")) {
      gotFailure = true;
    }
  }
  EXPECT_TRUE(gotFailure);
  ASSERT_TRUE(log.save(QUrl::fromLocalFile(tmp.filePath(QStringLiteral("no-folder/bad.json")))));
  ASSERT_TRUE(written.wait(5000));
  EXPECT_FALSE(written.takeFirst().first().toBool());
  EXPECT_EQ(bytes, readAll(path));
  EXPECT_TRUE(log.hasData());
  EXPECT_FALSE(log.saving());
}

}  // namespace

int main(int argc, char** argv) {
  QStandardPaths::setTestModeEnabled(true);
  const QCoreApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
