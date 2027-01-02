#pragma once

#include <QDir>
#include <QProcessEnvironment>
#include <QStringView>

namespace heap::platform {

// Local Linux desktops without a graphics device can otherwise pay for an
// OpenGL driver and a shader compiler just to paint the scene on the CPU.
// Leave remote displays, explicit setups and possible accelerators to Qt.
// Do not create a GL context to make this decision: that loads the driver.
inline bool preferRasterScene(QStringView platform, const QProcessEnvironment& environment, const QDir& devices) {
  if(platform == u"xcb") {
    const auto display = environment.value(QStringLiteral("DISPLAY"));
    if(!display.startsWith(QChar(':')) && !display.startsWith(QLatin1String("unix:"))) {
      return false;
    }
  } else if(platform != u"wayland" && platform != u"wayland-egl") {
    return false;
  }
  for(const char* key : {"QT_QUICK_BACKEND",
                         "QMLSCENE_DEVICE",
                         "QSG_RHI_BACKEND",
                         "QT_OPENGL",
                         "QT_XCB_GL_INTEGRATION",
                         "LIBGL_ALWAYS_INDIRECT",
                         "LIBGL_ALWAYS_SOFTWARE",
                         "GALLIUM_DRIVER",
                         "MESA_LOADER_DRIVER_OVERRIDE",
                         "__GLX_VENDOR_LIBRARY_NAME",
                         "DRI_PRIME",
                         "VGL_DISPLAY"}) {
    if(environment.contains(QString::fromLatin1(key))) {
      return false;
    }
  }
  // An empty DRM directory can also belong to a partially initialized
  // graphics stack. Be conservative and keep the system default there.
  if(!devices.exists() || !devices.isReadable()) {
    return false;
  }
  for(const auto& name : {QStringLiteral("dri"),
                          QStringLiteral("dxg"),
                          QStringLiteral("nvidiactl"),
                          QStringLiteral("nvidia0"),
                          QStringLiteral("mali0"),
                          QStringLiteral("mali"),
                          QStringLiteral("galcore")}) {
    if(devices.exists(name)) {
      return false;
    }
  }
  return true;
}

}  // namespace heap::platform
