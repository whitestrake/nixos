# shellcheck shell=bash
# Post CodexBar's Claude and Codex usage to Home Assistant's ai-usage webhook.
#
# CodexBar's own usage_updated hook is throttled to one run per provider every
# 10 minutes, so poll its CLI instead. Fields mirror the hook's payload: usage
# is a 0-1 fraction of the primary (session) window, secondary_usage the weekly
# one. A provider that fails to fetch is reported as refresh_failed/error.
#
# Claude comes from claude.ai only. CodexBar's other Claude sources start the
# Claude Code CLI, which looks into other apps' data (Chrome's, for its browser
# extension) as it starts. macOS blocks that for a bare launch agent and posts
# a "Data Access Blocked" notification naming bash. Codex keeps CodexBar's own
# choice of source. The providers are fetched separately, so one failing no
# longer reports the other as failed too.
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

# Print CodexBar's JSON array for one provider (`fetch PROVIDER [ARGS...]`), or
# [] if it printed none. CodexBar exits non-zero when the provider fails but
# still prints an entry for it, which the mapping below reports as failed. Its
# messages go to the agent's log. The timeout stops a run that started before
# the Mac slept from carrying on after it wakes.
fetch() {
  local out
  out=$(timeout 60 "$cli" usage --provider "$@" --json) || true
  jq -ce 'if type == "array" then . else empty end' <<<"$out" 2>/dev/null || echo '[]'
}

has_usage() {
  jq -e 'any(.[]; .usage != null)' <<<"$1" >/dev/null
}

now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# A run that starts as the Mac wakes can find the network not yet up, so give
# claude.ai a second try before reporting a failure.
claude=$(fetch claude --source web)
if ! has_usage "$claude"; then
  echo "Claude web fetch failed, retrying" >&2
  sleep 15
  claude=$(fetch claude --source web)
fi
codex=$(fetch codex)
json=$(jq -cn --argjson a "$claude" --argjson b "$codex" '$a + $b')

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
