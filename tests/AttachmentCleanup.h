#pragma once

#include "AppController.h"

#include <QSignalSpy>

#include <gtest/gtest.h>

namespace heap::test {

inline QVariantMap awaitCleanup(AppController& app) {
  QSignalSpy changed(&app, &AppController::attachmentCleanupChanged);
  if(app.attachmentCleanup().value("busy").toBool()) {
    EXPECT_TRUE(changed.wait(10000));
  }
  EXPECT_FALSE(app.attachmentCleanup().value("busy").toBool());
  return app.attachmentCleanup();
}

inline QVariantMap inspectAttachments(AppController& app) {
  EXPECT_TRUE(app.scanUnusedAttachments());
  const auto status = awaitCleanup(app);
  EXPECT_FALSE(status.contains("error")) << status.value("error").toString().toStdString();
  EXPECT_TRUE(status.contains("count"));
  return status;
}

inline QVariantMap confirmCleanup(AppController& app) {
  const auto status = inspectAttachments(app);
  const auto approval = status.value("review").toString();
  if(approval.isEmpty()) {
    EXPECT_EQ(status.value("count").toInt(), 0);
    return status;
  }
  EXPECT_TRUE(app.cleanUpUnusedAttachments(approval));
  const auto result = awaitCleanup(app);
  EXPECT_FALSE(result.contains("error")) << result.value("error").toString().toStdString();
  EXPECT_TRUE(result.contains("removed"));
  return result;
}

}  // namespace heap::test
