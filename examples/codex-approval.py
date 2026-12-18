"""Observe local Codex approvals. Never emit output or a permission decision."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def terminal_pid():
    pid = os.getppid()
    for _ in range(4):
        fields = subprocess.check_output(
            ["/bin/ps", "-ww", "-p", str(pid), "-o", "ppid=,tty=,comm="],
            timeout=0.15, stderr=subprocess.DEVNULL, text=True
        ).strip().split(None, 2)
        parent, tty, binary = fields
        name = Path(binary).name
        if name == "codex":
            return pid if tty != "??" else None
        if name not in ("sh", "bash", "zsh", "dash"):
            break
        pid = int(parent)
    return None


def update(path, event, now):
    kind = event.get("hook_event_name")
    tool = event.get("tool_name")
    # PermissionRequest has no tool-use ID. Match the tool and turn when a result arrives.
    key = hashlib.sha256(json.dumps([event.get("session_id"), event.get("turn_id"), tool]).encode()).hexdigest()
    if kind == "PermissionRequest":
        category = {"Bash": "shell", "apply_patch": "edit"}.get(tool, "other")
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temp:
            json.dump(dict(category=category, at=now, key=key), temp)
        os.replace(temp.name, path)
    elif kind == "PostToolUse":
        with path.open("rb") as stream:
            if json.loads(stream.read(1024))["key"] == key:
                path.unlink(missing_ok=True)
    elif kind in ("Stop", "Interrupt", "SessionEnd", "UserPromptSubmit"):
        path.unlink(missing_ok=True)


def main():
    folder = Path.home() / "Library/Caches/io.github.alanjose10.Ledge/approvals"
    event = json.loads(sys.stdin.buffer.read(1048576))
    if event.get("hook_event_name") != "PermissionRequest" and not folder.exists():
        return
    pid = terminal_pid()
    if pid:
        update(folder / str(pid), event, time.time())


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # An observer failure must never affect the Codex prompt.
        pass
