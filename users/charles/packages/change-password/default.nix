{
  lib,
  writeShellApplication,
  coreutils,
  cryptsetup,
  luksDevice,
  # Path of an executable that prints the new password to stdout.
  passwordCommand,
}:
writeShellApplication {
  name = "change-password";

  # sudo and passwd come from /run/wrappers, because they need setuid.
  runtimeInputs = [coreutils cryptsetup];
  runtimeEnv = {
    LUKS_DEVICE = luksDevice;
    PASSWORD_COMMAND = passwordCommand;
  };

  text = builtins.readFile ./change-password.sh;

  meta = {
    description = "Change the login, keyring, and LUKS passwords together";
    platforms = lib.platforms.linux;
  };
}
