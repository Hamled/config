{
  writeShellApplication,
  abbrase,
}:
writeShellApplication {
  name = "abbrase-select";
  runtimeInputs = [abbrase];
  text = builtins.readFile ./abbrase-select.sh;
  meta.description = "Choose a password from abbrase candidates and print it";
}
