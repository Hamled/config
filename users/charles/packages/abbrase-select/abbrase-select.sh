# Show abbrase passwords, let the user choose one, and print it to stdout.
# Everything else goes to stderr, so a caller can capture only the password.

die() {
  printf 'abbrase-select: %s\n' "$*" >&2
  exit 1
}

ask_secret() { # variable name, prompt
  IFS= read -rsp "$2: " "$1" || die "no input"
  echo >&2
}

new="" again="" # ask_secret sets these

read -rp "Bits of entropy [60]: " bits || die "no input"
bits=${bits:-60}
[[ $bits =~ ^[1-9][0-9]{0,2}$ ]] || die "enter a number from 1 to 999"

while true; do
  abbrase $(((bits + 9) / 10)) >&2 # each trigram has 10 bits, so round up
  ask_secret new "New password (blank for another set)"
  [[ -n $new ]] || continue
  ask_secret again "New password again"
  [[ $new != "$again" ]] || break
  read -rp "The passwords do not match. Press Enter for another set." || die "no input"
done

printf '%s\n' "$new"
