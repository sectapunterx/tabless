// heap-updater (APP-125): puts a downloaded, already checksum-verified update
// in place once heap has quit, then starts heap again. Windows only: a running
// exe and its DLLs cannot be overwritten there, so the swap has to happen
// after heap exits, from a process that does not live in the folder it
// replaces (heap copies this exe to the temp folder before starting it).
//
//   heap-updater --pid <heap's pid> --mode setup|portable --package <file>
//                --target <install folder> --exe <heap.exe> --result <file>
//                --sha256 <hex>
//
// The package is opened at once with no sharing for writing or deleting and
// kept open until the install is over: nothing can change or replace it in
// between. Its SHA-256 is read through that handle and must be the one heap
// checked against SHA256SUMS — heap's check and this run are minutes apart,
// and a per-machine setup runs elevated after the UAC prompt.
//
// DLLs come from System32 only: this exe runs from a folder of the user's,
// where a planted version.dll or the like would otherwise be loaded into a
// process that then asks for elevation.
//
// setup:    run the new Inno Setup installer silently, in the same mode (all
//           users / only me) as the install it replaces. It upgrades in place
//           (same AppId) and asks for elevation itself when per-machine.
// portable: unpack the zip with Windows' own tar.exe, then swapBundle().
//
// The outcome goes to --result ("ok" or "error\n<why>"); heap reads it on its
// next start and tells the user. heap is started again either way, so a failed
// update leaves the old version running rather than nothing.
//
// No Qt here: the exe has to run on its own from the temp folder.

#include "updater/BundleSwap.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <filesystem>
#include <fstream>
#include <map>
#include <string>

#include <windows.h>

// shellapi.h needs windows.h first.
#include <cwctype>
#include <vector>

#include <bcrypt.h>
#include <shellapi.h>

namespace fs = std::filesystem;

namespace {

constexpr DWORD kWaitForHeapMs = 2 * 60 * 1000;

std::string lastError(const char* what) {
  return std::string(what) + " (Windows error " + std::to_string(GetLastError()) + ")";
}

void writeResult(const fs::path& file, const std::string& error) {
  if(file.empty()) {
    return;
  }
  std::ofstream out(file, std::ios::binary | std::ios::trunc);
  out << (error.empty() ? std::string("ok\n") : "error\n" + error + "\n");
}

void waitForExit(DWORD pid) {
  HANDLE h = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if(h == nullptr) {
    return;  // already gone
  }
  WaitForSingleObject(h, kWaitForHeapMs);
  CloseHandle(h);
}

// Run a program and wait for it. ShellExecuteEx rather than CreateProcess so a
// per-machine installer can raise the UAC prompt.
bool runAndWait(const std::wstring& file, const std::wstring& params, bool hidden, DWORD& exitCode, std::string& error) {
  SHELLEXECUTEINFOW info{};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
  info.lpFile = file.c_str();
  info.lpParameters = params.c_str();
  info.nShow = hidden ? SW_HIDE : SW_SHOWNORMAL;
  if(!ShellExecuteExW(&info) || info.hProcess == nullptr) {
    error = GetLastError() == ERROR_CANCELLED ? std::string("the administrator prompt was declined")
                                              : lastError("could not start the installer");
    return false;
  }
  WaitForSingleObject(info.hProcess, INFINITE);
  GetExitCodeProcess(info.hProcess, &exitCode);
  CloseHandle(info.hProcess);
  return true;
}

// The package, open for reading only, with no one else allowed to write,
// rename or delete it while the handle lives.
HANDLE lockPackage(const fs::path& package) {
  return CreateFileW(package.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
}

// SHA-256 of what `file` holds, lower-case hex; empty on failure. bcrypt.dll
// is loaded here, from System32, rather than imported: an import would be
// looked for next to this exe before SetDefaultDllDirectories could run.
std::wstring sha256Of(HANDLE file) {
  HMODULE lib = LoadLibraryExW(L"bcrypt.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if(lib == nullptr) {
    return {};
  }
  using OpenFn = NTSTATUS(WINAPI*)(BCRYPT_ALG_HANDLE*, LPCWSTR, LPCWSTR, ULONG);
  using CloseAlgFn = NTSTATUS(WINAPI*)(BCRYPT_ALG_HANDLE, ULONG);
  using HashFn = NTSTATUS(WINAPI*)(BCRYPT_ALG_HANDLE, BCRYPT_HASH_HANDLE*, PUCHAR, ULONG, PUCHAR, ULONG, ULONG);
  using DataFn = NTSTATUS(WINAPI*)(BCRYPT_HASH_HANDLE, PUCHAR, ULONG, ULONG);
  using FinishFn = NTSTATUS(WINAPI*)(BCRYPT_HASH_HANDLE, PUCHAR, ULONG, ULONG);
  using DestroyFn = NTSTATUS(WINAPI*)(BCRYPT_HASH_HANDLE);
  const auto open = reinterpret_cast<OpenFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptOpenAlgorithmProvider")));
  const auto closeAlg = reinterpret_cast<CloseAlgFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptCloseAlgorithmProvider")));
  const auto create = reinterpret_cast<HashFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptCreateHash")));
  const auto hashData = reinterpret_cast<DataFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptHashData")));
  const auto finish = reinterpret_cast<FinishFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptFinishHash")));
  const auto destroy = reinterpret_cast<DestroyFn>(reinterpret_cast<void*>(GetProcAddress(lib, "BCryptDestroyHash")));
  std::wstring out;
  BCRYPT_ALG_HANDLE alg = nullptr;
  BCRYPT_HASH_HANDLE hash = nullptr;
  if(open && closeAlg && create && hashData && finish && destroy && open(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) >= 0) {
    if(create(alg, &hash, nullptr, 0, nullptr, 0, 0) >= 0) {
      std::vector<UCHAR> buf(1 << 20);
      LARGE_INTEGER zero{};
      bool ok = SetFilePointerEx(file, zero, nullptr, FILE_BEGIN) != 0;
      DWORD got = 0;
      while(ok) {
        if(!ReadFile(file, buf.data(), static_cast<DWORD>(buf.size()), &got, nullptr)) {
          ok = false;
          break;
        }
        if(got == 0) {
          break;
        }
        ok = hashData(hash, buf.data(), got, 0) >= 0;
      }
      UCHAR digest[32] = {};
      if(ok && finish(hash, digest, sizeof(digest), 0) >= 0) {
        static const wchar_t* hex = L"0123456789abcdef";
        for(UCHAR b : digest) {
          out += hex[b >> 4];
          out += hex[b & 0xF];
        }
      }
      destroy(hash);
    }
    closeAlg(alg, 0);
  }
  FreeLibrary(lib);
  return out;
}

std::wstring lowered(std::wstring s) {
  for(wchar_t& c : s) {
    c = static_cast<wchar_t>(std::towlower(c));
  }
  return s;
}

std::wstring quoted(const fs::path& p) {
  return L"\"" + p.wstring() + L"\"";
}

// The installer can install for all users or only for the current one; an
// update has to stay in the mode the install it replaces used, or a per-user
// copy would be "upgraded" by a second install in Program Files. Inno Setup
// keeps a per-user install's uninstall entry under HKCU.
bool installedForCurrentUserOnly() {
  const wchar_t* key =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\"
      L"{6F4C9E2A-3B7D-4E1F-9A6C-0D2B1E8F5A44}_is1";
  HKEY h = nullptr;
  if(RegOpenKeyExW(HKEY_CURRENT_USER, key, 0, KEY_READ, &h) != ERROR_SUCCESS) {
    return false;
  }
  RegCloseKey(h);
  return true;
}

std::string installSetup(const fs::path& package) {
  DWORD code = 0;
  std::string error;
  const std::wstring scope = installedForCurrentUserOnly() ? L" /CURRENTUSER" : L" /ALLUSERS";
  if(!runAndWait(package.wstring(), L"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-" + scope, false, code, error)) {
    return error;
  }
  return code == 0 ? std::string() : "the installer exited with code " + std::to_string(code);
}

std::string installPortable(const fs::path& package, const fs::path& target) {
  const fs::path staging = package.parent_path() / L"staging";
  std::error_code ec;
  fs::remove_all(staging, ec);
  fs::create_directories(staging, ec);
  if(ec) {
    return "cannot create " + staging.string() + ": " + ec.message();
  }
  wchar_t sysDir[MAX_PATH] = {};
  GetSystemDirectoryW(sysDir, MAX_PATH);
  const fs::path tar = fs::path(sysDir) / L"tar.exe";
  DWORD code = 0;
  std::string error;
  if(!runAndWait(tar.wstring(), L"-xf " + quoted(package) + L" -C " + quoted(staging), true, code, error)) {
    return "could not start tar.exe to unpack the update";
  }
  if(code != 0) {
    return "tar.exe could not unpack the update (code " + std::to_string(code) + ")";
  }
  if(!heap::updater::swapBundle(staging, target, error)) {
    fs::remove_all(staging, ec);
    return error;
  }
  fs::remove_all(staging, ec);
  return {};
}

void relaunch(const fs::path& exe, const fs::path& dir) {
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::wstring cmd = quoted(exe);
  if(CreateProcessW(exe.c_str(), cmd.data(), nullptr, nullptr, FALSE, 0, nullptr, dir.c_str(), &si, &pi)) {
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
  }
}

}  // namespace

int WINAPI wWinMain(HINSTANCE /*instance*/, HINSTANCE /*previous*/, PWSTR /*cmdLine*/, int /*show*/) {
  // Before anything loads a DLL by name: System32 only, never this folder.
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  SetDllDirectoryW(L"");
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  std::map<std::wstring, std::wstring> args;
  for(int i = 1; argv != nullptr && i + 1 < argc; i += 2) {
    args[argv[i]] = argv[i + 1];
  }
  LocalFree(argv);

  const fs::path package = args[L"--package"];
  const fs::path target = args[L"--target"];
  const fs::path exe = args[L"--exe"];
  const fs::path result = args[L"--result"];
  const std::wstring mode = args[L"--mode"];
  const std::wstring expected = lowered(args[L"--sha256"]);
  if(package.empty() || target.empty() || exe.empty() || expected.size() != 64 || (mode != L"setup" && mode != L"portable")) {
    writeResult(result, "heap-updater was started without what it needs");
    return 2;
  }

  // Locked first, then checked: what is checked is what gets installed.
  const HANDLE lock = lockPackage(package);
  if(lock == INVALID_HANDLE_VALUE) {
    writeResult(result, lastError("could not open the downloaded update"));
    relaunch(exe, target);
    return 1;
  }
  if(sha256Of(lock) != expected) {
    CloseHandle(lock);
    writeResult(result, "the downloaded update changed after it was checked");
    relaunch(exe, target);
    return 1;
  }

  waitForExit(static_cast<DWORD>(std::wcstoul(args[L"--pid"].c_str(), nullptr, 10)));
  const std::string error = mode == L"setup" ? installSetup(package) : installPortable(package, target);
  CloseHandle(lock);
  writeResult(result, error);
  relaunch(exe, target);
  return error.empty() ? 0 : 1;
}
