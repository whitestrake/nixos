# shellcheck shell=bash
# Post CodexBar's Claude and Codex usage to Home Assistant's ai-usage webhook.
#
# CodexBar's own usage_updated hook is throttled to one run per provider every
# 10 minutes, so poll its CLI instead. Fields mirror the hook's payload: usage
# is a 0-1 fraction of the primary (session) window, secondary_usage the weekly
# one. A provider that fails to fetch is reported as refresh_failed/error.
#
# HA_WEBHOOK_FILE names the file holding the webhook URL.

cli=/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI
url=$(<"${HA_WEBHOOK_FILE:?HA_WEBHOOK_FILE is not set}")

post() {
  curl -sS -m 10 -o /dev/null --fail \
    --data-urlencode "device=mac" \
    --data-urlencode "provider=$1" \
    --data-urlencode "event=$2" \
    --data-urlencode "status=$3" \
    --data-urlencode "timestamp=$4" \
    --data-urlencode "usage=$5" \
    --data-urlencode "reset_at=$6" \
    --data-urlencode "secondary_usage=$7" \
    --data-urlencode "secondary_reset_at=$8" \
    "$url" || echo "post failed for $1" >&2
}

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
if ! json=$("$cli" usage --provider both --json 2>/dev/null); then
  echo "CodexBar CLI failed" >&2
  for provider in claude codex; do
    post "$provider" refresh_failed error "$now" "" "" "" ""
  done
  exit 1
fi

# One line per provider, fields separated by US (0x1f) so empty fields survive
# `read`. Codex can report only a weekly window, as primary; move it to the
# secondary (weekly) slot as the hook consumer expects.
jq -r --arg now "$now" '
  def frac: if . == null then "" else (. / 100 | tostring) end;
  (map({(.provider): .}) | add // {}) as $by
  | ["claude", "codex"][] as $p
  | ($by[$p].usage // null) as $u
  | if $u == null then
      [$p, "refresh_failed", "error", $now, "", "", "", ""]
    else
      ($u.primary // null) as $pri
      | ($u.secondary // null) as $sec
      | (if $sec == null and (($pri.windowMinutes // 0) >= 1440)
         then [null, $pri] else [$pri, $sec] end) as [$a, $b]
      | [$p, "usage_updated", "ok", ($u.updatedAt // $now),
         ($a.usedPercent | frac), ($a.resetsAt // ""),
         ($b.usedPercent | frac), ($b.resetsAt // "")]
    end
  | join("\u001f")
' <<<"$json" | while IFS=$'\x1f' read -r p event status ts usage reset sec sec_reset; do
  post "$p" "$event" "$status" "$ts" "$usage" "$reset" "$sec" "$sec_reset"
done
