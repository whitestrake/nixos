{
  den,
  inputs,
  config,
  ...
}: {
  flake-file.inputs.whitestrake-github-keys = {
    url = "https://github.com/whitestrake.keys";
    flake = false;
  };

  den.aspects.whitestrake = {
    includes = [
      den.provides.define-user
      den.provides.primary-user
      (den.provides.user-shell "zsh")
    ];

    provides.to-hosts.darwin = {pkgs, ...}: {
      environment.shells = with pkgs; [zsh fish];
      homebrew.enableZshIntegration = true;
    };

    provides.to-hosts.nixos = {config, ...}: {
      sops.secrets.whitestrakePassword.neededForUsers = true;
      users.users.whitestrake = {
        hashedPasswordFile = config.sops.secrets.whitestrakePassword.path;
        extraGroups = ["docker" "www-data" "mediaserver"];
        openssh.authorizedKeys.keyFiles = [inputs.whitestrake-github-keys.outPath];
      };
    };

    homeManager = {
      config,
      pkgs,
      lib,
      ...
    }: {
      home.stateVersion = "23.11";
      home.sessionVariables = {
        COMPOSE_IGNORE_ORPHANS = "True";
        EDITOR = lib.mkDefault "hx";
        BAT_PAGING = "never";
        BAT_THEME = "TwoDark";
        CLICOLOR = "1";
        NIX_SSHOPTS = "-oControlPath=none -oControlPersist=no";
      };

      home.shellAliases = {
        l = "eza --long --git-ignore";
        la = "eza --long --all --all --time-style=long-iso";
        df = "df -h -xtmpfs -xoverlay";
      };

      home.packages = with pkgs; [
        nix-search-cli
        nixos-rebuild
        ffmpeg
        yt-dlp
        bat
        rbw
        (writeShellApplication {
          name = "nrr";
          runtimeInputs = [nixos-rebuild];
          text = ''
            if [ "$#" -lt 1 ]; then
              echo "Usage: nrr HOST [COMMAND]" >&2
              exit 1
            fi

            host="$1"
            cmd="''${2:-switch}"

            NIX_SSHOPTS="-A ''${NIX_SSHOPTS:-}" exec nixos-rebuild \
              --flake ".#$host" \
              --target-host "$host" \
              --build-host "$host" \
              --sudo "$cmd"
          '';
        })
      ];

      # Autojump
      programs.zoxide.enable = true;
      programs.zoxide.enableZshIntegration = true;
      programs.zoxide.options = ["--cmd j"];

      # Command-line fuzzy finder
      programs.fzf.enable = true;
      programs.fzf.enableZshIntegration = true;

      # ls replacement
      programs.eza.enable = true;
      programs.eza.enableZshIntegration = true;
      programs.eza.extraOptions = [
        "--git"
        "--group"
        "--header"
        "--time-style=relative"
        "--group-directories-first"
      ];

      # List files - terminal file manager
      programs.lf.enable = true;

      programs.tealdeer.enable = true;
      programs.tealdeer.enableAutoUpdates = true;

      # Fix whatever went wrong with the last command
      programs.pay-respects.enable = true;
      programs.pay-respects.enableZshIntegration = true;

      programs.git.enable = true;
      programs.git.settings = {
        user.name = "whitestrake";
        user.email = "git@whitestrake.net";
        core.fileMode = false;
        pull.rebase = true;
        push.autoSetupRemote = true;
      };

      programs.starship = {
        enable = true;
        enableZshIntegration = true;
        settings.username.format = "[$user]($style) at ";
        settings.username.show_always = true;
        settings.container.disabled = true;
      };

      programs.zsh = {
        enable = true;
        shellAliases.sudo = "sudo ";
        dotDir = config.home.homeDirectory;
        initContent = lib.mkOrder 500 ''
          if [[ -n ''${CODEX_SHELL:-} ]]; then
            typeset -g _ZSH_AUTOSUGGEST_DISABLED
          fi

          if [[ -z ''${TERM:-} ]]; then
            export TERM=xterm-256color
          fi

          # Ctrl/Alt+Left/Right word movement (xterm-style modifier sequences)
          bindkey '^[[1;5D' backward-word
          bindkey '^[[1;5C' forward-word
          bindkey '^[[1;3D' backward-word
          bindkey '^[[1;3C' forward-word
        '';
        autosuggestion = {
          enable = true;
          strategy = ["history" "completion"];
          highlight = "fg=8";
        };
        history = {
          append = true;
          extended = true;
          size = 100000;
          save = 100000;
        };
        syntaxHighlighting.enable = true;
        profileExtra = ''
          if [[ -d /opt/docker ]]; then
            umask 0002
            cd /opt/docker
          fi
        '';
      };

      home.activation.importFishHistoryToZsh = lib.hm.dag.entryAfter ["writeBoundary"] ''
        fish_history="${config.xdg.dataHome}/fish/fish_history"
        zsh_history="${config.programs.zsh.history.path}"
        marker_dir="${config.xdg.stateHome}/zsh"
        marker="$marker_dir/fish-history-imported"

        if [ ! -e "$marker" ] && [ -s "$fish_history" ]; then
          verboseEcho "Importing fish history into zsh history"

          if [ -n "''${DRY_RUN:-}" ]; then
            echo "Would import fish history from $fish_history into $zsh_history"
          else
            tmp="$(mktemp)"
            imported="$(mktemp)"

            tab="$(printf '\t')"
            ${lib.getExe pkgs.fish} -c "history search --reverse --show-time=\"%s$tab\" --null" \
              | ${pkgs.perl}/bin/perl -0 -Mstrict -Mwarnings -e '
                  my $zsh_history = shift @ARGV;
                  my %seen;

                  if (defined $zsh_history && -e $zsh_history) {
                    open my $fh, "<", $zsh_history or die "failed to read $zsh_history: $!";
                    {
                      local $/ = "\n";
                      while (my $line = <$fh>) {
                        chomp $line;
                        $line =~ s/^: [0-9]+:[0-9]+;//;
                        $seen{$line} = 1 if $line ne "";
                      }
                    }
                    close $fh;
                  }

                  while (defined(my $entry = <STDIN>)) {
                    chomp $entry;
                    my ($timestamp, $command) = split(/\t/, $entry, 2);
                    next unless defined $timestamp && defined $command;
                    next unless $timestamp =~ /^[0-9]+$/;
                    next if $command eq "";
                    next if $command =~ /\n/;
                    next if $seen{$command}++;
                    print ": $timestamp:0;$command\n";
                  }
                ' "$zsh_history" > "$imported"

            imported_count="$(wc -l < "$imported" | tr -d ' ')"

            if [ "$imported_count" -gt 0 ]; then
              mkdir -p "$(dirname "$zsh_history")"
              if [ -e "$zsh_history" ]; then
                cp -p "$zsh_history" "$zsh_history.pre-fish-import.$(date +%Y%m%d%H%M%S)"
                cat "$zsh_history" >> "$imported"
              fi
              install -m 600 "$imported" "$tmp"
              mv "$tmp" "$zsh_history"
            fi

            mkdir -p "$marker_dir"
            printf 'imported=%s\n' "$imported_count" > "$marker"
            rm -f "$tmp" "$imported"
          fi
        fi
      '';

      programs.helix = {
        enable = true;
        settings = {
          theme = "everblush";
          editor.true-color = true;
        };
        languages = {
          language-server = {
            nil.command = lib.getExe pkgs.nil;
          };
          language = [
            {
              name = "nix";
              auto-format = true;
              formatter.command = lib.getExe pkgs.alejandra;
              language-servers = ["nil"];
            }
          ];
        };
      };

      programs.home-manager.enable = true;
    };

    hmLinux = {
      # service-wrapper uses Ubuntu-style `service <unit> <command>`, so override
      # zsh's stock SysV-focused completion with systemd unit names.
      programs.zsh.siteFunctions._service = ''
        #compdef service

        local curcontext="''${curcontext-}" state line ret=1
        typeset -A opt_args

        _service_wrapper_services() {
          local -a units services

          if (( $+commands[systemctl] )); then
            units=(''${''${(f)"$(_call_program services systemctl list-unit-files --type=service --full --no-legend --no-pager "''${PREFIX}*.service" 2>/dev/null)"}%%[[:space:]]*})
            services=(''${''${(M)units:#*.service}%.service})
            if (( ''${#services} )); then
              _describe -t services "systemd service" services
              return
            fi
          fi

          _services
        }

        _arguments -s \
          "(-h --help)"{-h,--help}"[print help information]" \
          "(-V --version)"{-V,--version}"[print version information]" \
          "(-)--status-all[list all services]" \
          "1:service:_service_wrapper_services" \
          "2:command:(start stop restart try-restart reload force-reload status force-stop --full-restart)" \
          "*::argument:_files" && ret=0

        return ret
      '';
    };

    hmDarwin = {pkgs, ...}: {
      programs.git.ignores = [".DS_Store"];

      # Hold ⌘Q to quit, with an overlay (see hammerspoon/init.lua).
      home.file.".hammerspoon/init.lua".source = ./hammerspoon/init.lua;

      programs.ghostty = {
        enable = true;
        package = null;
        settings = {
          auto-update = "download";
          auto-update-channel = "stable";
          shell-integration-features = "ssh-env";
          background = "#040405";
          foreground = "#a2a2a2";
          bold-color = "#cecece";
          palette = [
            "0=#020202"
            "1=#a41702"
            "2=#009f0a"
            "3=#a19f07"
            "4=#2744cf"
            "5=#a327a2"
            "6=#00a0a1"
            "7=#a2a2a2"
            "8=#545454"
            "9=#d15955"
            "10=#4ecb54"
            "11=#cecc53"
            "12=#555ccf"
            "13=#d060ce"
            "14=#4fcdcf"
            "15=#cecece"
          ];
          font-family = "MesloLGS Nerd Font Mono";
          font-size = 13;
          font-thicken = true;
          font-thicken-strength = 64;
          mouse-hide-while-typing = true;
          split-divider-color = "#4b5563";
          split-inherit-working-directory = true;
          unfocused-split-opacity = 0.9;
          window-padding-x = 8;
          window-padding-y = 8;
          window-padding-balance = true;
          window-inherit-font-size = true;
          window-save-state = "always";
        };
      };
      home.packages = [
        (pkgs.writeShellApplication {
          name = "agy-ide";
          text = ''
            exec "/Applications/Antigravity IDE.app/Contents/Resources/app/bin/antigravity-ide" "$@"
          '';
        })
      ];
      home.sessionVariables.EDITOR = "agy-ide --wait";
      home.shellAliases = {
        tailscale = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
      };
    };
  };

  # Export the user aspect under a namespace
  den.ful.whitestrake.user = config.den.aspects.whitestrake;
}
