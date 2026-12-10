#!/bin/sh
# Publishes the plan usage of your Claude account to the topic `usage.claude`, for a `core.usage` widget.
# It gives each limit of the account, also a limit for one model, with no Claude Code session in operation.
#
# WARNING: this script reads the sign-in token of Claude Code from the macOS keychain and sends it to
# api.anthropic.com, to an endpoint that has no documentation. The endpoint can change with no notice.
# The token goes to no other host, to no file and to no command line. The script never renews the token:
# when the token is expired, the script does nothing until Claude Code renews it.
#
# Use `examples/claude-usage.sh` if you do not want a script to read the token.
#
#   EDGECTL       The edgectl command. Default: edgectl.
#   EDGE_DRY_RUN  Set to 1 to print the value and publish nothing.
#
# It needs `jq` and `curl`. It prints nothing and always exits 0.

edgectl_cmd=${EDGECTL:-edgectl}
now=$(date +%s)

# The curl config goes through a pipe, so the token is in no argument list.
reply=$(
  security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null |
    jq -r --argjson now "$now" '
      .claudeAiOauth
      | select((.accessToken | type) == "string" and (.accessToken | test("^[A-Za-z0-9._~+/=-]+$")))
      | select((.expiresAt | type) == "number" and .expiresAt / 1000 > $now + 60)
      | "header = \"Authorization: Bearer \(.accessToken)\""' 2>/dev/null |
    {
      IFS= read -r config || exit 0
      printf '%s\n' "$config" | curl -sS -f -m 10 --proto '=https' -K - \
        -H "anthropic-beta: oauth-2025-04-20" -H "Accept: application/json" \
        https://api.anthropic.com/api/oauth/usage 2>/dev/null
    }
)
[ -n "$reply" ] || exit 0

value=$(printf '%s' "$reply" | jq -c '
  def seconds: try (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) catch null;
  def reset: if (.resets_at | type) == "string" then (.resets_at | seconds) else null end;
  def window($label; $period; $used):
    select(($used | type) == "number")
    | {label: $label, used: $used}
      + (if $period then {period: $period} else {} end)
      + (reset as $r | if $r then {resetsAt: $r} else {} end);
  def from_limit:
    (.scope.model.display_name // null) as $model
    | (if (.group // "") == "weekly" then 604800
       elif ((.kind // "") + (.group // "")) | test("session|five_hour|5h") then 18000
       else null end) as $period
    | (if ($model | type) == "string" then $model
       elif $period == 604800 then "Weekly"
       elif $period == 18000 then "Current"
       else (.kind // "Limit") end) as $label
    | window($label; $period; (.percent_precise // .percent));
  (if (.limits | type) == "array" and (.limits | length) > 0 then
     [ .limits[] | select(type == "object") | from_limit ]
   else
     [ (.five_hour | select(type == "object") | window("Current"; 18000; (.utilization_precise // .utilization))),
       (.seven_day | select(type == "object") | window("Weekly"; 604800; (.utilization_precise // .utilization))) ]
   end)
  # The short window goes first.
  | sort_by(.period // 1e12)
  | select(length > 0)
  | {title: "Usage", windows: .}
' 2>/dev/null)
[ -n "$value" ] || exit 0

# The window `Today` shows the use since midnight, as a part of the share of this day. The share is what
# was left of the week at midnight, divided by the days to the reset. The value at midnight is kept in the
# topic `usage.claude-day`. On the first day, the value of the first run stands in for it.
day=$(date +%Y-%m-%d)
midnight=$(date -v0H -v0M -v0S +%s)
tomorrow=$(date -v+1d -v0H -v0M -v0S +%s)
saved=$("$edgectl_cmd" state get usage.claude-day 2>/dev/null)
result=$(printf '%s' "$value" | jq -c --arg day "$day" --argjson midnight "$midnight" \
  --argjson tomorrow "$tomorrow" --argjson saved "${saved:-null}" '
  (.windows[] | select(.label == "Weekly" and (.resetsAt | type) == "number")) as $week
  | (if ($saved | type) == "object" and $saved.day == $day and (($saved.reset - $week.resetsAt) | fabs) < 3600
       and ($saved.base | type) == "number" and $saved.base <= $week.used
     then $saved.base
     # A new week that started today has its start as the base.
     elif ($saved | type) == "object" and $saved.day == $day then 0
     else $week.used end) as $base
  | ([($week.resetsAt - $midnight) / 86400, 1] | max) as $days
  | ((100 - $base) / $days) as $share
  | (if $share > 0 then ([($week.used - $base) / $share * 100, 100] | min) else 100 end) as $used
  | {value: (.windows += [{label: "Today", used: $used, period: 86400, resetsAt: $tomorrow}]),
     day: {day: $day, base: $base, reset: $week.resetsAt}}
' 2>/dev/null)
if [ -n "$result" ]; then
  value=$(printf '%s' "$result" | jq -c .value)
  day_value=$(printf '%s' "$result" | jq -c .day)
fi

if [ "${EDGE_DRY_RUN:-0}" = 1 ]; then
  printf '%s\n' "$value" "$day_value"
  exit 0
fi

# The value stays for 8 days. The widget shows the age of an old value.
"$edgectl_cmd" publish usage.claude "$value" --ttl 691200 >/dev/null 2>&1
[ -n "$day_value" ] && "$edgectl_cmd" publish usage.claude-day "$day_value" --ttl 691200 >/dev/null 2>&1
exit 0
