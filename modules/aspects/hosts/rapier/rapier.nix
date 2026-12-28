{
  den,
  inputs,
  ...
}: {
  den.aspects.rapier = {
    includes = [
      den.aspects.server.lab
      den.aspects.docker
      den.aspects.xe-vf
      (den.aspects.backup {hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEOSBgM0RLrG8kzg2MIo4BTgN3BIdF8bfSIg636tiRmP";})
    ];

    nixos = {
      config,
      lib,
      ...
    }: {
      imports = [
        inputs.disko.nixosModules.disko
        (import ./_disko.nix {
          disks = ["/dev/sda"];
          zpoolName = config.networking.hostName;
        })
        ./_hardware.nix
      ];
      system.stateVersion = "25.05";

      # QEMU guest agent
      services.qemuGuest.enable = true;

      # Use the systemd-boot EFI boot loader.
      boot.loader.systemd-boot.enable = true;
      boot.loader.efi.canTouchEfiVariables = true;
      boot.zfs.devNodes = "/dev/disk/by-partuuid";

      boot.kernel.sysctl = {
        "fs.inotify.max_user_watches" = 2097152;
      };

      # Hostname and TZ
      networking.hostId = "3ae03bc7";

      services.zfs.autoScrub.enable = true;

      # Clear out transcodes abandoned for a day. "~" keeps the top-level
      # directories, in case the media server does not recreate them.
      systemd.tmpfiles.settings."10-transcode"."/var/cache/transcode".d = {
        mode = "0775";
        user = "mediaserver";
        group = "mediaserver";
        age = "~1d";
      };

      # The tempus CIFS mounts are IPv4-only; don't let an IPv6 address alone
      # reach network-online before the IPv4 lease lands.
      networking.dhcpcd.wait = "ipv4";

      sops.secrets."smbCredentials/rapier@tempus" = {};
      storage.cifsMounts = let
        credentials = config.sops.secrets."smbCredentials/rapier@tempus".path;
        uid = config.users.users.mediaserver.uid;
      in {
        "/mnt/media" = {
          device = "//tempus.lab.whitestrake.net/Media";
          inherit uid credentials;
        };
        "/mnt/plex" = {
          device = "//tempus.lab.whitestrake.net/Plex";
          inherit uid credentials;
        };
        "/mnt/jellyfin" = {
          device = "//tempus.lab.whitestrake.net/Jellyfin";
          inherit uid credentials;
        };
      };
    };
  };
}
