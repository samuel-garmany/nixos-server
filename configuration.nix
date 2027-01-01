# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  config,
  lib,
  pkgs,
  ...
}:

let
  # SSH keys allowed in as user and to Borg.
  authorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ8Oq+mVW8+eKyLtpefLdnkAMRrmVeVDfotlYfdGhs74 user@secureblue"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHpe5YfySlIVBJjc2vm/sQ29JYLi3nD/kdOY+9NyNMZu user@desktop"
  ];

  tailnetName = "server.tail5c3838.ts.net";
  vaultDomain = "vault.garmany.me";
  rommDomain = "games.garmany.me";
  bookorbitDomain = "books.garmany.me";

  # Plain root-only files, put there by hand. See README.
  secrets = "/var/lib/secrets";

  # What tailscale serve and cloudflared proxy to. See README.
  ports = {
    nextcloud = 8080;
    vaultwarden = 8081;
    miniflux = 8082;
    calibre = 8083;
    bookorbit = 8084;
    romm = 8085;
  };
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  # Bootloader.
  boot.loader.grub.enable = false;
  boot.loader.generic-extlinux-compatible.enable = true;
  boot.kernelParams = [
    "console=ttyS0,115200n8"
    "console=ttyAMA0,115200n8"
    "console=tty0"
  ];

  networking.hostName = "server";

  services.tailscale.enable = true;

  # Set your time zone.
  time.timeZone = "America/Denver";

  zramSwap.enable = true;
  swapDevices = [
    {
      device = "/mnt/data/swapfile";
      size = 4 * 1024;
      options = [ "nofail" ];
    }
  ];

  # journald cannot move to the SSD, which is unlocked long after it starts.
  services.journald.settings.Journal.SystemMaxUse = "200M";

  security.apparmor.enable = true;

  users.users.user = {
    isNormalUser = true;
    description = "Samuel Garmany";
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = authorizedKeys;
  };

  programs.git = {
    enable = true;
    config = {
      user.name = "Samuel Garmany";
      user.email = "65299214+samuel-garmany@users.noreply.github.com";
      init.defaultBranch = "main";
    };
  };

  nix.settings.auto-optimise-store = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # Weekly `nixos-rebuild switch --upgrade`, rebooting into a new kernel
  # when there is one.
  system.autoUpgrade = {
    enable = true;
    dates = "Sat 02:00";
    allowReboot = true;
  };

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    btop
    cryptsetup
    jq
    ripgrep
  ];

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "no";
    settings.PasswordAuthentication = false;
    settings.KbdInteractiveAuthentication = false;
  };

  # AdGuard Home
  # Lists sourced from:
  # https://adguardteam.github.io/HostlistsRegistry/assets/filters.json
  # https://github.com/hagezi/dns-blocklist
  services.adguardhome = {
    enable = true;
    settings = {
      http.address = "127.0.0.1:3000";
      dns = {
        upstream_dns = [ "https://dns.quad9.net/dns-query" ];
        bootstrap_dns = [
          "9.9.9.9"
          "149.112.112.112"
          "2620:fe::fe"
        ];
        enable_dnssec = true;
      };
      querylog.interval = "24h";
      filters =
        map
          (url: {
            enabled = true;
            url = url;
          })
          [
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt" # AdGuard DNS filter
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_59.txt" # AdGuard DNS Popup Hosts filter
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_48.txt" # HaGeZi's Pro Blocklist
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_44.txt" # HaGeZi's Threat Intelligence Feeds
          ];
    };
  };

  # DNS for the tailnet. adguardhome's openFirewall only covers the web UI.
  networking.firewall.interfaces.tailscale0 = {
    allowedTCPPorts = [ 53 ];
    allowedUDPPorts = [ 53 ];
  };

  # Borg. Every device gets its own repository underneath.
  services.borgbackup.repos.borgbackup = {
    path = "/mnt/data/borgbackup";
    inherit authorizedKeys;
    allowSubRepos = true;
  };

  # Calibre-Web
  services.calibre-web = {
    enable = true;
    listen.ip = "127.0.0.1";
    listen.port = ports.calibre;
    options = {
      calibreLibrary = "/mnt/data/calibre-web";
      enableBookUploading = true;
    };
  };

  # Bookorbit. Data and books folders are made by hand. See README.
  services.bookorbit = {
    enable = true;
    environment = {
      HOST = "127.0.0.1";
      PORT = ports.bookorbit; # the default, 3000, is AdGuard's
      APP_URL = "https://${bookorbitDomain}";
      APP_DATA_PATH = "/mnt/data/bookorbit/data";
      TRUST_PROXY = "127.0.0.1";
    };
    # JWT_SECRET and SETUP_BOOTSTRAP_TOKEN
    environmentFile = "${secrets}/bookorbit-env";
  };

  # Cloudflare Tunnel. services.cloudflared only covers locally-managed
  # tunnels; this one runs from a token, so the unit is the one
  # `cloudflared service install` writes.
  systemd.services.cloudflared = {
    description = "Cloudflare Tunnel client";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "notify";
      ExecStart = "${lib.getExe pkgs.cloudflared} --no-autoupdate tunnel run --token-file ${secrets}/cloudflared-token";
      TimeoutStartSec = 15;
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Miniflux
  services.miniflux = {
    enable = true;
    adminCredentialsFile = "${secrets}/miniflux-admin-credentials";
    config = {
      LISTEN_ADDR = "127.0.0.1:${toString ports.miniflux}";
      BASE_URL = "https://${tailnetName}:8446/";
      POLLING_SCHEDULER = "entry_frequency";
      CLEANUP_ARCHIVE_READ_DAYS = -1; # keep read entries
      FETCH_YOUTUBE_WATCH_TIME = 1;
    };
  };

  # Nextcloud
  services.nextcloud = {
    enable = true;
    package = pkgs.nextcloud35;
    hostName = tailnetName;
    datadir = "/mnt/data/nextcloud";
    https = true;
    database.createLocally = true;
    config.dbtype = "pgsql";
    # secret and passwordsalt, carried over from the previous instance.
    secretFile = "${secrets}/nextcloud-secrets";
    settings = {
      overwriteprotocol = "https";
      "overwrite.cli.url" = "https://${tailnetName}/";
      trusted_proxies = [
        "127.0.0.1"
        "::1"
      ];
      maintenance_window_start = 8; # UTC
      # Added to the module default, for iPhone stills.
      enabledPreviewProviders = lib.mkOptionDefault [ "OC\\Preview\\HEIC" ];
    };
    extraApps = {
      inherit (pkgs.nextcloud35Packages.apps)
        calendar
        contacts
        tasks
        bookmarks
        ;
    };
    notify_push.enable = true;
  };

  services.nginx.virtualHosts.${tailnetName}.listen = [
    {
      addr = "127.0.0.1";
      port = ports.nextcloud;
    }
  ];

  # tailscale serve replaces x-forwarded-for, so notify_push cannot prove it
  # is a trusted proxy over the public hostname. Only the daemon's own URL is
  # overridden: notify_push.nextcloudUrl would also change the push endpoint
  # handed to clients.
  systemd.services.nextcloud-notify_push.environment.NEXTCLOUD_URL =
    lib.mkForce "http://127.0.0.1:${toString ports.nextcloud}";

  # Pinned: the default follows system.stateVersion and lands on 17.
  services.postgresql.package = pkgs.postgresql_18;
  services.postgresqlBackup.enable = true;
  services.postgresqlBackup.location = "/mnt/data/backups/postgresql";

  # Cache and lock store only, so no snapshots.
  services.redis.servers.nextcloud.save = [ ];

  # RomM
  services.romm = {
    enable = true;
    # Port the RomM API listens on. Nextcloud already has 8080.
    port = 8086;
    # Base path for the ROM library and runtime data
    dataDir = "/mnt/data/romm";
    nginx.virtualHost = rommDomain;
    # Environment file with secrets such as metadata provider credentials
    environmentFile = "${secrets}/romm-env";
    extraEnvironment.ENABLE_SCHEDULED_RETROACHIEVEMENTS_PROGRESS_SYNC = "true";
    extraEnvironment.HASHEOUS_API_ENABLED = "true";
  };

  services.nginx.virtualHosts.${rommDomain}.listen = [
    {
      addr = "127.0.0.1";
      port = ports.romm;
    }
  ];

  # Scans fail without a worker on the scans queue. Drop this once
  # https://github.com/NixOS/nixpkgs/pull/594877 lands.
  systemd.services.romm-worker.serviceConfig.ExecStart =
    lib.mkForce "${config.services.romm.package}/bin/romm-worker scans";

  # Vaultwarden
  services.vaultwarden = {
    enable = true;
    domain = vaultDomain;
    backupDir = "/mnt/data/backups/vaultwarden";
    config = {
      SIGNUPS_ALLOWED = false;
      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = ports.vaultwarden;
    };
  };

  # /mnt/data is nofail, so units that use it have to wait for the mount
  # themselves. postgresql is absent because its module already does.
  systemd.services.borgbackup-repo-borgbackup.unitConfig.RequiresMountsFor = "/mnt/data/borgbackup";
  systemd.services.bookorbit.unitConfig.RequiresMountsFor = "/mnt/data/bookorbit";
  systemd.services.calibre-web.unitConfig.RequiresMountsFor = "/mnt/data/calibre-web";
  systemd.services.nextcloud-cron.unitConfig.RequiresMountsFor = "/mnt/data/nextcloud";
  systemd.services.nextcloud-setup.unitConfig.RequiresMountsFor = "/mnt/data/nextcloud";
  systemd.services.phpfpm-nextcloud.unitConfig.RequiresMountsFor = "/mnt/data/nextcloud";
  systemd.services.postgresqlBackup.unitConfig.RequiresMountsFor = "/mnt/data/backups/postgresql";
  systemd.services.romm.unitConfig.RequiresMountsFor = "/mnt/data/romm";
  systemd.services.vaultwarden.unitConfig.RequiresMountsFor = "/var/lib/vaultwarden";
  systemd.services.backup-vaultwarden.unitConfig.RequiresMountsFor = [
    "/mnt/data/backups/vaultwarden"
    "/var/lib/vaultwarden"
  ];

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "26.05"; # Did you read the comment?
}
