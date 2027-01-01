# Change the login, keyring, and LUKS passwords to one new password.
# Executables in ~/.config/change-password/hooks.d run before the change.
# If one exits with a nonzero status, nothing changes.
# The old password keeps opening the disk until you run --remove-old.
# default.nix sets LUKS_DEVICE and the strict shell options.

abbrase=$HOME/src/abbrase/abbrase
keyring=$HOME/.local/share/keyrings/login.keyring
hooks_dir=${XDG_CONFIG_HOME:-$HOME/.config}/change-password/hooks.d
cryptsetup=$(type -P cryptsetup)
new="" again="" current="" old="" # ask_secret sets these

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
  sudo -k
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

[[ -x $abbrase ]] || die "$abbrase is missing"

read -rp "Number of trigrams, 10 bits of entropy each [5]: " trigrams
trigrams=${trigrams:-5}
[[ $trigrams =~ ^[1-9][0-9]?$ ]] || die "enter a number from 1 to 99"

while true; do
  "$abbrase" "$trigrams"
  ask_secret new "New password (blank for another set)"
  [[ -n $new ]] || continue
  ask_secret again "New password again"
  [[ $new != "$again" ]] || break
  read -rp "The passwords do not match. Press Enter for another set."
done

# Test the current password everywhere before anything changes.
ask_current
[[ $new != "$current" ]] || die "the new password is the same as the current one"

# Hooks change the password in other places. They run first, so that one that
# fails stops the change. A broken link counts as a failure, not as no hook.
for hook in "$hooks_dir"/*; do
  [[ -e $hook || -L $hook ]] || continue # the directory is missing or empty
  "$hook" || die "$hook failed; nothing changed on this machine"
done
[[ ! -t 1 ]] || printf '\e[H\e[2J\e[3J' # remove the passwords from the terminal

# A hook can outlast the sudo session.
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
