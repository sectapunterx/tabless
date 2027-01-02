#include "platform/QuickRenderer.h"

#include <QTemporaryDir>

#include <gtest/gtest.h>

namespace {

using heap::platform::preferRasterScene;

TEST(QuickRenderer, OnlySuggestsRasterForALocalLinuxDesktopWithoutAGraphicsDevice) {
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const QDir devices(tmp.path());
  QProcessEnvironment env;
  EXPECT_FALSE(preferRasterScene(u"xcb", env, devices));
  EXPECT_TRUE(preferRasterScene(u"wayland", env, devices));
  EXPECT_FALSE(preferRasterScene(u"offscreen", env, devices));
  env.insert("DISPLAY", "localhost:11.0");
  EXPECT_FALSE(preferRasterScene(u"xcb", env, devices));
  env.insert("DISPLAY", ":0");
  EXPECT_TRUE(preferRasterScene(u"xcb", env, devices));
  EXPECT_FALSE(preferRasterScene(u"xcb", env, QDir(tmp.filePath("missing"))));
  for(const char* node : {"dri", "dxg", "nvidiactl", "nvidia0", "mali0", "galcore"}) {
    const auto name = QString::fromLatin1(node);
    ASSERT_TRUE(devices.mkdir(name));
    EXPECT_FALSE(preferRasterScene(u"xcb", env, devices)) << node;
    EXPECT_FALSE(preferRasterScene(u"wayland", env, devices)) << node;
    ASSERT_TRUE(devices.rmdir(name));
  }
}

TEST(QuickRenderer, ExplicitQtAndDriverSettingsAlwaysWin) {
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const QDir devices(tmp.path());
  for(const char* name : {"QT_QUICK_BACKEND",
                          "QMLSCENE_DEVICE",
                          "QSG_RHI_BACKEND",
                          "QT_OPENGL",
                          "LIBGL_ALWAYS_INDIRECT",
                          "LIBGL_ALWAYS_SOFTWARE",
                          "DRI_PRIME",
                          "VGL_DISPLAY"}) {
    QProcessEnvironment env;
    env.insert("DISPLAY", ":99");
    env.insert(QString::fromLatin1(name), "explicit");
    EXPECT_FALSE(preferRasterScene(u"xcb", env, devices)) << name;
    EXPECT_FALSE(preferRasterScene(u"wayland", env, devices)) << name;
  }
}

}  // namespace
