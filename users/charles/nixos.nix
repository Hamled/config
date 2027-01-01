{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: {
  users.users.charles = {
    description = "Charles Ellis";
    isNormalUser = true;

    extraGroups = [
      "wheel"
      "networkmanager"
      "audio"
      "video"
      "docker"
      "wireshark"
      "libvirtd"
      "openvpn"
    ];

    packages = [
      (pkgs.callPackage ./packages/change-password {
        luksDevice = config.boot.initrd.luks.devices.sys.device;
        passwordCommand = lib.getExe (pkgs.callPackage ./packages/abbrase-select {
          abbrase = pkgs.callPackage ./packages/abbrase {};
        });
      })
    ];

    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICrtf2GddsSshWOjrpKK1uAq5MG9bsywctp8bTfwHSCl charles@hana"
    ];
  };

  environment.variables = {EDITOR = "vim";};

  programs.ssh.startAgent = true;
  programs.openvpn3.enable = true;

  security.pam.services.swaylock = {};

  # Make `passwd` change the keyring password too. The NixOS default for
  # pam_unix is "sufficient", which ends the stack before pam_gnome_keyring runs.
  security.pam.services.passwd = {
    enableGnomeKeyring = true;
    rules.password.unix.control = lib.mkForce "required";
  };

  # Log in via greetd + tuigreet on tty1, then launch Sway
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd sway";
      user = "greeter";
    };
  };
}
