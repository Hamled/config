{
  runCommand,
  abbrase-select,
}:
runCommand "abbrase-select-test" {nativeBuildInputs = [abbrase-select];} ''
  # A word list in the current directory must have no effect.
  echo planted > wordlist_bigrams.txt

  choose() { printf "$1" | abbrase-select 2>err; }

  # 41 bits round up to 50. The blank and the mismatch each give another set.
  [ "$(choose '41\n\none\ntwo\n\nmy pass\\word\nmy pass\\word\n')" = 'my pass\word' ]
  [ "$(grep -c '^Generating 32 passwords with 50 bits' err)" = 3 ]

  [ "$(choose '\nabc\nabc\n')" = abc ]
  grep -q 'with 60 bits' err

  for input in "" 'x\n' '0\n' '50\n' '50\nabc\n'; do
    if got=$(choose "$input"); then echo "accepted: $input"; exit 1; fi
    [ -z "$got" ]
  done
  touch $out
''
