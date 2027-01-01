{
  name = "change-password";

  nodes.machine = {
    config,
    lib,
    pkgs,
    ...
  }: {
    # Test the real passwd rules, not a copy.
    security.pam.services.passwd =
      (import ../../nixos.nix {
        inherit config lib pkgs;
        inputs = {};
      }).security.pam.services.passwd;
    virtualisation.emptyDiskImages = [64];
    services.gnome.gnome-keyring.enable = true;
    environment.systemPackages = [pkgs.cryptsetup];
    users.users.charles = {
      isNormalUser = true;
      initialPassword = "oldsecret";
      extraGroups = ["wheel"];
      packages = [
        (pkgs.callPackage ./. {
          luksDevice = "/dev/vdb";
          passwordCommand = lib.getExe (pkgs.callPackage ../abbrase-select {abbrase = pkgs.callPackage ../abbrase {};});
        })
      ];
    };
  };

  testScript = ''
    def login(tty, password):
        machine.send_key(f"alt-f{tty}")
        machine.wait_for_unit(f"getty@tty{tty}.service")
        machine.wait_until_tty_matches(tty, "login: ")
        machine.send_chars("charles\n")
        machine.wait_until_tty_matches(tty, "Password: ")
        machine.send_chars(password + "\n")
        machine.wait_until_succeeds("pgrep -u charles gnome-keyring")
        as_user("gnome-keyring-daemon --start --components=secrets")

    def as_user(command):
        env = "XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"
        return machine.succeed(f"su - charles -c '{env} {command}'")

    def assert_unlocked():
        out = as_user("busctl --user get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked")
        assert out.strip() == "b false", out

    def opens(password):
        return machine.execute(f"printf {password} | cryptsetup open --test-passphrase --key-file=- /dev/vdb")[0] == 0

    def run(answers, status, args=""):
        machine.succeed(f"printf '{answers}' > /tmp/answers")
        code, out = machine.execute(f"su - charles -c 'XDG_RUNTIME_DIR=/run/user/1000 change-password {args}' < /tmp/answers 2>&1")
        print(out)
        assert code == status, code
        return out

    machine.wait_for_unit("multi-user.target")
    machine.succeed("printf oldsecret | cryptsetup luksFormat -q --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file=- /dev/vdb")
    login(1, "oldsecret")
    assert_unlocked()

    with subtest("no new password changes nothing"):
        assert "no new password" in run("not a number\\n", 1)
        assert opens("oldsecret")

    with subtest("a wrong current password changes nothing"):
        run("\\nphyeigdolrejutt\\nphyeigdolrejutt\\nwrong\\n", 1)
        assert opens("oldsecret")

    hooks = "/home/charles/.config/change-password/hooks.d"
    machine.succeed(f"install -d -o charles {hooks}")

    with subtest("a hook that fails changes nothing"):
        machine.succeed(f"printf '#!/bin/sh\\nexit 3\\n' > {hooks}/site; chmod +x {hooks}/site")
        run("\\nphyeigdolrejutt\\nphyeigdolrejutt\\noldsecret\\n", 1)
        assert opens("oldsecret") and not opens("phyeigdolrejutt")

    with subtest("a broken hook link changes nothing"):
        machine.succeed(f"ln -sf /missing {hooks}/site")
        run("\\nphyeigdolrejutt\\nphyeigdolrejutt\\noldsecret\\n", 1)
        assert opens("oldsecret") and not opens("phyeigdolrejutt")

    # This hook also proves that a hook can ask the user a question.
    machine.succeed(f"rm {hooks}/site; printf '#!/bin/sh\\nread -r a; [ \"$a\" = yes ]\\n' > {hooks}/site; chmod +x {hooks}/site")

    with subtest("a blank entry gives another set, then all passwords change"):
        out = run("60\\n\\nphyeigdolrejutt\\nphyeigdolrejutt\\noldsecret\\nyes\\n", 0)
        assert out.count("with 60 bits") == 2
        messages = ["Select a new password:", "New password selected.", "Updating password...", "Disk password: added"]
        positions = [out.index(message) for message in messages]
        assert positions == sorted(positions), positions
        assert "Keyring password: changed" in out
        assert opens("phyeigdolrejutt") and opens("oldsecret")

    with subtest("the new login password unlocks the keyring"):
        machine.succeed("loginctl terminate-user charles")
        machine.wait_until_fails("pgrep -u charles")
        login(2, "phyeigdolrejutt")
        assert_unlocked()

    with subtest("removal refuses the current password, an unknown one, and a wrong login"):
        run("phyeigdolrejutt\\nphyeigdolrejutt\\n", 1, "--remove-old")
        run("phyeigdolrejutt\\nunknown\\n", 1, "--remove-old")
        run("oldsecret\\nphyeigdolrejutt\\n", 1, "--remove-old")
        assert opens("phyeigdolrejutt") and opens("oldsecret")

    with subtest("removal leaves only the new disk password"):
        run("phyeigdolrejutt\\noldsecret\\n", 0, "--remove-old")
        assert opens("phyeigdolrejutt") and not opens("oldsecret")
  '';
}
