"""Isolated watchdog feasibility tests. Only signal children of this harness."""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import resource
import select
import signal
import subprocess
import sys
import tempfile
import time
import uuid

out = Path(sys.argv[1])
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
passed = 0


def until(predicate):
    deadline = time.monotonic() + 4
    while not predicate():
        assert time.monotonic() < deadline, "timed out"
        time.sleep(0.01)


def response(p, command=None):
    if command:
        p.stdin.write(command + "\n")
        p.stdin.flush()
    assert select.select([p.stdout], [], [], 3)[0], "no parent response"
    reply = p.stdout.readline().strip()
    assert reply, "unexpected exit"
    return reply


def armed(p, command=None):
    line = response(p, command)
    assert line.startswith("ARMED "), line
    pid = int(line.split()[1])
    assert os.getpgid(pid) == pid and os.getpgid(p.pid) == p.pid and pid != p.pid
    return pid


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


@contextlib.contextmanager
def case(name):
    global passed
    with tempfile.TemporaryDirectory(prefix="holdmic-watchdog-") as tmp:
        folder = Path(tmp)
        journal = folder / "recovery.json"
        original = [{"control": {"kind": "mute", "channel": 0}, "value": 0, "used": True},
                    {"control": {"kind": "volume", "channel": 0}, "value": 0.75, "used": True}]
        journal.write_text(json.dumps({
            "version": 2, "generation": 1, "sessionID": str(uuid.uuid4()),
            "enabled": True, "blocked": False, "privacyEnabled": True,
            "lifecycle": "active", "selectedUIDs": ["a"], "dualMuteUIDs": [],
            "devices": {uid: {"disposition": "controlled", "originals": original} for uid in ["a", "b"]}
        }))
        helper = out / ("missing-test-helper" if name == "spawn failure" else "helper")
        with subprocess.Popen([out / "parent", folder, helper, name], start_new_session=True,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
            try:
                pid = None if name == "spawn failure" else armed(p)
                yield p, pid, folder
            finally:
                if p.poll() is None:
                    p.stdin.close()
                    try:
                        p.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        p.kill()
                        p.wait()
        if pid:
            until(lambda: not alive(pid))
        saved = json.loads(journal.read_text())
        assert saved["devices"]["a"]["originals"] == original
        assert saved["blocked"] == (name == "blocked")
        writes = folder / "writes"
        if name in ["SIGKILL", "SIGABRT", "group", "blocked"]:
            expected = "mute a\nvolume a\n" if name == "blocked" else "mute a\n"
            assert writes.read_text() == expected
            assert saved["devices"]["a"]["verifiedMuted"] is True
            assert saved["lifecycle"] == "recovering"
        else:
            assert not writes.exists()
        print("PASS watchdog", name, flush=True)
        passed += 1


with case("explicit disarm") as (p, pid, folder):
    assert response(p, "disable") == "DISARMED"
    until(lambda: not alive(pid))

for scenario in ["SIGKILL", "SIGABRT", "group", "blocked"]:
    with case(scenario) as (p, pid, folder):
        if scenario == "group":
            assert os.getpgid(p.pid) == p.pid
            os.killpg(p.pid, signal.SIGKILL)
        else:
            p.send_signal(signal.SIGABRT if scenario == "SIGABRT" else signal.SIGKILL)
        p.wait(timeout=3)
        until((folder / "exit").exists)

with case("helper dies") as (p, pid, folder):
    os.kill(pid, signal.SIGKILL)
    until(lambda: response(p, "status") == "DEGRADED")

with case("both die") as (p, pid, folder):
    os.kill(pid, signal.SIGKILL)
    p.kill()

with case("immediate reopen") as (p, pid, folder):
    with (folder / "session.lock").open("r+") as lock:
        os.kill(pid, signal.SIGSTOP)
        try:
            assert response(p, "eof") == "EOF"
            assert response(p, "unlock") == "UNLOCKED"
            fcntl.flock(lock, fcntl.LOCK_EX)
        finally:
            os.kill(pid, signal.SIGCONT)
        journal = folder / "recovery.json"
        obj = json.loads(journal.read_text())
        assert not (folder / "writes").exists()
        obj["sessionID"] = str(uuid.uuid4())
        journal.write_text(json.dumps(obj))
    until((folder / "exit").exists)

with case("disarm with EOF") as (p, pid, folder):
    p.stdin.write("race\n")
    p.stdin.close()
    assert p.wait(timeout=3) == 0
    until((folder / "exit").exists)

for command in ["stale", "intent"]:
    with case(command) as (p, pid, folder):
        assert response(p, command) in ["STALE", "RESTORING"]
        p.kill()
        p.wait(timeout=3)
        until((folder / "exit").exists)

with case("lock unavailable") as (p, pid, folder):
    assert response(p, "eof") == "EOF"
    until((folder / "exit").exists)

with case("spawn failure") as (p, pid, folder):
    assert response(p).startswith("DEGRADED")

with case("repeated cycles") as (p, pid, folder):
    for i in range(12):
        assert response(p, "disable") == "DISARMED"
        until(lambda: not alive(pid))
        if i != 11:
            pid = armed(p, "enable")

print(f"{passed} watchdog scenarios passed")
