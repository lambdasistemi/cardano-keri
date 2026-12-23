# Install and verify a released CLI

A person who wants `ckeri` without building it downloads a release package and checks that it runs.

!!! warning "Not for mainnet"
    The released `ckeri` is for test networks. What a release does is on
    [What 0.7.0 does](../what-it-does.md).

`ckeri` ships self-contained Linux binaries for every tagged release.

## Channels

| Channel | Source | Stability |
|---------|--------|-----------|
| `latest` | Tagged releases (`v*`) | Released, for test networks |

The active channel is declared in `.release-channel.json` at the repository
root.

## Artifacts

Each release produces three packages from the same Nix build:

| Format | File | Install |
|--------|------|---------|
| AppImage | `ckeri-<version>-x86_64.AppImage` | `chmod +x` and run directly |
| DEB | `ckeri_<version>_amd64.deb` | `sudo dpkg -i <file>` |
| RPM | `ckeri-<version>-1.x86_64.rpm` | `sudo rpm -i <file>` |

All artifacts bundle the `ckeri` command-line runner (a wrapper that sets
`CKERI_BLUEPRINT` and the CA certificate bundle, then runs `ckeri`) together with its
complete runtime closure, including the CA certificate bundle used for
TLS verification.

## Verifying a release

```bash
# AppImage
chmod +x ckeri-*-x86_64.AppImage
./ckeri-*-x86_64.AppImage --version

# DEB
dpkg-deb -x ckeri_*_amd64.deb /tmp/ckeri
/tmp/ckeri/usr/bin/ckeri --version

# RPM
rpm2cpio ckeri-*.rpm | cpio -idmv
./usr/bin/ckeri --version
```

`--version` prints two rows. The first names the release and the commit the
executable was built from, `ckeri 0.11.0 (commit <40 hexadecimal digits>)`. Nix
reads the commit from git when it builds the package, so the row depends on how
the tree was handed to Nix:

| the tree built | the commit the row names |
|---|---|
| a clean git checkout, or a `github:` or `git+` reference to a commit | that commit |
| a git checkout with uncommitted changes | the commit followed by `-dirty` |
| a tree with no git metadata, such as an unpacked source archive handed to Nix as `path:<directory>?dir=offchain` | `unknown` |
| a bare `cabal build`, which Nix did not package | `unknown` |

The second row names the wallet library the program embeds and the commit it is
pinned at. The packages the release workflow builds, the AppImage, the DEB and
the RPM, come from a git checkout of the tagged commit and name it. The Nix
package and the `ckeri` of the demo shell are the same executable, so they follow
the table.

## Upstreams a release is built on

Every program and library a release is built from that belongs to `lambdasistemi` or `paolino` is pinned at the commit of a published release of its own (a tag
`vMAJOR.MINOR.PATCH`, optionally with a fourth number, that has a GitHub release), or is named in `scripts/unreleased-pins.txt` with "no release yet". The list
is the exception, and today it is not empty: some pinned upstreams have not published a release at the pinned commit, and they pass because they are listed.

The hosted check `scripts/check-release-pinned-upstreams.sh` finds the pins itself, in every tracked `flake.lock` (the inputs of its root) and every
`source-repository-package` of every tracked `cabal.project*`. It refuses:

- a pin that is neither a published release nor named on the list;
- a tag with no published release (none, a draft or a pre-release);
- a list entry whose commit is a published release now, or that nothing pins any more;
- an answer from the releases service that cannot be read as a release.

Each list line reads `<owner>/<repository> <commit> no release yet`. A new line is a change to that file and is reviewed as one; the check does not compare with
earlier versions of the list. Singular keeps its own check (`scripts/check-singular-release.sh`), which requires a three-number tag; both use the same release
lookup, `scripts/release-lookup.sh`. Pins of other owners and what an upstream pins in its own lock are not read.

## Release process

Releases are driven by the Cabal version in `offchain/cardano-keri.cabal`
(the single source of truth) and automated by two GitHub Actions workflows:

1. **Release Planner** (`release-plan.yml`) — runs on every push to `main`.
   It computes the next version via `scripts/release/next-version`, writes
   it into the Cabal file, adds a `CHANGELOG.md` section, and opens a
   release preparation PR on the `release/cabal-release` branch.  When the
   Cabal version already has a matching `CHANGELOG.md` section but no git
   tag (i.e. the PR was merged), it creates and pushes `v<version>`.

2. **Linux Release** (`release.yml`) — triggered by `v*` tag pushes,
   pull requests, and manual dispatch. Tag pushes build release artifacts
   and publish them to the GitHub release. The text of the release page is the
   version's section of `CHANGELOG.md`; a version with no section, or with a
   section without an entry, is not published. When a release holds only commits
   the changelog does not list, such as `build:` or `ci:` ones, the hosted check
   fails on the release pull request, and whoever releases writes an entry under
   the version's heading in that pull request before merging it. PRs and manual
   dispatches build dev
   artifacts and smoke-test them without publishing; the dev artifacts are kept
   as workflow artifacts for 14 days, never as a release, so the only tags the
   release machinery creates are version tags (`v<version>`).

Merging a release PR does **not** publish. The next planner run on `main`
creates the tag, and the tag-push workflow publishes.

### Version selection: seed vs. computed

The **first release** (`0.1.0`) was a deliberate choice, not derived from
scanning commit history.  The repository had 367 commits before any release
rule existed; scanning them for conventional-commit prefixes would produce
a number that looks derived but means nothing.  When `scripts/release/next-version`
detects that no `v*` tag exists anywhere in the repository, it seeds the
version `0.1.0` directly.

**Every version after the first** is computed from the commits since the
previous `v*` tag, using conventional-commit classification:

| Commits since last tag | Bump class | Example (`0.1.0` →) |
|------------------------|------------|----------------------|
| Any `type!:` or `BREAKING CHANGE:` body | breaking | `0.2.0` (minor — see below) |
| Any `feat:` / `feat(scope):` | feature | `0.2.0` |
| Only `fix`, `chore`, `docs`, etc. (or nothing notable) | patch | `0.1.1` |

**Breaking changes in `0.x` bump the minor component, not major.**
This guarantees `1.0.0` is never reachable by accident — a major bump
requires an explicit non-zero major already present in the Cabal file.
Once the major component is `≥ 1`, breaking changes bump major per
ordinary SemVer (`1.2.3` → `2.0.0`).
