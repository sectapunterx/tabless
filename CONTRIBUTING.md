# Contributing to Tabless

A good change starts with a developer's day. Describe what you were trying
to do, where you lost time or context and how you can tell the change helped.
For a bug, a small example with a fictional issue, note or calendar entry
makes it easier to reproduce. Keep real projects, tokens and personal data out
of issues, screenshots and logs.

## Build and test

Follow [Building Tabless](docs/BUILDING.md) to set up Qt, the system keychain
and a disposable data folder. From the repository root, with the toolchain
configured, build the app and test executables.

```sh
cmake -S . -B build -DHEAP_BUILD_TESTS=ON
cmake --build build --parallel 2 --target heap heap_all_tests
ctest --test-dir build/tests --parallel 2 --output-on-failure
```

The desktop executable is called Tabless. CMake targets and test names retain
the internal `heap` prefix. To run just the task document tests, use
`ctest --test-dir build/tests -R 'heap_qml_tests[.]TaskDocument' --output-on-failure`.
For a UI change, check the [desktop checklist](docs/DESKTOP_QOL.md) and
[design decisions](docs/DESIGN-DECISIONS.md). Try it with the keyboard, in
both languages and at a narrow window size.

## Pull requests and releases

- Target `feature` for ordinary contributions. The [branch rule](.github/workflows/ci.yml)
  accepts a release from `feature` or a maintenance branch named `hotfix/*`
  into `master`. Include the fix in any continuing development line.
- Keep the scope reviewable. Mention the tested platforms and any unverified
  cases. Include a short reproduction or regression test for behavior changes.
- Prepare the version and release notes **before** the release PR is merged.
  Tag the reviewed commit on `master`. [Packaging](docs/PACKAGING.md) explains
  how builds, checks and publication fit together.

## CI

[CI](.github/workflows/ci.yml) selects work based on the changed paths.
Code changes run builds and tests on Windows, Linux and macOS. Regular PRs
run the QML interaction suites on Windows. The full workflow adds the other
platforms' QML suites and a sanitizer build. Check the individual jobs and
the first failing test log when a retry succeeds. Formatting, changed-line
analysis and QML warnings have separate diagnostics.

The [website](site/README.md) and [distribution files](docs/DISTRIBUTION.md)
also have checks. Update the [public examples](site/PROMISES.md) and the
screenshots when a user-facing workflow changes.

### Running the qmllint ratchet locally

Use the same Qt 6.9.3 tools as CI for comparable warnings. For example, on
Windows, in a Python environment with access to the Qt archives, run

```sh
python -m pip install aqtinstall
python -m aqt install-qt windows desktop 6.9.3 win64_msvc2022_64 -O C:/Qt -m qtnetworkauth --archives qtbase qtdeclarative qtsvg
python .github/scripts/qmllint_local.py --build build --qt C:/Qt/6.9.3/msvc2022_64
```

CMake can discover the SDK under `C:/Qt/6.9.3` or `~/Qt/6.9.3`. You can also
set `HEAP_QMLLINT_QT` to the kit directory. Check for `heap_qmllint_qt69`
in `ctest --test-dir build/tests -N`. Without that SDK, local tests can pass
without running the warning check.

### Performance budgets

[The performance tests](tests/test_perf_budget.cpp) measure startup, saving,
search, task filters, date parsing and Markdown rendering. The fixtures
include 10,000 tasks and a 256 KiB note. Run an optimized build without
sanitizers or coverage to enforce the [budgets](tests/PerfBudgets.h).

```sh
ctest --test-dir build/tests -R heap_perf_tests -V
```

Investigate a slower operation before changing a budget. If the scenario
itself changed, take the median of three comparable runs, update the local
measurement and limit together, and include the reason in your PR.

- `tabless --perf-log` or `HEAP_PERF_LOG=1` records startup and Quick Capture
  timings in the application log.
- [Performance diagnostics](docs/DATA.md#performance-diagnostics-and-bug-reports)
  records a short local trace. Add new operations as typed steps in
  [Trace.h](src/diag/Trace.h). Keep strings, IDs, paths and raw errors
  out of every log, including debug output.
- `HEAP_FRAME_LOG=<file>` records late frames and UI thread stalls in a
  new file. Choose an unused filename for each run. See
  [FrameLog.h](src/diag/FrameLog.h) for instrumentation. Use an actual display
  to measure frame presentation. The stall watchdog also works offscreen.

## Where to make a change

| Area | Start here |
| --- | --- |
| App startup and models | [main.cpp](src/main.cpp), [AppController.h](src/AppController.h) and [Models.h](src/Models.h) |
| Views, theme and translations | [qml/](qml/), [brand assets](design/brand-export/README.md) and [keyboard reference](docs/HOTKEYS.md) |
| Personal task fields | [Local layer](docs/adr/0001-task-local-layer.md) and [data guide](docs/DATA.md) |
| Notes and calendar | [Markdown](src/markdown/) and [calendar](src/cal/) |
| Git, sync and trackers | [Git](src/git/), [sync](src/sync/) and [adding a tracker](docs/ADD_A_TRACKER.md) |
| Regression tests | [C++](tests/), [Qt Quick](tests/qml/) and [saved states](tests/fixtures/state/README.md) |
| User documentation | [First-day guide](docs/TUTORIAL.md), [CLI](docs/CLI.md) and [terminology](docs/GLOSSARY.md) |

## Local data and external actions

A disconnected profile must remain useful. Check upgrades against older saved
states. Preserve the user's local plan when imported fields change. Include
attachments and recoverable drafts when testing export, restore and conflicts.

Tracker connections start with read access. A write needs explicit permission
for that operation and confirmation of the destination and change. Test
cancellation, permission denial, failure, retry and the returned state. Use
fixtures or a dedicated test service. Document the behavior in the
[integration guide](docs/INTEGRATIONS.md#confirming-changes-in-a-tracker).

## License

Contributions are released under the [MIT license](LICENSE).
