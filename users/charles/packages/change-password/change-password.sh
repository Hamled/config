# Change the login, keyring, and LUKS passwords to one new password.
# Executables in ~/.config/change-password/hooks.d run before the change.
# If one exits with a nonzero status, nothing changes.
# The old password keeps opening the disk until you run --remove-old.
# default.nix sets LUKS_DEVICE, PASSWORD_COMMAND, and the strict shell options.

keyring=$HOME/.local/share/keyrings/login.keyring
hooks_dir=${XDG_CONFIG_HOME:-$HOME/.config}/change-password/hooks.d
cryptsetup=$(type -P cryptsetup)
new="" current="" old="" # ask_secret sets current and old

die() {
  printf 'change-password: %s\n' "$*" >&2
  exit 1
}

ask_secret() { # variable name, prompt
  IFS= read -rsp "$2: " "$1" || die "no input"
  echo
}

# Passwords go through stdin only, because other users can read arguments.
unlock_sudo() { printf '%s\n' "$current" | sudo -S -p '' -v; }
opens_disk() {
  printf '%s' "$1" |
    sudo "$cryptsetup" open --test-passphrase --key-file=- "$LUKS_DEVICE"
}
keyring_mtime() { stat -c %y "$keyring" 2>/dev/null || true; }

ask_current() {
  ask_secret current "Current password"
  sudo -k # a cached approval would let a wrong password pass
  trap 'sudo -k' EXIT # do not leave sudo open in this terminal
  unlock_sudo || die "the current password is not your login password; nothing changed"
  opens_disk "$current" ||
    die "the current password does not open $LUKS_DEVICE; nothing changed"
}

[[ $EUID -ne 0 ]] || die "run this as your own user, not as root"

case "$#:${1-}" in
  0:) ;;
  1:--remove-old)
    # The current password must open the disk, so a working key always stays.
    ask_current
    ask_secret old "Old password to remove from the disk"
    [[ -n $old ]] || die "no old password; nothing changed"
    [[ $old != "$current" ]] || die "that is the current password; nothing changed"
    printf '%s' "$old" |
      sudo "$cryptsetup" luksRemoveKey --batch-mode --key-file=- "$LUKS_DEVICE" ||
      die "the disk did not remove that password"
    echo "Old disk password: removed"
    exit
    ;;
  *) die "usage: change-password [--remove-old]" ;;
esac

# This command talks to the user on stderr and prints only the password to stdout.
echo "Select a new password:"
new=$("$PASSWORD_COMMAND") || die "no new password; nothing changed"
[[ -n $new && $new != *$'\n'* ]] ||
  die "$PASSWORD_COMMAND did not print one line; nothing changed"
echo "New password selected."

# Test the current password everywhere before anything changes.
ask_current
[[ $new != "$current" ]] || die "the new password is the same as the current one"

# Hooks change the password in other places. They run first, so that one that
# fails stops the change. A broken link counts as a failure, not as no hook.
sudo -k # hooks can take minutes, and they must not get root
for hook in "$hooks_dir"/*; do
  [[ -e $hook || -L $hook ]] || continue # the directory is missing or empty
  "$hook" || die "$hook failed; nothing changed on this machine"
done
[[ ! -t 1 ]] || printf '\e[H\e[2J\e[3J' # remove the passwords from the terminal
echo "Updating password..." # the disk steps take several seconds

# Open sudo again after the hooks.
unlock_sudo || die "sudo failed; nothing changed on this machine"
trap '' INT # do not stop between the changes

# The disk goes before passwd, because adding a key cannot lock you out.
# Skip a password that already has a key slot, so that one removal is enough.
if ! opens_disk "$new" 2>/dev/null; then
  printf '%s\n' "$current" "$new" |
    sudo "$cryptsetup" luksAddKey --batch-mode "$LUKS_DEVICE" ||
    die "the disk did not accept the new password; nothing changed on this machine"
  opens_disk "$new" ||
    die "the new password does not open the disk, but the old one still does; your login password did not change"
fi
echo "Disk password: added"

before=$(keyring_mtime)
printf '%s\n' "$current" "$new" "$new" | passwd ||
  die "passwd failed; your login password is still the old one, and the disk accepts both"
echo "Login password: changed"

if [[ $(keyring_mtime) != "$before" ]]; then
  echo "Keyring password: changed"
else
  echo "WARNING: the keyring password did not change" >&2
fi

echo "The old password still opens the disk. To remove it later, run:"
echo "  change-password --remove-old"
