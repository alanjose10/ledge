#!/bin/bash
# Publishes local status data for a `Status` page. See README, "Status page example".
#
# Usage: status-feed.sh [--loop <seconds>]
#   LEDGE_PORTS    Ports to show as services, as "name:port" pairs. Example: "db:5432 api:8080".
#   LEDGE_GITHUB   Set to 1 to show pull requests that wait for your review. Uses `gh` and the network.
#   LEDGE_DRY_RUN  Set to 1 to print each command and publish nothing.
#   LEDGECTL       The ledgectl command. The default is `ledgectl`.
set -u

ledgectl_cmd="${LEDGECTL:-ledgectl}"
ttl=300

publish() {
  if [ "${LEDGE_DRY_RUN:-0}" = "1" ]; then
    printf 'publish %s %s\n' "$1" "$2"
  else
    # A stopped app is not an error for a feed.
    "$ledgectl_cmd" publish "$1" "$2" --ttl "$ttl" >/dev/null 2>&1 || true
  fi
}

power() {
  local line percent source text color
  line="$(pmset -g batt 2>/dev/null | grep -Eo '[0-9]+%' | head -1)"
  if pmset -g batt 2>/dev/null | head -1 | grep -q 'AC Power'; then source="power adapter"; else source="battery"; fi
  if [ -z "$line" ]; then
    publish mac.power '{"title":"Power","text":"Power adapter"}'
    return
  fi
  percent="${line%\%}"
  color="#34C759"
  [ "$percent" -lt 30 ] && color="#FF9F0A"
  [ "$percent" -lt 15 ] && color="#FF3B30"
  text="$percent% on $source"
  publish mac.power "{\"title\":\"Power\",\"text\":\"$text\",\"color\":\"$color\"}"
}

disk() {
  local used state
  # Capacity of the data volume, as a whole number of percent.
  used="$(df -k /System/Volumes/Data 2>/dev/null | awk 'NR==2 { gsub("%","",$5); print $5 }')"
  case "$used" in ''|*[!0-9]*) return ;; esac
  state="ok"
  [ "$used" -ge 90 ] && state="failed"
  publish mac.disk "{\"label\":\"Disk $used% used\",\"value\":$(awk "BEGIN { printf \"%.2f\", $used / 100 }"),\"state\":\"$state\"}"
}

services() {
  local items="" pair name port state
  for pair in ${LEDGE_PORTS:-}; do
    name="${pair%%:*}"
    port="${pair##*:}"
    # Only simple names and port numbers go into the JSON text.
    case "$name" in ''|*[!A-Za-z0-9._-]*) continue ;; esac
    case "$port" in ''|*[!0-9]*) continue ;; esac
    if nc -z -G 1 127.0.0.1 "$port" >/dev/null 2>&1; then state="ok"; else state="idle"; fi
    items="$items${items:+,}{\"label\":\"$name\",\"state\":\"$state\",\"detail\":\"$port\"}"
  done
  [ -n "$items" ] && publish dev.services "{\"items\":[$items]}"
}

github() {
  [ "${LEDGE_GITHUB:-0}" = "1" ] || return 0
  local count color
  count="$(gh search prs --review-requested=@me --state=open --json number --jq 'length' 2>/dev/null)"
  case "$count" in ''|*[!0-9]*) return ;; esac
  color="#34C759"
  [ "$count" -gt 0 ] && color="#FF9F0A"
  publish github.reviews "{\"title\":\"Reviews\",\"text\":\"$count to review\",\"color\":\"$color\"}"
}

run_once() { power; disk; services; github; }

if [ "${1:-}" = "--loop" ]; then
  seconds="${2:-60}"
  case "$seconds" in ''|*[!0-9]*) echo "usage: status-feed.sh [--loop <seconds>]" >&2; exit 2 ;; esac
  [ "$seconds" -lt 10 ] && seconds=10
  while true; do run_once; sleep "$seconds"; done
else
  run_once
fi
