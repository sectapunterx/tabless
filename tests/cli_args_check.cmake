# Runs the real heap binary with command lines it must refuse, and checks the
# refusal: exit 1 (usage) and a message on stderr, before any window or profile
# is opened (PLAT-1, audit 2026-09-30). Then the command-line verbs (APP-173)
# against a scratch data dir: help, an empty list, add, list --json, now.
# Invoked by ctest as
#   cmake -DHEAP_EXE=<path> -DWORK_DIR=<dir> -P cli_args_check.cmake
#
# HEAP_DATA_DIR points at a scratch folder, so a build that regressed and
# started the GUI touches nothing real; the timeout then fails the check.

if (NOT EXISTS "${HEAP_EXE}")
    # The sanitizer job builds the test executables only, not the app.
    message("SKIPPED: ${HEAP_EXE} not built")
    return()
endif ()

file(REMOVE_RECURSE "${WORK_DIR}")
file(MAKE_DIRECTORY "${WORK_DIR}")
set(ENV{HEAP_DATA_DIR} "${WORK_DIR}")
set(ENV{QT_QPA_PLATFORM} "offscreen")

function(expect_ok)
    execute_process(COMMAND "${HEAP_EXE}" ${ARGN}
            RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err TIMEOUT 30)
    if (NOT rc STREQUAL "0")
        message(FATAL_ERROR "heap ${ARGN}: expected exit 0, got '${rc}'\nstdout: ${out}\nstderr: ${err}")
    endif ()
endfunction()

# Runs heap, expects exit `code` and `needle` in stdout.
function(expect_out code needle)
    execute_process(COMMAND "${HEAP_EXE}" ${ARGN}
            RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err TIMEOUT 30)
    if (NOT rc STREQUAL "${code}")
        message(FATAL_ERROR "heap ${ARGN}: expected exit ${code}, got '${rc}'\nstdout: ${out}\nstderr: ${err}")
    endif ()
    string(FIND "${out}" "${needle}" at)
    if (at LESS 0)
        message(FATAL_ERROR "heap ${ARGN}: stdout lacks '${needle}'\nstdout: ${out}\nstderr: ${err}")
    endif ()
endfunction()

function(expect_refused needle)
    execute_process(COMMAND "${HEAP_EXE}" ${ARGN}
            RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err TIMEOUT 30)
    if (NOT rc STREQUAL "1")
        message(FATAL_ERROR "heap ${ARGN}: expected exit 1, got '${rc}'\nstderr: ${err}")
    endif ()
    if (err MATCHES "private-argument-probe" OR out MATCHES "private-argument-probe")
        message(FATAL_ERROR "Diagnostics echoed a private path, option or notification")
    endif ()
    string(FIND "${err}" "${needle}" at)
    if (at LESS 0)
        message(FATAL_ERROR "heap ${ARGN}: stderr lacks '${needle}'\nstderr: ${err}")
    endif ()
endfunction()

# The binary starts at all; without this a missing DLL would look like a pass.
expect_ok(--version)
# APP-161: the opt-in timing flag is a known option.
expect_ok(--perf-log --version)

expect_refused("unknown command" private-argument-probe)
expect_refused("unknown command" board)
expect_refused("unexpected argument (see tabless help)" --view board extra)
expect_refused("unexpected argument (see tabless help)" --data-dir "${WORK_DIR}" C:/tmp/private-argument-probe)
# APP-171: --capture is an option heap knows (bound to a desktop shortcut).
expect_refused("unexpected argument (see tabless help)" --capture extra)
# --minimized (APP-154, the login entry) is a known flag: the refusal is about
# the stray argument, not an unknown option.
expect_refused("unexpected argument (see tabless help)" --minimized extra)
# APP-155: a notification click's heap://notify URI is the one positional
# argument heap takes; any other heap:// is still refused...
expect_refused("unexpected argument (see tabless help)" heap://other)
expect_refused("unexpected argument (see tabless help)" "heap://notify?id=private-argument-probe%3Ab" extra)
# ...and a click naming a folder with no heap running there exits quietly,
# without starting one or writing anything into it.
expect_ok("heap://notify?id=deadline%3AT-1&action=open&dir=${WORK_DIR}/clicked")
if (EXISTS "${WORK_DIR}/clicked")
    message(FATAL_ERROR "a notification click created the folder its URI named")
endif ()
# REL-2: unknown options were already refused.
expect_refused("invalid command-line option (see tabless help)" --private-argument-probe)
expect_refused("unknown view (valid:" --view private-argument-probe)
# A verb's own mistakes are usage errors too, and touch nothing.
expect_refused("add needs the text" add)
expect_refused("unknown option" list --stauts done)
expect_refused("unknown option" list --private-argument-probe)
expect_refused("unexpected argument" today "https://private-argument-probe.invalid")
expect_refused("is not an estimate" est TASK-1 private-argument-probe@example.invalid)
expect_refused("--status is not an option of 'now'" now --status done)

file(GLOB leftovers "${WORK_DIR}/*")
if (leftovers)
    message(FATAL_ERROR "a refused command line still wrote: ${leftovers}")
endif ()

# ── The verbs (APP-173), on an empty data dir ──
expect_out(0 "tabless <command> [options]" --help)
expect_out(0 "now [--json]" help)
expect_out(0 "[]" list --data-dir "${WORK_DIR}" --json)
# Nothing current: silent and successful, as a shell prompt needs.
execute_process(COMMAND "${HEAP_EXE}" now --data-dir "${WORK_DIR}"
        RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err TIMEOUT 30)
if (NOT rc STREQUAL "0" OR NOT out STREQUAL "")
    message(FATAL_ERROR "heap now with nothing current: rc '${rc}', stdout '${out}', stderr '${err}'")
endif ()
# The answers speak the app's language (APP-254); a fresh data dir takes the
# system's, so only the language-neutral part is checked.
expect_out(0 "TASK-1: write the cli check" add "write the cli check p1" --data-dir "${WORK_DIR}")
expect_out(0 "\"priority\": \"P1\"" list --data-dir "${WORK_DIR}" --json)
# APP-254: plan from the terminal.
expect_out(0 "TASK-1:" sched TASK-1 2026-10-12 --data-dir "${WORK_DIR}")
expect_out(0 "\"estimateMinutes\": 90" est TASK-1 1h30m --json --data-dir "${WORK_DIR}")
expect_out(0 "TASK-1:" due TASK-1 2020-01-06 --data-dir "${WORK_DIR}")
expect_out(0 "\"overdue\": true" today --json --data-dir "${WORK_DIR}")
expect_refused("is not an estimate" est TASK-1 soon --data-dir "${WORK_DIR}")
expect_out(0 "TASK-1" done TASK-1 --data-dir "${WORK_DIR}")
expect_out(2 "" done NOPE-1 --data-dir "${WORK_DIR}")
file(WRITE "${WORK_DIR}/input.log" "INFO start\nERROR pipeline-test\n")
execute_process(COMMAND "${HEAP_EXE}" note --stdin --title my_app --json --data-dir "${WORK_DIR}"
        INPUT_FILE "${WORK_DIR}/input.log"
        RESULT_VARIABLE rc OUTPUT_VARIABLE out ERROR_VARIABLE err TIMEOUT 30)
if (NOT rc STREQUAL "0" OR NOT out MATCHES "noteId" OR NOT out MATCHES "my_app" OR out MATCHES "pipeline-test")
    message(FATAL_ERROR "terminal log: rc '${rc}', stdout '${out}', stderr '${err}'")
endif ()
file(READ "${WORK_DIR}/state.json" saved)
if (NOT saved MATCHES "ERROR pipeline-test" OR NOT saved MATCHES "attachments/")
    message(FATAL_ERROR "terminal log did not reach state.json")
endif ()
file(GLOB spools "${WORK_DIR}/.stdin-*")
if (spools)
    message(FATAL_ERROR "terminal log left temporary files")
endif ()
message("cli args: OK")
