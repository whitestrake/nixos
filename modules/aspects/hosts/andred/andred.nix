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
      lib,
      pkgs,
      ...
    }: {
      # Shells: ssh-add and git's SSH commit signing read SSH_AUTH_SOCK directly.
      home.sessionVariables.SSH_AUTH_SOCK = "${config.home.homeDirectory}/${socket}";

      # Posts CodexBar's Claude and Codex usage to Home Assistant every 5 minutes,
      # matching CodexBar's default refresh interval.
      launchd.agents.codexbar-ha-usage = {
        enable = true;
        config = {
          ProgramArguments = [
            (lib.getExe (pkgs.writeShellApplication {
              name = "codexbar-ha-usage";
              runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq];
              text = builtins.readFile ./codexbar-ha-usage.sh;
            }))
          ];
          EnvironmentVariables.HA_WEBHOOK_FILE = osConfig.sops.secrets.haAiUsageWebhook.path;
          StartInterval = 300;
          RunAtLoad = true;
          ProcessType = "Background";
          StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/codexbar-ha-usage.log";
        };
      };
    };
  };
}
