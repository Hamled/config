{
  lib,
  stdenv,
  fetchFromGitHub,
}:
stdenv.mkDerivation {
  pname = "abbrase";
  version = "0-unstable-2026-06-23";

  src = fetchFromGitHub {
    owner = "rmmh";
    repo = "abbrase";
    rev = "c9a6d61abe7f7276bac14688cf1a1ea93a4987ba";
    hash = "sha256-0eS5Dsb743th0LCPk7/ik0c6yGisF7ReCdjEJKkB214=";
  };

  # abbrase reads its word list from the current directory first. Use only the
  # installed list, because a planted one could make the passwords weak.
  postPatch = ''
    substituteInPlace abbrase.c --replace-fail \
      '*graph_filename = "wordlist_bigrams.txt"' \
      "*graph_filename = \"$out/share/abbrase/wordlist_bigrams.txt\""
  '';

  makeFlags = ["PREFIX=${placeholder "out"}"];

  meta = {
    description = "Abbreviated passphrase generator";
    homepage = "https://github.com/rmmh/abbrase";
    license = with lib.licenses; [mit cc-by-30];
    mainProgram = "abbrase";
    platforms = lib.platforms.unix;
  };
}
