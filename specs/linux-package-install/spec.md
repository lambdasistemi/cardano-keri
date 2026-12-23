# The Linux packages install as a system package does

## Story

As a person installing the DEB or the RPM of `ckeri`, I want it to install the way my system's own packages do, and the install page's commands to work as written, so that I can trust and check what I installed.

## Facts the change builds on

- Up to 0.14.0, `offchain/nix/linux-release.nix` made the DEB and the RPM with the bundlers of the flake input `bundlers`, which call `utils/rpm-deb` of its input nix-utils. That step set the mode of every file it packed with one command.
- The installed command was `/bin/ckeri` up to 0.14.1: up to 0.14.0 a link to a wrapper under `/nix/store`, which runs an absolute path under `/nix/store`; in 0.14.1 a link to a wrapper under `/opt/ckeri`.
- Up to 0.14.0, the Linux Release workflow built and smoke-tested the packages on every pull request, by extraction and not by installation.

## Requirements

- **installed-modes**: after the DEB or the RPM is installed, everything it brought is `/usr/bin/ckeri`, under `/opt/ckeri` or the package's documentation under `/usr/share/doc/ckeri`, owned by root and writable by root alone; a file is executable when it was in the store, and not otherwise; nothing it brought names `/nix/store`; no folder the system already had changes its mode or owner, but for the `/bin.usr-is-merged` of **left-folder-closed**. The same holds when it is installed over a package whose files were under `/nix/store`. `/bin/ckeri` answers where `/bin` leads to `/usr/bin`.
- **upgrade-from-0.14.1**: installed over 0.14.1, whose command was `/bin/ckeri`, the DEB and the RPM leave the entries of a fresh install, and the command answers; an empty `/bin.usr-is-merged` of root's, closed to group and others, may stay on Ubuntu.
- **left-folder-closed**: installing the DEB takes the write bits of group and others from a `/bin.usr-is-merged` that is a real folder, root's and empty; any other is left, and nothing there stops the installation.
- **still-runs**: the installed `ckeri` runs for root and for an ordinary user with an empty HOME, and its version names the release and the commit.
- **checked-by-installing**: a hosted check on pull requests installs each package in a clean container of a system that uses it, compares modes and owners, tries to write to what was installed as an ordinary user, and fails when a write succeeds. The trial has its control on a file of the system. The check has been seen to fail for each of these.
- **complete-removal**: removing the package takes away what it brought, and of the folders it uses to keep `/opt` only the one the removal made.
- **page-commands-run**: the commands of `docs/user/releases.md` for each format run as written in such a container, and the check runs them from the page.
- **beside-nix**: on a machine with Nix the DEB and the RPM install, run and are removed there, and Nix's store verifies unchanged. Where an earlier `ckeri` package with files under `/nix/store` is installed on such a machine, they stop before anything is unpacked and print commands that act on that package's own list of files, delete none of them, drop its record and have Nix verify its store; the install page carries those commands and the check runs them.

## Model position

Below the model: packaging. No program code changes.

## Out of scope

The AppImage, whose files are read from its own image; names, versions and formats of the assets; packages already published.
