# Plan

## Class

Mixed. Release tooling, CI wiring and docs keep product behaviour; the `--version` line is a small user-visible CLI
change. One commit owner, one persistent auditor (operator roster in the brief). The gate below is the ticket owner's
synthesis; no gate authors are on the roster.

## Slices (bisect-safe, in this order)

1. **version-names-build-commit** — Haskell `versionRows` reads Singular's commit slot; the offchain flake stamps every
   shipped `ckeri` (package, release artifacts, demo shell) with Singular's stamp step from the pinned Singular input;
   a test on the built executable; release smoke test asserts the commit; docs.
2. **version-tags-only** — every tag-creating site in the release scripts and workflows names a version tag; the
   rolling `dev-linux` release (a non-version tag) stops being created; a hosted check with a red control.
3. **release-pinned-upstreams** — one release-lookup implementation, generalised from `scripts/check-singular-release.sh`
   over every discovered pin; a hosted step with a red control on a planted non-release pin; the pending-pin
   treatment per the desk ruling; `haskell-mts` moved to `v1.0.0` only if build and checks stay green.

## Gate (version 1)

Each row: acceptance line, the verbatim hosted command (or "CI change in this ticket"), expected exit.

| row | acceptance line | command | exit |
|---|---|---|---|
| 1 | Singular pins hold | `scripts/check-singular-pins.sh --self-test` and `scripts/check-singular-pins.sh` (job singular-pins) | 0 |
| 2 | Singular release check and its controls | `scripts/check-singular-release.sh --self-test` and plain (job singular-pins), or their successor | 0 |
| 3 | release-pinned-upstreams with red control | CI change in this ticket (new step in a hosted job, self-test plus the real run) | 0 |
| 4 | release script suites | `scripts/release/test-changelog && scripts/release/test-plan && scripts/release/test-next-version` (job release-scripts) | 0 |
| 5 | version-tags-only with red control | CI change in this ticket (step in job release-scripts) | 0 |
| 6 | version line names the wallet library | `nix build --quiet --no-write-lock-file .#checks.x86_64-linux.wallet-help-equality` (job offchain, in `offchain/`) | 0 |
| 7 | version-names-build-commit on the built executable | CI change in this ticket (flake check or step on the stamped exe) | 0 |
| 8 | release artifacts carry the commit | `nix build ./offchain#linux-dev-release-artifacts` then the smoke test of release.yml, extended to assert the commit (CI change in this ticket) | 0 |
| 9 | ckeri skill names only real commands; demo shell | `nix build --quiet --no-write-lock-file .#checks.x86_64-linux.ckeri-skill` and `bash scripts/check-demo-shell.sh "$PWD"` (job ckeri-skill) | 0 |
| 10 | format and lint | `nix run --quiet --no-write-lock-file .#format-check` and `.#hlint` (job offchain) | 0 |
| 11 | command surface | `nix run --quiet --no-write-lock-file .#backend-check` (job offchain) | 0 |

Rows 1–5 are cheap (scripts). Rows 6–11 are heavy Nix builds: one at a time in this lane. `just ci` is not run
locally in full; hosted CI is the net.
