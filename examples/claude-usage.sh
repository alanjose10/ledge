#!/bin/sh
# Publishes the plan usage of Claude Code to the topic `usage.claude`, for a `core.usage` widget.
#
# Claude Code gives the usage only to a status line command. Call this script from your status line script,
# with the same JSON on stdin:
#
#   printf '%s' "$input" | sh /path/to/examples/claude-usage.sh &
#
# The script sends four numbers and no other field of the JSON. It prints nothing and always exits 0.
#
#   LEDGECTL       The ledgectl command. Default: ledgectl.
#   LEDGE_DRY_RUN  Set to 1 to print the value and publish nothing.

ledgectl_cmd=${LEDGECTL:-ledgectl}

value=$(jq -c '
  def window($label; $period):
    select(type == "object" and (.used_percentage | type) == "number")
    | {label: $label, used: .used_percentage, period: $period}
      + (if (.resets_at | type) == "number" then {resetsAt: .resets_at} else {} end);
  [ (.rate_limits.five_hour | window("Current"; 18000)),
    (.rate_limits.seven_day | window("Weekly"; 604800)) ]
  | select(length > 0)
  | {title: "Usage", windows: .}
' 2>/dev/null)

[ -n "$value" ] || exit 0

if [ "${LEDGE_DRY_RUN:-0}" = 1 ]; then
  printf '%s\n' "$value"
  exit 0
fi

# The value stays for 8 days, so the weekly window shows until its reset with no session in operation.
"$ledgectl_cmd" publish usage.claude "$value" --ttl 691200 >/dev/null 2>&1
exit 0
