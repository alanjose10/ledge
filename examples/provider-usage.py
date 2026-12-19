#!/usr/bin/env python3
"""Combine Claude and Codex limits with the latest local T3 daily summary."""
import datetime
import json
import math
import os
from pathlib import Path
import signal
import subprocess
import sys

CLI = os.getenv("LEDGECTL", "ledgectl")


def valid(value):
    return type(value) in (int, float) and 0 <= value <= 1e15 and math.isfinite(value)


def claude_windows(data):
    result = []
    for row in data.get("windows", [])[:16]:
        if not isinstance(row, dict) or not valid(row.get("used")):
            continue
        name = str(row.get("label", ""))
        if "fable" in name.lower():
            name = "Fable"
        elif name == "Current":
            name = "5-hour"
        if name in ("5-hour", "Weekly", "Fable"):
            result.append(dict(label=name, **{key: row[key] for key in ("used", "period", "resetsAt") if valid(row.get(key))}))
    return result


def codex_windows(data):
    result = []
    groups = data.get("rateLimitsByLimitId") or {"codex": data.get("rateLimits")}
    for key, group in groups.items():
        if not isinstance(group, dict):
            continue
        astra = "astra" in (key + str(group.get("limitName", ""))).lower()
        if key != "codex" and not astra:
            continue
        for slot in ("primary", "secondary"):
            row = group.get(slot)
            if not isinstance(row, dict) or not valid(row.get("usedPercent")):
                continue
            minutes = row.get("windowDurationMins")
            label = "Astra" if astra else {300: "5-hour", 10080: "Weekly"}.get(minutes)
            if label:
                window = dict(label=label, used=row["usedPercent"])
                if valid(minutes):
                    window["period"] = minutes * 60
                if valid(row.get("resetsAt")):
                    window["resetsAt"] = row["resetsAt"]
                result.append(window)
    return result


def read_codex():
    # Keep stdin open until the server replies to the second request.
    with subprocess.Popen(["codex", "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, text=True) as process:
        try:
            signal.alarm(12)
            client = {"name": "ledge", "version": "1", "title": "Ledge"}
            for index, method in enumerate(("initialize", "initialized", "account/rateLimits/read")):
                request = dict(method=method, params={"clientInfo": client} if index == 0 else {})
                if index != 1:
                    request["id"] = index
                print(json.dumps(request), file=process.stdin, flush=True)
                if index != 1:
                    for _ in range(100):
                        reply = json.loads(process.stdout.readline(1048576))
                        if reply.get("id") == index:
                            break
                    else:
                        return []
            return codex_windows(reply.get("result", {}))
        finally:
            signal.alarm(0)
            process.kill()


def history():
    home = Path(os.getenv("T3CODE_HOME", Path.home() / ".t3"))
    with (home / "userdata/usage-summary-cache-v1.json").open("rb") as stream:
        data = json.loads(stream.read(8388608))
    summary = max((e["summary"] for e in data["entries"][:64]), key=lambda s: s["readAt"])
    stamp = datetime.datetime.fromisoformat(summary["readAt"].replace("Z", "+00:00"))
    day = summary["untilDay"]
    date = datetime.date.fromisoformat(day)
    models = {"claude": {}, "codex": {}}
    for bucket in summary["buckets"][:50000]:
        provider = bucket["provider"]
        if provider not in models or bucket["day"] != day:
            continue
        name = bucket["model"][:48].removeprefix("claude-")
        family, _, version = name.partition("-")
        if family in ("fable", "sonnet", "opus", "haiku"):
            name = (family.title() + " " + version.replace("-", ".")).strip()
        elif family == "gpt":
            name = "GPT-" + version.replace("-astra", " Astra").replace("-sol", " Sol")
        model = models[provider].setdefault(name, dict(name=name, tokens=0, cost=0))
        # Reasoning tokens already count toward output.
        for field in ("uncachedInputTokens", "cachedInputTokens", "cacheCreationTokens", "outputTokens"):
            count = bucket["totals"].get(field, 0)
            if valid(count):
                model["tokens"] += count
        if bucket.get("unpricedRecords") or not valid(bucket.get("costUsd")) or bucket.get("costSource") == "unpriced":
            model["cost"] = None
        elif model["cost"] is not None:
            model["cost"] += bucket["costUsd"]
    result = {}
    for provider, rows in models.items():
        key = "fable" if provider == "claude" else "astra"
        result[provider] = sorted(rows.values(), key=lambda r: (key not in r["name"].lower(), -(r["cost"] or 0)))[:3]
    return date.strftime("%d %b") + " · T3 " + stamp.astimezone().strftime("%H:%M"), result


def timeout(*_):
    raise TimeoutError()


def main():
    signal.signal(signal.SIGALRM, timeout)
    providers = {"claude": {}, "codex": {}}
    value = {"providers": providers}
    errors = (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.SubprocessError, OverflowError, RecursionError)
    try:
        raw = subprocess.check_output([CLI, "state", "get", "usage.claude"], timeout=3, stderr=subprocess.DEVNULL)
        data = json.loads(raw)
        providers["claude"].update(windows=claude_windows(data), stale="old" in str(data.get("title", "")).lower())
    except errors:
        print("Claude limits unavailable", file=sys.stderr)
    try:
        providers["codex"]["windows"] = read_codex()
    except errors:
        print("Codex limits unavailable", file=sys.stderr)
    try:
        label, models = history()
        value["historyLabel"] = label
        for name in providers:
            providers[name]["models"] = models[name]
    except errors:
        print("T3 summary unavailable", file=sys.stderr)
    payload = json.dumps(value, allow_nan=False)
    if os.getenv("LEDGE_DRY_RUN") == "1":
        print(payload)
    else:
        subprocess.run([CLI, "publish", "usage.ai", "-", "--ttl", "900"], input=payload,
                       text=True, timeout=4, check=True)


if __name__ == "__main__":
    main()
