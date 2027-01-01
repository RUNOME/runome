# Adds the RUNOME desktop to NixOS. The installer puts this file into /etc/nixos.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  version = "@VERSION@";
  releases = "https://github.com/RUNOME/runome/releases/download";
  builds = {
    x86_64-linux = {
      processor = "x86_64";
      sha256 = "@X86_64_SHA256@";
    };
    aarch64-linux = {
      processor = "aarch64";
      sha256 = "@AARCH64_SHA256@";
    };
  };
  system = pkgs.stdenv.hostPlatform.system;
  build = builds.${system} or (throw "There is no build of RUNOME for ${system}.");

  runome = pkgs.stdenv.mkDerivation {
    pname = "runome";
    inherit version;
    src = pkgs.fetchurl {
      url = "${releases}/v${version}/runome-${version}-${build.processor}-glibc.tar.gz";
      inherit (build) sha256;
    };
    sourceRoot = ".";
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = with pkgs; [
      libgbm
      libinput
      libxkbcommon
      pam
      pipewire
      seatd
      stdenv.cc.cc.lib
      systemd
    ];
    # The programs load these while they run, so nothing in the files asks for them.
    runtimeDependencies = with pkgs; [
      libGL
      wayland
    ];
    dontBuild = true;
    dontStrip = true;
    installPhase = ''
      runHook preInstall
      mkdir $out
      cp -r usr/bin usr/lib usr/share $out/
      # NixOS brings its own library, login rules and accounts.
      rm -r $out/lib/runome $out/lib/pam.d $out/lib/sysusers.d $out/lib/tmpfiles.d $out/lib/systemd/system
      # The login manager looks for its helper beside itself.
      mv $out/bin/rdm $out/lib/rdm/
      grep -rlF /usr/bin/ $out/share/dbus-1 | xargs sed -i "s,/usr/bin/,$out/bin/,"
      sed -i "s,^ExecStart=,ExecStart=$out/bin/," $out/lib/systemd/user/*.service
      runHook postInstall
    '';
    passthru.providedSessions = [ "runome" ];
    meta = {
      description = "A desktop for Linux written in Rust, modeled on GNOME";
      homepage = "https://github.com/RUNOME/runome";
      platforms = builtins.attrNames builds;
    };
  };

  # The settings of GNOME with the few values that RUNOME changes for itself.
  settings = pkgs.runCommand "runome-settings" { nativeBuildInputs = [ pkgs.glib ]; } ''
    folder=$out/share/gsettings-schemas/runome/glib-2.0/schemas
    mkdir -p $folder
    cp ${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/*/glib-2.0/schemas/*.xml $folder/
    cp ${runome}/share/glib-2.0/schemas/*.override $folder/
    glib-compile-schemas $folder
  '';

  isLoginScreen = config.services.runome.loginScreen;
in
{
  options.services.runome.loginScreen = lib.mkEnableOption "the login screen of RUNOME";

  config = lib.mkMerge [
    {
      environment.systemPackages = [
        runome
      ]
      ++ (with pkgs; [
        adwaita-icon-theme
        dconf
        glib
        hunspellDicts.en_US
        hwdata
        pipewire
        sound-theme-freedesktop
        xkeyboard_config
      ]);
      environment.pathsToLink = [
        "/share/X11"
        "/share/backgrounds"
        "/share/hunspell"
        "/share/hwdata"
        "/share/runome"
        "/share/runome-shell"
        "/share/sounds"
        "/share/wallpapers"
        "/share/zoneinfo"
      ];
      environment.sessionVariables.XDG_DATA_DIRS = [ "${settings}/share/gsettings-schemas/runome" ];
      fonts.packages = with pkgs; [
        adwaita-fonts
        noto-fonts
      ];

      hardware.bluetooth.enable = lib.mkDefault true;
      hardware.graphics.enable = true;
      networking.networkmanager.enable = lib.mkDefault true;
      programs.dconf.enable = true;
      programs.xwayland.enable = true;
      security.polkit.enable = true;
      security.rtkit.enable = lib.mkDefault true;
      services.dbus.packages = [ runome ];
      services.displayManager.sessionPackages = [ runome ];
      services.gnome.gnome-keyring.enable = lib.mkDefault true;
      services.gvfs.enable = lib.mkDefault true;
      services.pipewire = {
        enable = lib.mkDefault true;
        alsa.enable = lib.mkDefault true;
        pulse.enable = lib.mkDefault true;
      };
      services.upower.enable = lib.mkDefault true;
      systemd.packages = [ runome ];
      xdg.portal = {
        enable = true;
        configPackages = [ runome ];
        extraPortals = [
          runome
          pkgs.xdg-desktop-portal-gtk
        ];
      };

      security.pam.services.runome-unlock.text = ''
        auth     include login
        account  include login
      '';
    }

    (lib.mkIf isLoginScreen {
      services.accounts-daemon.enable = lib.mkDefault true;
      services.displayManager.enable = true;
      security.pam.services = {
        rdm-greeter.text = ''
          auth     required ${pkgs.pam}/lib/security/pam_permit.so
          account  required ${pkgs.pam}/lib/security/pam_permit.so
          password required ${pkgs.pam}/lib/security/pam_deny.so
          session  required ${pkgs.pam}/lib/security/pam_env.so conffile=/etc/pam/environment readenv=0
          session  optional ${config.systemd.package}/lib/security/pam_systemd.so
        '';
        rdm-password.text = ''
          auth     required ${pkgs.pam}/lib/security/pam_succeed_if.so user != root quiet
          auth     include login
          account  include login
          password include login
          session  include login
        '';
        rdm-autologin.text = ''
          auth     required ${pkgs.pam}/lib/security/pam_succeed_if.so user != root quiet
          auth     requisite ${pkgs.pam}/lib/security/pam_nologin.so
          auth     required ${pkgs.pam}/lib/security/pam_permit.so
          account  include login
          password required ${pkgs.pam}/lib/security/pam_deny.so
          session  include login
        '';
      };

      users.groups.rdm = { };
      users.users.rdm = {
        description = "RUNOME login screen";
        group = "rdm";
        home = "/var/lib/rdm/greeter";
        isSystemUser = true;
      };
      systemd.tmpfiles.rules = [ "d /var/lib/rdm/greeter 0700 rdm rdm -" ];

      systemd.defaultUnit = "graphical.target";
      systemd.services."autovt@tty1".enable = false;
      systemd.services."getty@tty1".enable = false;
      systemd.services.rdm = {
        description = "RUNOME login manager";
        aliases = [ "display-manager.service" ];
        wantedBy = [ "graphical.target" ];
        wants = [ "dbus.socket" ];
        after = [
          "accounts-daemon.service"
          "dbus.socket"
          "plymouth-quit.service"
          "systemd-user-sessions.service"
        ];
        environment = {
          PATH = lib.mkForce "/run/current-system/sw/bin";
          XDG_DATA_DIRS = "${config.services.displayManager.sessionData.desktops}/share";
        };
        # A change of the configuration must not end the sessions of users.
        restartIfChanged = false;
        unitConfig = {
          StartLimitIntervalSec = 60;
          StartLimitBurst = 2;
        };
        serviceConfig = {
          ExecStart = ''${runome}/lib/rdm/rdm --greeter "${runome}/bin/runome-shell --greeter"'';
          Restart = "on-failure";
          KillMode = "mixed";
          KeyringMode = "shared";
          RuntimeDirectory = "rdm";
          RuntimeDirectoryMode = "0711";
          StateDirectory = "rdm";
          StateDirectoryMode = "0711";
        };
      };
    })
  ];
}
