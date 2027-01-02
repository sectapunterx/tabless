#include "updater/BundleSwap.h"
#include "updater/InstallNotice.h"

#include <system_error>
#include <vector>

namespace fs = std::filesystem;

namespace heap::updater {

namespace {

constexpr auto kBackupDir = ".heap-update-old";
constexpr auto kRestoreMarker = ".restore-required";

struct Placed {
  fs::path dst;
  bool movedAside = false;  // an older copy sits in the backup folder
};

bool rollBack(const std::vector<Placed>& placed, const fs::path& backup, const SwapOperations& ops) {
  bool restored = true;
  for(auto it = placed.rbegin(); it != placed.rend(); ++it) {
    std::error_code ec;
    // The failed copy can leave a partial entry. Never overwrite a file
    // we could not clean up, and still try the other originals.
    fs::remove_all(it->dst, ec);
    if(!ec && it->movedAside) {
      ops.restore(backup / it->dst.filename(), it->dst, ec);
    }
    if(ec) {
      restored = false;
    }
  }
  return restored;
}

}  // namespace

bool swapBundle(const fs::path& staging, const fs::path& target, std::string& error, const SwapOperations& ops) {
  std::error_code ec;
  if(!fs::is_directory(staging, ec) || fs::is_empty(staging, ec)) {
    error = notice::unpackFailed;
    return false;
  }
  if(!fs::is_directory(target, ec)) {
    error = notice::targetMissing;
    return false;
  }
  const fs::path backup = target / kBackupDir;
  const auto pending = backup / kRestoreMarker;
  if(fs::exists(pending, ec) || ec) {
    error = notice::restoreFailed;
    return false;
  }
  fs::remove_all(backup, ec);
  if(ec || !fs::create_directories(pending, ec)) {
    error = notice::backupFailed;
    return false;
  }

  std::vector<Placed> placed;
  const auto abortSwap = [&](const char* reason) {
    if(!rollBack(placed, backup, ops)) {
      // The next updater must not treat a needed backup as stale.
      error = notice::restoreFailed;
    } else {
      fs::remove_all(backup, ec);
      error = reason;
    }
    return false;
  };
  for(fs::directory_iterator it(staging, ec), end; !ec && it != end; it.increment(ec)) {
    const auto& entry = *it;
    const fs::path name = entry.path().filename();
    if(name == kBackupDir) {
      continue;
    }
    Placed p;
    p.dst = target / name;
    const bool present = fs::exists(p.dst, ec);
    if(ec) {
      return abortSwap(notice::moveFailed);
    }
    if(present) {
      fs::rename(p.dst, backup / name, ec);
      if(ec) {
        return abortSwap(notice::moveFailed);
      }
      p.movedAside = true;
    }
    placed.push_back(p);
    ops.copy(entry.path(), p.dst, ec);
    if(ec) {
      return abortSwap(notice::copyFailed);
    }
  }
  if(ec) {
    return abortSwap(notice::unpackFailed);
  }
  fs::remove(pending, ec);
  fs::remove_all(backup, ec);  // best effort: a leftover is cleared next time
  return true;
}

}  // namespace heap::updater
