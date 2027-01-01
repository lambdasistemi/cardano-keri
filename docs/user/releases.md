# Install and verify a released CLI

A person who wants `ckeri` without building it downloads a release package and checks that it runs. To go on from there to a registered identifier, follow [Register an identifier on preprod](preprod-journey.md).

!!! warning "Not for mainnet"
    The released `ckeri` is for test networks. What a release does is on
    [What the release does](../what-it-does.md).

`ckeri` ships self-contained Linux binaries for every tagged release.

## Channels

| Channel | Source | Stability |
|---------|--------|-----------|
| `latest` | Tagged releases (`v*`) | Released, for test networks |

The active channel is declared in `.release-channel.json` at the repository
root.

## Artifacts

Each release produces three packages from the same Nix build, and `kli` as one Python file *(from the next release)*:

| Format | File | Install |
|--------|------|---------|
| AppImage | `ckeri-<version>-x86_64.AppImage` | `chmod +x` and run directly |
| DEB | `ckeri_<version>_amd64.deb` | `sudo dpkg -i <file>` |
| RPM | `ckeri-<version>-1.x86_64.rpm` | `sudo rpm -U --nosignature <file>` |
| `kli` | `ckeri-kli-<version>.py` | run with `uv`, see [`kli` without Nix](#kli-without-nix) |

The three packages bundle the `ckeri` command-line runner (a wrapper that sets
`CKERI_BLUEPRINT` and the CA certificate bundle, then runs `ckeri`) together with its
complete runtime closure, including the CA certificate bundle used for
TLS verification.

## `kli` without Nix

*(from the next release)*

`ckeri-kli-<version>.py` is the `kli` of the demo shell in one file: keripy 1.3.5's command line, with the witness pool of the preprod deployment built
in and the passcode asked at a hidden prompt. `kli rotate` keeps the identifier's witness threshold when neither the command line nor its options file
gives one and the witnesses stay as they are. It refuses while the last event has fewer witness receipts than the threshold; with the threshold met and a
receipt missing, it warns and goes on. The file needs no Nix. It needs [uv](https://docs.astral.sh/uv/getting-started/installation/) and libsodium, and
it is tried on Ubuntu, Debian and Fedora:

```bash
# Debian and Ubuntu
sudo apt install libsodium23

# Fedora
sudo dnf install libsodium
```

Compare the file's SHA-256 with the digest the release page shows. Then, in the folder that holds it, put it under the name `kli` in a folder of its
own, so that a `kli` you already have stays as it is, and put that folder first on the `PATH` of the terminal:

```bash
sha256sum ckeri-kli-*.py
install -D -m 755 ckeri-kli-*.py ~/ckeri-bin/kli
export PATH="$HOME/ckeri-bin:$PATH"
kli --version
```

So installed, the `kli` commands of the guides are typed as they are written. Without installing it, `uv run --script ckeri-kli-*.py` followed by the
same words runs it.

The first run fetches over the network a Python 3.12, if uv finds none on the machine that it accepts, and the Python packages the file names: each at
the version the head of the file states (versions, not contents), none published after the release's commit. On later runs uv takes these from its
cache and needs no network for that; the witnesses are still reached over the network. uv reports its work on standard error, so what `kli export`
writes holds the key event log alone.

A Python that already has keri 1.3.5 runs the file too (`python ckeri-kli-<version>.py`) and fetches nothing. With another keri, or none, the file says
so and changes nothing that is installed.

## Verifying a release

The DEB and the RPM install the `ckeri` command, `/usr/bin/ckeri`, and keep the
program and its libraries under `/opt/ckeri`; everything they bring is root's.
They need no Nix and leave `/nix` alone. They carry no signature, which is why
`rpm` is told not to look for one: before installing, compare the file's SHA-256
with the digest the release page shows.

The packages up to 0.14.1 put the command at `/bin/ckeri`. Where `/bin` leads to
`/usr/bin`, as on current Debian, Ubuntu and Fedora, `/bin/ckeri` still answers.
On a system where `/bin` is a folder of its own there is no `/bin/ckeri`, and
whatever names that path has to name `/usr/bin/ckeri`. On Ubuntu, installing the
DEB leaves `/bin.usr-is-merged` writable by root alone, when it is empty and
root's.

Each block runs in the folder that holds the downloaded file.

```bash
# AppImage
chmod +x ckeri-*-x86_64.AppImage
./ckeri-*-x86_64.AppImage --version

# DEB
sudo dpkg -i ckeri_*_amd64.deb
ckeri --version

# RPM
sudo rpm -U --nosignature ckeri-*.x86_64.rpm
ckeri --version
```

`--version` prints two rows. The first names the release and the commit the
executable was built from, `ckeri 0.11.0 (commit <40 hexadecimal digits>)`.
Every help page of `ckeri` opens with that row; the pages of `ckeri wallet`
belong to the wallet library. Nix reads the commit from git when it builds the
package, so the row depends on how the tree was handed to Nix:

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

## Removing

The AppImage and the `kli` file are one file each: delete them; uv keeps what it fetched for `kli` in its own cache. A package is removed by the system's
package manager:

```bash
# DEB
sudo dpkg -r ckeri

# RPM
sudo rpm -e ckeri
```

## On a machine with Nix

A machine with Nix installs the DEB and the RPM like any other. One case
differs: an earlier `ckeri` package with files under `/nix/store` is installed
there. Removing that package would delete files Nix uses, so the DEB and the RPM
stop before unpacking anything. Do not remove it with the package manager: run
the lines for its format, then install again. Nobody else should be logged in
while the lines run. They act on that package's own
list of files, delete its command and its package record without deleting its
other files, and have Nix verify and repair its store. The files that stay under
`/nix/store` and that Nix does not know go with Nix's next garbage collection.

```bash
# DEB
sudo sh -c 'set -e; list=$(dpkg -L ckeri); printf "%s\n" "$list" | grep "^/nix/store/." | cut -d/ -f1-4 | sort -u | while IFS= read -r top; do if [ -L "$top" ]; then echo "stopped: $top is a link" >&2; exit 1; fi; if [ -e "$top" ]; then chown -R -h -P root "$top"; chmod -R go-w "$top"; fi; done' &&
  sudo rm -f /bin/ckeri && sudo sh -c ': > /var/lib/dpkg/info/ckeri.list' && sudo dpkg --remove ckeri
sudo "$(command -v nix-store)" --verify --check-contents --repair

# RPM
sudo sh -c 'set -e; list=$(rpm -ql ckeri); printf "%s\n" "$list" | grep "^/nix/store/." | cut -d/ -f1-4 | sort -u | while IFS= read -r top; do if [ -L "$top" ]; then echo "stopped: $top is a link" >&2; exit 1; fi; if [ -e "$top" ]; then chown -R -h -P root "$top"; chmod -R go-w "$top"; fi; done' &&
  sudo rm -f /bin/ckeri && sudo rpm -e --justdb ckeri
sudo "$(command -v nix-store)" --verify --check-contents --repair
```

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
