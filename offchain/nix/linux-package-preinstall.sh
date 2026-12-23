#!/bin/sh
# What the DEB and the RPM run before anything is unpacked (the preinst, the %pre). linux-release.nix writes in what differs between the two.
set -eu

# A package whose files are under /nix/store put them where Nix keeps its own. Where Nix is, the package manager must not be the one to remove them: it
# would delete files Nix uses. The commands take the folders of the store that hold that package's files, from its own list, and have chown and chmod walk
# each: they do not follow a link met on the way, and a folder of the store that is a link itself stops the lines. A listing or a change that fails stops them
# before the record is dropped. Nix is then left to verify its store.
if [ -e /nix/var/nix/db ] && @list@ 2>/dev/null | grep -q '^/nix/store/'; then
  cat >&2 <<'MESSAGE'
ckeri: not installed: this machine has Nix and an older ckeri package with files under /nix/store. Removing that package would delete files Nix uses; run these lines, then install again:
sudo sh -c 'set -e; list=$(@list@); printf "%s\n" "$list" | grep "^/nix/store/." | cut -d/ -f1-4 | sort -u | while IFS= read -r top; do if [ -L "$top" ]; then echo "stopped: $top is a link" >&2; exit 1; fi; if [ -e "$top" ]; then chown -R -h -P root "$top"; chmod -R go-w "$top"; fi; done' &&
  @drop_record@
sudo "$(command -v nix-store)" --verify --check-contents --repair
MESSAGE
  exit 1
fi
