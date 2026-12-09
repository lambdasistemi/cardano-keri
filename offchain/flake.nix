{
  description = "cardano-keri Haskell library (Ed25519 + CESR, wasm-portable)";
  nixConfig = {
    extra-substituters = [ "https://cache.iog.io" ];
    extra-trusted-public-keys =
      [ "hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ=" ];
  };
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
    # #176: the canonical OpenAPI contract lives at the repo-root
    # docs/assets/swagger/ (read by mkdocs and this flake's SwaggerDriftSpec
    # alike) but this flake's own `src` is necessarily scoped to offchain/,
    # same reasoning as the `onchain` input above. Sourced as its own flake
    # input rather than a second tracked copy under offchain/.
    docsSwagger = {
      url = "path:../docs/assets/swagger";
      flake = false;
    };
    # #219 A4 follow-up: ManifestSpec.hs's board-manifest-integrity check
    # (added restructuring the live board-policy assertion into a
    # manifest-integrity check) reads the committed
    # deploy/preprod/board-manifest.json — repo-root, outside offchain/'s
    # own `src`, same reasoning as `onchain`/`docsSwagger` above. Sourced as
    # its own flake input and passed via an env var (mirrors how `blueprint`
    # itself reaches deploymentTestsRunner) rather than a symlink, which
    # cannot survive haskell.nix re-rooting `src` into its own store copy.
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
      "github:lambdasistemi/singular/7d2baa05343f1dbd8b46176dc84f86729654118e?dir=offchain";
    # The deployment blueprint (plutus.json) Singular ships for its registry commands, built from the same revision: what Singular's own
    # `registry create` is given when a journey needs a bundle Singular wrote. Same revision as the input above, checked by `singular-pin-agreement`.
    singularBlueprint.url =
      "github:lambdasistemi/singular/7d2baa05343f1dbd8b46176dc84f86729654118e?dir=applications/open-datum/onchain";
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

          # #176: `data-files` declares docs/assets/swagger/query-api.json
          # (the one repo-root canonical file, via the docsSwagger input
          # above) but this flake's `src` is necessarily scoped to offchain/
          # (haskell.nix re-roots `src` into its own isolated store copy, so
          # a relative symlink pointing above it cannot survive). Cabal's
          # `copy` phase installs the package's data-files for every single
          # component (library, each sublibrary, every exe/test-suite), each
          # built from its own unpacked source copy — so this is a
          # package-level `postUnpack` (not a single component's preBuild),
          # which haskell.nix passes down as the default for every
          # component's own hook. No second hand-maintained copy tracked
          # under offchain/.
          swagger-data-overlay = { lib, pkgs, ... }: {
            packages.cardano-keri.postUnpack = ''
              mkdir -p "$sourceRoot/docs/assets/swagger"
              cp ${inputs.docsSwagger}/query-api.json \
                "$sourceRoot/docs/assets/swagger/query-api.json"
            '';
          };

          project = pkgs.haskell-nix.cabalProject' {
            name = "cardano-keri";
            src = ./.;
            compiler-nix-name = "ghc9123";
            modules = [ fix-libs swagger-data-overlay ];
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
              # devshell-offchain` and CI run `cabal update
              # --project-file=cabal.project.devshell` first (hackage over http + the
              # local CHaP index generated offline). The augmented config is written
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

                # #266: the public-surface guard runs a
                # GHC session over the COMPILED package modules, and a binary
                # linked against the GHC API cannot find a compiler installation
                # by itself: `findTopDir Nothing` answers <dirname exe>/../lib and
                # GHC.Settings.Config carries no libdir. So the environment is
                # supplied explicitly here, in the SAME two bindings the packaged
                # `local-write-path-check` runner exports, so the in-shell
                # `cabal test` and the packaged run observe one contract rather
                # than two. Absent or unusable bindings make the guard fail closed
                # (it never reports an empty public surface).
                #
                # The dev-shell's compiled modules are cabal's, so the databases
                # are cabal's three: this shell's GHC package DB (reached through
                # the libdir), cabal's store — where the CHaP stack is installed
                # `global` style — and dist-newstyle's in-place component
                # registrations. Globbed rather than pinned so a compiler bump
                # does not silently select a stale directory; a superfluous store
                # DB is harmless, an absent one is skipped, and an empty result
                # fails the guard closed at session start.
                export KERI_PUBLIC_SURFACE_GHC_LIBDIR="$NIX_GHC_LIBDIR"
                __keri_dbs=""
                for __keri_db in \
                  "$PWD"/dist-newstyle/packagedb/ghc-* \
                  "''${XDG_STATE_HOME:-$HOME/.local/state}"/cabal/store/ghc-*/package.db; do
                  [ -d "$__keri_db" ] || continue
                  __keri_dbs="''${__keri_dbs:+$__keri_dbs:}$__keri_db"
                done
                export KERI_PUBLIC_SURFACE_PACKAGE_DBS="$__keri_dbs"
              '';
            };
          };

          unit-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.unit-tests;
          indexer-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.indexer-tests;
          # #257: the focused chain-query algebra proof suite.
          chain-query-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.chain-query-tests;
          # #240: the five base-oracle capture suites plus
          # the local write-path atomicity/reference/settlement proof.
          publisher-migration-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.publisher-migration-tests;
          board-migration-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.board-migration-tests;
          local-write-path-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.local-write-path-tests;
          # #177: the packaged `ckeri` executable itself, top-level
          # (unlike e2eWiring.ckeriRunner below) so `backend-check` can prove
          # its --help/status surface without depending on the Aiken
          # blueprint e2eWiring exists for.
          ckeri-exe = project.hsPkgs.cardano-keri.components.exes.ckeri;
          cli-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.cli-tests;
          # #621: the refusals of the offline bundle inspector, one at a time.
          bundle-inspection-tests-exe =
            project.hsPkgs.cardano-keri.components.tests.bundle-inspection-tests;
          ckeri-query-exe =
            project.hsPkgs.cardano-keri.components.exes.ckeri-query;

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
          bundle-inspection-tests-runner = pkgs.writeShellApplication {
            name = "bundle-inspection-tests";
            text = ''
              exec ${bundle-inspection-tests-exe}/bin/bundle-inspection-tests "$@"
            '';
          };
          bundle-inspection-tests-check =
            pkgs.runCommand "bundle-inspection-tests-check" { } ''
              ${bundle-inspection-tests-runner}/bin/bundle-inspection-tests
              touch $out
            '';
          indexer-tests-runner = pkgs.writeShellApplication {
            name = "indexer-tests";
            text = ''
              exec ${indexer-tests-exe}/bin/indexer-tests "$@"
            '';
          };
          indexer-tests-check = pkgs.runCommand "indexer-tests-check" { } ''
            ${indexer-tests-runner}/bin/indexer-tests
            touch $out
          '';
          # #240: the permanent local-write-path family gate.
          # Runs the local-write-path suites of the kept writes (the publisher,
          # the endpoint board and the local write path), requiring every one
          # to pass with a non-zero example count -- positive proof; an empty,
          # skipped, timed-out, or unclassifiable population fails closed,
          # never a silent pass. This is the
          # permanent gate `just ci-offchain`/`./gate.sh` runs every time -- the root
          # `local-write-path-check` recipe gate.sh's own preflight looks
          # for by name.
          keriBlueprintPath =
            if (e2eWiring ? blueprint) then "${e2eWiring.blueprint}" else "";

          # #576 R2: the blueprint above is the CURRENT source build, whose
          # checkpoint is of the attested generation (it requires the change
          # attestation in the mint field). The observer-era derivations
          # (deriveV1Scripts, deriveRegistryScripts, the registry deployment),
          # the builders and their journeys are of the DEPLOYED generation, and
          # run against the blueprint of that generation: the committed build
          # of the sources at 8fdfcf6c (the last commit before the two-policy
          # advance), whose checkpoint reads the advance observer's withdrawal.
          # `KERI_CHECKPOINT_BLUEPRINT` is that one; `KERI_ATTESTED_BLUEPRINT`
          # is the current source build. The observer-era derivation refuses
          # the attested blueprint (`attestedBlueprintRefusal`), so the CLI,
          # whose default is the current build, cannot publish the wrong
          # generation.
          keriDeployedBlueprintPath = "${./deployed-generation/plutus.json}";

          # #263: the RECOVERED deployed
          # endpoint-board artifact, bound separately from
          # `KERI_CHECKPOINT_BLUEPRINT` and never aliased to it. That blueprint
          # is the current source build under the pinned aiken 1.1.23
          # toolchain; its endpoint-board validator hashes to `398a358a…`, not
          # to the deployed `54494f8a…`, so substituting it would silently
          # prove the wrong program. The artifact lives at repo-root
          # `deploy/preprod/`, outside this flake's own `src`, so it arrives
          # through the existing `deployPreprod` input exactly as
          # `board-manifest.json` already does. Every consumer below fails
          # closed on an empty or missing value rather than falling back.
          keriBoardBlueprintPath =
            "${inputs.deployPreprod}/endpoint-board-blueprint.json";

          # The board manifest the packaged runners export (`deploymentTestsRunner`, `derivedControls`): the development shell
          # must observe the same value, or the endpoint-board example passes under one command and fails under the other.
          keriBoardManifestPath = "${inputs.deployPreprod}/board-manifest.json";

          # #266: the packaged counterpart of the
          # dev-shell bindings above: the compiler environment the public-surface
          # guard runs its GHC session in. `local-write-path-check` executes the
          # haskell.nix-built suite from a writeShellApplication whose PATH holds
          # only the test executables, so without these two bindings the session
          # has neither a libdir nor any database describing this package's
          # compiled components, and the guard would have to either fail or (far
          # worse) report an empty public surface.
          #
          # The environment registers every library component of this package,
          # named explicitly rather than discovered, so a new component that is
          # not added here makes the guard fail closed on an unresolvable route
          # instead of quietly dropping that route from the public surface.
          surfaceGhc = project.pkg-set.config.ghc.package;
          surfaceGhcEnv = project.ghcWithPackages (ps: [
            ps.cardano-keri.components.library
            ps.cardano-keri.components.sublibs.bundle-inspection
            ps.cardano-keri.components.sublibs.chain-query
            ps.cardano-keri.components.sublibs.chain-query-koios
            ps.cardano-keri.components.sublibs.cli
            ps.cardano-keri.components.sublibs.deployment
            ps.cardano-keri.components.sublibs.deployment-koios
            ps.cardano-keri.components.sublibs.indexer
            ps.cardano-keri.components.sublibs.key-source
            ps.cardano-keri.components.sublibs.public-surface-fixtures
            ps.cardano-keri.components.sublibs.registry-commands
            ps.cardano-keri.components.sublibs.write-composition
          ]);
          surfaceGhcLibdir =
            "${surfaceGhcEnv}/lib/ghc-${surfaceGhc.version}/lib";
          surfacePackageDb = "${surfaceGhcLibdir}/package.conf.d";

          local-write-path-check-runner = pkgs.writeShellApplication {
            name = "local-write-path-check";
            runtimeInputs = [
              publisher-migration-tests-exe
              board-migration-tests-exe
              local-write-path-tests-exe
              cli-tests-exe
              ckeri-exe
              pkgs.coreutils
              pkgs.gnugrep
            ];
            text = ''
              # Enter the pinned flake source so both a plain
              # `nix run` (already invoked with CWD=offchain by the root
              # `local-write-path-check` recipe) and the sandboxed
              # `checks.local-write-path-check` build (which starts in an
              # empty build directory) read the SAME `cardano-keri.cabal`
              # `Cardano.KERI.CLI.WriteCompositionBoundarySpec` needs --
              # never an ambient/caller directory.
              cd ${./.}

              # #266: the compiler environment for the public-surface guard's
              # GHC session, in the same two bindings the dev shell exports.
              export KERI_PUBLIC_SURFACE_GHC_LIBDIR="${surfaceGhcLibdir}"
              export KERI_PUBLIC_SURFACE_PACKAGE_DBS="${surfacePackageDb}"


              # #263: the board binding, fail closed.
              # Board post/update/retire seed their reference row with the
              # recovered deployed script; without this the three complete
              # read-set proofs cannot run at all.
              export KERI_BOARD_BLUEPRINT="${keriBoardBlueprintPath}"
              if [ ! -s "$KERI_BOARD_BLUEPRINT" ]; then
                echo "FAIL: KERI_BOARD_BLUEPRINT is unset or empty; the board post/update/retire read-set proofs cannot run" >&2
                exit 1
              fi

              status=0

              # `cli-tests` (not just the migration
              # suites) is the compiled boundary instrument -- it is the
              # test-suite carrying `WriteCompositionBoundarySpec`, whose
              # positive control and `write-composition` Cabal-dependency
              # census make a reintroduced provider dependency/import/call
              # falsifiable. Omitting it here would
              # mean the permanent gate never re-proves that boundary.
              for suite in \
                publisher-migration-tests \
                board-migration-tests \
                local-write-path-tests \
                cli-tests; do
                echo "=== $suite ==="
                # hspec colours its output on GitHub Actions, wrapping each summary in
                # escape codes; --no-color keeps the text the anchored classifier
                # below reads colour-free at its source.
                output="$("$suite" --no-color 2>&1)" && exit_code=0 || exit_code=$?
                echo "$output"
                if [ "$exit_code" -ne 0 ]; then
                  echo "FAIL: $suite exited $exit_code" >&2
                  status=1
                  continue
                fi
                if ! grep -qE '^[1-9][0-9]* examples?, 0 failures\b' <<<"$output"; then
                  echo "FAIL: $suite did not report a non-zero, all-passing example count (fail closed on empty/skipped/unclassifiable)" >&2
                  status=1
                fi
              done

              # Name/count the write component and every
              # covered write shape explicitly, rather than trusting the
              # five family Hspec totals alone as the census -- a suite
              # could pass zero-relevant examples and still report
              # "N examples, 0 failures" if every write-shape assertion
              # were silently dropped from it.
              echo "=== write-composition component/verb census (T240-S1-13) ==="
              if ! grep -qE '^library write-composition$' cardano-keri.cabal; then
                echo "FAIL: no \`library write-composition\` stanza in cardano-keri.cabal (component census is zero)" >&2
                status=1
              fi
              cli_file=write-composition/Cardano/KERI/Deployment/CLI.hs
              if [ ! -s "$cli_file" ]; then
                echo "FAIL: $cli_file missing or empty (write verb census cannot be non-zero)" >&2
                status=1
              else
                for verb in \
                  runBoardDeploy runBoardPost runBoardUpdate runBoardRetire; do
                  count=0
                  count="$(grep -cE "^$verb ::" "$cli_file" || true)"
                  echo "verb census: $verb=$count"
                  if [ "$count" -eq 0 ]; then
                    echo "FAIL: write verb $verb has zero occurrences in $cli_file (fail closed)" >&2
                    status=1
                  fi
                done
              fi

              # A source-level
              # verb-name grep is not behavioral coverage. Execute the
              # REAL packaged `ckeri` binary's real opt-env-conf parser for
              # every one of the seven write leaves and require the local
              # `--store`/`CKERI_STORE` surface present and every Koios
              # flag/env absent. Two read-only positive controls
              # (`manifest verify`, `board list`) prove the detection
              # method is live -- both are EXPECTED to still expose the
              # Koios surface; if they didn't, an absence
              # elsewhere would prove nothing.
              write_help_check() {
                label=$1
                shift
                help="$(ckeri "$@" --help 2>&1)"
                ok=1
                grep -q -- "--store" <<<"$help" || ok=0
                grep -q "CKERI_STORE" <<<"$help" || ok=0
                grep -q -- "--koios-url" <<<"$help" && ok=0
                grep -q -- "--koios-token" <<<"$help" && ok=0
                grep -q "CKERI_KOIOS_URL" <<<"$help" && ok=0
                grep -q "KOIOS_TOKEN" <<<"$help" && ok=0
                echo "write help census: $label=$ok"
                if [ "$ok" -ne 1 ]; then
                  echo "FAIL: '$*' --help does not match the provider-free write contract (--store/CKERI_STORE present, every Koios flag/env absent)" >&2
                  echo "$help" >&2
                  status=1
                fi
              }
              echo "=== packaged write-surface help census (T240-S1-02/05) ==="
              write_help_check board-deploy board deploy
              write_help_check board-post board post
              write_help_check board-update board update
              write_help_check board-retire board retire

              echo "=== positive control: read-only surfaces retain Koios (EDGE-240-04) ==="
              positive_control() {
                label=$1
                shift
                help="$(ckeri "$@" --help 2>&1)"
                ok=1
                grep -q -- "--koios-url" <<<"$help" || ok=0
                grep -q "CKERI_KOIOS_URL" <<<"$help" || ok=0
                grep -q -- "--koios-token" <<<"$help" || ok=0
                grep -q "KOIOS_TOKEN" <<<"$help" || ok=0
                echo "write help census: positive-control-$label=$ok"
                if [ "$ok" -ne 1 ]; then
                  echo "FAIL: '$*' --help lost its Koios surface -- the detection method above cannot prove an absence meaningfully if it can't prove a known presence" >&2
                  echo "$help" >&2
                  status=1
                fi
              }
              positive_control manifest-verify manifest verify
              positive_control board-list board list

              exit "$status"
            '';
          };
          local-write-path-check-check =
            pkgs.runCommand "local-write-path-check-check" { } ''
              ${local-write-path-check-runner}/bin/local-write-path-check
              touch $out
            '';
          # #176: the same "run the compiled test binary" shape as
          # indexer-tests-check/-runner, distinctly named so the gate
          # can invoke this contract check by a stable
          # name rather than an hspec --match string.
          query-endpoint-runner = pkgs.writeShellApplication {
            name = "query-endpoint-check";
            text = ''
              exec ${indexer-tests-exe}/bin/indexer-tests "$@"
            '';
          };
          query-endpoint-check = pkgs.runCommand "query-endpoint-check" { } ''
            ${query-endpoint-runner}/bin/query-endpoint-check
            touch $out
          '';
          # #176: Linux-only OCI image: the ckeri-query executable and
          # CA/runtime material only (FR-10) — the RocksDB store and node
          # socket are mounted at deploy time, never baked in. Gated on
          # x86_64-linux the same way e2eWiring is: dockerTools layered
          # images are a Linux-specific artifact and must not break
          # `nix flake check` on aarch64-darwin.
          queryImageWiring = pkgs.lib.optionalAttrs (system == "x86_64-linux")
            (let
              image = pkgs.dockerTools.buildLayeredImage {
                name = "ckeri-query";
                tag = "latest";
                contents = [ ckeri-query-exe pkgs.cacert ];
                config = {
                  Entrypoint = [ "${ckeri-query-exe}/bin/ckeri-query" ];
                  Env = [
                    "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
                  ];
                };
              };
            in { inherit image; });
          # #177: one strict-PATH app that proves the packaged `ckeri`
          # binary's status/backend surface and fork-retirement absence hold,
          # exposed twice per the runCommand-invokes-app shape so `nix flake
          # check` actually executes it rather than merely building a
          # wrapper. This is `just backend-check`'s focused command.
          backend-check-runner = pkgs.writeShellApplication {
            name = "backend-check";
            runtimeInputs = [ ckeri-exe pkgs.bash pkgs.coreutils pkgs.gnugrep ];
            text = ''
              # The `cli-tests` suite itself runs once per hosted run, in
              # `local-write-path-check`, which is the one that holds it to a
              # non-zero example count.
              top_help="$(ckeri --help)"
              grep -q "status" <<<"$top_help"
              grep -q "board" <<<"$top_help"
              capability_checker=${./scripts/check-follower-capabilities.sh}
              bash "$capability_checker" --self-test
              bash "$capability_checker" --no-loss "$(command -v ckeri)"
              bash "$capability_checker" --no-leak "$(command -v ckeri)"

              status_help="$(ckeri status --help)"
              grep -q -- "--aid" <<<"$status_help"
              grep -q "CKERI_AID" <<<"$status_help"
              grep -q -- "--backend" <<<"$status_help"
              grep -q "CKERI_BACKEND" <<<"$status_help"
              grep -q -- "--endpoint" <<<"$status_help"
              grep -q "CKERI_ENDPOINT" <<<"$status_help"
              grep -q -- "--store" <<<"$status_help"
              grep -q "CKERI_STORE" <<<"$status_help"
              grep -q -- "--koios-token" <<<"$status_help"
              grep -q "KOIOS_TOKEN" <<<"$status_help"
            '';
          };
          backend-check-check = pkgs.runCommand "backend-check-check" { } ''
            ${backend-check-runner}/bin/backend-check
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

              # The concrete Koios interpreter.
              if [[ ! -f query-koios/Cardano/KERI/ChainQuery/Koios.hs ]]; then
                  fail "chain-query-koios interpreter module absent (T257-S1-03): Koios operation translation and sequential consistency are not yet implemented"
              fi

              # The indexer's whole-program local interpreter.
              if [[ ! -f indexer/Cardano/KERI/Indexer/ChainQuery.hs ]]; then
                  fail "local chain-query interpreter module absent (T257-S2-01): one-run translation, watermark, and concurrent-block-application coverage are not yet implemented"
              fi

              # No builder module names a concrete provider.
              # This check is meaningful now, not only after migration: it is the exact
              # regression a reintroduced forbidden import must trip.
              builder_modules=(
                  Cardano/KERI/Deployment/EndpointBoardTransaction.hs
                  Cardano/KERI/Deployment/Publisher.hs
                  Cardano/KERI/Deployment/Registration.hs
              )
              builder_paths=("''${builder_modules[@]/#/deployment/}")
              # a builder input that is absent must fail the check, not read as "no violation" (rg exits 2 on a missing path and the `if` takes that as false)
              for builder_path in "''${builder_paths[@]}"; do
                  [[ -f "$builder_path" ]] || fail "declared builder module is absent or not a regular file: $builder_path"
              done
              if rg -n 'Cardano\.KERI\.(Deployment\.ChainIndex|ChainQuery\.(Koios|Local)|Indexer\.Query)' "''${builder_paths[@]}"; then
                  fail "a transaction builder still imports a concrete query provider (INV-257-BUILDER, T257-S1-03/04 not yet complete)"
              fi

              # The query algebra must own no HTTP/store-handle/provider-configuration
              # responsibility (mechanical boundary check, modules-model.md).
              if [[ -d query ]] && rg -n 'Network\.HTTP|Database\.KV|rocksdb' query --glob '*.hs' -g '!*Spec.hs'; then
                  fail "chain-query owns an HTTP client or store-handle dependency (modules-model mechanical boundary check)"
              fi

              # Registration no longer threads a bare query
              # callback; it selects one interpreter through the algebra.
              if rg -q 'registerQueryAsset' deployment/Cardano/KERI/Deployment/Registration.hs; then
                  fail "registration still threads a bare query callback (registerQueryAsset); registration wiring (T257-S3-02) not yet complete"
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
                "construction:built = ChainQueryInterpreter u u u u u u u (u u) u u where u = undefined"
                "update:updated i = i { interpretPayerUtxos = undefined }"
                "explicit-field:field ChainQueryInterpreter{interpretPayerUtxos = op} = op"
                "puns:puns ChainQueryInterpreter{interpretReferenceScripts} = interpretReferenceScripts"
                "positional:positional (ChainQueryInterpreter _ _ _ _ _ op _ _ _ _) = op"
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
              built = ChainQueryInterpreter u u u u u u u (u u) u u where u = undefined
              updated i = i { interpretPayerUtxos = undefined }
              field ChainQueryInterpreter{interpretPayerUtxos = op} = op
              puns ChainQueryInterpreter{interpretReferenceScripts} = interpretReferenceScripts
              positional (ChainQueryInterpreter _ _ _ _ _ op _ _ _ _) = op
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
          # The flake input that supplies Singular's development chain and the cabal pin of Singular's library are one revision: the two
          # records cannot drift. The check reads the revision of the input and the tag of every cabal project of this directory, and it
          # has a control that refuses a different revision.
          singular-pin-agreement-check = let
            checker = pkgs.writeShellApplication {
              name = "check-singular-pin";
              runtimeInputs = [ pkgs.gawk ];
              text = ''
                rev=$1
                shift
                for project in "$@"; do
                  tag=$(awk '/location: https:\/\/github.com\/lambdasistemi\/singular$/ { found = 1 } found && /tag:/ { print $2; exit }' "$project")
                  [ -n "$tag" ] || { echo "no Singular tag in $project" >&2; exit 2; }
                  [ "$tag" = "$rev" ] || { echo "the flake input of Singular is at $rev and $project pins $tag" >&2; exit 1; }
                done
              '';
            };
          in pkgs.runCommand "singular-pin-agreement" { } ''
            ${checker}/bin/check-singular-pin ${inputs.singularDevnet.rev} ${
              ./cabal.project
            } ${./cabal.project.devshell}
            ${checker}/bin/check-singular-pin ${inputs.singularBlueprint.rev} ${
              ./cabal.project
            } ${./cabal.project.devshell}
            if ${checker}/bin/check-singular-pin 0000000000000000000000000000000000000000 ${
              ./cabal.project
            } 2> /dev/null; then
              echo "control: a drifted revision was accepted" >&2
              exit 1
            fi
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

          # #177: the strict-PATH app and sandboxed check execute the
          # same canonical in-flake validator and negative-control self-test.
          backend-transcript-check-runner = pkgs.writeShellApplication {
            name = "backend-transcript-check";
            runtimeInputs =
              [ pkgs.bash pkgs.coreutils pkgs.gawk pkgs.gnugrep pkgs.gnused ];
            text = ''
              export BACKEND_TRANSCRIPT_VALIDATOR=${
                ./scripts/check-backend-status-transcripts.sh
              }
              bash ${./scripts/test-backend-status-transcripts.sh}
              bash ${./scripts/check-backend-status-transcripts.sh} \
                --transcript ${./evidence/m1-backend-status-acceptance.txt}
            '';
          };
          backend-transcript-check-check =
            pkgs.runCommand "backend-transcript-check-check" { } ''
              ${backend-transcript-check-runner}/bin/backend-transcript-check
              touch $out
            '';

          # kli of keripy 1.3.5 (the version the preprod witnesses and the admission acceptance are checked against) with the shell's
          # defaults: the files of ./demo and what each does are in demo/kli.py; the pool is read from the deployment's own manifest
          witnessPool = builtins.fromJSON
            (builtins.readFile ../deploy/preprod/witnesses.json);
          demoKliConfig = pkgs.linkFarm "ckeri-demo-kli-config" [
            {
              name = "preprod-witnesses.json";
              path = pkgs.writeText "preprod-witnesses.json" (builtins.toJSON {
                dt = "2026-12-07T00:00:00.000000+00:00";
                iurls = map (witness: witness.oobi) witnessPool;
              });
            }
            {
              name = "preprod-witness-pool.json";
              path = pkgs.writeText "preprod-witness-pool.json"
                (builtins.toJSON {
                  transferable = true;
                  wits = map (witness: witness.aid) witnessPool;
                  toad = 2;
                  icount = 1;
                  isith = 1;
                  ncount = 1;
                  nsith = 1;
                });
            }
          ];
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
              rev = "d69ab005c3b710aeebf033d3c5cd08c56feb5643";
              hash = "sha256-vV5/4mW4O4NwAsr8rAyTZUhH3pvqlBmsAJQIHUqTVfA=";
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
            blueprint = pkgs.stdenvNoCC.mkDerivation {
              name = "keri-plutus-blueprint-silent";
              dontUnpack = true;
              nativeBuildInputs = [ aikenPkgs.aiken ];
              buildPhase = ''
                export HOME="$TMPDIR"
                cp -rL ${onchainSrc}/. ./work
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
              for name in $(grep -oE '^test [a-z_0-9]+' validators/consumer_identity_example_test_release_tests.ak | awk '{print $2}'); do
                script -qec "aiken check -m $name" /dev/null > "$TMPDIR/out.$name" 2>&1 \
                  || { cat "$TMPDIR/out.$name"; echo "test $name failed"; exit 1; }
                grep -q PASS "$TMPDIR/out.$name" \
                  || { cat "$TMPDIR/out.$name"; echo "no passing test named $name"; exit 1; }
                count=$((count + 1))
              done
              test "$count" = 10 || { echo "expected 10 tests, ran $count"; exit 1; }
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
            ckeriExe = project.hsPkgs.cardano-keri.components.exes.ckeri;
            # the test helper that inspects an unsigned bundle against the chain before it is signed (not a product command)
            inspectorExe =
              project.hsPkgs.cardano-keri.components.exes.ckeri-inspect-bundle;
            deploymentTestsExe =
              project.hsPkgs.cardano-keri.components.tests.deployment-tests;
            # the source census and the register identity emission: an executable of their own, run with the same blueprint wiring
            deploymentCensusExe =
              project.hsPkgs.cardano-keri.components.exes.deployment-census;
            ckeriRunner = pkgs.writeShellApplication {
              name = "ckeri";
              runtimeInputs = [ ckeriExe pkgs.cacert pkgs.git ];
              text = ''
                # #576 R2: the default is the blueprint of the DEPLOYED generation,
                # which the registry commands and their identities are of; the
                # current source build is of the attested generation, which the
                # observer-era derivations refuse until a deployment path
                # publishes it. `--blueprint` and CKERI_BLUEPRINT override.
                export CKERI_BLUEPRINT="''${CKERI_BLUEPRINT:-${keriDeployedBlueprintPath}}"
                export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                  ./attested-generation/plutus.json
                }"
                export SSL_CERT_FILE="''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"
                exec ${ckeriExe}/bin/ckeri "$@"
              '';
            };
            deploymentTestsRunner = pkgs.writeShellApplication {
              name = "deployment-tests";
              runtimeInputs = [ deploymentTestsExe ];
              text = ''
                export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_CKERI_EXE="${ckeriExe}/bin/ckeri"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                  ./attested-generation/plutus.json
                }"
                export KERI_BOARD_MANIFEST="${inputs.deployPreprod}/board-manifest.json"
                # #263: the recovered deployed board artifact, distinct from
                # the source-built checkpoint blueprint above.
                export KERI_BOARD_BLUEPRINT="${inputs.deployPreprod}/endpoint-board-blueprint.json"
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
                # the blueprint of the deployed generation, unless a control names another to be judged
                export KERI_CHECKPOINT_BLUEPRINT="''${KERI_CHECKPOINT_BLUEPRINT:-${keriDeployedBlueprintPath}}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_CKERI_EXE="${ckeriExe}/bin/ckeri"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                  ./attested-generation/plutus.json
                }"
                export KERI_BOARD_MANIFEST="${inputs.deployPreprod}/board-manifest.json"
                export KERI_BOARD_BLUEPRINT="${inputs.deployPreprod}/endpoint-board-blueprint.json"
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
            # The chain of the journeys that sign outside the run runs on Singular's protocol-11 genesis with its epochs lengthened from 100 slots to 500 and nothing else changed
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
            # The chain of every protocol-11 group of the e2e runner (#645, #629 and the #351, #621 and #553 groups): Singular's protocol-11 genesis with its security
            # parameter raised from 10 to 70 and its epochs lengthened from 100 to 500 slots, and nothing else changed. The node then forecasts 3k/f = 210 slots (21 s) past its
            # tip, so a validity window of the 170 slots of the checkpoint journeys (DevnetTerms.hs, checkpointValiditySlots) is inside it, where the stock chain's forecast of 30
            # slots (2.9 s windows) expired under the stalls of a loaded runner. 500 slots also keep what the external route needs: the staged bodies of #621 are built under a
            # horizon of 3k/f slots, and an epoch of 500 slots holds its staging phase wait and the longest life Singular gives a body (NetworkTime.hs:352-412). The same checks as
            # checkpointGenesis: the byron genesis states the same security parameter, the epoch is at least the ledger's minimum of 3k/f, the forecast is at least 21 s, and
            # nothing else of the directory differs. The slot length (0.1 s) and the active-slot coefficient (1) stay.
            wideWindowGenesis = pkgs.runCommand "keri-wide-window-genesis" {
              nativeBuildInputs =
                [ pkgs.coreutils pkgs.jq pkgs.gnused pkgs.gnugrep ];
            } ''
              source=${inputs.singularDevnet}/e2e-test/genesis-protocol-11
              cp -rL "$source" "$out"
              chmod -R u+w "$out"
              target="$out"

              test "$(${pkgs.jq}/bin/jq -r '.securityParam' "$source/shelley-genesis.json")" = 10
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$source/shelley-genesis.json")" = 100
              ${pkgs.jq}/bin/jq '.securityParam = 70 | .epochLength = 500' "$source/shelley-genesis.json" > "$target/shelley-genesis.json.new"
              mv "$target/shelley-genesis.json.new" "$target/shelley-genesis.json"
              test "$(${pkgs.jq}/bin/jq -r '.securityParam' "$target/shelley-genesis.json")" = 70
              test "$(${pkgs.jq}/bin/jq -r '.epochLength' "$target/shelley-genesis.json")" = 500
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$source/shelley-genesis.json" > source.rest
              ${pkgs.jq}/bin/jq -S 'del(.securityParam, .epochLength)' "$target/shelley-genesis.json" > target.rest
              cmp source.rest target.rest

              # the byron genesis states the same security parameter, and the node refuses a chain whose two differ
              test "$(grep -c '"protocolConsts": { "k": 10 ,' "$source/byron-genesis.json")" = 1
              sed 's/"protocolConsts": { "k": 10 ,/"protocolConsts": { "k": 70 ,/' "$source/byron-genesis.json" > "$target/byron-genesis.json"
              test "$(grep -c '"protocolConsts": { "k": 70 ,' "$target/byron-genesis.json")" = 1
              sed 's/"k": 70 ,/"k": 10 ,/' "$target/byron-genesis.json" | cmp - "$source/byron-genesis.json"

              # the epoch is at least the ledger's minimum, and the node forecasts at least 21 s past its tip, at slots of 0.1 s
              ${pkgs.jq}/bin/jq -e '.epochLength >= ((3 * .securityParam / .activeSlotsCoeff) | ceil)' "$target/shelley-genesis.json"
              ${pkgs.jq}/bin/jq -e '(3 * .securityParam / .activeSlotsCoeff) * .slotLength >= 21' "$target/shelley-genesis.json"
              test "$(${pkgs.jq}/bin/jq -r '.slotLength' "$target/shelley-genesis.json")" = 0.1

              # nothing else of the directory differs either
              for f in $(cd "$source" && find . -type f ! -name shelley-genesis.json ! -name byron-genesis.json); do
                cmp "$source/$f" "$target/$f"
              done
            '';
            # #641: the end-to-end suite runs as shards. Every shard is one `e2e-tests` selection with its own genesis and environment, exposed as a program and as a
            # flake check that invokes it, and a hosted job per check runs it on its own runner. `checks.e2e` and `apps.e2e` are the local aggregates of the same shards,
            # and `checks.e2e-shard-coverage` reads the shards' own selections (it runs the shard programs with --dry-run) against the suite's own listing.
            # E2E_GENESIS_DIR is the stock pinned cardano-node-clients genesis (maxTxSize 16384); the cage and checkpoint blueprint variables both point at the
            # complete flake-owned production blueprint above.
            registryEnvironment = ''
              export E2E_GENESIS_DIR="${inputs.cardano-node-clients}/e2e-test/genesis"
              export KERI_CAGE_BLUEPRINT="${blueprint}"
              export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
              export KERI_TEST_RELEASE_BLUEPRINT="${testReleaseBlueprint}"
              export KERI_ATTESTED_BLUEPRINT="${blueprint}"
              export KERI_SINGULAR_DEVNET="${
                inputs.singularDevnet.packages.${system}.devnet
              }/bin/devnet"
              # the external route of the registry journey: Singular's own offline signing and submission, and the helper that inspects a bundle before it is signed
              export KERI_SINGULAR="${
                inputs.singularDevnet.packages.${system}.singular
              }/bin/singular"
              export KERI_INSPECT_BUNDLE="${inspectorExe}/bin/ckeri-inspect-bundle"
              export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
              export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                ./attested-generation/plutus.json
              }"
            '';
            cageEnvironment = ''
              export KERI_CAGE_BLUEPRINT="${blueprint}"
              export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
            '';
            # The shards, in the order the local aggregate runs them. `genesis` is E2E_GENESIS_DIR, `protocol11` is E2E_GENESIS_DIR_PROTOCOL_11; a shard without them keeps the
            # environment's stock genesis. Every protocol-11 group runs on the chain whose forecast admits the wide validity window (wideWindowGenesis), the checkpoint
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
              registry-deploy = {
                matches = [ "#351 ckeri registry deploy creates" ];
                protocol11 = wideWindowGenesis;
              };
              registry-register-fold = {
                # The registry journey runs on its own, and the shard fails when its selection matches no example: a renamed journey cannot be skipped without this job going red.
                matches = [ "#351 ckeri registry register and fold" ];
                protocol11 = wideWindowGenesis;
              };
              registry-external-booking = {
                # The same journey through the external route: staged bundles, inspected, signed offline, sent by Singular. Its chain is the one of every protocol-11 group
                # (wideWindowGenesis): epochs of 500 slots, not 100, because a staged bundle of nine bodies takes longer than a 100-slot epoch allows its first body to live
                # (Singular Assemble.hs:239-245, NetworkTime.hs:352-412), and a security parameter of 70 for the forecast; on preprod the window is an hour.
                matches = [
                  "#621 ckeri registry booking, fold and return through the external route"
                ];
                protocol11 = wideWindowGenesis;
              };
              registry-external-advance = {
                # The advance of a registered key through the same route. It signs outside the run as well, so it runs on the same chain (the shared wait and guard are in externalStep).
                matches =
                  [ "#621 ckeri registry advance through the external route" ];
                protocol11 = wideWindowGenesis;
              };
              registry-vault-fold = {
                matches =
                  [ "#553 ckeri registry fold signed with a wallet vault" ];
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
                  ++ pkgs.lib.optional (!(shard.cage or false)) ckeriRunner;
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
              "registry-vault-fold"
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
                  fragment = "#175 follower live leg / ";
                  reason =
                    "run by nix run .#follower-e2e (just ci-live), not by a hosted job";
                }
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
                {
                  fragment =
                    "#607 the signed exports of the spellings keripy admits";
                  reason =
                    "run by no job and no app: https://github.com/lambdasistemi/cardano-keri/issues/642";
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
                  matches = e2eShards.cage-smokes.matches ++ [
                    "#607 the signed exports of the spellings keripy admits"
                  ];
                };
              };
            };
            # A check, run by its own hosted job, that every example of the suite's own listing is in exactly one shard or in the exclusion list, with the controls that make it red.
            shardCoverage = pkgs.runCommand "e2e-shard-coverage" {
              nativeBuildInputs = [
                pkgs.bash
                pkgs.coreutils
                pkgs.gnugrep
                pkgs.gnused
                pkgs.gawk
                pkgs.diffutils
                pkgs.findutils
              ];
            } ''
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
                export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                  ./attested-generation/plutus.json
                }"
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
                  ${inspectorExe}/bin/ckeri-inspect-bundle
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
                  ${inspectorExe}/bin/ckeri-inspect-bundle
              '';
            };
            # #175 SC-1 live composition smoke: real devnet, real checkpoint
            # registration, the production follower over a real N2C socket.
            # Deliberately a standalone app (via `just ci-live`), NOT folded
            # into `checks.e2e`/`checks.follower-e2e` — its proof
            # runs outside the Nix sandbox so `TMPDIR` from the invoking
            # shell is honored (see justfile's `ci-live`).
            followerRunner = pkgs.writeShellApplication {
              name = "follower-e2e";
              runtimeInputs = [ e2eExe cardanoNode pkgs.coreutils pkgs.which ];
              text = ''
                export E2E_GENESIS_DIR="${checkpointGenesis}/genesis"
                export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
                export KERI_ATTESTED_BLUEPRINT="${blueprint}"
                export KERI_SINGULAR_DEVNET="${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet"
                export KERI_SINGULAR_GENESIS_DIR="${inputs.singularDevnet}/e2e-test/genesis"
                export KERI_HISTORICAL_ATTESTED_BLUEPRINT="${
                  ./attested-generation/plutus.json
                }"
                cd "${inputs.cardano-node-clients}"
                exec e2e-tests --match "#175 follower live leg" "$@"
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
                export KERI_CHECKPOINT_BLUEPRINT="${keriDeployedBlueprintPath}"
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
            inherit blueprint onchainSrc ckeriRunner deploymentTestsCheck
              deploymentTestsRunner derivedControls runner followerRunner check
              shardPrograms shardChecks shardCoverage sweepRunner
              sweepConsistency timingRunner deployRoutesRunner
              referenceInputMarginsRunner recordLookupBlueprint
              independentRegisterRunner keripyAdmissionCheck
              testReleaseBlueprint testReleaseCheck;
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
                  # The blueprint is the pinned one whatever the caller exports:
                  # the wrapper takes a caller's KERI_CHECKPOINT_BLUEPRINT for the
                  # census controls, and this recipe is not one of them.
                  identity="$(KERI_CHECKPOINT_BLUEPRINT=${keriDeployedBlueprintPath} \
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
                bundlers = bundlers.bundlers.${system};
                exePackage = e2eWiring.ckeriRunner;
                version = cabalVersion;
                shortRev = self.shortRev or "dirty";
              }
            else
              { };

        in {
          packages = {
            unit-tests = unit-tests-exe;
            indexer-tests = indexer-tests-exe;
            ckeri-query = ckeri-query-exe;
            format = format-runner;
            format-check = format-check-runner;
            hlint = hlint-runner;
          } // pkgs.lib.optionalAttrs (queryImageWiring ? image) {
            ckeri-query-image = queryImageWiring.image;
          } // pkgs.lib.optionalAttrs (e2eWiring ? runner) {
            ckeri = e2eWiring.ckeriRunner;
            deployment-tests = e2eWiring.deploymentTestsRunner;
            e2e = e2eWiring.runner;
            e2e-sweep = e2eWiring.sweepRunner;
            follower-e2e = e2eWiring.followerRunner;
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
                cp "$deb"/* $out/ 2>/dev/null || true
                cp "$rpm"/* $out/ 2>/dev/null || true
              '';
          };
          checks = {
            unit-tests = unit-tests-check;
            indexer-tests = indexer-tests-check;
            bundle-inspection-tests = bundle-inspection-tests-check;
            backend-check = backend-check-check;
            backend-transcript-check = backend-transcript-check-check;
            query-endpoint = query-endpoint-check;
            query-algebra = query-algebra-check;
            singular-pin-agreement = singular-pin-agreement-check;
          }
          # This check now requires the real compiled
          # blueprint (see `keriBlueprintPath`), which is Linux-only for the
          # same reason `blasterWiring` is -- the sole production blueprint is
          # Linux-only. Guarded with the flake's own established idiom so
          # `nix flake check` still evaluates and passes on aarch64-darwin.
          # The `local-write-path-check` APP stays unconditional, because
          # `gate.sh`'s preflight and `just ci-offchain` reach it by name; on a
          # system without the blueprint it now fails closed with a named
          # message instead of running a silently reduced suite.
            // pkgs.lib.optionalAttrs (e2eWiring ? blueprint) {
              local-write-path-check = local-write-path-check-check;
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
              # #643: the agent skill names only commands and flags that the built ckeri, singular and kli (the demo shell's) have, and the check can fail (controls).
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
                  }/bin/singular ${demoKli}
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
            indexer-tests = {
              type = "app";
              program = "${indexer-tests-runner}/bin/indexer-tests";
            };
            ckeri-query = {
              type = "app";
              program = "${ckeri-query-exe}/bin/ckeri-query";
            };
            backend-check = {
              type = "app";
              program = "${backend-check-runner}/bin/backend-check";
            };
            local-write-path-check = {
              type = "app";
              program =
                "${local-write-path-check-runner}/bin/local-write-path-check";
            };
            backend-transcript-check = {
              type = "app";
              program =
                "${backend-transcript-check-runner}/bin/backend-transcript-check";
            };
            query-endpoint-check = {
              type = "app";
              program = "${query-endpoint-runner}/bin/query-endpoint-check";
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
            follower-e2e = {
              type = "app";
              program = "${e2eWiring.followerRunner}/bin/follower-e2e";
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
          # `nix develop -c cabal run local-write-path-tests`, and
          # `nix develop -c` does NOT run `shellHook` -- setting the binding
          # there would leave the focused command without the blueprint while
          # the gate runner had it, so the same fixture would pass under one
          # command and fail under the other. It is therefore a real derivation
          # environment attribute, which `-c` does honour.
          # #643: the demo shell: `nix develop 'github:lambdasistemi/cardano-keri?dir=offchain#demo'` puts exactly the executables the runbook of
          # skills/ckeri/references/demo-452.md calls on the PATH (ckeri of this tree, singular and devnet of the flake's pin, kli of keripy 1.3.5, demo-settings, cat, ls, sleep,
          # bash) and the two that nix develop's own entry script needs (mktemp, rm), and nothing else.
          # The stdenv needs coreutils while it sets the shell up; postHook then replaces the PATH with the directory of exactly those links.
          devShells.demo = if e2eWiring ? ckeriRunner then
            let
              # The blueprint of this tree's own build, which the registry commands of a registry deployed in the shell are of; the packaged command's default is the deployed
              # generation's (#576), and the shell names the current build instead, so that a command without --blueprint is of the generation just deployed
              demoBlueprint = e2eWiring.blueprint;
              demoBin = pkgs.runCommand "ckeri-demo-bin" { } ''
                mkdir -p $out/bin
                ln -s ${e2eWiring.ckeriRunner}/bin/ckeri $out/bin/ckeri
                ln -s ${demoKli} $out/bin/kli
                ln -s ${demoSettings} $out/bin/demo-settings
                # the two ordinary tools the runbook reads and checks files with
                ln -s ${pkgs.coreutils}/bin/cat $out/bin/cat
                ln -s ${pkgs.coreutils}/bin/ls $out/bin/ls
                ln -s ${
                  inputs.singularDevnet.packages.${system}.singular
                }/bin/singular $out/bin/singular
                ln -s ${
                  inputs.singularDevnet.packages.${system}.devnet
                }/bin/devnet $out/bin/devnet
                ln -s ${pkgs.coreutils}/bin/sleep $out/bin/sleep
                ln -s ${pkgs.bashNonInteractive}/bin/bash $out/bin/bash
                # nix develop's own entry script makes its build directory and removes it on exit; the runbook calls neither
                ln -s ${pkgs.coreutils}/bin/mktemp $out/bin/mktemp
                ln -s ${pkgs.coreutils}/bin/rm $out/bin/rm
              '';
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
            KERI_CHECKPOINT_BLUEPRINT = keriDeployedBlueprintPath;
            KERI_ATTESTED_BLUEPRINT = keriBlueprintPath;
            KERI_HISTORICAL_ATTESTED_BLUEPRINT =
              "${./attested-generation/plutus.json}";
            # #263: same reasoning as the line above -- the focused commands
            # `nix develop -c cabal run local-write-path-tests` and
            # `... deployment-tests` must observe the SAME board binding the
            # permanent runners set, or a fixture would pass under one
            # command and fail under the other.
            KERI_BOARD_BLUEPRINT = keriBoardBlueprintPath;
            KERI_BOARD_MANIFEST = keriBoardManifestPath;
          });
        };
    };
}
