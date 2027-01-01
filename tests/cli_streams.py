"""Overlapping synthetic streams, a profile switch, interruption and disk recovery."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def exercise(exe, data):
    cli = exe.with_name("tabless-cli.exe") if os.name == "nt" else exe
    environment = dict(os.environ, HEAP_DATA_DIR=str(data), HEAP_DISABLE_GLOBAL_HOTKEYS="1",
                       QT_QPA_PLATFORM="offscreen", DBUS_SESSION_BUS_ADDRESS="disabled:")
    common = ["--json", "--data-dir", str(data)]
    options = dict(cwd=data, env=environment, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def run(*args, expected=0, payload=b""):
        result = subprocess.run([cli, *args, *common], input=payload, timeout=30, **options)
        assert result.returncode == expected, (result.returncode, result.stderr)
        return result

    def state():
        return (data / "state.json").read_text(encoding="utf-8")

    def store(root):
        (data / "state.json").write_text(json.dumps(root), encoding="utf-8")

    def open_feed(name, binary):
        return subprocess.Popen([binary, "note", "--stdin", "--title", name, *common],
                                stdin=subprocess.PIPE, **options)

    def wait_for_spools(count):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if len(list(data.glob(".stdin-*/terminal.log"))) == count:
                return
            time.sleep(0.05)
        raise AssertionError("waiting for private capture files")

    run("add", "synthetic seed")
    # Neither the Windows query shim nor the normal command path may see or
    # change old data while an interrupted reset needs attention.
    before = state()
    with tempfile.TemporaryDirectory(prefix=".tabless-reset-", dir=data) as pending:
        retained = Path(pending) / "state.json"
        retained.write_bytes(b"synthetic retained copy")
        for verb in ("list", "now", "today"):
            refused = run(verb, expected=3)
            assert not refused.stdout and b".tabless-reset-" in refused.stderr
            assert Path(pending).name.encode() not in refused.stderr and data.name.encode() not in refused.stderr
        denied = run("note", "--stdin", expected=3, payload=b"must not be staged")
        assert b".tabless-reset-" in denied.stderr
        assert Path(pending).name.encode() not in denied.stderr and data.name.encode() not in denied.stderr
        assert not list(data.glob(".stdin-*"))
        for option in ("--version", "--help"):
            visible = subprocess.run([cli, option], timeout=15, **options)
            assert visible.returncode == 0 and visible.stdout
        assert state() == before and retained.read_bytes() == b"synthetic retained copy"
    root = json.loads(state())
    owner = root["activeProfileId"]
    root["settings"]["app"] = {"notifications": {"desktopNotif": False}}
    other = copy.deepcopy(root["profiles"][0])
    other.update(id="other", name="Other", tasks=[], notes=[])
    root["profiles"].append(other)
    store(root)
    run("note", "--stdin", expected=3)
    run("note", "--stdin", "--profile", "unknown", expected=2, payload=b"do not store")
    assert not list(data.glob(".stdin-*"))

    # Killing the actual window executable before EOF must not publish
    # partial data. No process holds the state lock during capture.
    before = state()
    with open_feed("interrupted", exe) as process:
        try:
            process.stdin.write(b"INFO running\n")
            process.stdin.flush()
            wait_for_spools(1)
            assert not (data / "tabless.lock").exists()
        finally:
            process.kill()
            process.wait(timeout=10)
    assert state() == before
    for path in data.glob(".stdin-*/terminal.log"):
        path.unlink()
        path.parent.rmdir()

    streams = [
        ("INFO первая 🕒\r\n" + "DEBUG step\n" * 2800 + "ERROR intermittent proxy\n").encode(),
        ("INFO начало " + "🧪" * 75000 + " ERROR staging edge").encode(),
    ]
    with open_feed("batch-a", cli) as first, open_feed("batch-b", cli) as second:
        for process, stream in zip((first, second), streams):
            process.stdin.write(stream)
            process.stdin.flush()
        wait_for_spools(2)
        root["activeProfileId"] = "other"
        store(root)
        for process in (first, second):
            process.stdin.close()
            process.stdin = None
        replies = []
        for process in (first, second):
            output, error = process.communicate(timeout=35)
            assert process.returncode == 0, error
            replies.append(json.loads(output))
    after = json.loads(state())
    assert after["activeProfileId"] == "other"
    profiles = {p["id"]: p for p in after["profiles"]}
    assert not profiles["other"].get("notes")
    notes = {note["id"]: note for note in profiles[owner]["notes"]}
    assert len(notes) == 2 and replies[0]["noteId"] != replies[1]["noteId"]
    for reply, stream, tail in zip(replies, streams, ("intermittent proxy", "staging edge")):
        assert reply["profileId"] == owner and reply["previewClipped"]
        assert reply["bytes"] == len(stream)
        assert (data / "attachments" / reply["attachmentId"]).read_bytes() == stream
        text = notes[reply["noteId"]]["body"]
        assert tail in text and "\ufffd" not in text and reply["attachmentId"] in text
        hits = json.loads(run("seen", tail, "--profile", owner).stdout)
        assert hits[0]["id"] == reply["noteId"] and hits[0]["line"] >= 0
        assert tail in text.splitlines()[hits[0]["line"]]
    assert not list(data.glob(".stdin-*"))

    # A file in place of the attachments folder simulates a failed write
    # even under a privileged test runner. Reuse the retained bytes once.
    with tempfile.TemporaryDirectory(prefix="private-folder-", dir=data) as failed:
        dest = Path(failed)
        (dest / "attachments").write_bytes(b"occupied")
        payload = b"ERROR simulated disk failure\n"
        failure = subprocess.run([cli, "note", "--stdin", "--data-dir", failed, "--json"],
                                 input=payload, timeout=30, **options)
        assert failure.returncode == 3 and b"terminal.log" in failure.stderr
        remaining, = dest.glob(".stdin-*/terminal.log")
        assert remaining.relative_to(dest).as_posix().encode() in failure.stderr
        assert b"--data-dir" in failure.stderr and b"--profile <id>" in failure.stderr
        assert b"private-folder-" not in failure.stderr and b"simulated disk failure" not in failure.stderr
        assert b"--profile default" not in failure.stderr
        assert remaining.read_bytes() == payload
        assert not (dest / "state.json").exists() or b"simulated disk failure" not in (dest / "state.json").read_bytes()
        result = json.loads(run("note", "--stdin", "--profile", owner, payload=remaining.read_bytes()).stdout)
        assert result["profileId"] == owner
        assert (data / "attachments" / result["attachmentId"]).read_bytes() == payload


if __name__ == "__main__":
    binary = Path(sys.argv[1]).resolve()
    if not binary.is_file():
        sys.exit(77)
    with tempfile.TemporaryDirectory(prefix="tabless-cli-") as temp:
        location = Path(temp)
        try:
            exercise(binary, location)
        finally:
            for item in (location / "attachments").glob("*"):
                item.chmod(0o600)
