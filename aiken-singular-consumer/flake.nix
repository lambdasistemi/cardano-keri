{
  description = "Pinned Aiken checks: the consumer of the published Singular registry package (#477) and the onchain project's tests and mutation controls";

  inputs = {
    # The nixpkgs revision every onchain recipe takes its Aiken compiler from.
    nixpkgs.url = "github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46";
    singular = {
      url = "github:lambdasistemi/singular/d69ab005c3b710aeebf033d3c5cd08c56feb5643";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      singular,
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      # The consumer's own sources: manifest, lock and compatibility tests.
      consumer = pkgs.lib.cleanSourceWith {
        src = ./.;
        filter =
          path: _type:
          !(builtins.elem (builtins.baseNameOf path) [
            "build"
            ".git"
            "result"
          ]);
      };
      # The reusable KERI libraries, staged as the consumer's own library so
      # their modules compile in one graph with the Singular package.
      keriLibrary = ../onchain/lib;
      stdlib = pkgs.fetchFromGitHub {
        owner = "aiken-lang";
        repo = "stdlib";
        rev = "v2.2.0";
        hash = "sha256-BDaM+JdswlPasHsI03rLl4OR7u5HsbAd3/VFaoiDTh4=";
      };
      merkle-patricia-forestry = pkgs.fetchFromGitHub {
        owner = "aiken-lang";
        repo = "merkle-patricia-forestry";
        rev = "v2.1.0";
        hash = "sha256-c+ZM1bvR0Zpuz5hCB+F6VWfDThagBHxgoNWHvEUQT/4=";
      };
      cardano-mpfs-onchain = pkgs.fetchFromGitHub {
        owner = "cardano-foundation";
        repo = "cardano-mpfs-onchain";
        rev = "v0.1.0";
        hash = "sha256-1NplnTMCKeK7ZasAmn+28bGM6CcWqJp7SvBqhCkuSJM=";
      };
      # The onchain project as the repository holds it: nothing that is not a source of it, so a change elsewhere does not change what the
      # checks below are keyed on.
      onchainSource = pkgs.lib.cleanSourceWith {
        src = ../onchain;
        filter = path: _type: !(builtins.elem (builtins.baseNameOf path) [ "build" ".git" "result" ]);
      };
      # onchain/ with every dependency staged where Aiken looks for a downloaded package (what onchain/stage-dependencies.sh and the
      # compiler's own download do on a runner), so that nothing is fetched while a check runs.
      onchainStaged = pkgs.runCommand "onchain-staged" { } ''
        cp -r ${onchainSource} $out
        chmod -R u+w $out
        packages=$out/build/packages
        mkdir -p $packages
        cp -r ${stdlib} $packages/aiken-lang-stdlib
        cp -r ${merkle-patricia-forestry} $packages/aiken-lang-merkle-patricia-forestry
        cp -r ${cardano-mpfs-onchain} $packages/cardano-foundation-cardano-mpfs-onchain
        cp -r ${singular}/onchain $packages/singular-registry
        rm -rf $packages/singular-registry/build
        cat > $packages/packages.toml <<'EOF'
        [[packages]]
        name = "aiken-lang/stdlib"
        version = "v2.2.0"
        requirements = []
        source = "github"

        [[packages]]
        name = "cardano-foundation/cardano-mpfs-onchain"
        version = "v0.1.0"
        requirements = []
        source = "github"

        [[packages]]
        name = "aiken-lang/merkle-patricia-forestry"
        version = "v2.1.0"
        requirements = []
        source = "github"

        [[packages]]
        name = "singular/registry"
        version = "0.0.0"
        requirements = []
        source = "github"
        EOF
        chmod -R u+w $out
      '';
      # The compiler prints no diagnostics without a terminal, so a failed run is followed by a compile-only run under a pseudo-terminal.
      aikenEnvironment = [
        pkgs.aiken
        pkgs.nodejs
        pkgs.util-linux
        pkgs.coreutils
      ];
      onchainCheck =
        name: text:
        pkgs.runCommand name { nativeBuildInputs = aikenEnvironment; } ''
          export HOME="$TMPDIR/home" NO_COLOR=1
          mkdir -p "$HOME"
          aiken --version
          ${text}
          touch "$out"
        '';
      # The mutation controls read the repository as scripts/ and onchain/ side by side.
      onchainMutants =
        script:
        onchainCheck "onchain-${script}" ''
          mkdir -p work/scripts
          cp ${../scripts + "/${script}.mjs"} work/scripts/${script}.mjs
          cp -r ${onchainStaged} work/onchain
          chmod -R u+w work/onchain
          cd work
          node scripts/${script}.mjs
        '';
      checker = pkgs.writeShellApplication {
        name = "aiken-singular-consumer-check";
        runtimeInputs = [
          pkgs.aiken
          pkgs.coreutils
          pkgs.findutils
          pkgs.gawk
          pkgs.gnugrep
          pkgs.gnused
          pkgs.diffutils
          pkgs.jq
          pkgs.util-linux
        ];
        text = ''
          exec bash ${./check.sh} \
            ${consumer} ${keriLibrary} ${singular} ${stdlib} ${merkle-patricia-forestry} \
            ${self.rev or self.dirtyRev or "uncommitted"} \
            ${singular.rev} ${singular.narHash} \
            "$@"
        '';
      };
    in
    {
      packages.${system}.aiken = pkgs.aiken;
      apps.${system}.aiken-singular-consumer = {
        type = "app";
        program = pkgs.lib.getExe checker;
      };
      checks.${system} = {
        aiken-singular-consumer = pkgs.runCommand "aiken-singular-consumer" { } ''
          ${pkgs.lib.getExe checker} "$out"
        '';
        # The tests and the type check of the onchain project, against the staged dependencies.
        onchain-check = onchainCheck "onchain-check" ''
          cp -r ${onchainStaged} onchain
          chmod -R u+w onchain
          cd onchain
          aiken check || {
            status=$?
            script -qec "aiken check -m 'no_such_module_selects_no_test'" /dev/null < /dev/null || true
            exit "$status"
          }
        '';
        onchain-freeze-mutants = onchainMutants "check-freeze-mutants";
        onchain-topup-mutants = onchainMutants "check-topup-mutants";
        onchain-deposit-mutants = onchainMutants "check-deposit-mutants";
      };
    };
}
