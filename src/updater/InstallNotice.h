#pragma once

#include <initializer_list>
#include <string>
#include <string_view>

// Shared by the standalone Windows updater (no Qt) and the application.
// Keep the two-line protocol understood by earlier releases. Only these
// messages may cross the file boundary, never a tool's output or a path.
namespace heap::updater::notice {

inline constexpr auto failed = "The update failed. Check the installed version before retrying.";
inline constexpr auto missingArgs = "The Tabless updater is missing required arguments.";
inline constexpr auto packageMissing = "The downloaded package is missing. Download the update again.";
inline constexpr auto packageChanged = "the downloaded update changed after it was checked";
inline constexpr auto promptDeclined = "the administrator prompt was declined";
inline constexpr auto installerStart = "Could not start the installer. Check permissions and retry.";
inline constexpr auto installerFailed = "The installer failed. Check disk space and permissions before retrying.";
inline constexpr auto stagingFailed = "Could not prepare the update folder. Check free disk space and permissions.";
inline constexpr auto unpackFailed = "Could not unpack the update. Download it again and check disk space.";
inline constexpr auto unpackTool = "Could not start tar.exe to unpack the update.";
inline constexpr auto targetMissing = "The install folder is unavailable. Check that the app has not moved.";
inline constexpr auto backupFailed = "Could not back up the installed version. Check folder permissions.";
inline constexpr auto moveFailed = "Could not move an installed file. Close other copies of Tabless and retry.";
inline constexpr auto copyFailed = "Could not copy the update. Check disk space and folder permissions.";
inline constexpr auto restoreFailed =
    "Automatic recovery failed. In the install folder, restore any remaining originals from .heap-update-old, "
    "then remove that backup folder before retrying.";
inline constexpr auto quitFailed = "The application did not quit. No update was installed.";
inline constexpr auto imageFailed = "Could not mount the disk image. Download the update again.";
inline constexpr auto imageInvalid = "The disk image has no runnable Tabless.app.";
inline constexpr auto changedBefore = "The application changed before installation. Check the installed version.";
inline constexpr auto changedDuring =
    "The application changed during installation. In Finder press Command-Shift-. to show hidden files. "
    "Check .tabless-upgrade-*/Tabless.app next to the installed app.";
inline constexpr auto replaceFailed = "Could not replace the application. The original is unchanged.";
inline constexpr auto launchRestored = "Launch failed or was cancelled. Restored the previous version.";
inline constexpr auto launchUnconfirmed =
    "Could not confirm the launch. Keep both copies. In Finder press Command-Shift-. to show hidden files. "
    "Check .tabless-upgrade-*/Tabless.app next to the installed app.";
inline constexpr auto recoveryFailed =
    "Launch and automatic recovery failed. In Finder press Command-Shift-. to show hidden files. "
    "Check .tabless-upgrade-*/Tabless.app next to the installed app before retrying.";

inline const char* safeReason(std::string_view reason) {
  for(const char* known :
      {missingArgs,  packageMissing, packageChanged, promptDeclined, installerStart, installerFailed,   stagingFailed, unpackFailed,
       unpackTool,   targetMissing,  backupFailed,   moveFailed,     copyFailed,     restoreFailed,     quitFailed,    imageFailed,
       imageInvalid, changedBefore,  changedDuring,  replaceFailed,  launchRestored, launchUnconfirmed, recoveryFailed}) {
    if(reason == known) {
      return known;
    }
  }
  // Old helpers included the install path, and sometimes raw stderr.
  if(reason.starts_with("The application changed during installation.")) {
    return changedDuring;
  }
  if(reason.starts_with("Could not confirm the launch.")) {
    return launchUnconfirmed;
  }
  if(reason.starts_with("Launch failed. Automatic recovery failed.")) {
    return recoveryFailed;
  }
  if(reason.starts_with("Launch failed or was cancelled. Restored the previous version at ")) {
    return launchRestored;
  }
  if(reason.starts_with("cannot move ")) {
    return moveFailed;
  }
  if(reason.starts_with("the install folder is gone: ")) {
    return targetMissing;
  }
  if(reason.starts_with("cannot write to ")) {
    return backupFailed;
  }
  if(reason.starts_with("cannot create ") || reason.starts_with("Cannot prepare the update:")) {
    return stagingFailed;
  }
  if(reason.starts_with("cannot copy ") || reason.starts_with("/usr/bin/ditto")) {
    return copyFailed;
  }
  if(reason.starts_with("/usr/bin/hdiutil")) {
    return imageFailed;
  }
  return failed;
}

inline std::string encode(std::string_view error) {
  return error.empty() ? std::string("ok\n") : std::string("error\n") + safeReason(error) + "\n";
}

}  // namespace heap::updater::notice
