{
  den,
  lib,
  ...
}: {
  den.schema.user.classes = lib.mkDefault ["homeManager"];
  den.schema.host.options.tailnetSuffix = lib.mkOption {
    type = lib.types.str;
    default = "fell-monitor.ts.net";
    description = "Tailnet DNS suffix appended to this Den host name for tailnet-internal addressing";
  };

  # Base overrides applied globally to classes
  den.default = {
    includes = [den.provides.hostname];

    wsl-host = {
      config,
      pkgs,
      ...
    }: {
      # Keep the WSL SSH agent bridge available outside interactive sessions.
      users.users.${config.wsl.defaultUser}.linger = true;

      environment.systemPackages = with pkgs; [
        powershell
      ];

      # Explicit ssh-agent enablement in WSL
      wsl.ssh-agent.enable = true;

      # Expose the Windows GPU driver libraries (libcuda, NVENC, D3D12) via
      # /run/opengl-driver/lib so Nix-built CUDA/NVENC tools find them
      # without LD_LIBRARY_PATH=/usr/lib/wsl/lib.
      wsl.useWindowsDriver = true;

      # Fix for running Windows binaries (Exec format error)
      environment.etc."binfmt.d/WSLInterop.conf".text = ":WSLInterop:M::MZ::/init:PF";

      # mDNS via Avahi rather than systemd-resolved. WSL keeps ownership of
      # /etc/resolv.conf, so glibc queries its DNS tunnel directly (search
      # domains included), and nss-mdns only claims .local names. Publishing
      # stays off, as Windows already answers for this host's .local name.
      services.avahi = {
        enable = true;
        nssmdns4 = true;
      };
    };

    os = {pkgs, ...}: {
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      nixpkgs.config.allowUnfree = true;
      environment.enableAllTerminfo = true;
      environment.systemPackages = with pkgs; [
        fish
        helix
        nh
        git

        # File system tools
        dua
        tree
        rclone

        # Search tools
        fd
        ripgrep

        # Data inspection
        jq
        fx

        # Network clients
        wget
        curl
        xh

        # Troubleshooting
        btop
        mtr
        tcpdump
        dig
        whois
        rdap
        iperf
      ];
    };

    nixos = {
      config,
      lib,
      ...
    }: {
      system.stateVersion = lib.mkDefault "24.05";
      time.timeZone = lib.mkDefault "Australia/Brisbane";
      networking.domain = lib.mkDefault "whitestrake.net";

      # Avoid the NixOS warning about boot.zfs.forceImportRoot defaulting to true.
      boot.zfs.forceImportRoot = lib.mkIf config.boot.zfs.enabled (lib.mkDefault false);

      # Allow running non-Nix dynamic binaries.
      programs.nix-ld.enable = true;

      programs.nh = {
        enable = true;
        flake = "github:whitestrake/nixos";
        clean = {
          enable = true;
          dates = "daily";
          extraArgs = "--keep-since 7d --keep 5";
        };
      };
    };

    darwin = {
      config,
      lib,
      pkgs,
      ...
    }: {
      system.stateVersion = lib.mkDefault 4;

      # macOS System Settings
      security.pam.services.sudo_local.touchIdAuth = true;
      system.defaults.LaunchServices.LSQuarantine = false;
      programs.zsh.enable = true;

      launchd.daemons.nix-store-gc = {
        path = [config.environment.systemPath];
        serviceConfig.StartCalendarInterval.Minute = 15;
        command = "${pkgs.writeShellScript "nix-store-gc" ''
          set -Eeuo pipefail
          exec > >(/usr/bin/logger -t nix-store-gc) 2>&1
          trap 'status=$?; echo "failed at line $LINENO with exit $status"; exit $status' ERR

          target_kib=$((50 * 1024 * 1024)) # 50 GiB
          trigger_kib=$((60 * 1024 * 1024)) # 60 GiB
          used_kib=$(/bin/df -Pk /nix | /usr/bin/awk 'NR == 2 { print $3 }')

          ((used_kib >= trigger_kib)) || exit 0

          ${lib.getExe pkgs.nh} clean all --keep-since 30d --keep 5 --no-gc

          used_kib=$(/bin/df -Pk /nix | /usr/bin/awk 'NR == 2 { print $3 }')
          ((used_kib > target_kib)) || exit 0

          exec nix store gc --max "$((used_kib - target_kib))K"
        ''}";
      };

      fonts.packages = with pkgs; [
        nerd-fonts.meslo-lg
        nerd-fonts.fira-code
        nerd-fonts.inconsolata
        nerd-fonts.droid-sans-mono
      ];

      environment.systemPackages = with pkgs; [
        watch
        go
        caddy
        xcaddy
        zulu
        samba
        cacert
      ];

      environment.shells = with pkgs; [fish];

      # Homebrew
      homebrew = {
        enable = true;
        onActivation = {
          cleanup = "zap";
          extraFlags = ["--force-cleanup"];
        };
        # TopOff, a menu bar app that flags outdated Homebrew packages, is
        # only published in its author's tap.
        taps = ["ihazgithub/tap"];
        brews = ["bitwarden-cli"];
        casks = [
          "music-decoy"
          "finetune"
          "iina"
          "raycast"
          "ghostty"
          "obsidian"
          "soduto"
          "kando"
          "thaw"
          "hammerspoon"
          "ihazgithub/tap/topoff"
        ];
      };

      environment.variables = {
        SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        CURL_CA_BUNDLE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        NIX_SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";

        # nix-darwin has no programs.nh module, so set nh's default flake here.
        NH_FLAKE = "github:whitestrake/nixos";
      };
    };

    homeManager = {
      pkgs,
      lib,
      ...
    }: {
      home.stateVersion = lib.mkDefault "25.11";
      manual.html.enable = false;
      manual.manpages.enable = false;
      manual.json.enable = false;
    };
  };
}
