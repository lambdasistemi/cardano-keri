# Release coherence: release pins, the build commit in `--version`, version tags only

Part of #732. Model position: Below (release tooling and build inputs). The Lean model is not touched.

## User stories

- **Release-pinned upstreams.** As a user installing a released `ckeri`, I want every program and library it is built
  from, that comes from a lambdasistemi or paolino repository, to be a published release of that repository, so that
  the same version always means the same code.
- **Build commit in `--version`.** As a user, I want `ckeri --version` to tell me the version and the exact commit my
  executable was built from, whether it came from Nix, the release packages (AppImage, .deb, .rpm) or the demo shell.
- **Version tags only.** As a user reading the repository's tags, I want every tag the release machinery creates to be
  a version tag `vMAJOR.MINOR.PATCH`, so that a tag never names something else.

## Requirements and invariants

- **release-pinned-upstreams.** For every tracked `flake.lock` (found by listing the repository's tracked files, not a
  hand list), every direct input of its root node, and for every `source-repository-package` of every tracked
  `cabal.project*`, whose repository owner is `lambdasistemi` or `paolino`: the pinned commit is the commit of a tag
  `vMAJOR.MINOR.PATCH` (optional fourth component) that has a published GitHub release. Fails: a planted pin at a
  commit no published release names, a tag without a published release, an unreadable answer from the releases
  service. The treatment of pins with no release yet follows the desk ruling on the open question (pending).
  Transitive inputs pinned by an upstream's own lock are out of scope. The Singular checks already on main stay, and
  their coverage does not shrink; there is one implementation of "is this commit a published release".
- **version-names-build-commit.** `ckeri --version` prints, first, `ckeri <version> (commit <40 hex>)` where the
  commit is the git commit of the tree the executable was built from (marked dirty or unknown as Singular does), then
  the existing wallet line unchanged. Holds for the Nix-built `ckeri`, the release artifacts (AppImage, .deb, .rpm,
  production and dev) and the `ckeri` in `offchain#demo`. Fails: a build whose `--version` names no commit, a stale
  commit, or a placeholder. The mechanism is Singular's (principle XIII): the commit slot of `Singular.CLI.Version`
  in the pinned `singular-registry` release and the stamp step of Singular's flake at the pinned release; nothing of
  it is copied. If the pinned release does not offer what is needed, that is a question, not a local copy.
- **version-tags-only.** The release scripts (`scripts/release/`) and release workflows (`.github/workflows/release*.yml`)
  create only tags of the shape `vMAJOR.MINOR.PATCH`. A hosted check refuses any other shape they would create, with a
  recorded red control. Existing remote tags are not deleted; the PR lists the non-version ones.

## Observable success

- `nix build ./offchain#ckeri` (or the package the flake ships) then `result/bin/ckeri --version` prints the commit of
  the clean branch head; the AppImage built by `nix build ./offchain#linux-dev-release-artifacts` from the same head
  prints the same commit.
- The release-pin check and the tag-shape check run in hosted CI, each with a red control.
- `docs/user/releases.md` and the ckeri skill (where it quotes `--version`) describe what ships.
