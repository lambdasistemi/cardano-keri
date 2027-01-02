{
  description = "cardano-keri Haskell library (Ed25519 + CESR, wasm-portable)";
  inputs = {
    haskellNix.url =
      "github:input-output-hk/haskell.nix/8b447d7f57d62fab9249f79bb916bc891e29b9d0";
    nixpkgs.follows = "haskellNix/nixpkgs-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    iohkNix = {
      url = "github:input-output-hk/iohk-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    CHaP = {
      url = "github:intersectmbo/cardano-haskell-packages?ref=repo";
      flake = false;
    };
    # Tracked onchain sources for the flake-owned Aiken blueprint derivation.
    # Resolved via the repo git tree (gitignore-respecting); the blueprint
    # derivation additionally filters it through cleanSourceWith so its source
    # is tracked Aiken sources only — no build/ or plutus.json.
    onchain = {
      url = "path:../onchain";
      flake = false;
    };
    # The test release of the example consumer (a project of its own, outside the
    # shipped blueprint): the local-chain specifications apply it with a short
    # waiting time. Only the e2e wiring below reads it.
    onchainTestRelease = {
      url = "path:../onchain-test-release";
      flake = false;
    };
    # deploy/preprod as its own flake input (repo-root, outside offchain/'s own
    # `src`). No consumer remains since the endpoint board's read side was
    # removed; the input stays only because dropping it rewrites flake.lock.
    deployPreprod = {
      url = "path:../deploy/preprod";
      flake = false;
    };
    # cardano-node 10.7.0 provides the node binary the withDevnet e2e smoke
    # spawns (runtime input only — never a Cabal source-repository-package).
    cardano-node.url = "github:IntersectMBO/cardano-node/10.7.0";
    # Pinned cardano-node-clients (owns the `devnet` sublibrary): the source
    # supplies E2E_GENESIS_DIR; the rev matches the cabal.project pin.
    cardano-node-clients = {
      url =
        "github:lambdasistemi/cardano-node-clients/a10cdb73317a2b6d5375b216f72f40b71736e648";
      flake = false;
    };
    # Singular's own development chain, with the Koios-shaped provider in front of it (its `devnet` package): what the registry commands' write
    # journeys run against. The revision is the one of the cabal pin; the check `singular-pin-agreement` fails when the two differ.
    singularDevnet.url =
      "github:lambdasistemi/singular/5ec8ec77353336e543146a5deed3a97f32bbe631?dir=offchain";
    # The deployment blueprint (plutus.json) Singular ships for its registry commands, built from the same revision: what Singular's own
    # `registry create` is given when a journey needs a bundle Singular wrote. Same revision as the input above, checked by `singular-pin-agreement`.
    singularBlueprint.url =
      "github:lambdasistemi/singular/5ec8ec77353336e543146a5deed3a97f32bbe631?dir=applications/open-datum/onchain";
    # cardano-ledger-rdf at its 0.7.2.0 release: its `cq-rdf` runs the shipped rule files (rules/) in checks and tests only; nothing the
    # packaged commands build depends on it.
    cardanoLedgerRdf.url =
      "github:lambdasistemi/cardano-ledger-rdf/586593f3aa393deccb8798f84307b950378c4a4f";
    # NixOS/bundlers provides toAppImage, toDEB, toRPM for Linux release
    # artifacts. Follows our nixpkgs so the bundlers share the same store.
    bundlers = {
      url = "github:NixOS/bundlers";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The compiled-UPLC tractability toolchain is acceptance-critical. Direct
    # sources name immutable revisions; their transitive inputs are bound by
    # flake.lock and audited by the runnable `blaster` surface.
    leanBlaster.url =
      "github:paolino/Lean-blaster/62d2d59abda37e90097e655b40e27545bba16f3c";
    lean4Nix.follows = "leanBlaster/lean4-nix";
    leanNixpkgs.follows = "leanBlaster/nixpkgs";
    plutusCoreBlaster = {
      url =
        "github:input-output-hk/PlutusCoreBlaster/7cf5a78c54b9694ef093bf49edb5d3799b2a49c9";
      flake = false;
    };
    cardanoLedgerApiBlaster = {
      url =
        "github:input-output-hk/CardanoLedgerApiBlaster/577e3eb03b5be09354cfdb1c0d0c12e9e16541a0";
      flake = false;
    };
    # #219 A4: the exact nixpkgs rev this repo's justfile already pins for
    # every aiken invocation (`check-onchain`, `aiken fmt`, every
    # `gen-*-vectors` recipe) — aiken v1.1.23. The flake's own `nixpkgs`
    # (haskellNix's `nixpkgs-unstable`) resolves `pkgs.aiken` to v1.1.21, a
    # DIFFERENT compiler than the one the rest of the repo validates
    # against; the blueprint derivation must use the same v1.1.23 the repo
    # already treats as canonical, not whatever `nixpkgs-unstable` happens
    # to carry.
    aikenNixpkgs.url =
      "github:NixOS/nixpkgs/753cc8a3a87467296ddd1fa93f0cc3e81120ee46";
    # The keripy admission acceptance check (#589): the hermetic keripy 1.3.5
    # environment (its own locked flake) and the Lean model, each as the flake
    # that already owns it, so the check runs the verdicts of the repository
    # as they are on this tree and a change to either is a change to the check.
    keriFixtures.url = "path:./test/keri-fixtures";
    leanModel.url = "path:../lean";
  };

  outputs = inputs@{ self, nixpkgs, flake-parts, haskellNix, iohkNix, CHaP
    , bundlers, leanBlaster, lean4Nix, leanNixpkgs, plutusCoreBlaster
    , cardanoLedgerApiBlaster, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-darwin" ];
      perSystem = { system, ... }:
        let
          pkgs = import nixpkgs {
            overlays = [
              iohkNix.overlays.crypto
              haskellNix.overlay
              iohkNix.overlays.haskell-nix-crypto
            ];
            inherit system;
          };

          leanNixPkgs = import leanNixpkgs {
            inherit system;
            overlays = [
              (lean4Nix.readToolchainFile {
                toolchain = leanBlaster.outPath + "/lean-toolchain";
                binary = true;
              })
              (_final: prev: {
                z3 = prev.z3.overrideAttrs {
                  version = "4.15.2";
                  src = prev.fetchFromGitHub {
                    owner = "Z3Prover";
                    repo = "z3";
                    rev = "z3-4.15.2";
                    hash =
                      "sha256-hUGZdr0VPxZ0mEUpcck1AC0MpyZMjiMw/kK8WX7t0xU=";
                  };
                };
              })
            ];
          };
          leanPkgs = leanNixPkgs.lean;
          cleanBlasterSource = pkgs.lib.cleanSourceWith {
            src = ./blaster;
            filter = path: type:
              let baseName = builtins.baseNameOf (toString path);
              in pkgs.lib.cleanSourceFilter path type && baseName != ".lake"
              && !(pkgs.lib.hasPrefix "result" baseName);
          };
          # #219 A4: the repo-pinned aiken (v1.1.23) — see the `aikenNixpkgs`
          # input comment. Used only by the blueprint derivation, so its
          # compiled bytecode matches what `just check-onchain`/`aiken fmt`/
          # every `gen-*-vectors` recipe already validates against.
          aikenPkgs = import inputs.aikenNixpkgs { inherit system; };

          # Tooling is pinned to the cabal.project hackage index-state so the
          # fourmolu/hlint versions used by `format` and `format-check` agree.
          indexState = "2026-04-17T00:00:00Z";
          toolArgs = name:
            {
              index-state = indexState;
            } // pkgs.lib.optionalAttrs (name == "cabal-fmt") {
              cabalProjectLocal = ''
                allow-newer: cabal-fmt:base
              '';
            };
          tool = name: pkgs.haskell-nix.tool "ghc9123" name (toolArgs name);

          # pkg-config native-lib overrides for the cardano-node-clients
          # closure (proven set copied from cardano-tx-tools). Without these
          # the dev shell / haskell.nix build cannot resolve lmdb, the VRF
          # sodium fork, or (on Linux) liburing for the io_uring block layer.
          fix-libs = { lib, pkgs, ... }:
            {
              packages.cardano-crypto-praos.components.library.pkgconfig =
                lib.mkForce [ [ pkgs.libsodium-vrf ] ];
              packages.cardano-crypto-class.components.library.pkgconfig =
                lib.mkForce [[
                  pkgs.libsodium-vrf
                  pkgs.secp256k1
                  pkgs.libblst
                ]];
              packages.cardano-lmdb.components.library.pkgconfig =
                lib.mkForce [ [ pkgs.lmdb ] ];
            } // lib.optionalAttrs
            (lib.elem system [ "x86_64-linux" "aarch64-linux" ]) {
              # liburing is Linux-only; gate on the outer `system` so the
              # override never references blockio-uring on Darwin.
              packages.blockio-uring.components.library.pkgconfig =
                lib.mkForce [ [ pkgs.liburing ] ];
            };

          # Singular names `../LICENSE` in the cabal files of its two provider packages (the interface and the adapter over haskell-lockness). In its repository that is `offchain/LICENSE`, the root of the `singularDevnet` input; a
          # package taken through a `subdir` is unpacked without its parent, so the file is copied to where the cabal file looks for it. Nothing
          # else of the package is touched. Own module: `fix-libs` below replaces `packages` whole on Linux.
          singular-license-file = { ... }: {
            packages.singular-ledger-provider.components.library.preConfigure =
              "cp ${inputs.singularDevnet}/LICENSE ../LICENSE";
            packages.lockness-ledger-provider.components.library.preConfigure =
              "cp ${inputs.singularDevnet}/LICENSE ../LICENSE";
            packages.lockness-ledger-provider.components.sublibs.test-support.preConfigure =
              "cp ${inputs.singularDevnet}/LICENSE ../LICENSE";
          };

          # The commit of cardano-wallet-tools the project pins, read from the project file: `ckeri --version` names the wallet library and the commit it was built from.
          walletCommit =
            import ./nix/wallet-pin.nix { inherit (pkgs) lib; } ./cabal.project;
          # Singular's stamp step, from the pinned Singular input: it writes the commit into the slot of Singular.CLI.Version and the wallet commit into the wallet library's slot, in a copy of the built executable.
          stamp = import "${inputs.singularDevnet}/nix/stamp-commit.nix" {
            inherit pkgs;
          };

          # The commit this tree stands at, which `ckeri --version` names: the revision of the git checkout, marked dirty when it has uncommitted changes, else unknown.
          # Read only when a stamped executable is built, so a commit never rebuilds the Haskell package.
          commit = self.rev or (self.dirtyRev or "unknown");

          # The files the packages are built from: the project and package descriptions, their licences, every Haskell file under each source directory, compiled or not, and the files the data-files
          # patterns name.
          # Nothing else in this folder is a build input (this flake, the demo wrapper, the shard scripts, the notes beside the fixtures), so editing it rebuilds no component. A file the build
          # needs that is not here fails the build: a module does not resolve, and a data-files pattern or a named file that matches nothing is refused.
          # It is given as a plain store path: haskell.nix filters a cleaned source value again, component by component.
          packageSource = let
            fs = pkgs.lib.fileset;
            modules = fs.fileFilter (file: file.hasExt "hs");
            inherit (pkgs) lib;
            # The data-files patterns, read from the package description so that there is one list: the lines under its data-files field, up to the blank line that ends it.
            patterns = let
              field = lib.elemAt (lib.splitString "\ndata-files:\n" (builtins.readFile ./cardano-keri.cabal)) 1;
            in map (lib.removePrefix "  ") (lib.splitString "\n" (lib.head (lib.splitString "\n\n" field)));
            # The files one pattern names: the file itself, or the files of its folder with its extension (`*` does not descend into folders).
            named = pattern:
              let
                folder = ./. + "/${dirOf pattern}";
                name = baseNameOf pattern;
                extension = lib.removePrefix "*" name;
                matches = file: type: type == "regular" && lib.hasSuffix extension file;
              in if lib.hasPrefix "*." name then
                map (file: folder + "/${file}") (lib.attrNames (lib.filterAttrs matches (builtins.readDir folder)))
              else
                [ (folder + "/${name}") ];
          in (fs.toSource {
            root = ./.;
            fileset = fs.unions ([
              ./cabal.project
              ./cardano-keri.cabal
              ./LICENSE
              ./keri-event-log/keri-event-log.cabal
              ./keri-event-log/LICENSE
            ] ++ lib.concatMap named patterns ++ map modules [
              ./keri-event-log
              ./app
              ./bundle-staging
              ./bundle-staging-test
              ./cli
              ./cli-test
              ./deployment
              ./deployment-test
              ./e2e
              ./lib
              ./query
              ./query-test
              ./registry-builders
              ./registry-commands
              ./registry-runtime
              ./test
              ./test-support
              ./wallet-docs
            ]);
          }).outPath;

          project = pkgs.haskell-nix.cabalProject' {
            name = "cardano-keri";
            src = packageSource;
            compiler-nix-name = "ghc9123";
            modules = [ fix-libs singular-license-file ];
            inputMap = { "https://chap.intersectmbo.org/" = CHaP; };
            shell = {
              tools = {
                cabal = toolArgs "cabal";
                fourmolu = toolArgs "fourmolu";
                hlint = toolArgs "hlint";
                cabal-fmt = toolArgs "cabal-fmt";
              };
              withHoogle = false;
              # lmdb + liburing + pkg-config so `cabal build` in the shell can
              # resolve the cardano-node-clients closure's native libs. liburing
              # is Linux-only — gate it on the declared systems so the shell
              # still evaluates on aarch64-darwin.
              buildInputs =
                [ pkgs.just pkgs.nixfmt-classic pkgs.lmdb pkgs.pkg-config ]
                ++ pkgs.lib.optionals
                (pkgs.lib.elem system [ "x86_64-linux" "aarch64-linux" ])
                [ pkgs.liburing ];
              # Make the in-shell `cabal build` resolve+build CHaP-offline (issue
              # #99, S9c) — i.e. with NO fetch of the secure https CHaP index
              # (hackage over http and the git SRP clones stay live). exactDeps has
              # haskell.nix generate a CABAL_CONFIG that pins the native-lib search
              # paths and the GHC package DB for this shell — the base cabal config
              # the shellHook below augments. It does NOT let cabal reuse the
              # prebuilt CHaP packages wholesale: cabal's solver cannot consume a
              # sublibrary (cardano-node-clients:devnet, io-classes:strict-stm, …)
              # from an already-installed unit, so the full gate must rebuild the
              # CHaP stack from source — which the nix-local CHaP repo (shellHook)
              # then supplies from local source, no CHaP fetch.
              exactDeps = true;
              # Give the in-shell cabal a Nix-LOCAL CHaP repository so the full
              # `cabal build all --enable-tests --project-file=cabal.project.devshell`
              # resolves the CHaP package set and builds the sublibrary-providing
              # stack (io-classes, typed-protocols, ouroboros-network,
              # cardano-node-clients:devnet, …) from LOCAL source, with NO network
              # fetch of the CHaP index (this is CHaP-offline, not fully
              # network-offline — see the hackage/git note below). cabal.project.devshell
              # drops the https CHaP `repository`; here we append a SECURE `file:`
              # repository of the same name pointing at the `CHaP` flake input in the
              # nix store (a complete cabal secure-repo layout: 01-index.tar.gz +
              # root/snapshot/timestamp.json + package/ sources). A secure `file:`
              # repo honours the CHaP index-state (so the solver sees the SAME
              # consistent snapshot as the packaged build — a `file+noindex` repo
              # would instead expose every version and mis-resolve), reads the
              # index/sources from the read-only store, and writes its generated
              # index cache under the explicit `remote-repo-cache`
              # (dist-newstyle/keri-repo-cache) set below — NOT $CABAL_DIR, since the
              # nix-store repo is read-only. We also re-declare hackage: exactDeps'
              # CABAL_CONFIG replaces cabal's default config, and a few CHaP-package
              # deps (e.g. transformers-except, a dep of ouroboros-network) live on
              # hackage; hackage is plain http, which the CHaP-empty runner CAN reach
              # (only the secure https CHaP index was ever the failure), and the
              # source-repository-package git clones stay live too. `just
              # devshell-offchain` and CI first update the package lists through
              # scripts/cabal-package-lists.sh (hackage over http + the local CHaP
              # index generated offline): CI in a step of its own, a recipe only
              # when a list is missing or older than the index-state. The
              # augmented config is written
              # under $PWD/dist-newstyle/, which is gitignored both at the repo root
              # (/dist-newstyle/) and under offchain/ (offchain/dist-newstyle/). root-keys
              # mirror offchain/cabal.project.
              shellHook = ''
                if [ -n "$CABAL_CONFIG" ] && [ -f "$CABAL_CONFIG" ]; then
                  mkdir -p "$PWD/dist-newstyle"
                  # Dedicated writable repo-index cache. cabal's secure-repo lock
                  # does not create its parent dir, so pre-create both repos'
                  # subdirs here (empty on a fresh checkout — the CHaP index is
                  # regenerated offline from the nix-local repo, hackage over http).
                  __keri_cache="$PWD/dist-newstyle/keri-repo-cache"
                  mkdir -p "$__keri_cache/hackage.haskell.org" \
                           "$__keri_cache/cardano-haskell-packages"
                  __keri_cfg="$PWD/dist-newstyle/keri-devshell-cabal.config"
                  cat "$CABAL_CONFIG" > "$__keri_cfg"
                  printf '%s\n' \
                    ''' \
                    "remote-repo-cache: $__keri_cache" \
                    ''' \
                    'repository hackage.haskell.org' \
                    '  url: http://hackage.haskell.org/' \
                    ''' \
                    'repository cardano-haskell-packages' \
                    "  url: file:${inputs.CHaP}" \
                    '  secure: True' \
                    '  root-keys:' \
                    '    3e0cce471cf09815f930210f7827266fd09045445d65923e6d0238a6cd15126f' \
                    '    443abb7fb497a134c343faf52f0b659bd7999bc06b7f63fa76dc99d631f9bea1' \
                    '    a86a1f6ce86c449c46666bda44268677abf29b5b2d2eb5ec7af903ec2f117a82' \
                    '    bcec67e8e99cabfa7764d75ad9b158d72bfacf70ca1d0ec8bc6b4406d1bf8413' \
                    '    c00aae8461a256275598500ea0e187588c35a5d5d7454fb57eac18d9edb86a56' \
                    '    d4a35cd3121aa00d18544bb0ac01c3e1691d618f462c46129271bccf39f7e8ee' \
                    >> "$__keri_cfg"
                  export CABAL_CONFIG="$__keri_cfg"
                fi
              '';
            };
          };

          unit-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.unit-tests;
          # #257: the focused chain-query algebra proof suite.
          chain-query-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.chain-query-tests;
          # #177: the packaged `ckeri` executable itself, top-level
          # (unlike e2eWiring.ckeriRunner below) so `backend-check` can prove
          # its --help/status surface without depending on the Aiken
          # blueprint e2eWiring exists for.
          # The reference the wallet help equality check compares `ckeri wallet` with: the `cwt` of the pinned cardano-wallet-tools, built from the same project plan as the program that mounts its tree.
          inherit (project.hsPkgs.cardano-wallet-tools.components.exes) cwt;
          # The wallet page of the documentation, printed from the mounted tree: docs/wallet.md must equal it.
          wallet-docs-exe =
            project.hsPkgs.cardano-keri.components.exes.wallet-docs;
          # #740: `ckeri wallet <command> --help` equals `cwt <command> --help` for every command of the tree, the program names the wallet library at the pinned commit, and the check refuses each planted difference.
          wallet-help-equality-check = pkgs.runCommand "wallet-help-equality" {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.coreutils
              pkgs.gawk
              pkgs.gnused
              pkgs.gnugrep
              pkgs.diffutils
            ];
          } ''
            bash ${
              ../scripts/check-wallet-help-equality.sh
            } --self-test ${ckeri-exe}/bin/ckeri ${cwt}/bin/cwt ${walletCommit}
            bash ${
              ../scripts/check-wallet-help-equality.sh
            } ${ckeri-exe}/bin/ckeri ${cwt}/bin/cwt ${walletCommit}
            touch "$out"
          '';
          # #732, #922: `ckeri --version` and every help page name the version and the commit the executable was built from, and the check refuses each planted defect.
          ckeri-version-commit-check = pkgs.runCommand "ckeri-version-commit" {
            nativeBuildInputs =
              [ pkgs.bash pkgs.coreutils pkgs.gnused pkgs.gnugrep ];
          } ''
            bash ${
              ../scripts/check-ckeri-version.sh
            } --self-test ${ckeri-exe}/bin/ckeri ${cabalVersion} ${commit}
            bash ${
              ../scripts/check-ckeri-version.sh
            } ${ckeri-exe}/bin/ckeri ${cabalVersion} ${commit}
            touch "$out"
          '';
          # #740: docs/wallet.md is the page of the mounted wallet tree, and the check refuses a page that differs.
          wallet-docs-check = pkgs.runCommand "wallet-docs" {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.coreutils
              pkgs.gnused
              pkgs.gnugrep
              pkgs.diffutils
            ];
          } ''
            bash ${
              ../scripts/check-wallet-docs.sh
            } ${wallet-docs-exe}/bin/wallet-docs ${../docs/wallet.md}
            touch "$out"
          '';
          ckeri-exe = stamp {
            exe = project.hsPkgs.cardano-keri.components.exes.ckeri;
            program = "ckeri";
            inherit commit walletCommit;
          };
          cli-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.cli-tests;
          # #621: the controls of the bundle check, and the window and the counts of the staging.
          bundle-staging-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.bundle-staging-tests;

          # writeShellApplication gives each runner a strict PATH — every
          # binary it calls must be listed in runtimeInputs.
          format-runner = pkgs.writeShellApplication {
            name = "format";
            runtimeInputs = [
              (tool "fourmolu")
              (tool "cabal-fmt")
              pkgs.findutils
              pkgs.nixfmt-classic
            ];
            text = ''
              mapfile -d "" hs_files < <(find . -name '*.hs' -not -path './dist-newstyle/*' -not -path './.direnv/*' -print0)
              for _ in 1 2 3; do
                fourmolu -i "''${hs_files[@]}"
              done
              find . -name '*.cabal' -not -path './dist-newstyle/*' -print0 | xargs -0 cabal-fmt -i
              find . -name '*.nix' -not -path './dist-newstyle/*' -print0 | xargs -0 nixfmt
            '';
          };
          format-check-runner = pkgs.writeShellApplication {
            name = "format-check";
            runtimeInputs =
              [ (tool "fourmolu") (tool "cabal-fmt") pkgs.findutils ];
            text = ''
              mapfile -d "" hs_files < <(find . -name '*.hs' -not -path './dist-newstyle/*' -not -path './.direnv/*' -print0)
              fourmolu -m check "''${hs_files[@]}"
              find . -name '*.cabal' -not -path './dist-newstyle/*' -print0 | xargs -0 cabal-fmt -c
            '';
          };
          hlint-runner = pkgs.writeShellApplication {
            name = "hlint";
            runtimeInputs = [ (tool "hlint") pkgs.findutils ];
            text = ''
              find . -name '*.hs' -not -path './dist-newstyle/*' -not -path './.direnv/*' -print0 | xargs -0 hlint
            '';
          };
          # Runs the compiled test binary — the false-green fix. `nix build`
          # on the raw test component only compiles it; this executes it.
          unit-tests-runner = pkgs.writeShellApplication {
            name = "unit-tests";
            text = ''
              exec ${unit-tests-exe}/bin/unit-tests "$@"
            '';
          };
          # Sandbox check that INVOKES the runner, so `nix flake check` runs
          # the tests too (not just compiles them).
          unit-tests-check = pkgs.runCommand "unit-tests-check" { } ''
            ${unit-tests-runner}/bin/unit-tests
            touch $out
          '';
          bundle-staging-tests-runner = pkgs.writeShellApplication {
            name = "bundle-staging-tests";
            text = ''
              exec ${bundle-staging-tests-exe}/bin/bundle-staging-tests "$@"
            '';
          };
          bundle-staging-tests-check =
            pkgs.runCommand "bundle-staging-tests-check" { } ''
              ${bundle-staging-tests-runner}/bin/bundle-staging-tests
              touch $out
            '';
          keriBlueprintPath =
            if (e2eWiring ? blueprint) then "${e2eWiring.blueprint}" else "";
          releasedBlueprintPath = if (e2eWiring ? releasedBlueprint) then
            "${e2eWiring.releasedBlueprint}"
          else
            "";

          # One strict-PATH app that proves the focused cli-tests suite passes
          # AND the packaged `ckeri` binary's read surface holds (`status`,
          # `checkpoint`) and the first deployment's commands and flags are
          # absent, exposed twice per the runCommand-invokes-app shape so
          # `nix flake check` actually executes it rather than merely building a
          # wrapper. This is `just backend-check`'s focused command.
          backend-check-runner = pkgs.writeShellApplication {
            name = "backend-check";
            runtimeInputs =
              [ ckeri-exe cli-tests-exe pkgs.bash pkgs.coreutils pkgs.gnugrep ];
            text = ''
              # hspec colours its output on GitHub Actions, wrapping each summary in
              # escape codes; --no-color keeps the text the anchored classifier
              # below reads colour-free at its source. A suite that ran nothing
              # (a filter matching no example, or no summary line) is a failure.
              output="$(cli-tests --no-color 2>&1)" && exit_code=0 || exit_code=$?
              echo "$output"
              if [ "$exit_code" -ne 0 ]; then
                echo "FAIL: cli-tests exited $exit_code" >&2
                exit 1
              fi
              if ! grep -qE '^[1-9][0-9]* examples?, 0 failures\b' <<<"$output"; then
                echo "FAIL: cli-tests did not report a non-zero, all-passing example count (fail closed on empty/skipped/unclassifiable)" >&2
                exit 1
              fi

              top_help="$(ckeri --help)"
              grep -q "status" <<<"$top_help"
              grep -q "checkpoint" <<<"$top_help"
              if grep -Eq "^[[:space:]]{0,8}(board|manifest|list|payer)([[:space:]]|$)" <<<"$top_help"; then
                echo "FAIL: a removed command of the first deployment is listed by ckeri --help" >&2
                exit 1
              fi
              capability_checker=${./scripts/check-follower-capabilities.sh}
              bash "$capability_checker" --self-test
              bash "$capability_checker" --no-loss "$(command -v ckeri)"
              bash "$capability_checker" --no-leak "$(command -v ckeri)"

              status_help="$(ckeri status --help)"
              grep -q -- "--aid" <<<"$status_help"
              grep -q "CKERI_AID" <<<"$status_help"
              grep -q -- "--koios-url" <<<"$status_help"
              grep -q "CWT_KOIOS_URL" <<<"$status_help"
              if grep -q "CKERI_KOIOS_URL" <<<"$status_help"; then
                echo "FAIL: ckeri status --help still lists the removed variable CKERI_KOIOS_URL" >&2
                exit 1
              fi
              for removed in --backend --endpoint --store --manifest --board-manifest; do
                if grep -q -- "$removed" <<<"$status_help"; then
                  echo "FAIL: ckeri status --help still lists $removed" >&2
                  exit 1
                fi
              done
            '';
          };
          backend-check-check = pkgs.runCommand "backend-check-check" { } ''
            ${backend-check-runner}/bin/backend-check
            touch $out
          '';

          # The attestation burn rule over its fixtures, run by cq-rdf of the released cardano-ledger-rdf (the input cardanoLedgerRdf). The script fails
          # when a burn that must be refused is not reported, and carries its own control (a folder with no rule reports nothing).
          attestation-burn-rule-runner = pkgs.writeShellApplication {
            name = "attestation-burn-rule";
            runtimeInputs = [
              inputs.cardanoLedgerRdf.packages.${system}.cq-rdf
              pkgs.bash
              pkgs.coreutils
              pkgs.diffutils
              pkgs.gnugrep
              pkgs.gnused
              # the wrapper of Apache Jena's shacl finds java with which
              pkgs.which
            ];
            text = ''
              bash ${../scripts/check-attestation-burn-rule.sh} ${../rules}
            '';
          };
          attestation-burn-rule-check =
            pkgs.runCommand "attestation-burn-rule-check" { } ''
              ${attestation-burn-rule-runner}/bin/attestation-burn-rule
              touch $out
            '';

          # The two statements of the signer (nothing but payments, only the deployment's scripts) as rules, over the devnet transactions of the necessity study as
          # they were built and as altered. The script fails when an altered transaction is not reported by each rule, when a transaction as built is (except the two that pay a payee, whose altered body must report outputs the report as built lacks), and
          # carries its own controls (a folder with no rule, the altered transaction with its additions named, a malformed overlay). Five more scripts do the same for how the payment rule reads a refund address, for the rule on the refund address of a booking, for the rule on the scripts
          # that run, for the rule on the tokens of the registry and for the rule on what a transaction carries outside its inputs and outputs.
          signer-rules-runner = pkgs.writeShellApplication {
            name = "signer-rules";
            runtimeInputs = [
              inputs.cardanoLedgerRdf.packages.${system}.cq-rdf
              pkgs.bash
              pkgs.coreutils
              pkgs.diffutils
              pkgs.findutils
              pkgs.gawk
              pkgs.gnugrep
              pkgs.gnused
              pkgs.perl
              # the wrapper of Apache Jena's shacl finds java with which
              pkgs.which
            ];
            text = ''
              bash ${../scripts/check-signer-rules.sh} ${../rules}
              bash ${../scripts/check-refund-address-rule.sh} ${../rules} ${../scripts/rule-addresses.sh}
              bash ${../scripts/check-booking-refund-rule.sh} ${../rules} ${../scripts/rule-addresses.sh}
              bash ${../scripts/check-only-the-deployments-scripts-rule.sh} ${../rules}
              bash ${../scripts/check-only-registry-tokens-rule.sh} ${../rules}
              bash ${
                ../scripts/check-openings-refused.sh
              } ${../rules} ${../rules-packages}
              bash ${../scripts/check-outside-the-outputs-rule.sh} ${../rules}
              bash ${../scripts/check-fee-and-collateral-warnings.sh} ${../rules}
            '';
          };
          signer-rules-check = pkgs.runCommand "signer-rules-check" { } ''
            ${signer-rules-runner}/bin/signer-rules
            touch $out
          '';

          # #897: the rule set package the wallet loads (`cwt bundle check --rules`), judged by the checker its rule library comes with: every rule on every example, a
          # violating example reported and a satisfying one passed. The two packages, for a burn and for every other step, are the output of `ckeri registry rules-package` for the fixture deployment.
          rules-package-runner = pkgs.writeShellApplication {
            name = "rules-package";
            runtimeInputs = [
              inputs.cardanoLedgerRdf.packages.${system}.cq-rdf
              pkgs.bash
              pkgs.coreutils
              pkgs.diffutils
              pkgs.gnugrep
              pkgs.jq
              # the wrapper of Apache Jena's shacl finds java with which
              pkgs.which
            ];
            text = ''
              bash ${../scripts/check-rules-packages.sh} ${../rules-packages}
            '';
          };
          rules-package-check = pkgs.runCommand "rules-package-check" { } ''
            ${rules-package-runner}/bin/rules-package
            touch $out
          '';

          # #257: Cabal component boundary, both interpreter semantics,
          # one-run local execution, concurrent block application, and
          # registration wiring. A named preflight reports the exact missing
          # #257 module/migration before the packaged proof suite runs, so an
          # absent implementation surfaces as an intended missing-contract
          # verdict rather than an unrelated build/setup failure.
          # This must be a flake-owned runCommand-invokes-app check, not a
          # manually-run justfile body, so `nix flake check` actually
          # exercises it.
          query-algebra-runner = pkgs.writeShellApplication {
            name = "query-algebra";
            runtimeInputs =
              [ chain-query-tests-exe pkgs.ripgrep pkgs.coreutils ];
            text = ''
              cd ${./.}

              fail() {
                  echo "query-algebra: $1" >&2
                  exit 1
              }

              # The provider-neutral algebra.
              if [[ ! -f query/Cardano/KERI/ChainQuery.hs ]]; then
                  fail "chain-query algebra module absent (T257-S1-01): operation surface, interpreter values, settlement, and registration program are not yet implemented"
              fi

              # The query algebra must own no HTTP/store-handle/provider-configuration
              # responsibility (mechanical boundary check, modules-model.md).
              if [[ -d query ]] && rg -n 'Network\.HTTP|Database\.KV|rocksdb' query --glob '*.hs' -g '!*Spec.hs'; then
                  fail "chain-query owns an HTTP client or store-handle dependency (modules-model mechanical boundary check)"
              fi

              # 'ChainQueryInterpreter'
              # must be opaque to an EXTERNAL client. A source scan cannot prove
              # that -- one shipped once and the leak survived -- so
              # compile a real external client against the module's own
              # Interpreter.hs and require it to FAIL by name, then prove that
              # restoring ONLY the export makes that same fixture compile. The
              # dev-shell ghc already carries chain-query's dependency closure,
              # so the fixture compiles the library from source and needs no
              # installed package.
              boundary=$(mktemp -d)
              # One module per route, because ghc reports only the first
              # offending binding per module: compiling them together would
              # prove one route and silently skip five.
              #
              # #262: the construction and positional fixtures name every field
              # POSITIONALLY, so they pin the interpreter's arity. Adding an
              # operation family therefore breaks the POSITIVE control (the
              # negative controls still fail by name, since an out-of-scope
              # constructor is out of scope at any arity) -- which is the
              # intended behaviour: an arity change must not be able to
              # silently degrade this instrument into "fails for some other
              # reason". Keep both fixtures at the current field count.
              routes=(
                "construction:built = ChainQueryInterpreter u u u u u (u u) u u where u = undefined"
                "update:updated i = i { interpretPayerUtxos = undefined }"
                "explicit-field:field ChainQueryInterpreter{interpretPayerUtxos = op} = op"
                "puns:puns ChainQueryInterpreter{interpretReferenceScripts} = interpretReferenceScripts"
                "positional:positional (ChainQueryInterpreter _ _ _ op _ _ _ _) = op"
                "extract-and-invoke:invoked i = (case i of ChainQueryInterpreter{interpretPayerUtxos = op} -> op) []"
              )
              writeRoute() {
                  printf '%s\n' "{-# LANGUAGE NamedFieldPuns #-}" "module Opaque where" \
                      "import Cardano.KERI.ChainQuery.Interpreter" "$1" > "$boundary/Opaque.hs"
              }
              cat > "$boundary/OpaqueAll.hs" <<'BOUNDARY'
              {-# LANGUAGE NamedFieldPuns #-}
              module OpaqueAll where
              import Cardano.KERI.ChainQuery.Interpreter
              built = ChainQueryInterpreter u u u u u (u u) u u where u = undefined
              updated i = i { interpretPayerUtxos = undefined }
              field ChainQueryInterpreter{interpretPayerUtxos = op} = op
              puns ChainQueryInterpreter{interpretReferenceScripts} = interpretReferenceScripts
              positional (ChainQueryInterpreter _ _ _ op _ _ _ _) = op
              invoked i = field i []
              BOUNDARY
              ghcbin=${project.shell.ghc}/bin/ghc
              ghcx=(-XGHC2021 -XDerivingStrategies -XDuplicateRecordFields -XLambdaCase -XOverloadedStrings -XRecordWildCards -XStrictData)

              # Negative control, per route: each must FAIL, and each diagnostic
              # must name the constructor or field as out of scope. A non-zero
              # exit alone is vacuous -- any unrelated breakage produces one.
              for entry in "''${routes[@]}"; do
                  name="''${entry%%:*}"
                  writeRoute "''${entry#*:}"
                  if "$ghcbin" "''${ghcx[@]}" -fno-code -i"$boundary:query:lib:keri-event-log" \
                      "$boundary/Opaque.hs" > "$boundary/$name.txt" 2>&1; then
                      fail "external client route '$name' compiled: the raw ChainQueryInterpreter surface is OPEN (DATA-INV-257-01 P2)"
                  fi
                  if ! rg -q "ot in scope: (data constructor|record field)? ?.(ChainQueryInterpreter|interpretPayerUtxos|interpretReferenceScripts)|Illegal term-level use of the type constructor .ChainQueryInterpreter" "$boundary/$name.txt"; then
                      cat "$boundary/$name.txt" >&2
                      fail "route '$name' failed to compile, but not because the constructor/field is out of scope -- non-zero exit alone is vacuous (DATA-INV-257-01 P2)"
                  fi
                  echo "query-algebra: route '$name' rejected by name"
              done
              cp "$boundary/OpaqueAll.hs" "$boundary/Opaque.hs"

              # Positive control: restoring ONLY the export must make that same
              # fixture compile, which is what distinguishes observed opacity
              # from ambient breakage.
              mutant=$(mktemp -d)
              mkdir -p "$mutant/Cardano/KERI/ChainQuery"
              src=query/Cardano/KERI/ChainQuery/Interpreter.hs
              mut="$mutant/Cardano/KERI/ChainQuery/Interpreter.hs"
              sed 's|^    ChainQueryInterpreter,$|    ChainQueryInterpreter (..),|' "$src" > "$mut"
              diff "$src" "$mut" > "$boundary/mutation.diff" || true
              if [ "$(rg -c '^[<>]' "$boundary/mutation.diff" || true)" != "2" ] \
                  || ! rg -q '^>     ChainQueryInterpreter \(\.\.\),$' "$boundary/mutation.diff"; then
                  cat "$boundary/mutation.diff" >&2
                  fail "the positive control must be exactly export restoration and nothing else"
              fi
              if ! "$ghcbin" "''${ghcx[@]}" -fno-code -fmax-errors=0 -i"$mutant:query:lib:keri-event-log:$boundary" \
                  "$boundary/Opaque.hs" > "$boundary/mutant.txt" 2>&1; then
                  cat "$boundary/mutant.txt" >&2
                  fail "restoring the export did not make the fixture compile, so the negative control is not observing the export boundary (DATA-INV-257-01 P2)"
              fi
              rm -rf "$mutant"
              echo "query-algebra: ChainQueryInterpreter is opaque to an external client; restoring only its export makes the same fixture compile"

              echo "query-algebra: all #257 modules present; running committed proofs"
              chain-query-tests
            '';
          };
          # One revision per library, in every place that names it, so that no record can drift from another: Singular (the flake inputs that
          # supply its development chain and blueprint, and the cabal pins), cardano-ledger-rdf (the flake input whose `cq-rdf` runs the rule
          # files, and the cabal pins of the libraries the wallet links) and cardano-wallet-tools (the cabal pins, and the mounted release the
          # signer journey page is checked with). A cabal project names a repository once per package it takes from it: every one is read.
          # Each comparison has a control that refuses a drifted place.
          singular-pin-agreement-check = let
            checker = pkgs.writeShellApplication {
              name = "check-pin";
              runtimeInputs = [ pkgs.gawk ];
              text = ''
                repository=$1
                rev=$2
                shift 2
                for project in "$@"; do
                  tags=$(awk -v location="location: https://github.com/lambdasistemi/$repository" '/^source-repository-package/ { found = 0 } substr($0, length($0) - length(location) + 1) == location { found = 1 } found && /tag:/ { print $2; found = 0 }' "$project")
                  [ -n "$tags" ] || { echo "no $repository tag in $project" >&2; exit 2; }
                  for tag in $tags; do
                    [ "$tag" = "$rev" ] || { echo "$repository is at $rev elsewhere and $project pins $tag" >&2; exit 1; }
                  done
                done
              '';
            };
          in pkgs.runCommand "singular-pin-agreement" {
            nativeBuildInputs = [ checker pkgs.gawk pkgs.gnused pkgs.jq ];
          } ''
            project=${./cabal.project}
            devshell=${./cabal.project.devshell}
            journeyLock=${../tools/signer-journey/flake.lock}

            # a drifted place is refused as drifted (exit 1), not for want of a tag (exit 2)
            refused() {
              local rc=0
              check-pin "$@" 2> /dev/null || rc=$?
              [ "$rc" = 1 ] || { echo "control: check-pin $1 $2 ended $rc on a drifted place" >&2; exit 1; }
            }
            drifted=0000000000000000000000000000000000000000

            check-pin singular ${inputs.singularDevnet.rev} "$project" "$devshell"
            check-pin singular ${inputs.singularBlueprint.rev} "$project" "$devshell"
            refused singular "$drifted" "$project"
            # the control for each of the three stanzas: the third one alone drifts
            awk -v drifted="$drifted" '/location: https:\/\/github.com\/lambdasistemi\/singular$/ { n++ } n == 3 && /tag:/ { sub(/tag: .*/, "tag: " drifted); n++ } { print }' "$project" > drifted-third-stanza
            refused singular ${inputs.singularDevnet.rev} drifted-third-stanza

            check-pin cardano-ledger-rdf ${inputs.cardanoLedgerRdf.rev} "$project" "$devshell"
            # the flake input alone moved
            refused cardano-ledger-rdf "$drifted" "$project" "$devshell"

            wallet=$(awk '/location: https:\/\/github.com\/lambdasistemi\/cardano-wallet-tools$/ { found = 1 } found && /tag:/ { print $2; exit }' "$project")
            journeyWallet() { jq -r '.nodes["cardano-wallet-tools-mounted"].locked.rev' "$1"; }
            check-pin cardano-wallet-tools "$wallet" "$project" "$devshell"
            [ "$(journeyWallet "$journeyLock")" = "$wallet" ] || { echo "the signer journey tool mounts cardano-wallet-tools at $(journeyWallet "$journeyLock") and $project pins $wallet" >&2; exit 1; }
            # the development shell's project alone moved
            sed "s/tag: $wallet/tag: $drifted/" "$devshell" > drifted-wallet
            refused cardano-wallet-tools "$wallet" "$project" drifted-wallet
            touch $out
          '';
          query-algebra-check = pkgs.runCommand "query-algebra-check" {
            nativeBuildInputs = [ pkgs.glibcLocales ];
            LANG = "C.UTF-8";
            LC_ALL = "C.UTF-8";
          } ''
            ${pkgs.lib.getExe query-algebra-runner}
            touch $out
          '';

          # kli of keripy 1.3.5 (the version the preprod witnesses and the admission acceptance are checked against) with the shell's
          # defaults: the files of ./demo and what each does are in demo/kli.py; the pool is read from the deployment's own manifest
          witnessPool = builtins.fromJSON
            (builtins.readFile ../deploy/preprod/witnesses.json);
          # the two files of the pool, by name: the shell's kli is given them in a folder, the release file holds them
          witnessPoolFiles = {
            "preprod-witnesses.json" = builtins.toJSON {
              dt = "2026-12-07T00:00:00.000000+00:00";
              iurls = map (witness: witness.oobi) witnessPool;
            };
            "preprod-witness-pool.json" = builtins.toJSON {
              transferable = true;
              wits = map (witness: witness.aid) witnessPool;
              toad = 2;
              icount = 1;
              isith = 1;
              ncount = 1;
              nsith = 1;
            };
          };
          demoKliConfig = pkgs.linkFarm "ckeri-demo-kli-config"
            (pkgs.lib.mapAttrsToList (name: text: {
              inherit name;
              path = pkgs.writeText name text;
            }) witnessPoolFiles);
          # #702: the release's kli, one file a person without Nix runs with `uv run --script`. It is demo/kli.py behind a header that names what it needs (the packages
          # of the lock the shell's kli is built from, each by version, and nothing published after this commit), with the release and the witness pool filled in.
          # scripts/release/check-kli-file.sh compares a built file with this tree.
          kliReleaseFile = let
            lock = builtins.fromTOML
              (builtins.readFile "${inputs.keriFixtures}/uv.lock");
            # in byte order, the order scripts/release/check-kli-file.sh expects the header's lines in
            needs = builtins.sort builtins.lessThan
              (map (package: "${package.name}==${package.version}")
                (builtins.filter (package: package.source ? registry)
                  lock.package));
            date = self.lastModifiedDate;
            digits = builtins.substring;
            header = ''
              #!/usr/bin/env -S uv run --script
              # ckeri ${cabalVersion} (commit ${commit}): kli of keripy 1.3.5
              # /// script
              # requires-python = "${
                builtins.replaceStrings [ " " ] [ "" ] lock.requires-python
              }"
              # dependencies = [
              ${pkgs.lib.concatMapStrings (need: ''
                #     "${need}",
              '') needs}# ]
              # [tool.uv]
              # exclude-newer = "${digits 0 4 date}-${digits 4 2 date}-${
                digits 6 2 date
              }T${digits 8 2 date}:${digits 10 2 date}:${digits 12 2 date}Z"
              # ///
            '';
            source = builtins.readFile ./demo/kli.py;
            unfilled = [ "\nRELEASE = None" "\nBUILT_IN = None" ];
            program = assert pkgs.lib.all
              (line: pkgs.lib.hasInfix "${line}\n" source) unfilled;
              builtins.replaceStrings unfilled [
                "\nRELEASE = \"ckeri ${cabalVersion} (commit ${commit})\""
                "\nBUILT_IN = ${builtins.toJSON witnessPoolFiles}"
              ] source;
          in pkgs.writeTextFile {
            name = "ckeri-kli.py";
            text = header + program;
            executable = true;
          };
          # the release file installed as `kli` for the check below, run by the shell's Python, which has keripy 1.3.5, in place of uv (the sandbox has no network)
          releasedKli = pkgs.runCommand "ckeri-released-kli" { } ''
            mkdir -p $out/bin
            sed '1s|.*|#!${
              inputs.keriFixtures.packages.${system}.venv
            }/bin/python3.12|' ${kliReleaseFile} > $out/bin/kli
            chmod +x $out/bin/kli
          '';
          # the demo shell's own command that writes singular.json, the one settings file of the demo (offchain/demo/demo-settings.sh; builtins only)
          demoSettings = pkgs.writeScript "demo-settings" ''
            #!${pkgs.bashNonInteractive}/bin/bash
            ${builtins.readFile ./demo/demo-settings.sh}
          '';
          demoKli = pkgs.writeScript "kli" ''
            #!${pkgs.bashNonInteractive}/bin/bash
            DEMO_KLI_LIBSODIUM=${
              inputs.keriFixtures.packages.${system}.libsodium
            }/lib/libsodium.so DEMO_KLI_CONFIG=${demoKliConfig} exec ${
              inputs.keriFixtures.packages.${system}.venv
            }/bin/python3.12 ${./demo/kli.py} "$@"
          '';

          # Live-boundary withDevnet e2e wiring. Linux-only (the smoke spawns a
          # real cardano-node); the whole attrset is empty on Darwin so its
          # node/blueprint references are never forced there.
          e2eWiring = pkgs.lib.optionalAttrs (system == "x86_64-linux") (let
            # Flake-owned Aiken blueprint: build plutus.json from the TRACKED
            # onchain sources, yielding an immutable /nix/store blueprint the
            # e2e smoke consumes instead of the gitignored worktree
            # plutus.json.
            # Filtered onchain source: the `onchain` input already resolves
            # via the repo git tree (so gitignored build/ + plutus.json are
            # absent), but we ALSO filter explicitly so the blueprint's
            # source provenance is tracked-Aiken-sources-only regardless of
            # how the input is materialized: keep aiken.toml,
            # aiken.lock and the *.ak trees; drop build/ and plutus.json.
            onchainSrc = pkgs.lib.cleanSourceWith {
              name = "keri-onchain-src";
              src = inputs.onchain;
              filter = path: _type:
                let
                  rel = pkgs.lib.removePrefix (toString inputs.onchain + "/")
                    (toString path);
                  top = pkgs.lib.head (pkgs.lib.splitString "/" rel);
                in top != "build" && rel != "plutus.json";
            };
            # #219 A4: the three `onchain/aiken.lock` GitHub dependencies,
            # vendored as ordinary pinned fetches (each individually
            # immutable — pinned to the exact tag `aiken.lock` names, exactly
            # what a fixed-output fetch is for) rather than left for `aiken
            # build` to re-resolve over the network on every blueprint build.
            # This is the only genuinely impure step (fetching); compiling
            # from a pre-populated `build/packages/` is fully hermetic (see
            # the blueprint derivation below), so vendoring here lets the
            # blueprint itself become an ordinary input-addressed derivation.
            aikenPkgSource = { owner, repo, rev, hash }:
              pkgs.fetchFromGitHub { inherit owner repo rev hash; };
            aikenStdlib = aikenPkgSource {
              owner = "aiken-lang";
              repo = "stdlib";
              rev = "v2.2.0";
              hash = "sha256-BDaM+JdswlPasHsI03rLl4OR7u5HsbAd3/VFaoiDTh4=";
            };
            aikenMpfsOnchain = aikenPkgSource {
              owner = "cardano-foundation";
              repo = "cardano-mpfs-onchain";
              rev = "v0.1.0";
              hash = "sha256-1NplnTMCKeK7ZasAmn+28bGM6CcWqJp7SvBqhCkuSJM=";
            };
            aikenMerklePatriciaForestry = aikenPkgSource {
              owner = "aiken-lang";
              repo = "merkle-patricia-forestry";
              rev = "v2.1.0";
              hash = "sha256-c+ZM1bvR0Zpuz5hCB+F6VWfDThagBHxgoNWHvEUQT/4=";
            };
            # The public Singular registry package: the `onchain/` project of the
            # Singular repository at the commit `onchain/stage-dependencies.sh`
            # and `aiken-singular-consumer/flake.nix` pin. The same content hash.
            aikenSingularRegistry = pkgs.fetchFromGitHub {
              owner = "lambdasistemi";
              repo = "singular";
              rev = "e5562680587c098f6d3f82acfdde9f7078c5e05e";
              hash = "sha256-k+W/yQxpCVuUqpx5vOZvbHPTXKxQR6Yj1T1WId25lp0=";
            };
            # Mirrors the `[[packages]]` records `aiken build` itself writes
            # into `build/packages/packages.toml` on a real fetch — aiken
            # trusts a pre-populated cache in this shape with no network and
            # no re-verification fetch (confirmed empirically under
            # `unshare -rn`, zero network, repo-pinned aiken, rc=0).
            aikenPackagesToml = pkgs.writeText "packages.toml" ''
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
            '';
            # #219 A4: ordinary input-addressed derivation (no
            # outputHash/outputHashMode/outputHashAlgo) — any `onchain/`
            # source change is now a Nix input change, so a stale
            # cache-substituted blueprint is structurally impossible. Uses
            # `aikenPkgs.aiken` (the repo-pinned v1.1.23, matching
            # `check-onchain`/`aiken fmt`/every `gen-*-vectors` recipe), not
            # the flake's own `pkgs.aiken` (v1.1.21 via nixpkgs-unstable).
            keriBlueprintOf = source: pkgs.stdenvNoCC.mkDerivation {
              name = "keri-plutus-blueprint-silent";
              dontUnpack = true;
              nativeBuildInputs = [ aikenPkgs.aiken ];
              buildPhase = ''
                export HOME="$TMPDIR"
                cp -rL ${source}/. ./work
                chmod -R +w ./work
                mkdir -p ./work/build/packages
                cp ${aikenPackagesToml} ./work/build/packages/packages.toml
                cp -rL ${aikenStdlib} \
                  ./work/build/packages/aiken-lang-stdlib
                cp -rL ${aikenMpfsOnchain} \
                  ./work/build/packages/cardano-foundation-cardano-mpfs-onchain
                cp -rL ${aikenMerklePatriciaForestry} \
                  ./work/build/packages/aiken-lang-merkle-patricia-forestry
                cp -rL ${aikenSingularRegistry}/onchain \
                  ./work/build/packages/singular-registry
                chmod -R +w ./work/build
                cd ./work
                aiken build -t silent
              '';
              installPhase = ''
                cp plutus.json "$out"
              '';
            };
            # The blueprint `ckeri --blueprint` and the derivations read: this repository's validators plus the one
            # parameterless state validator of the pinned Singular release (`singular_state.singular_state.spend`),
            # whose hash is the one constant the application is applied to. The validator and the definitions it
            # needs are copied verbatim from the release blueprint, as Singular's own reference application merges
            # its registry blueprint; a definition both documents carry must agree (a display title may differ), and a
            # validator title both carry is refused, so the merge can fail.
            mergedBlueprintOf = compiled: pkgs.runCommand "keri-plutus-blueprint-silent-merged" {
              nativeBuildInputs = [ pkgs.jq ];
              keri = compiled;
              singular =
                inputs.singularBlueprint.packages.${system}.open-datum-blueprint;
            } ''
              set -euo pipefail
              state_title="singular_state.singular_state.spend"
              jq -e --arg t "$state_title" '[.validators[] | select(.title == $t)] | length == 1' "$singular" > /dev/null
              if jq -e --arg t "$state_title" '[.validators[] | select(.title == $t)] | length > 0' "$keri" > /dev/null; then
                echo "keri-blueprint: the state validator is already in this repository's blueprint" >&2
                exit 1
              fi
              differing="$(jq -r -n --slurpfile k "$keri" --slurpfile s "$singular" '
                ($k[0].definitions | keys[]) as $name
                | select($s[0].definitions | has($name))
                | select(($k[0].definitions[$name] | del(.title)) != ($s[0].definitions[$name] | del(.title)))
                | $name')"
              if [ -n "$differing" ]; then
                echo "keri-blueprint: definitions that differ between the blueprints:" >&2
                printf '%s\n' "$differing" >&2
                exit 1
              fi
              jq -s --arg t "$state_title" '
                .[0] as $k | .[1] as $s
                | $k
                | .validators = (($k.validators + [$s.validators[] | select(.title == $t)]) | sort_by(.title))
                | .definitions = ($s.definitions * $k.definitions)
              ' "$keri" "$singular" > "$out"
            '';
            blueprint = mergedBlueprintOf (keriBlueprintOf onchainSrc);
            # The blueprint of release 0.15.0, compiled from the sources of its tag by the same derivation: registries deployed by it keep its rules,
            # and the deployment tests judge the programs of both. Its `aiken.toml`, `aiken.lock` and package revisions are the ones pinned above.
            releasedSource = pkgs.fetchFromGitHub {
              owner = "lambdasistemi";
              repo = "cardano-keri";
              rev = "17d68593214cd4328aa1380eb6357cf9ca61e7d4";
              hash = "sha256-+Ea6/+bXpiWXKrrWhCRuqs0QiN2eRq3d4T1e29oLsXM=";
            };
            releasedBlueprint = mergedBlueprintOf (keriBlueprintOf "${releasedSource}/onchain");
            # #699: the blueprint of the registry-record lookup spike (`spikes/699-registry-record-lookup`), compiled by the repository's pinned
            # aiken from its tracked sources and the standard library vendored above. A measurement fixture: no shipped script depends on it.
            recordLookupBlueprint = pkgs.stdenvNoCC.mkDerivation {
              name = "keri-record-lookup-spike-blueprint";
              dontUnpack = true;
              nativeBuildInputs = [ aikenPkgs.aiken ];
              buildPhase = ''
                export HOME="$TMPDIR"
                cp -rL ${recordLookupSource}/. ./work
                chmod -R +w ./work
                mkdir -p ./work/build/packages
                cp ${recordLookupPackagesToml} ./work/build/packages/packages.toml
                cp -rL ${aikenStdlib} ./work/build/packages/aiken-lang-stdlib
                chmod -R +w ./work/build
                cd ./work
                aiken build -t silent
              '';
              installPhase = ''
                cp plutus.json "$out"
              '';
            };
            recordLookupSource = pkgs.lib.cleanSourceWith {
              name = "keri-record-lookup-spike-src";
              src = ../spikes/699-registry-record-lookup;
              filter = path: _type:
                let name = baseNameOf (toString path);
                in name != "build" && name != "plutus.json";
            };
            recordLookupPackagesToml = pkgs.writeText "packages.toml" ''
              [[packages]]
              name = "aiken-lang/stdlib"
              version = "v2.2.0"
              requirements = []
              source = "github"
            '';
            # #589: the onchain project with its four packages staged exactly as the
            # blueprint derivation stages them, for the generated admission tests
            # (`aiken check`, no network).
            onchainStaged = pkgs.runCommand "keri-onchain-staged" { } ''
              mkdir -p "$out"
              cp -rL ${onchainSrc}/. "$out"
              chmod -R +w "$out"
              mkdir -p "$out/build/packages"
              cp ${aikenPackagesToml} "$out/build/packages/packages.toml"
              cp -rL ${aikenStdlib} "$out/build/packages/aiken-lang-stdlib"
              cp -rL ${aikenMpfsOnchain} \
                "$out/build/packages/cardano-foundation-cardano-mpfs-onchain"
              cp -rL ${aikenMerklePatriciaForestry} \
                "$out/build/packages/aiken-lang-merkle-patricia-forestry"
              cp -rL ${aikenSingularRegistry}/onchain \
                "$out/build/packages/singular-registry"
              chmod -R +w "$out/build"
            '';
            # The test release of the example consumer: the project beside onchain/ staged
            # with the onchain library as its own `lib` and the same four packages, so
            # its validators compile in one graph with the KERI libraries exactly as the
            # shipped blueprint does. It is built and checked on its own and read only by
            # the e2e runner below: nothing of the shipped binary, its validators or the
            # shipped blueprint selects it.
            testReleaseStaged =
              pkgs.runCommand "keri-test-release-staged" { } ''
                mkdir -p "$out"
                cp -rL ${inputs.onchainTestRelease}/. "$out"
                chmod -R +w "$out"
                cp -rL ${onchainSrc}/lib "$out/lib"
                cp ${onchainSrc}/aiken.lock "$out/aiken.lock"
                mkdir -p "$out/build/packages"
                cp ${aikenPackagesToml} "$out/build/packages/packages.toml"
                cp -rL ${aikenStdlib} "$out/build/packages/aiken-lang-stdlib"
                cp -rL ${aikenMpfsOnchain} \
                  "$out/build/packages/cardano-foundation-cardano-mpfs-onchain"
                cp -rL ${aikenMerklePatriciaForestry} \
                  "$out/build/packages/aiken-lang-merkle-patricia-forestry"
                cp -rL ${aikenSingularRegistry}/onchain \
                  "$out/build/packages/singular-registry"
                chmod -R +w "$out"
              '';
            testReleaseBlueprint = pkgs.stdenvNoCC.mkDerivation {
              name = "keri-test-release-blueprint-silent";
              dontUnpack = true;
              nativeBuildInputs = [ aikenPkgs.aiken ];
              buildPhase = ''
                export HOME="$TMPDIR"
                cp -rL ${testReleaseStaged}/. ./work
                chmod -R +w ./work
                cd ./work
                aiken build -t silent
              '';
              installPhase = ''
                cp plutus.json "$out"
              '';
            };
            # Every test of the project is run by name under a pseudo-terminal (the nixpkgs
            # aiken prints nothing without one), and each must report a pass: a name that
            # matches no test would otherwise pass an empty run. The count is pinned.
            testReleaseCheck = pkgs.runCommand "keri-test-release-aiken" {
              nativeBuildInputs = [
                aikenPkgs.aiken
                pkgs.util-linux
                pkgs.gnugrep
                pkgs.gawk
                pkgs.coreutils
              ];
            } ''
              export HOME="$TMPDIR"
              cp -rL ${testReleaseStaged}/. ./work
              chmod -R +w ./work
              cd ./work
              count=0
              for name in $(cat validators/consumer_identity_example_test_release_tests.ak validators/consumer_attestation_example_test_release_tests.ak | grep -oE '^test [a-z_0-9]+' | awk '{print $2}'); do
                script -qec "aiken check -m $name" /dev/null > "$TMPDIR/out.$name" 2>&1 \
                  || { cat "$TMPDIR/out.$name"; echo "test $name failed"; exit 1; }
                grep -q PASS "$TMPDIR/out.$name" \
                  || { cat "$TMPDIR/out.$name"; echo "no passing test named $name"; exit 1; }
                count=$((count + 1))
              done
              test "$count" = 20 || { echo "expected 20 tests, ran $count"; exit 1; }
              touch "$out"
            '';
            # #589: the keripy admission acceptance. Every kept case of
            # test/keri-fixtures/admission is evaluated by keripy 1.3.5 (the
            # keriFixtures input) and by this tree's own verdicts: the Lean
            # model (the leanModel input), the Aiken predicates and the Aiken
            # threshold codec. It fails on any disagreement that is not a named,
            # ticketed exception, and its controls (a flipped verdict, a missing
            # receipt, a stale exception) must each turn the acceptance red.
            keripyAdmissionCheck =
              let fixtures = inputs.keriFixtures.packages.${system};
              in pkgs.runCommand "keripy-admission" {
                nativeBuildInputs = [
                  aikenPkgs.aiken
                  inputs.leanModel.packages.${system}.lean
                  pkgs.bash
                  pkgs.coreutils
                  pkgs.gawk
                  pkgs.glibcLocales
                  pkgs.gnused
                  pkgs.util-linux
                ];
                LANG = "C.UTF-8";
                LC_ALL = "C.UTF-8";
                PYTHON = "${fixtures.venv}/bin/python";
                SODIUM_LIB = "${fixtures.libsodium}/lib/libsodium.so";
                LEAN_MODEL = "${inputs.leanModel}";
                ONCHAIN_STAGED = "${onchainStaged}";
              } ''
                export HOME="$TMPDIR"
                bash ${inputs.keriFixtures}/admission/live.sh "$TMPDIR/run"
                cp -r "$TMPDIR/run" "$out"
              '';
            cardanoNode = inputs.cardano-node.packages.${system}.cardano-node;
            e2eExe = project.hsPkgs.cardano-keri.components.tests.e2e-tests;
            ckeriExe = ckeri-exe;
            # the test helper that writes a copy of an unsigned bundle with one thing wrong, for Singular's bundle check to refuse (not a product command)
            bundleControlExe =
              project.hsPkgs.cardano-keri.components.exes.ckeri-bundle-control;
            deploymentTestsExe =
              project.hsPkgs.cardano-keri.components.tests.deployment-tests;
            # the source census and the register identity emission: an executable of their own, run with the same blueprint wiring
            deploymentCensusExe =
              project.hsPkgs.cardano-keri.components.exes.deployment-census;
            ckeriRunner = pkgs.writeShellApplication {
              name = "ckeri";
              runtimeInputs = [ ckeriExe pkgs.cacert pkgs.git ];
              text = ''
                # the default is the current source build, which carries the state validator of the Singular release;
                # `--blueprint` and CKERI_BLUEPRINT override.
                export CKERI_BLUEPRINT="''${CKERI_BLUEPRINT:-${keriBlueprintPath}}"
                # the shipped rule files, which `registry rules-package` copies into the package it writes; `--rules` and CKERI_RULES override
                export CKERI_RULES="''${CKERI_RULES:-${../rules}}"
                export SSL_CERT_FILE="''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"
                exec ${ckeriExe}/bin/ckeri "$@"
              '';
            };
            deploymentTestsRunner = pkgs.writeShellApplication {
              name = "deployment-tests";
              # cq-rdf reads the overlay the tests judge, as the rule checker reads it
              runtimeInputs = [
                deploymentTestsExe
                inputs.cardanoLedgerRdf.packages.${system}.cq-rdf
              ];
              text = ''
                export KERI_SIGNER_RULES="''${KERI_SIGNER_RULES:-${../rules}}"
                export KERI_RECOVERY_PAGE="''${KERI_RECOVERY_PAGE:-${../skills/ckeri/references/koios-recovery.md}}"
                export KERI_RULES_PACKAGES="''${KERI_RULES_PACKAGES:-${
                  ../rules-packages
                }}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_RELEASED_BLUEPRINT="${releasedBlueprint}"
                export KERI_CKERI_EXE="${ckeriExe}/bin/ckeri"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                export KERI_SINGULAR_SCRIPT_IDENTITY="${aikenSingularRegistry}/onchain/script-identity.json"
                exec ${deploymentTestsExe}/bin/deployment-tests "$@"
              '';
            };
            deploymentTestsCheck =
              pkgs.runCommand "deployment-tests-check" { } ''
                ${deploymentTestsRunner}/bin/deployment-tests
                touch "$out"
              '';
            # The derived deployment control, verification-only. It is
            # the census executable, which loads the same blueprint fixture as the
            # suite and is given the same wiring here, so that its arity truth
            # comes from THIS blueprint fixture and the two cannot drift.
            #
            # Strict PATH beyond the executable: `self-test` materializes trees
            # with git+tar and then runs the base tree's own legacy sweep, whose
            # external tools must all be present. If any were missing, three
            # `old=` legs would report NO-EVIDENCE — which fails closed, but for
            # the wrong reason — so they are listed rather than inherited.
            derivedControls = pkgs.writeShellApplication {
              name = "s254r-derived-controls";
              runtimeInputs = [
                deploymentCensusExe
                pkgs.git
                pkgs.gnutar
                pkgs.coreutils
                pkgs.gnugrep
                pkgs.gawk
                pkgs.gnused
                pkgs.findutils
                pkgs.diffutils
              ];
              text = ''
                export KERI_ATTESTED_BLUEPRINT="''${KERI_ATTESTED_BLUEPRINT:-${blueprint}}"
                export KERI_CKERI_EXE="${ckeriExe}/bin/ckeri"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                exec ${deploymentCensusExe}/bin/deployment-census "$@"
              '';
            };
            # The merged PV11 fixture deliberately shortens epochs from 500 to
            # 100 slots. Register runs against that stock fixture. The legacy
            # Cage smoke still probes a fixed +30s horizon, so preserve its
            # historical 500-slot epoch in an isolated harness copy until its
            # own story makes the builder horizon-aware.
            cageGenesis = pkgs.runCommand "keri-cage-genesis-legacy-horizon" {
              nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
            } ''
              cp -rL ${inputs.cardano-node-clients}/e2e-test/genesis "$out"
              chmod -R u+w "$out"
              source=${inputs.cardano-node-clients}/e2e-test/genesis/shelley-genesis.json
              target="$out/shelley-genesis.json"

              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$source")" = 100
              ${pkgs.jq}/bin/jq '.epochLength = 500' "$source" > "$target.new"
              mv "$target.new" "$target"
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$target")" = 500

              ${pkgs.jq}/bin/jq -S 'del(.epochLength)' "$source" > source.rest
              ${pkgs.jq}/bin/jq -S 'del(.epochLength)' "$target" > target.rest
              cmp source.rest target.rest
            '';
            # The chain of the independent-registration shell journey (journey-independent-register.sh): Singular's protocol-11 genesis with its epochs lengthened from 100 slots to 500 and nothing else changed
            # (epochs of 100 slots end the window of a staged body before a nine-body stage is complete: the bound of a body is the end of the epoch that holds its build tip plus
            # 3k/f, Singular's Assemble.hs:239-245 and NetworkTime.hs:352-412). Singular's devnet takes its protocol-11 genesis from E2E_GENESIS_DIR_PROTOCOL_11 and its wrapper only
            # sets a default (Singular offchain/flake.nix:316-321), so the journeys name this copy and every other journey keeps Singular's. The build breaks if a pinned
            # genesis differs from the copy in anything but that one field.
            pv11LongEpochGenesis =
              pkgs.runCommand "keri-pv11-long-epoch-genesis" {
                nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
              } ''
                cp -rL ${inputs.singularDevnet}/e2e-test/genesis-protocol-11 "$out"
                chmod -R u+w "$out"
                source=${inputs.singularDevnet}/e2e-test/genesis-protocol-11/shelley-genesis.json
                target="$out/shelley-genesis.json"

                test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$source")" = 100
                ${pkgs.jq}/bin/jq '.epochLength = 500' "$source" > "$target.new"
                mv "$target.new" "$target"
                test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$target")" = 500

                ${pkgs.jq}/bin/jq -S 'del(.epochLength)' "$source" > source.rest
                ${pkgs.jq}/bin/jq -S 'del(.epochLength)' "$target" > target.rest
                cmp source.rest target.rest
                # nothing else of the directory differs either
                for f in $(cd ${inputs.singularDevnet}/e2e-test/genesis-protocol-11 && find . -type f ! -name shelley-genesis.json); do
                  cmp "${inputs.singularDevnet}/e2e-test/genesis-protocol-11/$f" "$out/$f"
                done
              '';
            # The chain of the checkpoint journeys (#136, #343, and the follower leg that builds on the same environment): the stock genesis of the pinned
            # cardano-node-clients with its security parameter raised from 10 to 70 and its epochs lengthened from 100 to 280 slots, and nothing else changed. The stock
            # genesis lets the node forecast 3k/f = 30 slots (3 s) past its tip, and the journeys' validity interval (25 slots, 2.5 s) is shorter than the stalls of a loaded
            # runner (2.5 to 5.6 s observed), so a body built before a stall reached the ledger after its interval (#639). The derivation of the numbers, with the window
            # and the registry's booking width that go with them, is in offchain/e2e/Cardano/KERI/AID/E2E/DevnetTerms.hs, next to the constants. The slot length (0.1 s)
            # and the active-slot coefficient (1) stay, so every slot-denominated instant of the journeys keeps its meaning. The directory keeps the stock layout (the
            # genesis beside a `fixtures` directory, which the harness reads next to the genesis it is given). The build breaks if anything but those two fields of the
            # shelley genesis and the security parameter of the byron genesis differs from the pinned copy, if the two security parameters differ, or if the epoch is
            # shorter than the ledger's minimum of 3k/f slots (Cardano.Ledger.Shelley.Genesis, validateGenesis).
            checkpointGenesis = pkgs.runCommand "keri-checkpoint-genesis" {
              nativeBuildInputs =
                [ pkgs.coreutils pkgs.jq pkgs.gnused pkgs.gnugrep ];
            } ''
              stock=${inputs.cardano-node-clients}/e2e-test
              mkdir -p "$out"
              cp -rL "$stock/genesis" "$out/genesis"
              cp -rL "$stock/fixtures" "$out/fixtures"
              chmod -R u+w "$out"
              source="$stock/genesis"
              target="$out/genesis"

              ${pkgs.jq}/bin/jq '.securityParam = 70 | .epochLength = 280' "$source/shelley-genesis.json" > "$target/shelley-genesis.json.new"
              mv "$target/shelley-genesis.json.new" "$target/shelley-genesis.json"
              test "$(${pkgs.jq}/bin/jq -r '.securityParam' "$target/shelley-genesis.json")" = 70
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$target/shelley-genesis.json")" = 280
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$source/shelley-genesis.json" > source.rest
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$target/shelley-genesis.json" > target.rest
              cmp source.rest target.rest

              # the byron genesis states the same security parameter, and the node refuses a chain whose two differ
              test "$(grep -c '"protocolConsts": { "k": 10 ,' "$source/byron-genesis.json")" = 1
              sed 's/"protocolConsts": { "k": 10 ,/"protocolConsts": { "k": 70 ,/' "$source/byron-genesis.json" > "$target/byron-genesis.json"
              test "$(grep -c '"protocolConsts": { "k": 70 ,' "$target/byron-genesis.json")" = 1
              sed 's/"k": 70 ,/"k": 10 ,/' "$target/byron-genesis.json" | cmp - "$source/byron-genesis.json"

              # the epoch is at least the ledger's minimum, and the node forecasts at least 21 s past its tip
              ${pkgs.jq}/bin/jq -e '.epochLength >= ((3 * .securityParam / .activeSlotsCoeff) | ceil)' "$target/shelley-genesis.json"
              ${pkgs.jq}/bin/jq -e '(3 * .securityParam / .activeSlotsCoeff) * .slotLength >= 21' "$target/shelley-genesis.json"

              # nothing else of the directory differs either
              for f in $(cd "$source" && find . -type f ! -name shelley-genesis.json ! -name byron-genesis.json); do
                cmp "$source/$f" "$target/$f"
              done
              cmp -s "$stock/fixtures/pparams-pv11-mainnet.json" "$out/fixtures/pparams-pv11-mainnet.json"
            '';
            # The chains of the protocol-11 groups of the e2e runner (#645, #629 and the #351, #621 and #553 groups): Singular's protocol-11 genesis with its security
            # parameter raised from 10 and its epochs lengthened from 100 slots, and nothing else changed. The same checks as checkpointGenesis: the byron genesis states
            # the same security parameter, the epoch is at least the ledger's minimum of 3k/f, the forecast (3k/f slots past the tip) is at least 21 s, and nothing else
            # of the directory differs. The slot length (0.1 s) and the active-slot coefficient (1) stay.
            protocol11WindowGenesis = name: securityParam: epochLength:
              pkgs.runCommand name {
              nativeBuildInputs =
                [ pkgs.coreutils pkgs.jq pkgs.gnused pkgs.gnugrep ];
            } ''
              source=${inputs.singularDevnet}/e2e-test/genesis-protocol-11
              cp -rL "$source" "$out"
              chmod -R u+w "$out"
              target="$out"

              test "$(${pkgs.jq}/bin/jq -r '.securityParam' "$source/shelley-genesis.json")" = 10
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$source/shelley-genesis.json")" = 100
              ${pkgs.jq}/bin/jq '.securityParam = ${toString securityParam} | .epochLength = ${toString epochLength}' "$source/shelley-genesis.json" > "$target/shelley-genesis.json.new"
              mv "$target/shelley-genesis.json.new" "$target/shelley-genesis.json"
              test "$(${pkgs.jq}/bin/jq -r '.securityParam' "$target/shelley-genesis.json")" = ${toString securityParam}
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$target/shelley-genesis.json")" = ${toString epochLength}
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$source/shelley-genesis.json" > source.rest
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$target/shelley-genesis.json" > target.rest
              cmp source.rest target.rest

              # the byron genesis states the same security parameter, and the node refuses a chain whose two differ
              test "$(grep -c '"protocolConsts": { "k": 10 ,' "$source/byron-genesis.json")" = 1
              sed 's/"protocolConsts": { "k": 10 ,/"protocolConsts": { "k": ${toString securityParam} ,/' "$source/byron-genesis.json" > "$target/byron-genesis.json"
              test "$(grep -c '"protocolConsts": { "k": ${toString securityParam} ,' "$target/byron-genesis.json")" = 1
              sed 's/"k": ${toString securityParam} ,/"k": 10 ,/' "$target/byron-genesis.json" | cmp - "$source/byron-genesis.json"

              # the epoch is at least the ledger's minimum, and the node forecasts at least 21 s past its tip, at slots of 0.1 s
              ${pkgs.jq}/bin/jq -e '.epochLength >= ((3 * .securityParam / .activeSlotsCoeff) | ceil)' "$target/shelley-genesis.json"
              ${pkgs.jq}/bin/jq -e '(3 * .securityParam / .activeSlotsCoeff) * .slotLength >= 21' "$target/shelley-genesis.json"
              test "$(${pkgs.jq}/bin/jq -r '.slotLength' "$target/shelley-genesis.json")" = 0.1

              # nothing else of the directory differs either
              for f in $(cd "$source" && find . -type f ! -name shelley-genesis.json ! -name byron-genesis.json); do
                cmp "$source/$f" "$target/$f"
              done
            '';
            # Security parameter 70, epochs of 500 slots: the node forecasts 210 slots (21 s), so the 170-slot validity window of the checkpoint journeys
            # (DevnetTerms.hs, checkpointValiditySlots) is inside it, where the stock chain's forecast of 30 slots expired under the stalls of a loaded runner.
            wideWindowGenesis =
              protocol11WindowGenesis "keri-wide-window-genesis" 70 500;
            # Security parameter 290, epochs of 900 slots: the chain of the journeys that sign outside the run (issue 927). The node forecasts 870 slots, so a body
            # built past the first 30 slots of an epoch lives into the next one: up to 1,768 slots, and 1,200 or more when built no later than phase 599 (StagingWindow.hs). Measured
            # on run 51027059931, eleven staged steps: staging 206 to 631 slots, the bundle check and the four refused copies 161 to 426, signing and handing over
            # at least 55 in one; the slowest step needed about 1,112 slots, more than the 708 a body lived at the most on the 500-slot epoch.
            externalWindowGenesis =
              protocol11WindowGenesis "keri-external-window-genesis" 290 900;
            # #641: the end-to-end suite runs as shards. Every shard is one `e2e-tests` selection with its own genesis and environment, exposed as a program and as a
            # flake check that invokes it, and a hosted job per check runs it on its own runner. `checks.e2e` and `apps.e2e` are the local aggregates of the same shards,
            # and `checks.e2e-shard-coverage` reads the shards' own selections (it runs the shard programs with --dry-run) against the suite's own listing.
            # E2E_GENESIS_DIR is the stock pinned cardano-node-clients genesis (maxTxSize 16384); the cage and checkpoint blueprint variables both point at the
            # complete flake-owned production blueprint above.
            registryEnvironment = ''
              export E2E_GENESIS_DIR="${inputs.cardano-node-clients}/e2e-test/genesis"
              export KERI_CAGE_BLUEPRINT="${blueprint}"
              export KERI_TEST_RELEASE_BLUEPRINT="${testReleaseBlueprint}"
              export KERI_ATTESTED_BLUEPRINT="${blueprint}"
              export KERI_SINGULAR_DEVNET="${
                inputs.singularDevnet.packages.${system}.devnet
              }/bin/devnet"
              # the external route of the registry journey: Singular's own offline signing and submission, and the helper that violates a bundle for its check
              export KERI_SINGULAR="${
                inputs.singularDevnet.packages.${system}.singular
              }/bin/singular"
              export KERI_BUNDLE_CONTROL="${bundleControlExe}/bin/ckeri-bundle-control"
              export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
            '';
            cageEnvironment = ''
              export KERI_CAGE_BLUEPRINT="${blueprint}"
            '';
            # The shards, in the order the local aggregate runs them. `genesis` is E2E_GENESIS_DIR, `protocol11` is E2E_GENESIS_DIR_PROTOCOL_11; a shard without them keeps the
            # environment's stock genesis. Every protocol-11 group runs on a chain whose forecast admits the wide validity window: the journeys that sign outside the run on
            # externalWindowGenesis, the others on wideWindowGenesis; the checkpoint
            # journeys on the chain whose forecast admits theirs (checkpointGenesis), the cage smokes on the cage chain. The checkpoint group (16 examples) is cut by example
            # into four shards of about eight minutes each (the hosted durations of PR 640, as the "after" column of the duration table reads them).
            e2eShards = {
              full-handover = {
                matches = [ "through a full handover" ];
                protocol11 = wideWindowGenesis;
              };
              checkpoint-1 = {
                matches = [
                  "#350 books the termination of a convicted identity"
                  "#607 the largest denominators the 1,024-byte cap admits"
                ];
                genesis = "${checkpointGenesis}/genesis";
              };
              checkpoint-2 = {
                matches = [
                  "books a registration, folds it with another party into a checkpoint holding the deposit"
                  "#522 tops a frozen checkpoint up to cover the premium"
                  "#559 refuses a booking without its inception attestation"
                ];
                genesis = "${checkpointGenesis}/genesis";
              };
              checkpoint-3 = {
                matches = [
                  "#151 convicts an ACTIVE checkpoint"
                  "reads the checkpoint a genuine registration delivered"
                  "#142 settles a fold then a genuine witnessed two-key Advance"
                ];
                genesis = "${checkpointGenesis}/genesis";
              };
              checkpoint-4 = {
                matches = [
                  "#345 restores the bond of a frozen checkpoint"
                  "#345 freezes a checkpoint whose pool is below the premium"
                  "#522 tops a delivered checkpoint up by one premium"
                  "#559 settles one booking and one transaction of two bookings"
                  "seeded fixture: "
                ];
                genesis = "${checkpointGenesis}/genesis";
              };
              attestation = {
                matches =
                  [ "#731 the freshness attestation on the local chain" ];
                genesis = "${checkpointGenesis}/genesis";
              };
              registry-deploy = {
                matches = [ "#351 ckeri registry deploy creates" ];
                protocol11 = wideWindowGenesis;
              };
              registry-register-fold = {
                # The registry journey runs on its own, and the shard fails when its selection matches no example: a renamed journey cannot be skipped without this job going red.
                matches = [
                  "#351 ckeri registry register and fold"
                  "#706 ckeri registry register of an event over 1,024 bytes"
                  "#239 ckeri status and ckeri checkpoint give one status"
                ];
                protocol11 = externalWindowGenesis;
              };
              registry-external-booking = {
                # The same journey through the external route: staged bundles, inspected, signed offline, sent by Singular. Its chain is the one of the journeys that sign
                # outside the run (externalWindowGenesis): epochs of 900 slots, not 100, because a staged bundle of nine bodies takes longer than a short epoch allows a body to live
                # (Singular Assemble.hs:239-245, NetworkTime.hs:352-412), and a security parameter of 290 for the forecast; on preprod the window is an hour.
                matches = [
                  "#621 ckeri registry booking, fold and return through the external route"
                ];
                protocol11 = externalWindowGenesis;
              };
              registry-external-advance = {
                # The advance of a registered key through the same route. It signs outside the run as well, so it runs on the same chain (the shared wait and guard are in externalStep).
                matches =
                  [ "#621 ckeri registry advance through the external route" ];
                protocol11 = externalWindowGenesis;
              };
              registry-attestation = {
                # The attestation commands through the installed command: publish, mint, read, advance, read, burn, read, every spend through the external route, on the chain of the journeys that sign outside the run.
                matches =
                  [ "#731 ckeri attestation publish, mint, read and burn" ];
                protocol11 = externalWindowGenesis;
                # #749: the journey runs the shipped rule files with cq-rdf over the burn it signed
                tools = [ inputs.cardanoLedgerRdf.packages.${system}.cq-rdf ];
                environment = ''export KERI_SIGNER_RULES="${../rules}"'';
              };
              registry-vault-fold = {
                matches =
                  [ "#553 ckeri registry fold signed with a wallet vault" ];
                protocol11 = wideWindowGenesis;
              };
              registry-signed-exports = {
                # The signed exports of the spellings keripy admits: six inceptions booked and folded with the installed commands, four rotations submitted, two bookings refused.
                matches = [
                  "#607 the signed exports of the spellings keripy admits"
                ];
                protocol11 = wideWindowGenesis;
              };
              registry-stake-refund = {
                # A return to a refund address with a stake part, accepted by the chain, judged with the shipped rules by the wallet of who returns it.
                matches = [ "#769 a return to a refund address with a stake part" ];
                protocol11 = externalWindowGenesis;
              };
              registry-plain-refund = {
                # The control of registry-stake-refund, on a registry of its own: most of each journey is waiting for a request's deadline on the chain, and the two one after the other took 1,469 s of the 1,800
                # an example may take.
                matches =
                  [ "#769 a return to a refund address without a stake part" ];
                protocol11 = externalWindowGenesis;
              };
              suspension = {
                # The suspension of a checkpoint on a bonded claim, on registries deployed with a claim window of forty seconds: refutation, settlement, top-up and lift,
                # and on one deployed from release 0.15.0, which keeps the earlier rule of refutation.
                # The rule files are what the rules package of the commands is written from.
                matches =
                  [ "#734 the suspension of a checkpoint on a bonded claim" ];
                genesis = "${checkpointGenesis}/genesis";
                protocol11 = wideWindowGenesis;
                environment = ''
                  export KERI_SIGNER_RULES="${../rules}"
                  export KERI_RELEASED_BLUEPRINT="${releasedBlueprint}"
                '';
              };
              double-satisfaction-return = {
                # #757: a conviction and an expired request return to one refund address, refused unless each is paid by an output that names it, accepted when each is.
                matches = [ "#757 a conviction and an expired request return" ];
                genesis = "${checkpointGenesis}/genesis";
              };
              double-satisfaction-pair = {
                # #757: two convictions of two deployments of the registry in one transaction, evaluated purpose by purpose: each conviction needs an output of its own.
                matches = [ "#757 two convictions of two deployments" ];
                genesis = "${checkpointGenesis}/genesis";
              };
              wallet-mount = {
                # The wallet tree of cardano-wallet-tools through the installed command: send, then send --bundle, sign and submit, each found on the chain.
                matches = [ "#740 ckeri wallet send, sign and submit" ];
                protocol11 = wideWindowGenesis;
              };
              cage-smokes = {
                cage = true;
                matches = [ "#99 cage withDevnet Phase-2 smoke" ];
                genesis = cageGenesis;
              };
            };
            # The program of a shard: strict PATH (the E2E executable AND the node binary it spawns, and ckeri for the registry groups), `--fail-on=empty` so that a selection
            # that matches no example fails, and the arguments of the caller after the selection.
            shardProgram = name: shard:
              pkgs.writeShellApplication {
                name = "e2e-${name}";
                runtimeInputs = [ e2eExe cardanoNode pkgs.coreutils pkgs.which ]
                  ++ pkgs.lib.optional (!(shard.cage or false)) ckeriRunner
                  ++ (shard.tools or [ ]);
                text = ''
                  ${if shard.cage or false then
                    cageEnvironment
                  else
                    registryEnvironment}
                  ${pkgs.lib.optionalString (shard ? genesis)
                  ''export E2E_GENESIS_DIR="${shard.genesis}"''}
                  ${pkgs.lib.optionalString (shard ? protocol11)
                  ''export E2E_GENESIS_DIR_PROTOCOL_11="${shard.protocol11}"''}
                  ${pkgs.lib.optionalString (shard ? environment)
                  shard.environment}
                  cd "${inputs.cardano-node-clients}"
                  exec e2e-tests --fail-on=empty ${
                    pkgs.lib.concatMapStringsSep " "
                    (m: "--match ${pkgs.lib.escapeShellArg m}") shard.matches
                  } "$@"
                '';
              };
            shardPrograms = pkgs.lib.mapAttrs shardProgram e2eShards;
            shardChecks = pkgs.lib.mapAttrs (name: program:
              pkgs.runCommand "e2e-${name}-check" { } ''
                ${pkgs.lib.getExe program}
                touch "$out"
              '') shardPrograms;
            # The local aggregate app: every shard but the cage smokes, in the order of the shards, as the one runner did before. The handover runs first and alone under
            # `--joint-witness-only`; the arguments of the caller reach every other shard.
            runner = pkgs.writeShellApplication {
              name = "e2e";
              text = ''
                ${pkgs.lib.getExe shardPrograms.full-handover}
                if [[ "''${1:-}" == "--joint-witness-only" ]]; then exit 0; fi
                ${pkgs.lib.concatMapStringsSep "\n"
                (name: ''${pkgs.lib.getExe shardPrograms.${name}} "$@"'')
                (aggregateOrder)}
              '';
            };
            aggregateOrder = [
              "checkpoint-1"
              "checkpoint-2"
              "checkpoint-3"
              "checkpoint-4"
              "registry-deploy"
              "registry-register-fold"
              "registry-external-booking"
              "registry-external-advance"
              "registry-attestation"
              "registry-vault-fold"
              "registry-stake-refund"
              "registry-plain-refund"
              "registry-signed-exports"
              "suspension"
              "double-satisfaction-return"
              "double-satisfaction-pair"
              "wallet-mount"
            ];
            # The local aggregate check: every shard check, so that building it runs the whole suite once. No hosted job builds it: each hosted job builds one shard check.
            check = pkgs.linkFarm "e2e-check"
              (pkgs.lib.mapAttrsToList (name: path: { inherit name path; })
                shardChecks);
            # The examples of the suite that no hosted job runs, each with where it runs or why it does not (a fragment that starts the example's path, a tab, the reason).
            shardExclusions = pkgs.writeText "e2e-shard-exclusions"
              (pkgs.lib.concatMapStrings (entry: ''
                ${entry.fragment}	${entry.reason}
              '') [
                {
                  fragment = "#351 measurement: ";
                  reason =
                    "a timing measurement, run by nix run .#e2e-registry-timing";
                }
                {
                  fragment =
                    "#699 measurement: the margins of a rotation and a freeze with one more reference input / the rotation of the story fixture";
                  reason =
                    "a measurement of the margins of a rotation and a freeze with one more reference input, run by nix run .#e2e-reference-input-margins";
                }
                {
                  fragment =
                    "#699 measurement: the margins of a rotation and a freeze with one more reference input / the rotation of 487 digits";
                  reason =
                    "a measurement of the margins of a rotation and a freeze with one more reference input, run by nix run .#e2e-reference-input-margins";
                }
                {
                  fragment =
                    "#699 measurement: the margins of a rotation and a freeze with one more reference input / the freeze of the story fixture";
                  reason =
                    "a measurement of the margins of a rotation and a freeze with one more reference input, run by nix run .#e2e-reference-input-margins";
                }
              ]);
            # Changed copies of real shards, for the controls of the coverage check: a shard that lost its first match, a shard that gained a match another shard has, and a
            # shard that gained the match of an excluded example. Each is the same program as a shard, built by the same function.
            shardControls = {
              dropped = {
                name = "checkpoint-1";
                shard = e2eShards.checkpoint-1 // {
                  matches = builtins.tail e2eShards.checkpoint-1.matches;
                };
              };
              twice = {
                name = "cage-smokes";
                shard = e2eShards.cage-smokes // {
                  matches = e2eShards.cage-smokes.matches
                    ++ [ "#151 convicts an ACTIVE checkpoint" ];
                };
              };
              excluded = {
                name = "cage-smokes";
                shard = e2eShards.cage-smokes // {
                  matches = e2eShards.cage-smokes.matches
                    ++ [ "#351 measurement: " ];
                };
              };
            };
            # A check, run by its own hosted job, that every shard has a hosted job of its own, and that every example of the suite's own listing is in exactly one shard or in the exclusion list, with the
            # controls that make it red.
            shardCoverage = pkgs.runCommand "e2e-shard-coverage" {
              nativeBuildInputs = [
                pkgs.bash
                pkgs.coreutils
                pkgs.gnugrep
                pkgs.gnused
                pkgs.gawk
                pkgs.diffutils
                pkgs.findutils
                pkgs.perl
                pkgs.jq
                pkgs.yq-go
              ];
            } ''
              bash ${
                ../scripts/check-e2e-shards-hosted.sh
              } ${../.github/workflows/ci.yml} \
                ${builtins.concatStringsSep " " (builtins.attrNames shardChecks)}
              bash ${../scripts/check-e2e-shard-coverage.sh} \
                --suite ${e2eExe}/bin/e2e-tests \
                --exclusions ${shardExclusions} \
                ${
                  pkgs.lib.concatMapStringsSep " " (name:
                    "--shard ${name}=${pkgs.lib.getExe shardPrograms.${name}}")
                  (builtins.attrNames e2eShards)
                } \
                ${
                  pkgs.lib.concatStringsSep " " (pkgs.lib.mapAttrsToList
                    (kind: control:
                      "--control ${kind}=${control.name}=${
                        pkgs.lib.getExe
                        (shardProgram "control-${kind}" control.shard)
                      }") shardControls)
                } \
                | tee "$out"
            '';
            # Preprod's timing for the registry deploy measurement: slots of one
            # second and a block on average every twenty (a twentieth of the slots
            # carry one), in a copy of the genesis of Singular's development chain, the one
            # the chain that runs the measurement executes.
            timingGenesis = pkgs.runCommand "keri-timing-genesis" {
              nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
            } ''
              cp -rL ${inputs.singularDevnet}/e2e-test/genesis "$out"
              chmod -R u+w "$out"
              source=${inputs.singularDevnet}/e2e-test/genesis/shelley-genesis.json
              target="$out/shelley-genesis.json"
              ${pkgs.jq}/bin/jq '.slotLength = 1 | .activeSlotsCoeff = 0.05' "$source" > "$target.new"
              mv "$target.new" "$target"
              test "$(${pkgs.jq}/bin/jq -r '.slotLength' "$target")" = 1
              test "$(${pkgs.jq}/bin/jq -r '.activeSlotsCoeff' "$target")" = 0.05
              ${pkgs.jq}/bin/jq -S 'del(.slotLength, .activeSlotsCoeff)' "$source" > source.rest
              ${pkgs.jq}/bin/jq -S 'del(.slotLength, .activeSlotsCoeff)' "$target" > target.rest
              cmp source.rest target.rest
            '';
            # #699, tool and not a guarantee: the margins of a rotation and a freeze with one more reference input, on the chain of the checkpoint
            # journeys. It is none of the shards (the coverage check lists its examples as excluded) and not part of checks.e2e; the output is printed
            # in full and `nix run .#e2e-reference-input-margins` measures. The blueprint of the lookup spike is the one the example loads.
            referenceInputMarginsRunner =
              shardProgram "reference-input-margins" {
                matches = [ "#699 measurement: " ];
                genesis = "${checkpointGenesis}/genesis";
                environment = ''
                  export KERI_RECORD_LOOKUP_BLUEPRINT="${recordLookupBlueprint}"'';
              };
            # Tool, not a guarantee: the registry deploy journey at that timing.
            # Not part of checks.e2e; `nix run .#e2e-registry-timing` measures.
            timingRunner = pkgs.writeShellApplication {
              name = "e2e-registry-timing";
              runtimeInputs =
                [ e2eExe cardanoNode ckeriRunner pkgs.coreutils pkgs.which ];
              text = ''
                # one genesis for the journey and for Singular's chain: the timing copy, never the stock one
                export E2E_GENESIS_DIR="${timingGenesis}"
                export KERI_SINGULAR_GENESIS_DIR="${timingGenesis}"
                # the harness verifies the executing chain: slot length in seconds and active-slot coefficient
                export KERI_EXPECT_CHAIN_TIMING="1:0.05"
                # two conditions before the measurement runs: protocol 11 on Singular's chain (the merge of singular#827 and the synchronized move of the Singular inputs and the
                # cabal pin), and a launcher that forges blocks at this timing (it forges none today, see handoffs/singular-devnet-timing-report.md); pending until both
                export KERI_SINGULAR_PROTOCOL_11="0"
                # the second condition: set to 1 only on evidence that the shared launcher forges blocks at this timing (it forges none today: handoffs/singular-devnet-timing-report.md)
                export KERI_LAUNCHER_FORGES_AT_TIMING="0"
                export KERI_CAGE_BLUEPRINT="${blueprint}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                cd "${inputs.cardano-node-clients}"
                exec e2e-tests --fail-on=empty --match "#351 measurement" "$@"
              '';
            };
            # The registry deployment on Singular's development chain through each way of signing it that the command offers; see the script.
            deployRoutesRunner = pkgs.writeShellApplication {
              name = "journey-deploy-routes";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.curl
                pkgs.jq
                inputs.cardano-node.packages.${system}.cardano-cli
              ];
              text = ''
                # Singular's own development genesis, from the pinned source the package comes from, supplied here by name
                export E2E_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                # the window checks the journeys that sign outside the run share (tested on their own by test-journey-guards.sh)
                export JOURNEY_GUARDS="${./e2e/journey-guards.sh}"
                exec bash ${./e2e/journey-deploy-routes.sh} \
                  ${
                    inputs.singularDevnet.packages.${system}.devnet
                  }/bin/devnet \
                  ${
                    inputs.singularDevnet.packages.${system}.singular
                  }/bin/singular \
                  ${ckeriExe}/bin/ckeri \
                  ${blueprint} \
                  ${
                    inputs.singularBlueprint.packages.${system}.open-datum-blueprint
                  } \
                  ${bundleControlExe}/bin/ckeri-bundle-control
              '';
            };
            # Independent discovery and the first public register after a registry was deployed through the external route; see the script.
            independentRegisterRunner = pkgs.writeShellApplication {
              name = "journey-independent-register";
              runtimeInputs = [ pkgs.coreutils pkgs.curl pkgs.jq ];
              text = ''
                # Singular's own development genesis, from the pinned source the package comes from, supplied here by name
                export E2E_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                # and, for the protocol-11 chain this journey runs, the copy of Singular's protocol-11 genesis with epochs of 500 slots (see pv11LongEpochGenesis)
                export E2E_GENESIS_DIR_PROTOCOL_11="${pv11LongEpochGenesis}"
                export JOURNEY_GUARDS="${./e2e/journey-guards.sh}"
                exec bash ${./e2e/journey-independent-register.sh} \
                  ${
                    inputs.singularDevnet.packages.${system}.devnet
                  }/bin/devnet \
                  ${
                    inputs.singularDevnet.packages.${system}.singular
                  }/bin/singular \
                  ${ckeriExe}/bin/ckeri \
                  ${blueprint} \
                  ${./deployment-test/fixtures/keripy-joint-handover.cesr} \
                  ${bundleControlExe}/bin/ckeri-bundle-control
              '';
            };
            # Flake-owned reproducible sweep: same strict-PATH app as `runner`
            # but with the sweep enabled, running ONLY the `cageSweepOne`
            # examples and (re)writing the repo artifact. Heavy (one withDevnet
            # per batch), so it is a dedicated app/CI job — NOT part of the
            # routine `checks.e2e` (which stays the batch-2 correctness smoke).
            # `nix run .#e2e-sweep` from `offchain/` regenerates
            # `e2e/sweep-boundary.md`; each batch ASSERTS its expected node
            # outcome, so a boundary/harness regression fails the run.
            sweepRunner = pkgs.writeShellApplication {
              name = "e2e-sweep";
              runtimeInputs = [ e2eExe cardanoNode pkgs.coreutils pkgs.which ];
              text = ''
                # Preserve the production 16384-byte cap used by the committed
                # cage boundary sweep; only the checkpoint runner is widened.
                export E2E_GENESIS_DIR="${cageGenesis}"
                export KERI_CAGE_BLUEPRINT="${blueprint}"
                export KERI_CAGE_SWEEP=1
                export KERI_CAGE_SWEEP_OUT="''${KERI_CAGE_SWEEP_OUT:-$PWD/e2e/sweep-boundary.md}"
                exec e2e-tests --match "sweeps batch size" "$@"
              '';
            };
            # LIGHTWEIGHT consistency check (no devnet): guards the COMMITTED
            # artifact against hand-edits by re-deriving each row's declared
            # aggregate ex-units (8,000,000 + 3,000,000*N mem /
            # 4,000,000,000 + 1,500,000,000*N CPU) and requiring the cage
            # script hash to be present. Safe to run in routine `nix flake
            # check` / CI.
            sweepConsistency = pkgs.runCommand "sweep-consistency" { } ''
              f=${./e2e/sweep-boundary.md}
              ${pkgs.gnugrep}/bin/grep -qE "Cage script hash:.*[0-9a-f]{56}" "$f" \
                || { echo "sweep-boundary.md: missing/short cage script hash"; exit 1; }
              ${pkgs.gawk}/bin/awk -F'|' '
                $2 ~ /^ *[0-9]+ *$/ {
                  n=$2+0; mem=$5+0; cpu=$6+0;
                  emem=8000000+3000000*n; ecpu=4000000000+1500000000*n;
                  if (mem != emem) {
                    printf "row N=%d: agg mem %d != expected %d\n", n, mem, emem; bad=1 }
                  if (cpu != ecpu) {
                    printf "row N=%d: agg cpu %d != expected %d\n", n, cpu, ecpu; bad=1 }
                  rows++
                }
                END {
                  if (rows < 1) { print "sweep-boundary.md: no data rows"; exit 1 }
                  exit bad
                }
              ' "$f"
              touch "$out"
            '';
          in {
            inherit blueprint releasedBlueprint onchainSrc ckeriRunner deploymentTestsCheck
              deploymentTestsRunner derivedControls runner check shardPrograms
              shardChecks shardCoverage sweepRunner sweepConsistency
              timingRunner deployRoutesRunner referenceInputMarginsRunner
              recordLookupBlueprint independentRegisterRunner
              keripyAdmissionCheck testReleaseBlueprint testReleaseCheck
              externalWindowGenesis;
          });

          # S1 exact-artifact and complete pinned-toolchain surface. This is
          # Linux-only because the sole production blueprint is Linux-only.
          blasterWiring = pkgs.lib.optionalAttrs
            (system == "x86_64-linux" && e2eWiring ? blueprint) (let
              title = "checkpoint.checkpoint.spend";
              expectedBlueprintSha256 =
                "896d2c4642740a26248dc46cdeecbce18730061785e78cfbedc2a13a5c9c577c";
              # #219 A4 follow-up (cross-milestone consumer missed by the
              # original enumeration): ms8's baseline deliberately targets
              # the exact DEPLOYED bytecode (`expectedBlueprintSha256`
              # above), not "whatever the tree currently compiles to" — the
              # live `e2eWiring.blueprint` is correctly fresh after #219 A4
              # and will never equal this frozen value again. Give ms8's
              # check its own STABLE input instead of coupling it to the
              # live blueprint, scoped only to this baseline, so ms8's pin
              # stays exactly what they pinned regardless of any future
              # onchain/ change. Never route checks.e2e/ckeriRunner/
              # packages.ckeri through this — those need the live blueprint,
              # which is the whole point of A4.
              # The deployed bytes themselves, committed once. They were
              # rebuilt from source at ce086db (the last commit whose live
              # blueprint carried this pin) and match
              # `expectedBlueprintSha256`; every consumer below re-checks
              # that hash. A fixed-output derivation that recompiles today's
              # onchain/ could only ever pass by substitution from a cache,
              # and failed once the cache evicted it (#471).
              frozenM8Blueprint = ./blaster/m8-baseline-plutus.json;
              sourceIdentity =
                if self ? rev then self.rev else (self.dirtyRev or "dirty");
              lockSha256 = builtins.hashFile "sha256" ./flake.lock;
              leanToolchain = pkgs.lib.removeSuffix "\n"
                (builtins.readFile ./blaster/lean-toolchain);

              leanBlasterPackage = leanBlaster.legacyPackages.${system}.blaster;
              plutusCoreBlasterPackage = leanPkgs.buildLeanPackage {
                name = "PlutusCore";
                roots = [ "PlutusCore" "Cryptograph" ];
                src = plutusCoreBlaster;
                deps = [ leanBlasterPackage ];
              };
              cardanoLedgerApiBlasterPackage = leanPkgs.buildLeanPackage {
                name = "CardanoLedgerApi";
                roots = [ "CardanoLedgerApi" ];
                src = cardanoLedgerApiBlaster;
                deps = [ leanBlasterPackage plutusCoreBlasterPackage ];
              };
              keriBlasterPackage = leanPkgs.buildLeanPackage {
                name = "KeriBlaster";
                roots = [ "KeriBlaster" ];
                # Explicitly named, because the S2 scope check rejects the
                # default entry-point path shape.
                executableName = "s2-evidence";
                src = cleanBlasterSource;
                deps = [
                  leanBlasterPackage
                  plutusCoreBlasterPackage
                  cardanoLedgerApiBlasterPackage
                ];
                # Every module gets z3. The S2 evidence module additionally
                # gets the exact generated production programs placed beside
                # its source, because `buildLeanPackage` builds each module
                # with only its own `.lean` file in the build directory. This
                # is the sole way `#import_uplc "nix-generated/..."` can
                # resolve, so the tracked source keeps its eight literal
                # directives and still cannot read anything but the
                # SHA-bound blueprint's output.
                overrideBuildModAttrs = _final: prev:
                  {
                    buildInputs = (prev.buildInputs or [ ])
                      ++ [ leanNixPkgs.z3 ];
                  } // pkgs.lib.optionalAttrs (prev.name == s2EvidenceModule) {
                    buildCommand = ''
                      mkdir -p nix-generated
                      cp ${s2Artifacts}/*.hex nix-generated/
                    '' + prev.buildCommand;
                    # #254: the register module's own import, also
                    # from the LIVE blueprint and placed separately for the
                    # same reason: no two bodies of evidence may read each
                    # other's programs.
                  } // pkgs.lib.optionalAttrs (prev.name == registerModule) {
                    buildCommand = ''
                      mkdir -p nix-generated
                      cp ${registerArtifacts}/*.hex nix-generated/
                    '' + prev.buildCommand;
                    # #254: the entitlement module's own two imports,
                    # taken from the LIVE blueprint for the same reason the
                    # migration module's is. A third separate placement, so
                    # the three bodies of evidence cannot read each other's
                    # programs.
                  } // pkgs.lib.optionalAttrs (prev.name == entitlementModule) {
                    buildCommand = ''
                      mkdir -p nix-generated
                      cp ${entitlementArtifacts}/*.hex nix-generated/
                    '' + prev.buildCommand;
                  };
              };

              # The Lean module that carries the eight production imports.
              s2EvidenceModule = "KeriBlaster.S2Evidence";

              # The complete S2 production surface with its declared
              # parameter counts. This list is the selection key set; the
              # blueprint remains the only source of program bytes.
              s2Programs = [
                {
                  title = "checkpoint.checkpoint.spend";
                  params = 6;
                }
                {
                  title = "hash_proof.hash_proof.mint";
                  params = 0;
                }
                {
                  title = "checkpoint_observer.observer_lifecycle.withdraw";
                  params = 3;
                }
                {
                  title = "checkpoint_observer.observer_lifecycle.publish";
                  params = 3;
                }
                {
                  title = "checkpoint_observer.observer_advance.withdraw";
                  params = 1;
                }
                {
                  title = "checkpoint_observer.observer_advance.publish";
                  params = 1;
                }
                {
                  title = "checkpoint_observer.observer_enforcement.withdraw";
                  params = 1;
                }
                {
                  title = "checkpoint_observer.observer_enforcement.publish";
                  params = 1;
                }
              ];

              # The eight exact single-CBOR-hex programs plus a
              # title/params/hash manifest, derived only from the SHA-bound
              # production blueprint. Nothing here is tracked in Git and
              # nothing is hand-written: a substituted or renamed validator
              # fails the cardinality and parameter tests below.
              s2Artifacts = pkgs.runCommand "cardano-keri-s2-uplc-programs" {
                nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
              } ''
                set -euo pipefail
                mkdir -p "$out"
                blueprint=${frozenM8Blueprint}
                actual_blueprint_sha256="$(sha256sum "$blueprint" | cut -d ' ' -f 1)"
                echo "expected blueprint sha256: ${expectedBlueprintSha256}" >&2
                echo "actual blueprint sha256:   $actual_blueprint_sha256" >&2
                test "$actual_blueprint_sha256" = "${expectedBlueprintSha256}"
                ${pkgs.lib.concatMapStrings (entry: ''
                  title=${pkgs.lib.escapeShellArg entry.title}
                  params=${toString entry.params}
                  test "$(jq -er --arg title "$title" \
                    '[.validators[] | select(.title == $title)] | length' \
                    "$blueprint")" -eq 1
                  test "$(jq -er --arg title "$title" \
                    '.validators[] | select(.title == $title) | (.parameters // []) | length' \
                    "$blueprint")" -eq "$params"
                  jq -er --arg title "$title" \
                    -f ${./blaster/extract-program.jq} "$blueprint" \
                    | tr -d '\n\r[:space:]' > "$out/$title.hex"
                  test -s "$out/$title.hex"
                  printf '%s\t%s\t%s\n' "$title" "$params" \
                    "$(sha256sum "$out/$title.hex" | cut -d ' ' -f 1)" \
                    >> "$out/s2-manifest.tsv"
                '') s2Programs}
                test "$(wc -l < "$out/s2-manifest.tsv")" \
                  -eq ${toString (builtins.length s2Programs)}
                test "$(ls "$out"/*.hex | wc -l)" \
                  -eq ${toString (builtins.length s2Programs)}
              '';

              # The Lean evidence executable. It is linked from the same
              # compiled modules that carry the eight production imports, so
              # it cannot report on anything but the imported values.
              s2Evidence = keriBlasterPackage.executable;

              # ---------------------------------------------------------
              # #254: the corrected compiled register at its exact
              # declared arity.
              # ---------------------------------------------------------
              # Read from `e2eWiring.blueprint`, the LIVE blueprint, for the
              # same reason as any changed program: the frozen M8 baseline
              # cannot change when the derivation changes, so a
              # register proof read from it would pass without ever executing
              # the corrected program.
              registerTitle = "checkpoint_register.checkpoint_register.spend";
              registerModule = "KeriBlaster.RegisterArity";

              registerArtifacts =
                pkgs.runCommand "cardano-keri-register-uplc-program" {
                  nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
                } ''
                  set -euo pipefail
                  mkdir -p "$out"
                  blueprint=${e2eWiring.blueprint}
                  test "$(jq -er --arg title "${registerTitle}" \
                    '[.validators[] | select(.title == $title)] | length' \
                    "$blueprint")" -eq 1
                  jq -er --arg title "${registerTitle}" \
                    -f ${./blaster/extract-program.jq} "$blueprint" \
                    | tr -d '\n\r[:space:]' > "$out/${registerTitle}.hex"
                  test -s "$out/${registerTitle}.hex"
                  sha256sum "$out/${registerTitle}.hex" | cut -d ' ' -f 1 \
                    > "$out/program_sha256"
                  # The declared arity, read from the blueprint itself. It is
                  # never written down here: a hand-authored 8 on this side
                  # would be exactly the duplicated literal whose absence on
                  # the other side produced an arity mismatch.
                  jq -er --arg title "${registerTitle}" \
                    '.validators[] | select(.title == $title)
                     | (.parameters // []) | length' \
                    "$blueprint" > "$out/declared_args"
                '';

              registerRunner = pkgs.writeShellApplication {
                name = "checkpoint-register-blaster";
                runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.jq ];
                text = ''
                  artifacts=${registerArtifacts}
                  declared_args="$(cat "$artifacts/declared_args")"

                  # The identity of the program actually executed below,
                  # recomputed from the extracted bytes rather than restated.
                  program_sha256="$(sha256sum \
                    "$artifacts/${registerTitle}.hex" | cut -d ' ' -f 1)"
                  test "$program_sha256" = "$(cat "$artifacts/program_sha256")"

                  # The applied identity comes from the production derivation,
                  # not from this recipe: the census binary is wired to the same
                  # live blueprint as the deployment suite and emits what it
                  # would publish.
                  identity="$(\
                    KERI_REGISTER_IDENTITY=1 \
                    ${e2eWiring.derivedControls}/bin/s254r-derived-controls)"

                  field() {
                    printf '%s\n' "$identity" \
                      | tr ' ' '\n' | grep "^$1=" | cut -d '=' -f 2-
                  }

                  derived_program_sha256="$(field program_sha256)"
                  script_hash="$(field script_hash)"
                  derived_declared_args="$(field declared_args)"
                  applied_args="$(field applied_args)"

                  # The derivation and the CEK must be talking about the same
                  # program and the same declaration. Without this the row
                  # could announce one validator's identity above another
                  # validator's execution.
                  test "$derived_program_sha256" = "$program_sha256"
                  test "$derived_declared_args" = "$declared_args"

                  printf 'M8.register-target title=%s program_sha256=%s script_hash=%s declared_args=%s applied_args=%s\n' \
                    "${registerTitle}" "$program_sha256" "$script_hash" \
                    "$declared_args" "$applied_args"

                  REGISTER_EVIDENCE=1 ${s2Evidence}/bin/s2-evidence
                '';
              };

              # ---------------------------------------------------------
              # #254: the exact compiled entitlement family.
              # ---------------------------------------------------------
              # Derived from `e2eWiring.blueprint`, the LIVE blueprint of
              # whatever `onchain/` currently compiles to, for exactly the same
              # reason as the register: `frozenM8Blueprint` holds
              # ms8's baseline at the DEPLOYED bytecode and by construction
              # cannot change when the validators change, so a
              # proof read from it would pass without executing the code it
              # claims to be about. The commitment program does not even
              # exist in that baseline.
              entitlementModule = "KeriBlaster.Entitlement";

              # The target identity, with the applied-argument count the
              # program must still declare. The count is the arity evidence:
              # a deployment that changed the commitment's applied
              # magnitudes would change this number and fail the extraction
              # rather than the proof.
              entitlementPrograms = [{
                role = "commitment";
                title = "bounty_commitment.bounty_commitment.spend";
                params = 1;
              }];

              entitlementArtifacts =
                pkgs.runCommand "cardano-keri-entitlement-uplc-programs" {
                  nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
                } ''
                  set -euo pipefail
                  mkdir -p "$out"
                  blueprint=${e2eWiring.blueprint}
                  ${pkgs.lib.concatMapStrings (entry: ''
                    title=${pkgs.lib.escapeShellArg entry.title}
                    params=${toString entry.params}
                    test "$(jq -er --arg title "$title" \
                      '[.validators[] | select(.title == $title)] | length' \
                      "$blueprint")" -eq 1
                    test "$(jq -er --arg title "$title" \
                      '.validators[] | select(.title == $title) | (.parameters // []) | length' \
                      "$blueprint")" -eq "$params"
                    jq -er --arg title "$title" \
                      -f ${./blaster/extract-program.jq} "$blueprint" \
                      | tr -d '\n\r[:space:]' > "$out/$title.hex"
                    test -s "$out/$title.hex"
                    printf '%s\t%s\t%s\t%s\n' ${
                      pkgs.lib.escapeShellArg entry.role
                    } "$title" "$params" \
                      "$(sha256sum "$out/$title.hex" | cut -d ' ' -f 1)" \
                      >> "$out/entitlement-manifest.tsv"
                  '') entitlementPrograms}
                  test "$(wc -l < "$out/entitlement-manifest.tsv")" \
                    -eq ${toString (builtins.length entitlementPrograms)}
                  test "$(ls "$out"/*.hex | wc -l)" \
                    -eq ${toString (builtins.length entitlementPrograms)}
                '';

              entitlementRunner = pkgs.writeShellApplication {
                name = "bounty-entitlement-blaster";
                runtimeInputs = [ pkgs.coreutils pkgs.gnugrep ];
                text = ''
                  artifacts=${entitlementArtifacts}

                  # The identity of each program actually executed below,
                  # recomputed from the extracted bytes rather than restated,
                  # so it changes whenever onchain/ changes -- which is the
                  # whole point of reading the live blueprint. The manifest's
                  # own recorded hash is compared against that recomputation,
                  # so a manifest that drifted from its artifacts fails here
                  # rather than being reported as an identity.
                  while IFS=$'\t' read -r role title params recorded; do
                    recomputed="$(sha256sum "$artifacts/$title.hex" \
                      | cut -d ' ' -f 1)"
                    test "$recomputed" = "$recorded"
                    test "$params" -ge 1
                    printf 'M8.entitlement-target role=%s title=%s program_sha256=%s\n' \
                      "$role" "$title" "$recomputed"
                  done < "$artifacts/entitlement-manifest.tsv"

                  ENTITLEMENT_EVIDENCE=1 ${s2Evidence}/bin/s2-evidence
                '';
              };

              artifact = pkgs.runCommand "cardano-keri-blaster-artifact" {
                nativeBuildInputs = [ pkgs.coreutils pkgs.jq ];
              } ''
                set -euo pipefail
                mkdir -p "$out"
                blueprint=${frozenM8Blueprint}
                actual_blueprint_sha256="$(sha256sum "$blueprint" | cut -d ' ' -f 1)"
                echo "expected blueprint sha256: ${expectedBlueprintSha256}" >&2
                echo "actual blueprint sha256:   $actual_blueprint_sha256" >&2
                test "$actual_blueprint_sha256" = "${expectedBlueprintSha256}"

                jq -er --arg title "${title}" \
                  -f ${./blaster/extract-program.jq} "$blueprint" \
                  | tr -d '\n\r[:space:]' \
                  > "$out/checkpoint.checkpoint.spend.flat"
                test -s "$out/checkpoint.checkpoint.spend.flat"

                title_count="$(jq -er --arg title "${title}" \
                  '[.validators[] | select(.title == $title)] | length' \
                  "$blueprint")"
                test "$title_count" -eq 1
                program_sha256="$(sha256sum \
                  "$out/checkpoint.checkpoint.spend.flat" | cut -d ' ' -f 1)"

                printf '%s\t%s\n' \
                  blueprint_sha256 "$actual_blueprint_sha256" \
                  title "${title}" \
                  title_count "$title_count" \
                  program_sha256 "$program_sha256" \
                  source_identity "${sourceIdentity}" \
                  lock_sha256 "${lockSha256}" \
                  > "$out/artifact-identities.tsv"
              '';

              auditRunner = pkgs.writeShellApplication {
                name = "blaster-audit";
                runtimeInputs =
                  [ pkgs.coreutils pkgs.diffutils pkgs.gnugrep pkgs.jq ];
                text = ''
                  if (( $# != 0 )); then
                    echo "blaster-audit: accepts no blueprint path or arguments" >&2
                    exit 64
                  fi

                  blueprint=${frozenM8Blueprint}
                  artifact=${artifact}
                  actual_blueprint_sha256="$(sha256sum "$blueprint" | cut -d ' ' -f 1)"
                  echo "expected blueprint sha256: ${expectedBlueprintSha256}" >&2
                  echo "actual blueprint sha256:   $actual_blueprint_sha256" >&2
                  test "$actual_blueprint_sha256" = "${expectedBlueprintSha256}"
                  test "$(jq -er --arg title "${title}" \
                    '[.validators[] | select(.title == $title)] | length' \
                    "$blueprint")" -eq 1

                  selected="$(mktemp)"
                  trap 'rm -f "$selected"' EXIT
                  jq -er --arg title "${title}" \
                    -f ${./blaster/extract-program.jq} "$blueprint" \
                    | tr -d '\n\r[:space:]' > "$selected"
                  cmp "$selected" "$artifact/checkpoint.checkpoint.spend.flat"
                  program_sha256="$(sha256sum "$selected" | cut -d ' ' -f 1)"

                  grep -Fxq $'blueprint_sha256\t'"$actual_blueprint_sha256" \
                    "$artifact/artifact-identities.tsv"
                  grep -Fxq $'title\t${title}' \
                    "$artifact/artifact-identities.tsv"
                  grep -Fxq $'title_count\t1' \
                    "$artifact/artifact-identities.tsv"
                  grep -Fxq $'program_sha256\t'"$program_sha256" \
                    "$artifact/artifact-identities.tsv"
                  grep -Fxq $'source_identity\t${sourceIdentity}' \
                    "$artifact/artifact-identities.tsv"
                  grep -Fxq $'lock_sha256\t${lockSha256}' \
                    "$artifact/artifact-identities.tsv"

                  jq -er \
                    --arg lean_blaster "62d2d59abda37e90097e655b40e27545bba16f3c" \
                    --arg plutus_core "7cf5a78c54b9694ef093bf49edb5d3799b2a49c9" \
                    --arg ledger_api "577e3eb03b5be09354cfdb1c0d0c12e9e16541a0" '
                    def direct($name): .nodes[.nodes[.root].inputs[$name]];
                    (direct("leanBlaster").locked.rev == $lean_blaster)
                    and (direct("leanBlaster").original.rev == $lean_blaster)
                    and (direct("plutusCoreBlaster").locked.rev == $plutus_core)
                    and (direct("plutusCoreBlaster").original.rev == $plutus_core)
                    and (direct("cardanoLedgerApiBlaster").locked.rev == $ledger_api)
                    and (direct("cardanoLedgerApiBlaster").original.rev == $ledger_api)
                    and ([.nodes[]
                      | select(.locked.type? == "github"
                        or .locked.type? == "gitlab"
                        or .locked.type? == "git")
                      | select((.locked.rev? | type) != "string"
                        or (.locked.rev | length) == 0
                        or (.locked.narHash? | type) != "string"
                        or (.locked.narHash | length) == 0)] | length == 0)
                  ' ${./flake.lock} >/dev/null

                  test -e ${keriBlasterPackage.modRoot}
                  if grep -R -n -E '(^|[^[:alnum:]_])(sorry|axiom)([^[:alnum:]_]|$)' \
                    ${cleanBlasterSource}/*.lean; then
                    echo "blaster-audit: forbidden sorry/axiom in S1 Lean source" >&2
                    exit 1
                  fi

                  printf '%s\n' \
                    "artifact.blueprint_sha256=$actual_blueprint_sha256" \
                    "artifact.title=${title}" \
                    "artifact.title_count=1" \
                    "artifact.program_sha256=$program_sha256" \
                    "artifact.source_identity=${sourceIdentity}" \
                    "artifact.lock_sha256=${lockSha256}" \
                    "toolchain.lean=${leanToolchain}" \
                    "toolchain.lean_blaster=${leanBlaster.rev}:${leanBlaster.narHash}" \
                    "toolchain.plutus_core_blaster=${plutusCoreBlaster.rev}:${plutusCoreBlaster.narHash}" \
                    "toolchain.cardano_ledger_api_blaster=${cardanoLedgerApiBlaster.rev}:${cardanoLedgerApiBlaster.narHash}" \
                    "toolchain.z3=${leanNixPkgs.z3.version}:z3-4.15.2:sha256-hUGZdr0VPxZ0mEUpcck1AC0MpyZMjiMw/kK8WX7t0xU=" \
                    "toolchain.aiken=${pkgs.aiken.version}:${nixpkgs.rev}:${nixpkgs.narHash}" \
                    "toolchain.nixpkgs=${nixpkgs.rev}:${nixpkgs.narHash}" \
                    "toolchain.lean4_nix=${lean4Nix.rev}:${lean4Nix.narHash}" \
                    "toolchain.lean_nixpkgs=${leanNixpkgs.rev}:${leanNixpkgs.narHash}" \
                    "PASS: exact production artifact and pinned Blaster toolchain audited"
                '';
              };

              runner = pkgs.writeShellApplication {
                name = "blaster";
                runtimeInputs = [
                  auditRunner
                  pkgs.bash
                  pkgs.coreutils
                  pkgs.diffutils
                  pkgs.gnugrep
                  pkgs.jq
                ];
                text = ''
                  bash ${./blaster/test-extraction.sh} \
                    ${./blaster/extract-program.jq}
                  bash ${./blaster/test-production-source.sh} \
                    ${pkgs.lib.getExe auditRunner}
                  ${pkgs.lib.getExe auditRunner}

                  # The S2 evidence oracle and its falsification controls run
                  # from this same runner, which is the only path the frozen
                  # gate exercises (gate -> just blaster -> nix run
                  # .#blaster -> apps.blaster). A control reachable only by
                  # hand could never fail the gate.
                  # Two identifiers the evidence module cannot compute for
                  # itself. The pinned evaluator revision is taken from the
                  # locked flake input rather than transcribed, so it cannot
                  # disagree with the toolchain audit printed above. The
                  # decisive log SHA-256 refers to a PREVIOUS run's artifact,
                  # which lives outside the build sandbox by construction;
                  # the S2 v2 gate re-hashes that real file before accepting
                  # any row that names it, so this constant cannot drift
                  # unnoticed. Exported so the falsification controls, which
                  # re-invoke the same binary, run under identical inputs.
                  export S2_PINNED_PLUTUS_CORE_REV=${plutusCoreBlaster.rev}
                  export S2_DECISIVE_LOG_SHA256=829f62f062b474ed2ba380d9b230c3dfb57049a95d626b7ada4935ea10f28c59

                  S2_ARTIFACTS=${s2Artifacts} ${s2Evidence}/bin/s2-evidence
                  bash ${./blaster/test-s2-contract.sh} \
                    ${s2Evidence}/bin/s2-evidence \
                    ${s2Artifacts} \
                    ${cleanBlasterSource}/KeriBlaster/S2Evidence.lean
                  echo "PASS: blaster app executed controls, extraction, pin audit, and Lean build"
                '';
              };
              check = pkgs.runCommand "blaster-check" { } ''
                ${pkgs.lib.getExe runner}
                touch "$out"
              '';
            in {
              inherit artifact auditRunner check runner registerRunner
                entitlementRunner;
              lean = leanPkgs.lean-all;
            });

          # Linux release artifacts (AppImage, DEB, RPM) via NixOS/bundlers.
          # Release artifacts use the bare Cabal version; dev artifacts append
          # -<shortRev> so PR/manual runs never collide with tag publications.
          cabalVersion = pkgs.lib.fileContents
            (pkgs.runCommand "cabal-version" { } ''
              sed -n 's/^version:[[:space:]]*//p' ${
                ./cardano-keri.cabal
              } | head -1 | tr -d '[:space:]' > $out
            '');
          linuxArtifacts =
            if system == "x86_64-linux" && e2eWiring ? ckeriRunner then
              import ./nix/linux-release.nix {
                lib = pkgs.lib;
                inherit pkgs;
                bundlers = bundlers.bundlers.${system};
                exePackage = e2eWiring.ckeriRunner;
                version = cabalVersion;
              }
            else
              { };
          linuxDevArtifacts =
            if system == "x86_64-linux" && e2eWiring ? ckeriRunner then
              import ./nix/linux-release.nix {
                lib = pkgs.lib;
                inherit pkgs;
                bundlers = bundlers.bundlers.${system};
                exePackage = e2eWiring.ckeriRunner;
                version = cabalVersion;
                shortRev = self.shortRev or "dirty";
              }
            else
              { };

          # #711: the demo's executables as one package: `nix shell -i -k HOME -k TERM '<reference>#demo'` puts exactly its links on the PATH, which nix builds itself, with no
          # setup script and no hook. devShells.demo holds the same package, so the list is stated once.
          # The blueprint of this tree's own build, which the registry commands of a registry deployed in the demo are of; the packaged command's default is the same file, and the
          # shell exports it as CKERI_BLUEPRINT. An explicit CKERI_BLUEPRINT or --blueprint still wins, as with the packaged command.
          demoBlueprint = e2eWiring.blueprint or null;
          demoPackage = if e2eWiring ? ckeriRunner then
            let
              # The bash of nixpkgs reads /etc/bashrc, which sets the login PATH, when a `bash -c` finds a socket on its standard input (it takes the call for one of rshd or sshd;
              # an agent tool or a remote shell gives it one): the demo PATH is then replaced and a command is not found. --norc keeps it from doing that; the wrapper is a binary, because
              # a script would run under that same bash before it could pass the flag.
              demoBash = pkgs.runCommand "ckeri-demo-bash" {
                nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
              }
                "makeBinaryWrapper ${pkgs.bashInteractive}/bin/bash $out/bin/bash --add-flags --norc";
              # The chain a typed `devnet --protocol-version 11` starts in the demo shell: epochs of 900 slots, the genesis of the hosted journeys that sign outside the run. Singular's
              # own has epochs of 100, in which a body built now expires before a deploy has sent it. A genesis folder named in the environment still wins.
              demoDevnet = pkgs.runCommand "ckeri-demo-devnet" {
                nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
              } "makeBinaryWrapper ${
                inputs.singularDevnet.packages.${system}.devnet
              }/bin/devnet $out/bin/devnet --set-default E2E_GENESIS_DIR_PROTOCOL_11 ${e2eWiring.externalWindowGenesis}";
            in pkgs.runCommand "ckeri-demo-bin" { } ''
              mkdir -p $out/bin
              ln -s ${e2eWiring.ckeriRunner}/bin/ckeri $out/bin/ckeri
              ln -s ${demoKli} $out/bin/kli
              ln -s ${demoSettings} $out/bin/demo-settings
              ln -s ${
                inputs.singularDevnet.packages.${system}.singular
              }/bin/singular $out/bin/singular
              ln -s ${demoDevnet}/bin/devnet $out/bin/devnet
              # the ordinary tools the runbook reads and checks files with; the bash is the one with line editing, for the interactive form
              ln -s ${pkgs.coreutils}/bin/cat $out/bin/cat
              ln -s ${pkgs.coreutils}/bin/ls $out/bin/ls
              ln -s ${pkgs.coreutils}/bin/sleep $out/bin/sleep
              # demo-settings makes the folder of the wallet configuration file
              ln -s ${pkgs.coreutils}/bin/mkdir $out/bin/mkdir
              ln -s ${demoBash}/bin/bash $out/bin/bash
              # nix develop's own entry script makes its build directory and removes it on exit; the runbook calls neither
              ln -s ${pkgs.coreutils}/bin/mktemp $out/bin/mktemp
              ln -s ${pkgs.coreutils}/bin/rm $out/bin/rm
            ''
          else
            null;

        in {
          packages = {
            unit-tests = unit-tests-exe;
            inherit cwt;
            wallet-docs = wallet-docs-exe;
            format = format-runner;
            format-check = format-check-runner;
            hlint = hlint-runner;
          } // pkgs.lib.optionalAttrs (demoPackage != null) {
            demo = demoPackage;
            kli-release-file = kliReleaseFile;
          } // pkgs.lib.optionalAttrs (e2eWiring ? runner) {
            ckeri = e2eWiring.ckeriRunner;
            deployment-tests = e2eWiring.deploymentTestsRunner;
            e2e = e2eWiring.runner;
            e2e-sweep = e2eWiring.sweepRunner;
            e2e-registry-timing = e2eWiring.timingRunner;
            e2e-reference-input-margins = e2eWiring.referenceInputMarginsRunner;
            plutus-blueprint = e2eWiring.blueprint;
            s254r-derived-controls = e2eWiring.derivedControls;
          } // pkgs.lib.optionalAttrs (blasterWiring ? runner) {
            blaster = blasterWiring.runner;
            checkpoint-register-blaster = blasterWiring.registerRunner;
            bounty-entitlement-blaster = blasterWiring.entitlementRunner;
            lean = blasterWiring.lean;
          } // pkgs.lib.optionalAttrs (linuxArtifacts ? appimage) {
            ckeri-appimage = linuxArtifacts.appimage;
            ckeri-deb = linuxArtifacts.deb;
            ckeri-rpm = linuxArtifacts.rpm;
            linux-release-artifacts =
              pkgs.runCommand "ckeri-linux-release-artifacts" {
                inherit (linuxArtifacts) appimage deb rpm;
                version = cabalVersion;
              } ''
                mkdir -p $out
                cp "$appimage" "$out/ckeri-$version-x86_64.AppImage"
                cp ${kliReleaseFile} "$out/ckeri-kli-$version.py"
                cp "$deb"/* $out/ 2>/dev/null || true
                cp "$rpm"/* $out/ 2>/dev/null || true
              '';
          } // pkgs.lib.optionalAttrs (linuxDevArtifacts ? appimage) {
            ckeri-dev-appimage = linuxDevArtifacts.appimage;
            ckeri-dev-deb = linuxDevArtifacts.deb;
            ckeri-dev-rpm = linuxDevArtifacts.rpm;
            linux-dev-release-artifacts =
              pkgs.runCommand "ckeri-linux-dev-release-artifacts" {
                inherit (linuxDevArtifacts) appimage deb rpm;
                version = cabalVersion;
                shortRev = self.shortRev or "dirty";
              } ''
                mkdir -p $out
                cp "$appimage" "$out/ckeri-$version-$shortRev-x86_64.AppImage"
                cp ${kliReleaseFile} "$out/ckeri-kli-$version-$shortRev.py"
                cp "$deb"/* $out/ 2>/dev/null || true
                cp "$rpm"/* $out/ 2>/dev/null || true
              '';
          };
          checks = {
            unit-tests = unit-tests-check;
            bundle-staging-tests = bundle-staging-tests-check;
            backend-check = backend-check-check;
            attestation-burn-rule = attestation-burn-rule-check;
            signer-rules = signer-rules-check;
            rules-package = rules-package-check;
            query-algebra = query-algebra-check;
            singular-pin-agreement = singular-pin-agreement-check;
            wallet-help-equality = wallet-help-equality-check;
            ckeri-version-commit = ckeri-version-commit-check;
            wallet-docs = wallet-docs-check;
          } // pkgs.lib.optionalAttrs (e2eWiring ? check) {
            deployment-tests = e2eWiring.deploymentTestsCheck;
            keripy-admission = e2eWiring.keripyAdmissionCheck;
            e2e = e2eWiring.check;
            e2e-shard-coverage = e2eWiring.shardCoverage;
            test-release-aiken = e2eWiring.testReleaseCheck;
            sweep-consistency = e2eWiring.sweepConsistency;
          } // pkgs.lib.mapAttrs'
            (name: shardCheck: pkgs.lib.nameValuePair "e2e-${name}" shardCheck)
            (e2eWiring.shardChecks or { })
            // pkgs.lib.optionalAttrs (e2eWiring ? ckeriRunner) {
              # #643: the agent skill names only commands and flags that the built ckeri, singular and the demo shell's kli, demo-settings and devnet have, and the check can fail (controls).
              ckeri-skill = pkgs.runCommand "ckeri-skill-commands" {
                nativeBuildInputs = [
                  pkgs.bash
                  pkgs.coreutils
                  pkgs.gnugrep
                  pkgs.gnused
                  pkgs.gawk
                  pkgs.yq-go
                ];
              } ''
                SKILL_NAME=ckeri bash ${
                  ../scripts/check-ckeri-skill.sh
                } --self-test ${../skills/ckeri} \
                  ${e2eWiring.ckeriRunner}/bin/ckeri ${
                    inputs.singularDevnet.packages.${system}.singular
                  }/bin/singular ${demoKli} \
                  ${demoSettings} ${
                    inputs.singularDevnet.packages.${system}.devnet
                  }/bin/devnet
                touch "$out"
              '';
              # the demo shell's kli keeps the witness threshold of an identifier it rotates (local witnesses, over loopback); the reading is controlled by a rotation that changes it
              demo-kli-rotate = pkgs.runCommand "demo-kli-rotate" {
                nativeBuildInputs =
                  [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.util-linux ];
              } ''
                bash ${../scripts/check-demo-kli-rotate.sh} ${demoKli}
                # the same for the release file, installed as `kli`: it finds libsodium by its name, and holds its own defaults
                PATH=${releasedKli}/bin:$PATH LD_LIBRARY_PATH=${
                  inputs.keriFixtures.packages.${system}.libsodium
                }/lib bash ${../scripts/check-demo-kli-rotate.sh} ${releasedKli}/bin/kli
                touch "$out"
              '';
              # #908: the guides' registry deploy commands are accepted by the built ckeri and use fault bound 0; the check can fail (controls).
              ckeri-deploy-commands = pkgs.runCommand "ckeri-deploy-commands" {
                nativeBuildInputs = [
                  pkgs.bash
                  pkgs.coreutils
                  pkgs.findutils
                  pkgs.gnugrep
                  pkgs.gnused
                  pkgs.gawk
                ];
              } ''
                export HOME=$TMPDIR
                bash ${../scripts/check-deploy-commands.sh} --self-test ${../docs} ${../skills/ckeri} \
                  ${e2eWiring.ckeriRunner}/bin/ckeri ${e2eWiring.blueprint}
                touch "$out"
              '';
            } // pkgs.lib.optionalAttrs (blasterWiring ? check) {
              blaster = blasterWiring.check;
            };
          apps = {
            format = {
              type = "app";
              program = "${format-runner}/bin/format";
            };
            format-check = {
              type = "app";
              program = "${format-check-runner}/bin/format-check";
            };
            hlint = {
              type = "app";
              program = "${hlint-runner}/bin/hlint";
            };
            unit-tests = {
              type = "app";
              program = "${unit-tests-runner}/bin/unit-tests";
            };
            attestation-burn-rule = {
              type = "app";
              program =
                "${attestation-burn-rule-runner}/bin/attestation-burn-rule";
            };
            signer-rules = {
              type = "app";
              program = "${signer-rules-runner}/bin/signer-rules";
            };
            rules-package = {
              type = "app";
              program = "${rules-package-runner}/bin/rules-package";
            };
            backend-check = {
              type = "app";
              program = "${backend-check-runner}/bin/backend-check";
            };
            query-algebra = {
              type = "app";
              program = "${query-algebra-runner}/bin/query-algebra";
            };
          } // pkgs.lib.optionalAttrs (e2eWiring ? runner) {
            ckeri = {
              type = "app";
              program = "${e2eWiring.ckeriRunner}/bin/ckeri";
            };
            deployment-tests = {
              type = "app";
              program =
                "${e2eWiring.deploymentTestsRunner}/bin/deployment-tests";
            };
            e2e = {
              type = "app";
              program = "${e2eWiring.runner}/bin/e2e";
            };
            e2e-sweep = {
              type = "app";
              program = "${e2eWiring.sweepRunner}/bin/e2e-sweep";
            };
            # Tool, not a guarantee: the registry register-and-fold shard as a program, so that one example of it can be selected (`-- --skip` or `-- --match`) while it is worked on; the hosted job builds the check.
            e2e-registry-register-fold = {
              type = "app";
              program =
                "${e2eWiring.shardPrograms.registry-register-fold}/bin/e2e-registry-register-fold";
            };
            e2e-registry-timing = {
              type = "app";
              program = "${e2eWiring.timingRunner}/bin/e2e-registry-timing";
            };
            e2e-reference-input-margins = {
              type = "app";
              program =
                "${e2eWiring.referenceInputMarginsRunner}/bin/e2e-reference-input-margins";
            };
            journey-deploy-routes = {
              type = "app";
              program =
                "${e2eWiring.deployRoutesRunner}/bin/journey-deploy-routes";
            };
            journey-independent-register = {
              type = "app";
              program =
                "${e2eWiring.independentRegisterRunner}/bin/journey-independent-register";
            };
          } // pkgs.lib.optionalAttrs (blasterWiring ? runner) {
            blaster = {
              type = "app";
              program = "${blasterWiring.runner}/bin/blaster";
            };
          } // pkgs.lib.optionalAttrs (system == "x86_64-linux") {
            linux-artifact-smoke = {
              type = "app";
              program = "${
                  pkgs.writeShellApplication {
                    name = "linux-artifact-smoke";
                    runtimeInputs = [ pkgs.cpio pkgs.rpm pkgs.dpkg ];
                    text = builtins.readFile ./nix/linux-artifact-smoke.sh;
                  }
                }/bin/linux-artifact-smoke";
            };
          };
          # The focused proof command is
          # `nix develop -c cabal run deployment-tests`, and
          # `nix develop -c` does NOT run `shellHook` -- setting the binding
          # there would leave the focused command without the blueprint while
          # the gate runner had it, so the same fixture would pass under one
          # command and fail under the other. It is therefore a real derivation
          # environment attribute, which `-c` does honour.
          # #643: the demo shell: `nix develop 'github:lambdasistemi/cardano-keri?dir=offchain#demo'` puts exactly the executables the runbook of
          # skills/ckeri/references/demo-452.md calls on the PATH (ckeri of this tree, singular and devnet of the flake's pin, kli of keripy 1.3.5, demo-settings, cat, ls, sleep,
          # bash) and the two that nix develop's own entry script needs (mktemp, rm), and nothing else.
          # The stdenv needs coreutils while it sets the shell up; postHook then replaces the PATH with the directory of exactly those links.
          # #711: the executables are the package `demo` (packages.demo above), so the list is stated once; the shell is the older entry and keeps its diagnostic.
          devShells.demo = if e2eWiring ? ckeriRunner then
            let demoBin = demoPackage;
            in (pkgs.mkShell.override {
              stdenv = pkgs.stdenvNoCC.override {
                initialPath = [ pkgs.coreutils pkgs.bashNonInteractive ];
              };
            }) {
              name = "ckeri-demo";
              packages = [ demoBin ];
              postHook =
                "export PATH=${demoBin}/bin CKERI_BLUEPRINT=${demoBlueprint}";
              # an interactive nix develop sources the person's ~/.bashrc before it evaluates shellHook, so this is the last word on the PATH
              # a recurrence of a shell without its executables names itself: the PATH it found and where ckeri should be
              # demo-hook-begin
              shellHook = ''
                export PATH=${demoBin}/bin
                export CKERI_BLUEPRINT=${demoBlueprint}
                if ! command -v ckeri > /dev/null || ! command -v singular > /dev/null; then
                  echo "demo shell: ckeri or singular is not on the PATH. PATH=$PATH; ckeri should be ${e2eWiring.ckeriRunner}/bin/ckeri" >&2
                fi
              '';
              # demo-hook-end
            }
          else
            project.shell;
          devShells.default = project.shell.overrideAttrs (_previous: {
            KERI_ATTESTED_BLUEPRINT = keriBlueprintPath;
            KERI_RELEASED_BLUEPRINT = releasedBlueprintPath;
          });
        };
    };
}
