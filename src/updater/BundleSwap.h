#pragma once

#include <filesystem>
#include <string>
#include <system_error>

// The file work of heap-updater (APP-125), kept free of Qt and Win32 so it
// links into the tests on every platform. heap-updater itself is Windows-only:
// there a running heap.exe and its DLLs cannot be overwritten, so the swap
// waits for heap to quit and happens in a separate process.
namespace heap::updater {

// Allow the same transaction to be exercised with a failed copy and a
// denied restore regardless of the host filesystem or user's privileges.
struct SwapOperations {
  using Transfer = void (*)(const std::filesystem::path&, const std::filesystem::path&, std::error_code&);
  Transfer copy = [](const std::filesystem::path& from, const std::filesystem::path& to, std::error_code& ec) {
    std::filesystem::copy(from, to, std::filesystem::copy_options::recursive | std::filesystem::copy_options::overwrite_existing, ec);
  };
  Transfer restore = [](const std::filesystem::path& from, const std::filesystem::path& to, std::error_code& ec) {
    std::filesystem::rename(from, to, ec);
  };
};

// Put every top-level entry of `staging` (an unpacked portable zip) into
// `target`. An entry already there is first moved aside into
// `target/.heap-update-old`; if anything fails midway, what was copied is
// removed and what was moved aside is put back, so `target` is the old
// version again. Entries of `target` the new version does not ship (the
// user's own files, a --data-dir inside the folder) are not touched.
// On success the moved-aside copy is deleted. Returns false and fills `error`
// on failure. If a rollback fails, never discard the remaining originals.
bool swapBundle(const std::filesystem::path& staging,
                const std::filesystem::path& target,
                std::string& error,
                const SwapOperations& ops = {});

}  // namespace heap::updater
