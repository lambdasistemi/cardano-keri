{
  description = "The wallet cwt, built from its release tag: what the signer's journey page and its hosted checks run";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46";
    # cardano-wallet-tools release 0.10.0 (tag commit c33a70051c9026e4edb9b27916bacdbe944c0c3a). The page names this release; moving the tag here moves the checks with it.
    cardano-wallet-tools.url = "github:lambdasistemi/cardano-wallet-tools/v0.10.0";
    # cardano-wallet-tools release 0.2.0 (tag commit cb9ba31c544b65df35a6ab11031094c67c57c230): the release that `ckeri wallet` mounts, the pin of offchain/cabal.project.
    # The page shows what it does with a bundle of version 2; the check requires this to be the commit the cabal pin names.
    cardano-wallet-tools-mounted.url = "github:lambdasistemi/cardano-wallet-tools/v0.2.0";
  };

  outputs =
    { nixpkgs, cardano-wallet-tools, cardano-wallet-tools-mounted, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      cwt = cardano-wallet-tools.packages.${system}.cwt;
      # the older release under another name, so that both are on one PATH
      cwtMounted = pkgs.runCommand "cwt-mounted" { } ''
        mkdir -p $out/bin
        ln -s ${cardano-wallet-tools-mounted.packages.${system}.cwt}/bin/cwt $out/bin/cwt-mounted
      '';
    in
    {
      # `cwt sign` run inside a Nix build, whose sandbox has no network and no home: the offline proof of the page for a machine that does not allow user
      # namespaces (`unshare -rn`). The input is a folder holding the bundle, the package, the overlay, the key and `argv`, the arguments of `cwt`, one per line.
      lib.${system}.offlineSign =
        input:
        pkgs.runCommand "offline-sign" { nativeBuildInputs = [ cwt pkgs.coreutils pkgs.gawk ]; } ''
          mkdir -p $out
          # what the build can see of the machine: the network interfaces and the home directory. The check reads these and refuses a build that saw a network
          # (a Nix with its sandbox off) or a home, so that the page's claim of a run with no network is shown, not assumed.
          awk 'NR > 2 { sub(":", "", $1); print $1 }' /proc/net/dev > $out/interfaces
          if [ -e "$HOME" ]; then echo present > $out/home; else echo absent > $out/home; fi
          cp -r ${input} work
          chmod -R u+w work
          cd work
          mapfile -t args < argv
          set +e
          cwt "''${args[@]}" > $out/stdout 2> $out/stderr
          echo $? > $out/status
          set -e
          if [ -d offline-witnesses ]; then ls offline-witnesses > $out/listing; fi
        '';

      packages.${system} = {
        inherit cwt;
        # What the hosted checks run under: the released cwt, and the tools the check scripts use, and nothing of the host's.
        shell = pkgs.buildEnv {
          name = "signer-journey-tools";
          paths = [
            cwt
            cwtMounted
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
