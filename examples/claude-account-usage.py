#!/usr/bin/env python3
"""Publishes the plan usage of your Claude account to the topic `usage.claude`, for a `core.usage` widget.

It gives each limit of the account, also a limit for one model, a window for today, the burn rate,
the tokens and the API value of today, and the use of the last seven days.

WARNING: this script reads the sign-in token of Claude Code from the macOS keychain and sends it to
api.anthropic.com, to an endpoint that has no documentation. The endpoint can change with no notice.
The token goes to no other host, to no file and to no command line. The script never renews the token:
when the token is expired, the script keeps the limits of its last run until Claude Code renews it.

It also reads the session logs of Claude Code on this Mac, to count the tokens of today. It takes only the
token counts, the model name, the time and two identifiers from each record. Nothing from the logs leaves
this Mac.

Use `examples/claude-usage.sh` if you do not want a script to read the token.

  LEDGECTL       The ledgectl command. Default: ledgectl.
  LEDGE_DRY_RUN  Set to 1 to print the values and publish nothing.

It needs Python 3.9 or later and `curl`. It prints nothing and always exits 0.
"""

import datetime
import glob
import json
import os
import re
import subprocess
import sys
import time

LEDGECTL = os.environ.get("LEDGECTL", "ledgectl")
DRY_RUN = os.environ.get("LEDGE_DRY_RUN") == "1"
TTL = "691200"  # 8 days, so the weekly window shows until its reset.
WEEK = 604800
DAY = 86400
# One day has one seventh of the week.
DAY_SHARE = 100 / 7

# USD for one million tokens: input, 5-minute cache write, 1-hour cache write, cache read, output.
# Source: https://platform.claude.com/docs/en/about-claude/pricing (read on 2026-12-10).
# The longest matching start of the model name wins. Short names such as "opus" mean the newest model.
PRICES = {
    "claude-fable-5-2": (8, 10, 16, 0.20, 40),
    "claude-mythos-5-2": (8, 10, 16, 0.20, 40),
    "claude-fable-5-1": (10, 12.5, 20, 0.25, 50),
    "claude-fable-5": (10, 12.5, 20, 1, 50),
    "fable": (8, 10, 16, 0.20, 40),
    "claude-opus-5-5": (4, 5, 8, 0.20, 20),
    "claude-opus-5": (5, 6.25, 10, 0.50, 25),
    "claude-opus-4": (5, 6.25, 10, 0.50, 25),
    "opus": (4, 5, 8, 0.20, 20),
    "claude-sonnet-5-5": (2, 2.5, 4, 0.10, 10),
    "claude-sonnet-5": (2, 2.5, 4, 0.20, 10),
    "claude-sonnet-4": (3, 3.75, 6, 0.30, 15),
    "sonnet": (2, 2.5, 4, 0.10, 10),
    "claude-haiku-5-5": (0.10, 0.125, 0.20, 0.01, 0.50),
    "claude-haiku-4-5": (1, 1.25, 2, 0.10, 5),
    "haiku": (0.10, 0.125, 0.20, 0.01, 0.50),
}
# Claude Haiku 5.5 has higher prices for a prompt of more than 100,000 tokens.
HAIKU_55_LONG = (0.50, 0.625, 1, 0.05, 2.50)


def run(args, stdin=None, timeout=15):
    try:
        done = subprocess.run(args, input=stdin, capture_output=True, text=True, timeout=timeout)
        return done.stdout if done.returncode == 0 else None
    except (OSError, subprocess.SubprocessError):
        return None


def state_get(topic):
    text = run([LEDGECTL, "state", "get", topic])
    try:
        return json.loads(text) if text else None
    except ValueError:
        return None


def publish(topic, value):
    text = json.dumps(value, separators=(",", ":"))
    if DRY_RUN:
        print(topic, text)
    else:
        run([LEDGECTL, "publish", topic, text, "--ttl", TTL])


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def fetch_usage(now):
    """The reply of the usage endpoint, or None. The token goes to curl through a pipe, never in an argument."""
    text = run(["security", "find-generic-password", "-s", "Claude Code-credentials", "-w"])
    try:
        oauth = json.loads(text)["claudeAiOauth"]
        token, expires = oauth["accessToken"], oauth["expiresAt"]
    except (TypeError, ValueError, KeyError):
        return None
    if not isinstance(token, str) or not re.fullmatch(r"[A-Za-z0-9._~+/=-]+", token):
        return None
    if not number(expires) or expires / 1000 <= now + 60:
        return None
    reply = run(
        ["curl", "-sS", "-f", "-m", "10", "--proto", "=https", "-K", "-",
         "-H", "anthropic-beta: oauth-2025-04-20", "-H", "Accept: application/json",
         "https://api.anthropic.com/api/oauth/usage"],
        stdin='header = "Authorization: Bearer %s"\n' % token)
    try:
        data = json.loads(reply) if reply else None
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def reset_time(item):
    text = item.get("resets_at")
    if not isinstance(text, str):
        return None
    try:
        return int(datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp())
    except ValueError:
        return None


def window(label, period, used, item):
    if not number(used):
        return None
    result = {"label": label, "used": used}
    if period:
        result["period"] = period
    reset = reset_time(item)
    if reset:
        result["resetsAt"] = reset
    return result


def limit_windows(data):
    """One window for each limit of the account. The short window goes first."""
    windows = []
    limits = data.get("limits")
    if isinstance(limits, list) and limits:
        for item in limits:
            if not isinstance(item, dict):
                continue
            scope = item.get("scope") if isinstance(item.get("scope"), dict) else {}
            model = scope.get("model") if isinstance(scope.get("model"), dict) else {}
            name = model.get("display_name")
            kind = str(item.get("kind") or "") + str(item.get("group") or "")
            if item.get("group") == "weekly":
                period = WEEK
            elif re.search(r"session|five_hour|5h", kind):
                period = 18000
            else:
                period = None
            if isinstance(name, str):
                label = name
            elif period == WEEK:
                label = "Weekly"
            elif period == 18000:
                label = "Current"
            else:
                label = str(item.get("kind") or "Limit")
            used = item.get("percent_precise")
            windows.append(window(label, period, used if number(used) else item.get("percent"), item))
    else:
        for key, label, period in (("five_hour", "Current", 18000), ("seven_day", "Weekly", WEEK)):
            item = data.get(key)
            if isinstance(item, dict):
                used = item.get("utilization_precise")
                windows.append(window(label, period, used if number(used) else item.get("utilization"), item))
    windows = [item for item in windows if item]
    return sorted(windows, key=lambda item: item.get("period") or 1e12)


def local_midnight(now):
    today = datetime.datetime.fromtimestamp(now).replace(hour=0, minute=0, second=0, microsecond=0)
    return today, int(today.timestamp())


def update_history(state, week, now, today, midnight):
    """Adds the use since the last run to the day of today, and to the samples for the burn rate.

    The weekly number goes back to 0 at a reset, so the script adds up the steps between two runs."""
    used, reset = week["used"], week.get("resetsAt") or 0
    days = state.get("days") if isinstance(state.get("days"), dict) else {}
    last_used, last_reset = state.get("lastUsed"), state.get("lastReset")
    if number(last_used) and number(last_reset):
        # A reset time that moved by more than an hour is a new week: all of its use is new.
        step = used - last_used if abs(reset - last_reset) < 3600 else used
    else:
        # The first run. A week that started today has all of its use today.
        step = used if reset and reset - WEEK >= midnight else 0
    step = max(step, 0)
    key = today.strftime("%Y-%m-%d")
    days[key] = (days[key] if number(days.get(key)) else 0) + step
    keep = [(today - datetime.timedelta(days=offset)).strftime("%Y-%m-%d") for offset in range(6, -1, -1)]
    days = {name: days[name] for name in keep if number(days.get(name))}

    total = (state.get("total") if number(state.get("total")) else 0) + step
    samples = [pair for pair in state.get("samples", []) if isinstance(pair, list) and len(pair) == 2
               and number(pair[0]) and number(pair[1]) and now - 7200 <= pair[0] < now]
    samples.append([now, total])
    return {"lastUsed": used, "lastReset": reset, "days": days, "total": total, "samples": samples[-48:]}, keep


def burn_stat(state, week, now):
    """The use of the last hour, in percent of the week for each hour, against the rate that lasts to the reset."""
    samples = state["samples"]
    recent = [pair for pair in samples if pair[0] >= now - 3600]
    first = recent[0] if recent else None
    if not first or now - first[0] < 600:
        return {"label": "Burn", "value": "–", "detail": "Wait 10 min"}
    rate = (samples[-1][1] - first[1]) / ((now - first[0]) / 3600)
    hours_left = max(((week.get("resetsAt") or now) - now) / 3600, 1)
    lasting = max(100 - week["used"], 0) / hours_left
    if rate <= 0:
        detail, color = "Idle", None
    elif rate <= lasting * 0.5:
        detail, color = "Low", "#30D158"
    elif rate <= lasting:
        detail, color = "On track", "#30D158"
    elif rate <= lasting * 2:
        detail, color = "High", "#FF9F0A"
    else:
        detail, color = "Too high", "#FF453A"
    stat = {"label": "Burn", "value": "%.1f%%/h" % rate, "detail": detail}
    if color:
        stat["color"] = color
    return stat


def prices_for(model, prompt_tokens):
    best = max((name for name in PRICES if model.startswith(name)), key=len, default=None)
    if best is None:
        return None
    if best in ("claude-haiku-5-5", "haiku") and prompt_tokens > 100000:
        return HAIKU_55_LONG
    return PRICES[best]


def tokens_today(midnight):
    """The tokens of today from the session logs, and their value at API prices. Unknown models add no value."""
    root = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "projects")
    seen, tokens, cost, unpriced = set(), 0, 0.0, False
    for path in glob.iglob(os.path.join(root, "**", "*.jsonl"), recursive=True):
        try:
            if os.path.getmtime(path) < midnight:
                continue
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    if '"usage"' not in line or '"assistant"' not in line:
                        continue
                    try:
                        record = json.loads(line)
                        message = record["message"]
                        usage = message["usage"]
                        stamp = datetime.datetime.fromisoformat(record["timestamp"].replace("Z", "+00:00"))
                    except (ValueError, KeyError, TypeError, AttributeError):
                        continue
                    if not isinstance(usage, dict) or stamp.timestamp() < midnight:
                        continue
                    # A resumed session repeats earlier records in a new file.
                    key = (message.get("id"), record.get("requestId"))
                    if key != (None, None):
                        if key in seen:
                            continue
                        seen.add(key)

                    def count(name, source=usage):
                        value = source.get(name) if isinstance(source, dict) else None
                        return value if number(value) and value > 0 else 0

                    fresh, out, read = count("input_tokens"), count("output_tokens"), count("cache_read_input_tokens")
                    write = count("cache_creation_input_tokens")
                    write_1h = min(count("ephemeral_1h_input_tokens", usage.get("cache_creation")), write)
                    write_5m = write - write_1h
                    tokens += fresh + out + read + write
                    model = message.get("model")
                    rates = prices_for(model, fresh + read + write) if isinstance(model, str) else None
                    if rates is None:
                        unpriced = unpriced or (fresh + out + read + write) > 0
                        continue
                    cost += (fresh * rates[0] + write_5m * rates[1] + write_1h * rates[2] + read * rates[3]
                             + out * rates[4]) / 1e6
        except OSError:
            continue
    return tokens, cost, unpriced


def short_count(value):
    for limit, unit in ((1e9, "B"), (1e6, "M"), (1e3, "k")):
        if value >= limit:
            return ("%.1f%s" if value < limit * 100 else "%.0f%s") % (value / limit, unit)
    return str(int(value))


def main():
    now = int(time.time())
    today, midnight = local_midnight(now)
    previous = state_get("usage.claude") or {}
    data = fetch_usage(now)
    windows = limit_windows(data) if data else []
    if not windows:
        # With no reply, the limits of the last run stay. The publish is new, so the title tells that they are old.
        windows = [item for item in previous.get("windows", []) if isinstance(item, dict) and item.get("label") != "Today"]
    value = {"title": "Usage" if data else "Usage (old limits)", "windows": windows, "stats": []}

    week = next((item for item in windows if item.get("label") == "Weekly" and number(item.get("used"))), None)
    if week and data:
        state, keep = update_history(state_get("usage.claude-state") or {}, week, now, today, midnight)
        publish("usage.claude-state", state)
        day_use = state["days"].get(keep[-1], 0)
        tomorrow = int((today + datetime.timedelta(days=1)).timestamp())
        value["windows"] = windows + [{
            "label": "Today", "used": round(min(day_use / DAY_SHARE * 100, 100), 1), "period": DAY, "resetsAt": tomorrow}]
        value["stats"].append(burn_stat(state, week, now))
        value["series"] = {
            "label": "7 days, % of week",
            "values": [round(state["days"].get(name, 0), 2) for name in keep],
            "labels": [datetime.datetime.strptime(name, "%Y-%m-%d").strftime("%a")[:1] for name in keep],
            "mark": round(DAY_SHARE, 2),
        }
    elif isinstance(previous.get("series"), dict):
        value["series"] = previous["series"]

    tokens, cost, unpriced = tokens_today(midnight)
    value["stats"].append({"label": "Tokens", "value": short_count(tokens), "detail": "Today"})
    value["stats"].append({
        "label": "API value", "value": ("$%.0f" if cost >= 100 else "$%.2f") % cost,
        "detail": "Today, in part" if unpriced else "Today"})
    publish("usage.claude", value)


if __name__ == "__main__":
    try:
        main()
    except Exception:  # The script must never fail a timer run with a message.
        pass
    sys.exit(0)
