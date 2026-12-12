{den, ...}: let
  # The Bitwarden desktop app's SSH agent socket. This is the Mac App Store
  # build's sandbox container; a .dmg install uses ~/.bitwarden-ssh-agent.sock.
  socket = "Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock";
in {
  den.aspects.andred = {
    includes = [den.aspects.dev-tools];

    # launchd hands every app it starts the SSH_AUTH_SOCK of macOS's own
    # ssh-agent, overriding `launchctl setenv`, so point ssh at Bitwarden in the
    # system ssh_config instead. This covers ssh and git from GUI apps too.
    darwin.programs.ssh.extraConfig = ''
      Host *
        IdentityAgent ~/${socket}
    '';

    # Home Assistant webhook for the Claude and Codex usage sensors.
    provides.whitestrake.os = {user, ...}: {
      sops.secrets.haAiUsageWebhook.owner = user.userName;
    };

    provides.whitestrake.homeManager = {
      config,
      osConfig,
      pkgs,
      ...
    }: let
      # Posts CodexBar's Claude and Codex usage to Home Assistant. CodexBar's own
      # usage_updated hook is throttled to one run per provider every 10 minutes,
      # so poll its CLI instead. Fields mirror the hook's payload: usage is a 0-1
      # fraction of the primary (session) window, secondary_usage the weekly one.
      codexbarHaUsage = pkgs.writeShellApplication {
        name = "codexbar-ha-usage";
        runtimeInputs = [pkgs.curl pkgs.jq];
        text = ''
          cli=/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI
          url=$(<"${osConfig.sops.secrets.haAiUsageWebhook.path}")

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

          # One line per provider, fields separated by US (0x1f) so empty
          # fields survive `read`.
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
        '';
      };
    in {
      # Shells: ssh-add and git's SSH commit signing read SSH_AUTH_SOCK directly.
      home.sessionVariables.SSH_AUTH_SOCK = "${config.home.homeDirectory}/${socket}";

      # Every 5 minutes, matching CodexBar's default refresh interval.
      launchd.agents.codexbar-ha-usage = {
        enable = true;
        config = {
          ProgramArguments = ["${codexbarHaUsage}/bin/codexbar-ha-usage"];
          StartInterval = 300;
          RunAtLoad = true;
          ProcessType = "Background";
          StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/codexbar-ha-usage.log";
        };
      };
    };
  };
}
