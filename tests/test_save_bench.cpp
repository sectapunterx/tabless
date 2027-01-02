// Save-latency budget for a large profile (HEAP-104 epic DoD).
//
// heap writes the whole profile as one JSON document on every debounced save. If
// that write cannot hold a human-imperceptible budget at a realistic ceiling of
// 10k tasks, the monolithic state file has to be segmented — a scope decision,
// not something this test should paper over. So the budget is asserted, and the
// measured number is always printed.
//
// The budget is deliberately loose relative to a developer machine: CI runners
// have slow, contended disks, and this test must not flake. The number that
// matters is the one printed to stdout.

#include "AppController.h"
#include "BenchData.h"
#include "BenchSamples.h"

#include <QApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

#include <iostream>
#include <vector>

namespace {

constexpr int kTaskCount = 10000;
constexpr double kBudgetMs = 2000.0;

QString appDataDir() {
  return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
}

}  // namespace

TEST(SaveLatency, TenThousandTasksSaveWithinBudget) {
  QDir(appDataDir()).removeRecursively();
  QDir().mkpath(appDataDir());

  AppController app;
  app.tasks()->reset(heap::bench::makeTasks(kTaskCount));

  // flushSave() only writes when a save is pending, so each run arms the
  // debounced save the way any edit would, then times the flush: snapshot the
  // active profile, serialize the whole document, write it atomically.
  const auto armAndTime = [&app](int i) {
    app.setCrumbUser(QStringLiteral("bench-") + QString::number(i));
    QElapsedTimer timer;
    timer.start();
    app.flushSave();
    return static_cast<double>(timer.nsecsElapsed()) / 1e6;
  };

  armAndTime(-1);  // warm the page cache and the profile snapshot

  std::vector<double> samples;
  samples.reserve(5);
  for(int i = 0; i < 5; ++i) {
    samples.push_back(armAndTime(i));
  }
  const double median = heap::bench::reportMedianMs("save.10k", samples);
  const qint64 size = QFileInfo(appDataDir() + "/state.json").size();
  ASSERT_GT(size, 0);
  std::cout << "[ save-latency ] tasks=" << kTaskCount << " state.json=" << (size / 1024) << " KiB" << " median=" << median
            << "ms budget=" << kBudgetMs << "ms" << std::endl;

  EXPECT_LE(median, kBudgetMs) << "A 10k-task profile no longer saves within the budget. This is the signal to "
                                  "segment the state file — report it, do not raise the budget.";
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
