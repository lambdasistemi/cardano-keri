{
  description = "The wallet cwt, built from its release tag: what the signer's journey page and its hosted checks run";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46";
    # cardano-wallet-tools release 0.9.1 (tag commit c9a6c019d6b4bfffe31483ae108277538b90d013). The page names this release; moving the tag here moves the checks with it.
    cardano-wallet-tools.url = "github:lambdasistemi/cardano-wallet-tools/v0.9.1";
  };

  outputs =
    { nixpkgs, cardano-wallet-tools, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      cwt = cardano-wallet-tools.packages.${system}.cwt;
    in
    {
      packages.${system} = {
        inherit cwt;
        # What the hosted checks run under: the released cwt, and the tools the check scripts use, and nothing of the host's.
        shell = pkgs.buildEnv {
          name = "signer-journey-tools";
          paths = [
            cwt
            pkgs.bashInteractive
            pkgs.coreutils
            pkgs.diffutils
            pkgs.findutils
            pkgs.gawk
            pkgs.gnugrep
            pkgs.gnused
            pkgs.jq
            pkgs.python3
            pkgs.util-linux
          ];
        };
      };
    };
}
