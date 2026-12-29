"""On macOS, get a bounded backtrace for one crashing test from the retry."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import xml.etree.ElementTree as ET


def diagnose(report: Path) -> None:
    if not report.is_file():
        return
    crashes = {
        case.get("name")
        for case in ET.parse(report).iter("testcase")
        if any(failure.get("message") in {"SEGFAULT", "ILLEGAL", "INTERRUPT", "NUMERICAL", "OTHER_FAULT"}
               for failure in case.findall("failure"))
    }
    if not crashes:
        return
    # The first word alone would run every QML suite. Keep -input, the test
    # profile, the offscreen backend and the original working directory.
    manifest = subprocess.check_output(
        ["ctest", "--test-dir", str(report.parent), "--show-only=json-v1"], timeout=15
    )
    for test in json.loads(manifest)["tests"]:
        if test["name"] not in crashes or not test.get("command"):
            continue
        props = {p["name"]: p["value"] for p in test.get("properties", [])}
        env = os.environ.copy()
        for value in props.get("ENVIRONMENT", []):
            key, _, content = value.partition("=")
            env[key] = content
        print("::group::lldb backtrace: " + test["name"], flush=True)
        with subprocess.Popen(
            ["lldb", "--batch", "-o", "run", "-k", "thread backtrace all", "-k", "quit", "--", *test["command"]],
            cwd=props.get("WORKING_DIRECTORY", report.parent), env=env, start_new_session=True,
        ) as process:
            try:
                process.wait(timeout=90)
            except subprocess.TimeoutExpired:
                print("Backtrace timed out after 90 seconds", flush=True)
                os.killpg(process.pid, signal.SIGKILL)
        print("::endgroup::", flush=True)
        break


if __name__ == "__main__":
    diagnose(Path(sys.argv[1]))
