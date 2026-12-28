# For aqt builds QtKeychain is not part of the SDK. Build a static copy
# against that exact SDK outside the application build. Ordinary offline
# builds never invoke this script or download anything.
cmake_minimum_required(VERSION 3.21)
if(NOT KEYCHAIN_BUILD_ROOT)
    set(KEYCHAIN_BUILD_ROOT "$ENV{RUNNER_TEMP}")
endif()
if(NOT IS_ABSOLUTE "${KEYCHAIN_BUILD_ROOT}")
    message(FATAL_ERROR "Specify an absolute KEYCHAIN_BUILD_ROOT or RUNNER_TEMP")
endif()
set(version 0.18.0)
set(sha256 837af59f2b950760a73eff81ccae817f7d3051183b447438dc610bb984a41691)
set(dir "${KEYCHAIN_BUILD_ROOT}/tabless-keychain")
set(archive "${dir}/qtkeychain-${version}.tar.gz")
file(MAKE_DIRECTORY "${dir}")
file(DOWNLOAD
    "https://codeload.github.com/frankosterfeld/qtkeychain/tar.gz/refs/tags/${version}"
    "${archive}" EXPECTED_HASH "SHA256=${sha256}" TLS_VERIFY ON TIMEOUT 120)
file(ARCHIVE_EXTRACT INPUT "${archive}" DESTINATION "${dir}")
if(CMAKE_HOST_APPLE)
    set(platform -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0)
elseif(CMAKE_HOST_WIN32)
    set(platform -DUSE_CREDENTIAL_STORE=ON)
else()
    set(platform -DLIBSECRET_SUPPORT=ON)
endif()
execute_process(COMMAND "${CMAKE_COMMAND}"
    -S "${dir}/qtkeychain-${version}" -B "${dir}/build" -G Ninja
    -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=${dir}/sdk" -DCMAKE_INSTALL_LIBDIR=lib
    -DBUILD_WITH_QT5=OFF -DBUILD_SHARED_LIBS=OFF -DBUILD_TRANSLATIONS=OFF
    -DBUILD_TEST_APPLICATION=OFF -DBUILD_QTQUICK_DEMO=OFF ${platform}
    COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND "${CMAKE_COMMAND}" --build "${dir}/build" --parallel 2 --target install
    COMMAND_ERROR_IS_FATAL ANY)
if(NOT EXISTS "${dir}/sdk/lib/cmake/Qt6Keychain/Qt6KeychainConfig.cmake")
    message(FATAL_ERROR "Missing installed Qt6Keychain configuration")
endif()
