#!/usr/bin/env bash
# scripts/release/check-linux-install.sh — install the DEB and the RPM in a clean container of a system that uses each and check what they leave there.
#
# Usage:
#   scripts/release/check-linux-install.sh <artifact-dir> <expected-version> <expected-commit> [<earlier-dir>]
#
# Needs docker and nix on the host. Containers have no network. The upgrade cases start from the DEB and the RPM of <earlier-dir>. Without an input
# directory, the check builds an upgrade fixture containing one shared store path and its own command. The upgrade-published cases start from the DEB and the RPM
# of the release 0.14.1, fetched here by their SHA-256. Each case of each package runs in its own container, and installs and removes with the commands of the
# install page (docs/user/releases.md), run as written:
#   fresh             a clean system. Everything the package brought is /usr/bin/ckeri, under /opt/ckeri or its documentation under /usr/share/doc/ckeri, root's and writable by root alone; the package
#                     records nothing under /bin, and /bin/ckeri answers where /bin leads to /usr/bin; there is no
#                     /nix, and no file or link brought names /nix/store; nothing the system already had changes its mode or owner; an ordinary user tries
#                     to write to every file and into every folder brought, and to the installed program (the same trial is refused on a file and a folder
#                     of the system, and succeeds on the user's own, so that a trial that cannot run is not read as a refusal); `ckeri --version` run by
#                     root and by an ordinary user with an empty HOME succeeds and names the release and the commit, the ordinary user makes a wallet, and
#                     the certificates the program reads are there; removal takes away everything the package brought. With the DEB, further: removal leaves a
#                     folder in /opt with the name of its removal marker that was there before; installing takes the write bits of group and others from an empty
#                     /bin.usr-is-merged of root's, leaves one that holds anything, is another's or is a link, and succeeds when what it calls there fails.
#   upgrade-published installed over the release 0.14.1, whose command was /bin/ckeri (the DEB on Ubuntu too, where a fresh install is run as well): as fresh,
#                     and nothing of the old package stays.
#   upgrade           installed over the earlier package: the same as fresh, entry for entry, and under /nix no file or link stays and nothing an
#                     ordinary user writes.
#   beside-nix        a real Nix store: the package installs, runs and is removed, nothing under /nix but Nix's database changes, and Nix's store
#                     verifies clean.
#   beside-nix-earlier a real Nix store with the earlier package installed in it: the new package does not install and prints the page's commands for
#                     this case; run, they leave nothing under /nix that an ordinary user writes, delete no file, drop the package's record and leave
#                     Nix's store verifying clean; then the package installs, runs and is removed there.
# On the host, what every upgrade leaves is compared, entry for entry, with what a fresh install leaves on the same system; and against a copy of what was
# installed: every file is the store's with /nix/store replaced by /opt/ckeri, compressed files read and compared
# unpacked, none of them naming /nix/store; every file is executable exactly when the store's is, and every link points where the store's does.
set -euo pipefail

# debian:stable-slim and fedora:latest, by digest
debian_image=debian@sha256:09afc6087a444deec19abd798c3329eb75ced50e45e37455e4fe638ef4bc84db
fedora_image=fedora@sha256:a7d72ba2745b100a3351087472e5ee7b2450af7cf331e7673007e3817612839c
ubuntu_image=ubuntu@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

# the release whose DEB and RPM put the command at /bin/ckeri
published=https://github.com/lambdasistemi/cardano-keri/releases/download/v0.14.1

export LC_ALL=C
failed=0
where=host
fail() {
  echo "install-check FAIL [$where]: $*" >&2
  failed=1
}

# ── inside the container ──────────────────────────────────────────────

# report LIST MESSAGE: one failure naming the first entries of a list that is not empty
report() {
  local count
  count=$(wc -l <"$1")
  [ "$count" -eq 0 ] || fail "$2 ($count): $(head -n 5 "$1" | tr '\n' ' ')"
}

# snapshot OUT: path, type, mode, owner and link target of everything on the system, but for the package manager's own records and scratch folders
snapshot() {
  find / -xdev \( -path /proc -o -path /sys -o -path /dev -o -path /tmp -o -path /run -o -path /work -o -path /var/tmp -o -path /var/log -o -path /var/cache \
    -o -path /var/lib/dpkg -o -path /var/lib/rpm -o -path /var/lib/dnf -o -path /usr/lib/sysimage \) -prune \
    -o -printf '%p\t%y\t%m\t%U:%G\t%l\n' | sort -t "$(printf '\t')" -k1,1 >"$1"
}

# new_entries BEFORE AFTER: the entries of AFTER whose path BEFORE does not have
new_entries() {
  awk -F '\t' 'NR == FNR { seen[$1] = 1; next } !($1 in seen)' "$1" "$2"
}

# unchanged BEFORE AFTER WHEN: everything the system had is still there, of the same type, mode, owner and link target
unchanged() {
  awk -F '\t' 'NR == FNR { now[$1] = $2 " " $3 " " $4 " " $5; next }
    !($1 in now) { print $1 " is gone;"; next }
    now[$1] != $2 " " $3 " " $4 " " $5 { print $1 " was " $2 " " $3 " " $4 ", is " now[$1] ";" }' "$2" "$1" >/tmp/changed
  report /tmp/changed "$3 changed what the system already had"
}

# outside_nix: the rows on standard input whose path is not /nix or below it
outside_nix() {
  awk -F '\t' '$1 !~ /^\/nix(\/|$)/'
}

# as_ordinary COMMAND...: run it as a user who owns nothing here
as_ordinary() {
  chroot --userspec=65534:65534 --groups=65534 / "$@"
}

# written: of the "path<TAB>f|d" rows on standard input, the paths an ordinary user wrote to (a file opened for appending, a new file in a folder)
written() {
  # shellcheck disable=SC2016
  as_ordinary bash -c '
    while IFS=$(printf "\t") read -r path kind _; do
      case $kind in
        f) { : >>"$path"; } 2>/dev/null && printf "%s\n" "$path" ;;
        d) { : >"$path/.install-check-trial"; } 2>/dev/null && { rm -f "$path/.install-check-trial"; printf "%s\n" "$path"; } ;;
      esac
    done
    true'
}

# writable_under_nix: everything under /nix an ordinary user writes
writable_under_nix() {
  [ ! -e /nix ] || find /nix -xdev \( -type f -o -type d \) -printf '%p\t%y\n' | written
}

# controls: the write trial writes where the ordinary user may, and is refused on what belongs to the system
controls() {
  mkdir -p /tmp/own/folder
  : >/tmp/own/file
  chmod 711 /tmp/own
  chown 65534:65534 /tmp/own/folder /tmp/own/file
  printf '/tmp/own/file\tf\n/tmp/own/folder\td\n' | written >/tmp/control-own
  [ "$(wc -l </tmp/control-own)" -eq 2 ] || fail "the write trial does not write where the ordinary user may, so its refusals say nothing: $(tr '\n' ' ' </tmp/control-own)"
  printf '/usr/bin/env\tf\n/usr/bin\td\n' | written >/tmp/control-system
  report /tmp/control-system "the control did not refuse: an ordinary user wrote to what belongs to the system"
}

# page_commands SECTION LABEL: the lines of the page's code block under "## SECTION" that follow "# LABEL", up to the next label
page_commands() {
  awk -v section="## $1" -v label="# $2" '
    /^## / { inside = ($0 == section); fence = 0; take = 0; next }
    inside && /^```/ { fence = !fence; take = 0; next }
    inside && fence && /^# / { take = ($0 == label); next }
    inside && fence && take && NF { print }' /work/page.md
}

# page_run SECTION LABEL LOG: run the page's commands as written, in the folder that holds the package
page_run() {
  page_commands "$1" "$2" >/tmp/page-commands
  if [ ! -s /tmp/page-commands ]; then
    echo "the install page has no $2 commands under \"$1\"" >"$3"
    return 1
  fi
  sed 's/^/  page> /' /tmp/page-commands
  (cd /work/pkg && bash -eu /tmp/page-commands) >"$3" 2>&1
}

# run_page SECTION LABEL LOG: page_run, a failure of which fails the check
run_page() {
  page_run "$@" || {
    fail "a command of the install page failed under \"$1\" for $2: $(tail -n 5 "$3" | tr '\n' ' ')"
    return 1
  }
}

install_earlier() {
  case $format in
    deb) dpkg -i /work/earlier/*.deb ;;
    rpm) rpm -i --nosignature /work/earlier/*.rpm ;;
  esac >/tmp/earlier.log 2>&1 || fail "setup: the earlier package did not install: $(tail -n 5 /tmp/earlier.log | tr '\n' ' ')"
}

installed_version() {
  case $format in
    deb) dpkg-query -W -f '${Status} ${Version}' ckeri ;;
    rpm) rpm -q ckeri ;;
  esac 2>/dev/null
}

# package_record: the paths the package manager records for the installed package
package_record() {
  case $format in
    deb) dpkg -L ckeri ;;
    rpm) rpm -ql ckeri ;;
  esac
}

# the command is where the system's own commands are, and /bin/ckeri answers where /bin leads there
command_in_usr_bin() {
  package_record >/tmp/record || fail "the package manager lists no files for ckeri"
  grep -qx /usr/bin/ckeri /tmp/record || fail "the package's record does not hold /usr/bin/ckeri"
  grep -E '^/bin(/|$)' /tmp/record >/tmp/bad || true
  report /tmp/bad "the package records files under /bin"
  [ ! -L /bin ] || /bin/ckeri --version >/tmp/version 2>&1 || fail "/bin leads to /usr/bin here and /bin/ckeri does not answer: $(tr '\n' ' ' </tmp/version)"
}

# ckeri_runs: the installed command runs for root and for an ordinary user with an empty HOME, and names the release and the commit
ckeri_runs() {
  local root_home user_home user
  root_home=$(mktemp -d)
  user_home=$(mktemp -d)
  chown 65534:65534 "$user_home"
  mkdir -p /tmp/own
  chmod 711 /tmp/own
  printf '#!/bin/sh\nexec env -i HOME=%s PATH=/usr/local/bin:/usr/bin:/bin ckeri "$@"\n' "$root_home" >/tmp/own/ckeri-root
  printf '#!/bin/sh\nexec chroot --userspec=65534:65534 --groups=65534 / /usr/bin/env -i HOME=%s PATH=/usr/local/bin:/usr/bin:/bin ckeri "$@"\n' "$user_home" >/tmp/own/ckeri-ordinary
  chmod 755 /tmp/own/ckeri-root /tmp/own/ckeri-ordinary
  for user in root ordinary; do
    if ! "/tmp/own/ckeri-$user" --version >/tmp/version 2>&1; then
      fail "ckeri --version, run by the $user user with an empty HOME, fails: $(tr '\n' ' ' </tmp/version)"
    elif ! bash /work/check-ckeri-version.sh "/tmp/own/ckeri-$user" "$version" "$commit" >/tmp/version 2>&1; then
      fail "ckeri run by the $user user with an empty HOME: $(tr '\n' ' ' </tmp/version)"
    fi
  done
  if ! /tmp/own/ckeri-ordinary wallet create --out "$user_home/vault.age" --network-magic 1 --work-factor 10 --passphrase-fd 3 3<<<install-check-passphrase >/tmp/wallet 2>&1; then
    fail "ckeri wallet create, run by an ordinary user, fails: $(tr '\n' ' ' </tmp/wallet)"
  elif ! grep -q 'addr_test1' /tmp/wallet; then
    fail "ckeri wallet create printed no address: $(tr '\n' ' ' </tmp/wallet)"
  fi
}

# installed_as_required: what the page's install commands leave outside /nix, against the system as it was before (/tmp/before)
installed_as_required() {
  grep -qF "ckeri $version (commit $commit)" /tmp/install.log || fail "the install page's commands do not show ckeri $version (commit $commit): $(tail -n 3 /tmp/install.log | tr '\n' ' ')"
  snapshot /tmp/after
  new_entries /tmp/before /tmp/after | outside_nix >/tmp/brought
  cp /tmp/brought /work/out/brought.tsv
  unchanged /tmp/before /tmp/after "installing"

  awk -F '\t' '$1 != "/opt" && $1 != "/usr/bin/ckeri" && $1 !~ /^\/opt\/ckeri(\/|$)/ && $1 !~ /^\/usr\/share\/doc\/ckeri(\/|$)/ { print $1 ";" }' /tmp/brought >/tmp/bad
  report /tmp/bad "brought outside /opt/ckeri, the command's link and the package's documentation"
  awk -F '\t' '$4 != "0:0" { print $1 " is " $4 ";" }' /tmp/brought >/tmp/bad
  report /tmp/bad "wrong owner: brought by the package and not root's"
  awk -F '\t' '$2 == "f" && $3 ~ /([2367][0-7]|[2367])$/ { print $1 " (" $3 ");" }' /tmp/brought >/tmp/bad
  report /tmp/bad "a file writable by more than root"
  awk -F '\t' '$2 == "d" && $3 ~ /([2367][0-7]|[2367])$/ { print $1 " (" $3 ");" }' /tmp/brought >/tmp/bad
  report /tmp/bad "a folder writable by more than root"
  awk -F '\t' '$2 != "l" && length($3) > 3 { print $1 " (" $3 ");" }' /tmp/brought >/tmp/bad
  report /tmp/bad "setuid, setgid or sticky"
  awk -F '\t' '$2 !~ /^[fdl]$/ { print $1 " (" $2 ");" }' /tmp/brought >/tmp/bad
  report /tmp/bad "neither a file, a folder nor a link"
  [ "$(stat -c '%F %a %u:%g' /opt/ckeri 2>/dev/null)" = "directory 755 0:0" ] || fail "/opt/ckeri is not a folder of mode 755 owned by root: $(stat -c '%F %a %u:%g' /opt/ckeri 2>&1)"
  written </tmp/brought >/tmp/bad
  report /tmp/bad "an ordinary user wrote to what the package installed"
  { grep -rlF /nix/store /opt/ckeri; find /opt/ckeri /usr/bin/ckeri -type l -lname '/nix/*'; } >/tmp/bad || true
  report /tmp/bad "names /nix/store"
  command_in_usr_bin

  local program binary certificates
  program=$(readlink -f "$(command -v ckeri)") || program=
  if [ -z "$program" ]; then
    fail "no ckeri command is installed"
    return
  fi
  binary=$(sed -n 's/^exec \(\/opt\/ckeri\/[^ ]*\).*/\1/p' "$program" | head -n 1)
  [ -n "$binary" ] || fail "$program names no program to run"
  printf '%s\tf\n' "$program" ${binary:+"$binary"} | written >/tmp/bad
  report /tmp/bad "an ordinary user wrote the installed program"
  # shellcheck disable=SC2016
  certificates=$(sed -n 's/^export SSL_CERT_FILE="${SSL_CERT_FILE:-\(.*\)}"$/\1/p' "$program")
  [ -s "$certificates" ] || fail "the certificates the program reads are not there: '$certificates'"
  ckeri_runs
}

# removed_entirely: the page's removal commands leave the system outside /nix as it was before (/tmp/before)
removed_entirely() {
  run_page "Removing" "${format^^}" /tmp/remove.log || return 0
  snapshot /tmp/removed
  new_entries /tmp/before /tmp/removed | outside_nix | cut -f1 >/tmp/bad
  report /tmp/bad "left behind after removal"
  unchanged /tmp/before /tmp/removed "removing"
}

case_fresh() {
  controls
  snapshot /tmp/before
  run_page "Verifying a release" "${format^^}" /tmp/install.log || return 0
  installed_as_required
  [ ! -e /nix ] || fail "the package made /nix on a system that had none"
  # for the host to compare with the store
  cp -a /opt/ckeri /work/out/tree
  removed_entirely
  [ "$format" = deb ] || return 0
  removal_keeps_a_folder
  usr_is_merged_folder
}

# a folder with the name of the DEB's removal marker that was there before is not the package's to take away
removal_keeps_a_folder() {
  mkdir /opt/.ckeri-removal
  run_page "Verifying a release" DEB /tmp/install.log || return 0
  run_page "Removing" DEB /tmp/remove.log || return 0
  [ -d /opt/.ckeri-removal ] || fail "removal took away a folder it did not make: /opt/.ckeri-removal"
}

# Ubuntu keeps a /bin folder a package brings as /bin.usr-is-merged. Installing closes an empty one of root's to group and others and leaves any other as it
# is, and nothing there stops the installation. The paths below are written out: this case removes them.
usr_is_merged_folder() {
  local left=/bin.usr-is-merged postinst=/var/lib/dpkg/info/ckeri.postinst holds want mode tool
  if [ -e "$left" ] || [ -L "$left" ]; then
    fail "setup: $left is there already"
    return 0
  fi
  for holds in "nothing in it" "a file in it" "another owner" "a link to another folder"; do
    # open to all, as older packages left it: taking the write bit from the group alone would not close it
    want=777
    if [ "$holds" = "a link to another folder" ]; then
      mkdir /tmp/linked
      chmod 777 /tmp/linked
      ln -s /tmp/linked "$left"
    else
      mkdir "$left"
      chmod 777 "$left"
    fi
    case $holds in
      "nothing in it") want=755 ;;
      # a name that a command substitution reads as no output
      "a file in it") : >/bin.usr-is-merged/$'\n' ;;
      "another owner") chown 65534:65534 "$left" ;;
    esac
    run_page "Verifying a release" DEB /tmp/install.log || return 0
    mode=$(stat -L -c %a "$left")
    [ "$mode" = "$want" ] || fail "with $holds, $left is $mode after the install, not $want"
    run_page "Removing" DEB /tmp/remove.log || return 0
    if [ -L "$left" ]; then
      unlink /bin.usr-is-merged
      rmdir /tmp/linked
    else
      [ "$holds" != "a file in it" ] || unlink /bin.usr-is-merged/$'\n'
      rmdir /bin.usr-is-merged
    fi
  done

  # each command the DEB's postinst calls there fails in turn, and the postinst still succeeds
  run_page "Verifying a release" DEB /tmp/install.log || return 0
  if [ ! -x "$postinst" ]; then
    fail "the DEB has no postinst"
    return 0
  fi
  mkdir "$left"
  for tool in stat ls chmod; do
    chmod 777 "$left"
    mkdir -p "/tmp/stub/$tool"
    printf '#!/bin/sh\n: >/tmp/stub/%s.called\nexit 1\n' "$tool" >"/tmp/stub/$tool/$tool"
    chmod 755 "/tmp/stub/$tool/$tool"
    PATH="/tmp/stub/$tool:$PATH" "$postinst" configure >/tmp/postinst.log 2>&1 || fail "a failing $tool makes the DEB's postinst fail: $(tail -n 3 /tmp/postinst.log | tr '\n' ' ')"
    [ -e "/tmp/stub/$tool.called" ] || fail "setup: the DEB's postinst did not call $tool, so its failure says nothing"
  done
  rmdir /bin.usr-is-merged
}

# the published release whose command was /bin/ckeri, upgraded by the install page's commands
case_upgrade_published() {
  local left=/bin.usr-is-merged
  controls
  snapshot /tmp/before
  install_earlier
  package_record >/tmp/record || fail "setup: the package manager lists no files for the published package"
  grep -qx /bin/ckeri /tmp/record || fail "setup: the published package does not record /bin/ckeri, so the move of the command is not put to the test"
  run_page "Verifying a release" "${format^^}" /tmp/install.log || return 0
  # Ubuntu leaves the folder the earlier package's /bin was given, closed to others and empty; dpkg lists it for no package
  if [ -d "$left" ]; then
    [ "$(stat -c '%a %u' "$left")" = "755 0" ] || fail "after the upgrade $left is $(stat -c '%a, owner %u' "$left")"
    rmdir "$left" || fail "$left is not empty after the upgrade"
  fi
  installed_as_required
  removed_entirely
}

case_upgrade() {
  controls
  # a file of the system with the name the DEB's removal takes for its folder
  echo kept >/opt/.ckeri-removal
  snapshot /tmp/before
  install_earlier
  [ -n "$(writable_under_nix)" ] || fail "setup failed because the upgrade fixture did not exercise the write trial"
  run_page "Verifying a release" "${format^^}" /tmp/install.log || return 0
  installed_as_required
  if [ -e /nix ]; then
    find /nix -xdev ! -type d >/tmp/bad
    report /tmp/bad "the upgrade left files or links under /nix"
    writable_under_nix >/tmp/bad
    report /tmp/bad "after the upgrade an ordinary user still writes under /nix"
  fi
  removed_entirely
  [ "$(cat /opt/.ckeri-removal)" = kept ] || fail "installing and removing changed a file the system already had: /opt/.ckeri-removal"
}

# a Nix store as an installation leaves it: its paths, its database, and a cache it can repair from
start_nix() {
  chgrp 30000 /nix/store
  chmod 1775 /nix/store
  mkdir -p /etc/nix /nix/var/nix
  printf 'build-users-group =\nsubstituters = file:///work/cache\nrequire-sigs = false\n' >/etc/nix/nix.conf
  ln -s "$(cat /work/nixpkg)/bin/nix-store" /usr/local/bin/nix-store
  nix-store --load-db </work/nix.db
  modified >/tmp/bad
  report /tmp/bad "setup: Nix's store does not verify before anything is installed"
}

# modified: what Nix's own verification finds: the paths it says are changed or gone, and its failure, whatever it says
modified() {
  local out status=0
  out=$(nix-store --verify --check-contents 2>&1) || status=$?
  grep -E "was modified|is missing|disappeared" <<<"$out" || true
  [ "$status" -eq 0 ] || echo "nix-store --verify exits $status: $(tail -n 2 <<<"$out" | tr '\n' ' ')"
}

# nix_on_disk OUT: every entry under /nix with its owner, mode, size and time of change, and every file's content, but for the folder of Nix's database,
# which verifying writes
nix_on_disk() {
  { find /nix -xdev -path /nix/var/nix -prune -o -printf '%p %y %m %U:%G %s %T@ %l\n' && find /nix -xdev -path /nix/var/nix -prune -o -type f -exec sha256sum {} +; } |
    sort >"$1"
}

# install_beside_nix WHEN: the page's install and removal on a system with Nix, which stays as it was and verifies clean
install_beside_nix() {
  nix_on_disk /tmp/nix-before
  run_page "Verifying a release" "${format^^}" /tmp/install.log || return 0
  grep -qF "ckeri $version (commit $commit)" /tmp/install.log || fail "$1, the install page's commands do not show ckeri $version (commit $commit)"
  ckeri_runs
  nix_on_disk /tmp/nix-installed
  comm -3 /tmp/nix-before /tmp/nix-installed >/tmp/bad
  report /tmp/bad "$1, installing changed what is under /nix"
  modified >/tmp/bad
  report /tmp/bad "$1, with the package installed Nix's store does not verify"
  run_page "Removing" "${format^^}" /tmp/remove.log || return 0
  nix_on_disk /tmp/nix-removed
  comm -3 /tmp/nix-before /tmp/nix-removed >/tmp/bad
  report /tmp/bad "$1, removing changed what is under /nix"
  modified >/tmp/bad
  report /tmp/bad "$1, after removal Nix's store does not verify"
  [ ! -e /opt/ckeri ] || fail "$1, removal left /opt/ckeri"
  [ "$(stat -c '%a %g' /nix/store)" = "1775 30000" ] || fail "$1, /nix/store is $(stat -c '%a %g' /nix/store), Nix made it 1775 of group 30000"
}

case_beside_nix() {
  start_nix
  install_beside_nix "beside Nix"
}

# plant_link TARGET: a link to TARGET in a folder of the store that the earlier package brought, made by an ordinary user where they can write one
plant_link() {
  local folders folder
  folders=$(snapshot /tmp/now && new_entries /tmp/before /tmp/now | awk -F '\t' '$2 == "d" && $1 ~ /^\/nix\/store\/[^\/]+$/ { print $3 " " $1 }')
  folder=$(awk '$1 ~ /[2367]$/ { print $2; exit }' <<<"$folders")
  if [ -n "$folder" ]; then
    as_ordinary ln -s "$1" "$folder/planted" || fail "setup: the ordinary user could not plant a link in $folder"
    return
  fi
  folder=$(awk 'NR == 1 { print $2 }' <<<"$folders")
  if [ -z "$folder" ]; then
    fail "setup: the earlier package brought no folder of its own to plant a link in"
    return
  fi
  ln -s "$1" "$folder/planted"
}

case_beside_nix_earlier() {
  local shared sample was record line
  shared=$(cat /work/shared)
  start_nix
  controls
  sample=$(find "$shared" -type f | sort | head -n 1)
  was=$(stat -c '%a %i' "$sample")
  snapshot /tmp/before
  install_earlier
  [ "$(stat -c '%a %i' "$sample")" != "$was" ] || fail "setup: the earlier package did not write over $sample, which Nix has, so nothing is put to the test"
  [ -n "$(modified)" ] || fail "setup: Nix's verification does not see what the earlier package wrote over, so its silence afterwards would say nothing"
  # a link of an ordinary user in a folder the earlier package brought, to a file outside it
  mkdir -p /tmp/own
  echo outside >/tmp/own/outside
  chown 65534:65534 /tmp/own/outside
  chmod 666 /tmp/own/outside
  plant_link /tmp/own/outside
  snapshot /tmp/with-earlier
  record=$(installed_version)

  if page_run "Verifying a release" "${format^^}" /tmp/install.log; then
    fail "the package installed where it must not: over the earlier package, with Nix there"
    return
  fi
  grep -qF "ckeri: not installed: this machine has Nix and an older ckeri package" /tmp/install.log || fail "the refusal does not say why: $(tail -n 8 /tmp/install.log | tr '\n' ' ')"
  [ "$(installed_version)" = "$record" ] || fail "the stopped installation changed the installed package from $record to $(installed_version)"
  page_commands "On a machine with Nix" "${format^^}" >/tmp/remedy
  [ -s /tmp/remedy ] || fail "the install page has no ${format^^} commands under \"On a machine with Nix\""
  while IFS= read -r line; do
    grep -qxF -- "$line" /tmp/install.log || fail "the refusal does not print the page's command: $line"
  done </tmp/remedy

  run_page "On a machine with Nix" "${format^^}" /tmp/remedy.log || return 0
  writable_under_nix >/tmp/bad
  report /tmp/bad "after the page's commands an ordinary user still writes under /nix"
  [ "$(stat -c '%a %u:%g' /tmp/own/outside)" = "666 65534:65534" ] ||
    fail "the page's commands changed a file a planted link points at: it is $(stat -c '%a %u:%g' /tmp/own/outside)"
  awk -F '\t' '$1 ~ /^\/nix\// { print $1 }' /tmp/with-earlier |
    while IFS= read -r line; do
      [ -e "$line" ] || [ -L "$line" ] || echo "$line"
    done >/tmp/bad
  report /tmp/bad "the page's commands deleted files"
  ! installed_version | grep -q 'installed\|^ckeri' || fail "the page's commands kept the package's record: $(installed_version)"
  ! command -v ckeri >/dev/null || fail "the page's commands left a ckeri command: $(command -v ckeri)"
  modified >/tmp/bad
  report /tmp/bad "after the page's commands Nix's store does not verify"
  install_beside_nix "after the page's commands"
}

# package_paths PACKAGE: the paths a package file holds
package_paths() {
  case $format in
    deb) dpkg-deb -c "$1" | awk '{ path = substr($6, 2); sub(/\/$/, "", path); print path }' ;;
    rpm) rpm -qpl --nosignature "$1" ;;
  esac
}

# the store paths of the earlier package, for the host to give one of them to Nix
case_list() {
  package_paths /work/earlier/*."$format" | grep -oE '^/nix/store/[^/]+' | sort -u >/work/out/earlier-paths
}

inside() {
  local format=$1 case_name=$2 version=$3 commit=$4 run
  where="$format $case_name"
  # the page writes `sudo`; a system without it gets one that runs the command, the check being root already
  if ! command -v sudo >/dev/null; then
    printf '#!/bin/sh\nexec "$@"\n' >/usr/local/bin/sudo
    chmod 755 /usr/local/bin/sudo
  fi
  # a case that ends in -ubuntu is the same case in an Ubuntu container
  run=${case_name%-ubuntu}
  "case_${run//-/_}"
}

# ── on the host ───────────────────────────────────────────────────────

# against_store BROUGHT TREE: TREE, a copy of what was installed under /opt/ckeri, is the store's with the store's path replaced: content, compressed
# files unpacked, modes and links; and no file brought outside is executable
against_store() {
  local brought=$1 tree=$2 tool
  local -a stores
  mapfile -t stores < <(awk -F '\t' '$1 ~ /^\/opt\/ckeri\// { split($1, part, "/"); print "/nix/store/" part[4] }' "$brought" | sort -u)
  if [ "${#stores[@]}" -eq 0 ]; then
    fail "nothing under /opt/ckeri to compare with the store"
    return
  fi
  if ! nix-store --realise "${stores[@]}" >/dev/null 2>"$brought.realise"; then
    fail "the store paths the package holds cannot be realised here, so nothing was compared with them: $(tail -n 3 "$brought.realise" | tr '\n' ' ')"
    return
  fi
  find "${stores[@]}" -printf '%p\t%y\t%m\t%l\n' | sed 's|/nix/store|/opt/ckeri|g' >"$brought.store"
  awk -F '\t' '
    function runs(mode) { return substr(sprintf("%03d", mode), length(sprintf("%03d", mode)) - 2) ~ /[1357]/ }
    NR == FNR { kind[$1] = $2; mode[$1] = $3; target[$1] = $4; next }
    $1 !~ /^\/opt\/ckeri\// { if ($2 == "f" && runs($3)) print $1 " is executable and is no store file;"; next }
    $2 == "d" { next }
    !($1 in kind) { print $1 " is not in the store path;"; next }
    $2 != kind[$1] { print $1 " is of another type than in the store;"; next }
    $2 == "f" && runs($3) != runs(mode[$1]) { print $1 " is " $3 ", in the store " mode[$1] ";"; next }
    $2 == "l" && $5 != target[$1] { print $1 " points to " $5 ", in the store to " target[$1] ";" }' "$brought.store" "$brought" >"$brought.differences"
  report "$brought.differences" "a mode or a link differs from the store"

  for tool in cmp gzip xz bzip2 zstd unzip; do
    command -v "$tool" >/dev/null || fail "$tool is not on this machine, so content was not compared"
  done
  # shellcheck disable=SC2016
  find "$tree" -type f -print0 | xargs -0 -r -P 8 -n 64 bash -c '
    set -o pipefail
    unpacked=$(mktemp)
    for file; do
      name=/opt/ckeri/${file#"$0"/}
      store=/nix/store/${file#"$0"/}
      case $file in
        *.gz) reader=(gzip -dc) ;;
        *.xz) reader=(xz -dc) ;;
        *.bz2) reader=(bzip2 -dc) ;;
        *.zst) reader=(zstd -dcq) ;;
        *.zip | *.whl) reader=(unzip -p) ;;
        *) reader=(cat) ;;
      esac
      same=0
      cmp -s "$file" "$store" && same=1
      # a file as the store has it, not compressed, was read for the store path where it is installed
      [ "$same ${reader[0]}" != "1 cat" ] || continue
      if ! "${reader[@]}" "$file" >"$unpacked" 2>/dev/null; then
        [ "$same" = 1 ] || echo "$name cannot be unpacked;"
        continue
      fi
      ! grep -qaF /nix/store "$unpacked" || echo "$name names /nix/store;"
      [ "$same" = 1 ] || "${reader[@]}" "$store" | sed "s|/nix/store|/opt/ckeri|g" | cmp -s - "$unpacked" ||
        echo "$name differs from the store file by more than the store path;"
    done
    rm -f "$unpacked"' "$tree" >"$brought.content"
  report "$brought.content" "content differs from what the store has, or names the store"
  [ "$(find "$tree" -type f | wc -l)" -eq "$(awk -F '\t' '$2 == "f" && $1 ~ /^\/opt\/ckeri\//' "$brought" | wc -l)" ] || fail "not every file brought was compared with the store"
}

# published_package FORMAT: the path of that release's package, fetched into the store unless it is there already; the SHA-256 is the one its release page shows
published_package() {
  local name hash
  case $1 in
    deb) name=ckeri_0.14.1_amd64.deb hash=0b05a4a29b23a1e14624b6a5eb3cb68d0bed53f32a967102b6130c0398de201b ;;
    rpm) name=ckeri-0.14.1-1.x86_64.rpm hash=70ffca5aa8e50359ab8e44c3fb4d7d85330e2f7df8bc1b009a02b057a3797997 ;;
  esac
  nix-prefetch-url --type sha256 --print-path "$published/$name" "$hash" 2>"$scratch/$1.prefetch" | tail -n 1
}

# against_fresh SCRATCH FORMAT: what each upgrade case that has a folder there left is what a fresh install on the same system leaves; a case on Ubuntu, which
# its name says, is compared with the fresh install on Ubuntu. A missing or empty list is a failure.
against_fresh() {
  local scratch=$1 format=$2 stage fresh
  for stage in "$scratch/$format"-upgrade*; do
    fresh=$scratch/$format-fresh
    [[ $stage != *-ubuntu ]] || fresh=$fresh-ubuntu
    if [ -s "$stage/out/brought.tsv" ] && [ -s "$fresh/out/brought.tsv" ]; then
      comm -3 <(cut -f1-5 "$fresh/out/brought.tsv" | sort) <(cut -f1-5 "$stage/out/brought.tsv" | sort) >"$stage.lines"
      report "$stage.lines" "after the case ${stage##*/}, not what a fresh install leaves"
    else
      fail "no list of what ${stage##*/} or ${fresh##*/} leaves, so they were not compared"
    fi
  done
}

# container FORMAT CASE: a container for it, the package, the page and, for the cases after fresh, the earlier package inside, not yet started
container() {
  local format=$1 case_name=$2 image stage name
  case $format in
    deb) image=$debian_image ;;
    rpm) image=$fedora_image ;;
  esac
  [[ $case_name != *-ubuntu ]] || image=$ubuntu_image
  stage=$scratch/$format-$case_name
  name=ckeri-install-check-$format-$case_name-$$
  mkdir -p "$stage/work/pkg" "$stage/work/out" "$stage/work/earlier"
  cp "$package" "$stage/work/pkg/"
  [ -z "$earlier" ] || cp "$earlier" "$stage/work/earlier/"
  cp "$here/check-linux-install.sh" "$stage/work/check.sh"
  cp "$here/../check-ckeri-version.sh" "$stage/work/"
  cp "$here/../../docs/user/releases.md" "$stage/work/page.md"
  echo "$name" >>"$scratch/containers"
  docker create --name "$name" --network none "$image" bash /work/check.sh --inside "$format" "$case_name" "$version" "$commit" >/dev/null
}

# run_case FORMAT CASE: run a container already made, keep what it leaves in /work/out, and remove it
run_case() {
  local format=$1 case_name=$2 stage name
  stage=$scratch/$format-$case_name
  name=ckeri-install-check-$format-$case_name-$$
  echo "--- $format: $case_name"
  docker cp "$stage/work" "$name:/work"
  docker start --attach "$name" || fail "the case $case_name failed"
  docker cp "$name:/work/out" "$stage/out" >/dev/null
  docker rm -f "$name" >/dev/null
}

# prepare_nix FORMAT DIR: in DIR, a Nix store holding Nix and one store path the earlier package holds too: its paths, database and a cache
prepare_nix() {
  local dir=$2 shared nixpkg
  local -a closure
  shared=$(grep -m 1 -E '^/nix/store/[a-z0-9]{32}-zlib-[0-9.]+$' "$scratch/$1-list/out/earlier-paths" || true)
  if [ -z "$shared" ]; then
    fail "setup: no zlib store path in the earlier package to share with Nix"
    return 1
  fi
  mkdir -p "$dir/work"
  nixpkg=$(dirname "$(dirname "$(readlink -f "$(command -v nix-store)")")")
  nix-store --realise "$shared" >/dev/null 2>&1 || { fail "setup: $shared cannot be realised here" && return 1; }
  mapfile -t closure < <(nix-store -qR "$nixpkg" "$shared" | sort -u)
  nix-store --dump-db "${closure[@]}" >"$dir/work/nix.db"
  if ! nix --extra-experimental-features nix-command copy --to "file://$dir/work/cache?compression=none" "${closure[@]}" 2>"$dir/copy.log"; then
    fail "setup: the cache for Nix could not be written: $(tail -n 3 "$dir/copy.log" | tr '\n' ' ')"
    return 1
  fi
  echo "$shared" >"$dir/work/shared"
  echo "$nixpkg" >"$dir/work/nixpkg"
  tar -C / --hard-dereference -cf "$dir/nix.tar" "${closure[@]#/}"
}

# run_beside_nix FORMAT CASE DIR: the case in a container holding the Nix store prepared in DIR
run_beside_nix() {
  local format=$1 case_name=$2 dir=$3
  container "$format" "$case_name"
  cp -R "$dir/work/." "$scratch/$format-$case_name/work/"
  docker cp - "ckeri-install-check-$format-$case_name-$$:/" <"$dir/nix.tar"
  run_case "$format" "$case_name"
}

# earlier_package FORMAT STORE-PATH DIR: without an input directory, the check builds an upgrade fixture in DIR, containing one shared store path and its own
# command
earlier_package() {
  local format=$1 shared=$2 dir=$3 own=/nix/store/00000000000000000000000000000000-ckeri-0.0.0 root
  local -a options
  root=$dir/root
  mkdir -p "$root/nix/store" "$root/bin" "$root$own/bin"
  cp -R --preserve=mode "$shared" "$root/nix/store/"
  printf '#!/bin/sh\necho earlier\n' >"$root$own/bin/ckeri"
  ln -s "$own/bin/ckeri" "$root/bin/ckeri"
  chmod -R a+rwx "$root"
  case $format in
    deb) options=(--deb-no-default-config-files) ;;
    # folders of the system stay the system's: rpm would rewrite the mode and group of one that is there
    rpm) options=(--rpm-auto-add-directories --rpm-defattrdir 777 --rpm-auto-add-exclude-directories /bin
      --rpm-auto-add-exclude-directories /nix --rpm-auto-add-exclude-directories /nix/store) ;;
  esac
  nix shell --extra-experimental-features 'nix-command flakes' --inputs-from "$here/../../offchain" nixpkgs#fpm nixpkgs#rpm nixpkgs#binutils --command \
    fpm -s dir -t "$format" -n ckeri -v 0.0.0 -C "$root" --workdir "$dir" -p "$dir/" "${options[@]}" nix bin >"$dir/fpm.log" 2>&1
}

host() {
  local artifacts=$1 version=$2 commit=$3 given=${4:-} here format package earlier case_name shared dir brought
  local -a packages
  here=$(cd "$(dirname "$0")" && pwd)
  scratch=$(mktemp -d)
  # no set-group-ID bit is inherited by what is made under it
  chmod g-s "$scratch"
  : >"$scratch/containers"
  trap 'while read -r name; do docker rm -f "$name" >/dev/null 2>&1 || true; done <"$scratch/containers"; chmod -R u+w "$scratch"; rm -rf "$scratch"' EXIT
  for format in deb rpm; do
    where=$format
    mapfile -t packages < <(find "$artifacts" -maxdepth 1 -name "*.$format")
    if [ "${#packages[@]}" -ne 1 ]; then
      fail "expected one .$format in $artifacts, found ${#packages[@]}"
      continue
    fi
    package=${packages[0]}
    echo "--- $format: $(basename "$package")"
    earlier=
    container "$format" fresh
    run_case "$format" fresh
    brought=$scratch/$format-fresh/out/brought.tsv
    if [ ! -s "$brought" ] || [ ! -d "$scratch/$format-fresh/out/tree" ]; then
      fail "the container gave no list of what the package brought, so no other case was run"
      continue
    fi
    against_store "$brought" "$scratch/$format-fresh/out/tree"
    chmod -R u+w "$scratch/$format-fresh/out/tree"
    rm -rf "$scratch/$format-fresh/out/tree"

    dir=$given
    if [ -z "$dir" ]; then
      dir=$scratch/$format-earlier
      shared=$(cut -f1 "$brought" | grep -E -m 1 '^/opt/ckeri/[a-z0-9]{32}-zlib-[0-9.]+$' | sed 's|^/opt/ckeri|/nix/store|' || true)
      if [ -z "$shared" ] || ! earlier_package "$format" "$shared" "$dir"; then
        fail "setup: no earlier package could be made${shared:+: $(tail -n 3 "$dir/fpm.log" | tr '\n' ' ')}"
        continue
      fi
    fi
    earlier=$(find "$dir" -maxdepth 1 -name "*.$format" | head -n 1)
    if [ -z "$earlier" ]; then
      fail "setup: no .$format in $dir"
      continue
    fi
    echo "--- $format: upgrading from $(basename "$earlier")"
    for case_name in upgrade list; do
      container "$format" "$case_name"
      run_case "$format" "$case_name"
    done
    where=$format
    if prepare_nix "$format" "$scratch/$format-nix"; then
      run_beside_nix "$format" beside-nix "$scratch/$format-nix"
      run_beside_nix "$format" beside-nix-earlier "$scratch/$format-nix"
    fi
    where=$format

    echo "--- $format: upgrading from the published release"
    if earlier=$(published_package "$format") && [ -f "$earlier" ]; then
      container "$format" upgrade-published
      run_case "$format" upgrade-published
      if [ "$format" = deb ]; then
        container deb fresh-ubuntu
        run_case deb fresh-ubuntu
        container deb upgrade-published-ubuntu
        run_case deb upgrade-published-ubuntu
      fi
    else
      fail "setup: the published package could not be fetched: $(tail -n 3 "$scratch/$format.prefetch" | tr '\n' ' ')"
    fi
    where=$format

    against_fresh "$scratch" "$format"
    if [ "$failed" -eq 0 ]; then
      echo "install-check PASS [$format]: $(awk -F '\t' '$2 == "f"' "$brought" | wc -l) files and $(awk -F '\t' '$2 == "d"' "$brought" | wc -l) folders under /opt/ckeri, root's to write alone, as a fresh install and as an upgrade; Nix's store left as it was"
    fi
  done
  where=host
  if [ "$failed" -ne 0 ]; then
    echo "install-check: FAILED" >&2
    return 1
  fi
  echo "install-check: all checks passed"
}

usage="usage: check-linux-install.sh <artifact-dir> <expected-version> <expected-commit> [<earlier-dir>]"
if [ "${1:-}" = --inside ]; then
  inside "${2:?}" "${3:?}" "${4:?}" "${5:?}"
  exit "$failed"
fi
host "${1:?$usage}" "${2:?$usage}" "${3:?$usage}" "${4:-}"
