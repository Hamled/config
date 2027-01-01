{
  lib,
  writeShellApplication,
  coreutils,
  cryptsetup,
  luksDevice,
}:
writeShellApplication {
  name = "change-password";

  # sudo and passwd come from /run/wrappers, because they need setuid.
  runtimeInputs = [coreutils cryptsetup];
  runtimeEnv.LUKS_DEVICE = luksDevice;

  text = builtins.readFile ./change-password.sh;

  meta = {
    description = "Change the login, keyring, and LUKS passwords together";
    platforms = lib.platforms.linux;
  };
}
