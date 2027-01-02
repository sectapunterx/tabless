# Building Tabless from source

To install a release, see [desktop packages](DISTRIBUTION.md#stable-packages).
To build 0.14.5, start at the repository root with CMake 3.21 or newer,
Ninja, a C and C++20 toolchain, zlib development files and Qt 6.9 or newer.

The app uses Qt Core, Gui, Widgets, QML, Quick, Quick Controls 2, Network
and **NetworkAuth**. Include SVG for image support. Linux also requires
Qt D-Bus. The tests use Qt Test and Quick Test. CMake can find some older
Qt installations, but a successful configure with Qt 6.4 can still leave
the UI unable to start.

| Platform | SDK used in CI and for packaging |
| --- | --- |
| Linux x86_64 | Qt 6.9.3 with `qtnetworkauth` on Ubuntu 24.04 |
| macOS arm64 | Qt 6.9.3 with `qtnetworkauth` on `macos-26`, targeting macOS 12.0 |
| Windows x64 | MSYS2 UCRT64's current Qt 6 packages |

On Qt versions before 6.10.2, Tabless embeds QML bytecode without native
bindings. This avoids a hang when Qt collects nested data during a profile
switch. Newer SDKs also compile bindings to C++. The developer option
`HEAP_FAST_QML` skips cache generation altogether.

## Linux

On Arch Linux, install the development packages for the system Qt.

```sh
sudo pacman -S --needed base-devel cmake ninja git zlib qt6-base \
  qt6-declarative qt6-svg qt6-networkauth qtkeychain-qt6
```

On Ubuntu 24.04, use the Qt 6.9.3 desktop SDK with NetworkAuth to match CI.
The following commands install the system dependencies and use
[aqtinstall](https://github.com/miurahr/aqtinstall) to fetch that SDK.

```sh
sudo apt-get update
sudo apt-get install -y cmake ninja-build g++ git zlib1g-dev python3-venv \
  libsecret-1-dev pkg-config libgl1-mesa-dev libegl1-mesa-dev \
  libxkbcommon-dev libxkbcommon-x11-0 libfontconfig1-dev libfreetype-dev \
  libdbus-1-dev libxcb1-dev libxcb-cursor0 libxcb-icccm4 libxcb-image0 \
  libxcb-keysyms1 libxcb-randr0 libxcb-render-util0 libxcb-shape0 \
  libxcb-xinerama0 libxcb-xkb1
python3 -m venv "$HOME/.venvs/tabless-qt"
"$HOME/.venvs/tabless-qt/bin/python" -m pip install aqtinstall
"$HOME/.venvs/tabless-qt/bin/aqt" install-qt linux desktop 6.9.3 linux_gcc_64 \
  -m qtnetworkauth -O "$HOME/Qt"
export CMAKE_PREFIX_PATH="$HOME/Qt/6.9.3/gcc_64"
```

Continue with [credential storage](#credential-storage) in the same shell.

## macOS

Install the Xcode command line tools for C, C++ and Objective-C++, plus
CMake and Ninja. Choose the Qt 6.9.3 macOS desktop kit with NetworkAuth
to match CI. Qt 6.9.1 still links the AGL framework removed from the
macOS 26 SDK. Adjust the Qt directory if you installed it elsewhere.

```sh
export CMAKE_PREFIX_PATH="$HOME/Qt/6.9.3/macos"
export MACOSX_DEPLOYMENT_TARGET=12.0
```

Continue with [credential storage](#credential-storage) in the same shell.

## Windows with MSYS2 UCRT64

Install [MSYS2](https://www.msys2.org/) and open **MSYS2 UCRT64**.
Run `pacman -Syu` and reopen the same shell if prompted. Install the
matching compiler, Qt and build tools.

```sh
pacman -S --needed git \
  mingw-w64-ucrt-x86_64-toolchain \
  mingw-w64-ucrt-x86_64-cmake \
  mingw-w64-ucrt-x86_64-ninja \
  mingw-w64-ucrt-x86_64-zlib \
  mingw-w64-ucrt-x86_64-qt6-base \
  mingw-w64-ucrt-x86_64-qt6-declarative \
  mingw-w64-ucrt-x86_64-qt6-svg \
  mingw-w64-ucrt-x86_64-qt6-tools \
  mingw-w64-ucrt-x86_64-qt6-networkauth \
  mingw-w64-ucrt-x86_64-qtkeychain
```

Use the UCRT64 shell for [building and running](#build-and-run) so the Qt
DLLs are on `PATH`. For MSYS2 installed outside `C:\msys64`, pass
`-DMSYS_ROOT="$(cygpath -m /)"` when configuring the portable target.

In CLion, select a MinGW toolchain with `C:\msys64\ucrt64` as its toolset
and add `-DCMAKE_PREFIX_PATH=C:/msys64/ucrt64` to the CMake options.
The `heap` run configuration builds `tabless.exe`.

## Credential storage

Release packages require QtKeychain. The build below uses
`-DHEAP_REQUIRE_KEYCHAIN=ON` to catch a missing backend at configure time.
With a matching QtKeychain package already installed, go directly to
[Build and run](#build-and-run).

For a standalone Qt SDK, the [helper](../cmake/BuildQtKeychain.cmake)
downloads the QtKeychain 0.18.0 source archive, verifies its SHA-256 and
builds a static copy against the selected Qt. Set `CMAKE_PREFIX_PATH` first.
On Linux, this step requires libsecret development files and pkg-config.

```sh
cmake -DKEYCHAIN_BUILD_ROOT="$PWD/build/deps" -P cmake/BuildQtKeychain.cmake
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DHEAP_BUILD_TESTS=OFF -DHEAP_REQUIRE_KEYCHAIN=ON \
  -DQt6Keychain_DIR="$PWD/build/deps/tabless-keychain/sdk/lib/cmake/Qt6Keychain"
```

For an offline build, skip the download helper and set `Qt6Keychain_DIR`
to an existing directory containing `Qt6KeychainConfig.cmake`. A local
developer can configure with `-DHEAP_REQUIRE_KEYCHAIN=OFF` to allow a
missing backend. Without QtKeychain, new sign-ins last only for the session.
Tests and [redirected data folders](DATA.md#using-a-different-directory)
also use session-only credentials.

## Build and run

If you already configured `build` above, start at the second command.
The app-only configuration avoids fetching test dependencies.

```sh
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DHEAP_BUILD_TESTS=OFF -DHEAP_REQUIRE_KEYCHAIN=ON
cmake --build build --parallel 2 --target heap
```

Run the command for your platform. These examples disable the automatic
update check and use a disposable profile inside the build directory.
Keep real work outside that directory.

| Platform | Launch from the repository root |
| --- | --- |
| Linux | `./build/tabless --data-dir ./build/dev-data --no-update-check` |
| macOS | `./build/Tabless.app/Contents/MacOS/Tabless --data-dir ./build/dev-data --no-update-check` |
| Windows UCRT64 | `./build/tabless.exe --data-dir ./build/dev-data --no-update-check` |

For a startup check, add `--smoke`. Tabless loads the UI against a temporary
profile, exits and keeps the log under `build/dev-data/logs/smoke.log`.
For CLI commands on Windows use `./build/tabless-cli.exe` with the same
`--data-dir`. To run outside MSYS2, build the complete portable folder with
`cmake --build build --parallel 2 --target portable`. This recreates
`build/tabless-portable`, so keep local work outside that folder.

## Measure Windows startup

Use PowerShell 7.4 or newer from the repository root. Build the Windows
portable package first. The benchmark uses the offscreen platform plugin
from the same Qt installation as the app. Pass your MSYS2 path if it differs.

```powershell
./tools/measure-startup.ps1 -Exe ./build/tabless-portable/tabless.exe `
    -QtPlatforms C:/msys64/ucrt64/share/qt6/plugins/platforms
```

The script creates a temporary profile with 1,000 local tasks, 250 dependency
links and no accounts. It starts the board five times. Each run must load the
expected number of tasks and pass the smoke check. The Windows CI job runs
the same script and writes both medians to its job summary.

- **First frame** measures from the start of `main()` to the first frame Qt
  renders offscreen in software at 100% scale. It excludes process creation,
  loading the executable and displaying a window on a physical monitor.
  Windows CI also checks the portable app separately with its normal Qt
  platform plugin. The benchmark leaves the package unchanged.
- **Peak working set** samples the Windows process peak every 100 ms through
  the smoke check, including the brief pause after opening. This is a startup
  measurement. Idle memory and the private working set are different metrics.

The OS can reuse cached files across launches. Compare runs on the same
machine with the same Qt build, display scale and graphics backend. Smoke
mode skips the updater and global shortcuts. It does not time an external sync.

## Tests

Tests are enabled by default unless you opted out above. The first test
configuration fetches GoogleTest v1.15.2 through Git. Offline, add
`-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST=/path/to/googletest` pointing to
a local source tree at that version.

```sh
cmake -S . -B build -DHEAP_BUILD_TESTS=ON
cmake --build build --parallel 2 --target heap heap_all_tests
ctest --test-dir build/tests --parallel 2 --output-on-failure
```

See [Contributing](../CONTRIBUTING.md) for individual checks and
[Packaging](PACKAGING.md) for the release jobs and smoke tests.
