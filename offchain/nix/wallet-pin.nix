# The commit of cardano-wallet-tools a cabal.project pins: the program that
# mounts the wallet tree states it as the commit of the wallet library it
# embeds. The pin is read from the project file, so there is one place to
# move it.
{ lib }:
cabalProject:
let
  lines = lib.splitString "\n" (builtins.readFile cabalProject);
  at = lib.lists.findFirstIndex (l:
    l == "  location: https://github.com/lambdasistemi/cardano-wallet-tools")
    null lines;
  tag = lib.removePrefix "  tag: " (builtins.elemAt lines (at + 1));
in assert at != null; assert builtins.match "[0-9a-f]{40}" tag != null; tag
