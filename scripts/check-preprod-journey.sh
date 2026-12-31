#!/usr/bin/env bash
# The page for a person with the released files and no Nix (docs/user/preprod-journey.md), judged against the RELEASE it names, never against a build of this
# tree: the site is built from main, and main is ahead of the release.
#
#   check-preprod-journey.sh [PAGE]
#
# Needs docker, curl, git and the usual text tools. The version is read from the page's one `version=X.Y.Z` line; the commit it must name is the tag's.
# Each rule has a name, and a failure says it:
#   release          the page names one release, once
#   package-digest   each package the page downloads has the digest the page compares it with; a package that does not is not run
#   program-version  the program inside each package says that release and the tag's commit
#   fence            every fenced block is shell (sh), which is read, or a kind named here as not shell (mermaid, text, json); no other block
#                    holds commands the rules below would not see
#   settings         the page sets where the program reads (CWT_KOIOS_URL, CWT_NETWORK_MAGIC) and writes singular.json; the commands are run with those
#   command          every ckeri command of the page, wherever it stands in its line, is a command of the released program
#   flag             every flag given to it is in that command's help
#   refusal          each command of a shell block, run with no chain, no key and no terminal, stops at the refusal expected of it
#   kli-digest       the wrapper the page fetches is the file of the tag, with the digest the page compares it with
#   passcode         no line, continued lines joined, gives a passcode or a passphrase a value
#   step             the shell blocks have a command for each step: create a wallet, print its address, register, fold, return, read the status,
#                    advance, deploy
#   wallet           the shell blocks create controller.vault and folder.vault, and every vault a command names
#   no-command       the page has a ckeri command at all
# After the page, the controls: copies of it that are each wrong in one way, each of which must be refused by its own rule and by no other.
#
# The reader of commands is not a shell. It finds `ckeri` written as a word: plain, quoted as a whole ("ckeri", 'ckeri') or at the end of a path. It does
# not see a command held in a quoted string (bash -c '…'), one reached through a variable, an alias or a function, or the word broken up by quotes.
#
# The packages are fetched from the release's download addresses (no API, so no request limit) and run in containers without a network.
set -uo pipefail

# the images of scripts/release/check-linux-install.sh: ubuntu:24.04 and fedora:latest, by digest
ubuntu_image=ubuntu@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
fedora_image=fedora@sha256:a7d72ba2745b100a3351087472e5ee7b2450af7cf331e7673007e3817612839c

export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
page=$(readlink -f "${1:-$root/docs/user/preprod-journey.md}")
work=$(mktemp -d)
cache=${JOURNEY_CACHE:-$work/cache}
mkdir -p "$cache"
containers=()
# a container is removed by the one name this run gave it
# shellcheck disable=SC2329 # run by the trap
cleanup() {
  local name
  for name in ${containers[@]+"${containers[@]}"}; do docker rm -f "$name" >/dev/null 2>&1; done
  rm -rf "$work"
}
trap cleanup EXIT

failures="$work/failures"
fail() { # fail RULE MESSAGE
  echo "FAIL [$1] $2"
  echo "$1" >>"$failures"
}

# ── reading the page ──────────────────────────────────────────────────

# a line continued with a backslash joined to the next
joined_lines() {
  awk '/\\$/ { sub(/\\$/, ""); joined = joined $0; next } { print joined $0; joined = "" } END { if (joined != "") print joined }' "$@"
}

# the lines of the shell blocks
shell_lines() {
  awk '/^```sh$/ { inside = 1; next } /^```$/ { inside = 0 } inside' "$1" | joined_lines
}

# the shell lines that are commands, not the text a heredoc writes
command_lines() {
  shell_lines "$1" | awk 'skip { if ($0 == "END") skip = 0; next } { print } /<<.END.$/ { skip = 1 }'
}

# every fenced block of the page that is neither shell nor of a kind named as not shell, and a block left open
other_fences() {
  awk '
    !inside && /^[ \t]*(```|~~~)/ { inside = 1; opened = NR
      if ($0 != "```sh" && $0 != "```mermaid" && $0 != "```text" && $0 != "```json") print NR ":" $0
      next }
    inside && /^[ \t]*(```|~~~)[ \t]*$/ { inside = 0 }
    END { if (inside) print opened ": the block is not closed" }' "$1"
}

# one `ckeri …` command per line: from the shell blocks ("run", with the whole line it stands in, variable settings and all) and from the code spans of
# the prose and tables ("named"). `ckeri` counts anywhere in a command line, also behind a path
# shellcheck disable=SC2016 # the backticks are the page's
ckeri_commands() {
  command_lines "$1" | sed -E -e "s/(^|[ \t(=])([\"'])ckeri\2([ \t]|$)/\1ckeri\3/g" -e 's/(&&|\|\||;|\|)/\n/g' |
    awk 'match($0, /(^|[ \t(=`])ckeri([ \t]|$)|\/ckeri"?[ \t]/) {
      rest = substr($0, RSTART); sub(/^[^c]*ckeri"?/, "ckeri", rest)
      if (match($0, /(^|[ \t(=`])ckeri([ \t]|$)/) == 0) { rest = substr($0, index($0, "/ckeri") + 1); sub(/^ckeri"?/, "ckeri", rest) }
      line = $0; sub(/^[ \t]+/, "", line)
      print "run\t" rest "\t" line }'
  awk '/^```/ { inside = !inside; next } !inside' "$1" | grep -oE '`ckeri [^`]*`' | tr -d '`' | sed 's/^/named\t/'
}

# the command words of one ckeri command: what stands between `ckeri` and the first flag or value
command_path() {
  local word path=()
  set -f
  for word in ${1#ckeri}; do
    [[ $word =~ ^[a-z][a-z-]*$ ]] || break
    path+=("$word")
  done
  set +f
  echo "${path[*]-}"
}

# the block of shell that holds a line matching PATTERN: the first one
block_with() { # block_with PAGE PATTERN
  awk -v pattern="$2" '
    /^```sh$/ { inside = 1; block = ""; hit = 0; next }
    /^```$/ && inside { inside = 0; if (hit) { printf "%s", block; exit } next }
    inside { block = block $0 "\n"; if ($0 ~ pattern) hit = 1 }' "$1"
}

# ── the release ───────────────────────────────────────────────────────

tag_commit() { # tag_commit VERSION
  if ! git -C "$root" rev-parse -q --verify "refs/tags/v$1^{commit}" >/dev/null; then
    local depth=()
    [[ $(git -C "$root" rev-parse --is-shallow-repository) == false ]] || depth=(--depth=1)
    git -C "$root" fetch -q --no-tags ${depth[@]+"${depth[@]}"} origin "refs/tags/v$1:refs/tags/v$1" >&2 || return 1
  fi
  git -C "$root" rev-parse "refs/tags/v$1^{commit}"
}

fetch() { # fetch URL: the file's path, fetched once
  local file="$cache/${1//[^A-Za-z0-9._-]/_}"
  if [[ ! -f $file ]]; then curl -fsSL --retry 3 -o "$file.part" "$1" && mv "$file.part" "$file" || return 1; fi
  echo "$file"
}

# the URL of the page's curl line for a file, and the digest its comparison line gives it, with the version put in
page_url() { # page_url PAGE VERSION NAME-PATTERN
  command_lines "$1" | grep -E '^curl ' | grep -oE '"https://[^"]+"' | tr -d '"' | sed -E "s/\\\$\\{version\\}|\\\$version/$2/g" | grep -E "/$3\$" | head -n 1
}
page_digest() { # page_digest PAGE VERSION FILE-NAME
  command_lines "$1" | sed -E "s/\\\$\\{version\\}|\\\$version/$2/g" | sed -nE "s/^echo \"([0-9a-f]{64})  ${3//./\\.}\" \\| sha256sum --check\$/\\1/p" | head -n 1
}

# ── the program, in containers ────────────────────────────────────────

new_container() { # new_container KIND IMAGE
  local name="preprod-journey-$$-$1"
  docker run -d --rm --name "$name" --network none "$2" sleep 3600 >/dev/null || return 1
  echo "$name"
}

# install PACKAGE-FILE: a container holding the package installed, as the page installs it; its name is left in $installed
declare -A installed_in=()
install_package() {
  local file=$1 kind name
  installed=${installed_in[$file]-}
  [[ -z $installed ]] || return 0
  case $file in
    *.deb) kind=deb; name=$(new_container $kind $ubuntu_image) || return 1; containers+=("$name") ;;
    *.rpm) kind=rpm; name=$(new_container $kind $fedora_image) || return 1; containers+=("$name") ;;
    *.AppImage) kind=appimage; name=$(new_container $kind $ubuntu_image) || return 1; containers+=("$name") ;;
  esac
  docker cp -q "$file" "$name:/package" || return 1
  case $kind in
    deb) docker exec "$name" dpkg -i /package >/dev/null || return 1 ;;
    rpm) docker exec "$name" rpm -U --nosignature /package || return 1 ;;
    # no FUSE and no user namespaces in a container: the image is unpacked and its closure put where its links lead
    appimage) docker exec -w / "$name" bash -c 'chmod +x /package && /package --appimage-extract >/dev/null && cp -a squashfs-root/nix /nix && ln -s "$(readlink squashfs-root/entrypoint)" /usr/bin/ckeri' || return 1 ;;
  esac
  installed_in[$file]=$name
  installed=$name
}

# ── the rules ─────────────────────────────────────────────────────────

# the refusal each command of the page stops at with no chain, no key and no terminal: the program has read every flag by then
declare -A expected_refusal=(
  ["wallet create"]='cannot read a passphrase from the terminal'
  ["wallet address"]='cannot read the vault file'
  ["registry register"]='cannot read the vault file'
  ["registry fold"]='cannot read the vault file'
  ["registry return"]='cannot read the vault file'
  ["registry advance"]='cannot read the vault file'
  ["registry deploy"]='cannot read the vault file'
  ["status"]='could not be read from the provider'
)

check_page() { # check_page PAGE: the failures of one page, rule names left in $failures
  local page=$1 version commit versions
  : >"$failures"

  versions=$(command_lines "$page" | grep -E '^version=' || true)
  if [[ ! $versions =~ ^version=([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    fail release "the page needs exactly one line version=X.Y.Z, and has: ${versions:-none}"
    return
  fi
  version=${BASH_REMATCH[1]}
  commit=$(tag_commit "$version") || { fail release "there is no tag v$version"; return; }

  # the three packages
  local pattern name url digest file got out program=''
  for pattern in "ckeri_${version}_amd64\.deb" "ckeri-${version}-1\.x86_64\.rpm" "ckeri-${version}-x86_64\.AppImage"; do
    name=${pattern//\\/}
    url=$(page_url "$page" "$version" "$pattern")
    digest=$(page_digest "$page" "$version" "$name")
    if [[ -z $url || -z $digest ]]; then fail package-digest "the page does not download $name and compare it with a digest"; continue; fi
    file=$(fetch "$url") || { fail package-digest "$url cannot be fetched"; continue; }
    got=$(sha256sum "$file" | cut -d' ' -f1)
    if [[ $got != "$digest" ]]; then fail package-digest "$name has sha256 $got, the page says $digest"; continue; fi
    echo "ok   $name has the digest of the page"
    install_package "$file" || { fail program-version "$name cannot be installed"; continue; }
    out=$(docker exec "$installed" ckeri --version 2>&1 | head -n 1)
    if [[ $out != "ckeri $version (commit $commit)" ]]; then fail program-version "$name says: $out"; continue; fi
    echo "ok   $name holds ckeri $version, commit $commit"
    [[ $name != *.deb ]] || program=$installed
  done

  # the blocks that are not read
  local others
  others=$(other_fences "$page")
  [[ -z $others ]] || fail fence "a block that is not shell and not named as such: $(tr '\n' ' ' <<<"$others")"

  # where the program reads and which registry
  local exports files settings_ok=1
  exports=$(block_with "$page" '^export CWT_')
  files=$(block_with "$page" 'singular.json <<')
  if [[ $exports != *'export CWT_KOIOS_URL='* || $exports != *'export CWT_NETWORK_MAGIC='* || $files != *singular.json* ]]; then
    fail settings "the page does not set CWT_KOIOS_URL and CWT_NETWORK_MAGIC and write singular.json"
    settings_ok=0
  elif [[ -n $program ]]; then
    printf 'rm -rf /journey && mkdir -p /journey && cd /journey\nexport HOME=/journey/home\n%s\n%s\n' "$exports" "$files" |
      docker exec -i "$program" bash -eu 2>&1 || { fail settings "the page's settings blocks do not run"; settings_ok=0; }
  fi

  # the commands
  local kind command line path help flag count=0 ran=0 seen=$'\n' vault created=$'\n' named=$'\n'
  while IFS=$'\t' read -r kind command line; do
    [[ -n $kind ]] || continue
    count=$((count + 1))
    path=$(command_path "$command")
    # the steps are read from the page, whether or not a program could be installed
    [[ $kind != run ]] || seen+="$path"$'\n'
    if [[ $kind == run ]]; then
      vault=$(grep -oE -- '--(out|signing-key-vault)(=|[[:space:]]+)[^[:space:]]+' <<<"$command" | sed -E 's/^--[a-z-]+(=|[[:space:]]+)//' | tr -d "\"'")
      if [[ -n $vault && $path == 'wallet create' ]]; then created+="$vault"$'\n'; elif [[ -n $vault && $command == *--signing-key-vault* ]]; then named+="$vault"$'\n'; fi
    fi
    [[ -n $program ]] || continue
    # shellcheck disable=SC2086 # the command words are separate arguments
    help=$(docker exec "$program" ckeri $path --help 2>&1)
    if ! grep -qE "^Usage: ckeri${path:+ $path}( \[|[[:space:]]|$)" <<<"$help"; then
      fail command "ckeri $path is not a command of the released program: $command"
      continue
    fi
    local unknown=0
    for flag in $(grep -oE '(^|[[:space:]])--[a-z][a-z0-9-]*' <<<"$command" | tr -d ' \t'); do
      if ! grep -qE "(^|[^A-Za-z0-9-])$flag([^A-Za-z0-9-]|$)" <<<"$help"; then
        fail flag "$flag is not in the help of ckeri $path: $command"
        unknown=1
      fi
    done
    [[ $unknown == 0 && $kind == run && $path != '' && $settings_ok == 1 ]] || continue
    if [[ -z ${expected_refusal[$path]-} ]]; then fail refusal "no refusal is expected of ckeri $path: give this check one"; continue; fi
    ran=$((ran + 1))
    out=$(printf 'cd /journey\nexport HOME=/journey/home version=%q aid=E%s request=%s#0\n%s\n%s\n' "$version" "$(printf 'A%.0s' {1..43})" "$(printf '0%.0s' {1..64})" "$exports" "$line" |
      docker exec -i "$program" timeout 60 setsid -w bash -u 2>&1)
    grep -qF -- "${expected_refusal[$path]}" <<<"$out" || fail refusal "expected '${expected_refusal[$path]}' from: $command; got: $(tail -n 3 <<<"$out" | tr '\n' ' ')"
  done < <(ckeri_commands "$page")
  if [[ $count == 0 ]]; then
    fail no-command "no ckeri command was found on the page"
  else
    local step
    for step in "wallet create" "wallet address" "registry register" "registry fold" "registry return" "status" "registry advance" "registry deploy"; do
      [[ $seen == *$'\n'"$step"$'\n'* ]] || fail step "no shell block has a command for this step: ckeri $step"
    done
    while read -r vault; do
      [[ $created == *$'\n'"$vault"$'\n'* ]] || fail wallet "no shell block creates $vault"
    done < <({ printf 'controller.vault\nfolder.vault\n'; grep . <<<"$named"; } | sort -u)
  fi
  echo "ckeri commands of the page: $count found, $ran run to their refusal"

  # the wrapper
  url=$(page_url "$page" "$version" 'kli\.py')
  digest=$(page_digest "$page" "$version" kli.py)
  if [[ -z $url || -z $digest ]]; then
    fail kli-digest "the page does not fetch kli.py and compare it with a digest"
  elif [[ $url != *"/v$version/offchain/demo/kli.py" ]]; then
    fail kli-digest "the page fetches $url, not the file of tag v$version"
  elif ! file=$(fetch "$url"); then
    fail kli-digest "$url cannot be fetched"
  else
    got=$(sha256sum "$file" | cut -d' ' -f1)
    out=$(git -C "$root" show "v$version:offchain/demo/kli.py" | sha256sum | cut -d' ' -f1)
    if [[ $got != "$digest" || $out != "$digest" ]]; then
      fail kli-digest "the page says $digest; fetched $got; tag v$version holds $out"
    else
      echo "ok   kli.py is the file of tag v$version, with the digest of the page"
    fi
  fi

  # no passcode in a command line
  local lines
  lines=$(joined_lines "$page" | grep -E -- '--(passcode|passphrase)(=|[[:space:]]+)[^[:space:]`]|^[[:space:]]*kli .*[[:space:]]-p[[:space:]]' || true)
  [[ -z $lines ]] || fail passcode "a passcode or passphrase is given a value: $lines"
}

# ── the page, then the controls ───────────────────────────────────────

status=0
echo "== $page"
check_page "$page"
if [[ -s $failures ]]; then
  echo "check-preprod-journey: the page fails $(wc -l <"$failures") time(s)"
  exit 1
fi

# control NAME RULE SED-OR-TEXT: a copy of the page wrong in one way is refused by RULE alone
control() {
  local name=$1 rule=$2 copy rules
  shift 2
  copy=$(mktemp "$work/control-XXXXXX.md")
  cp "$page" "$copy"
  "$@" "$copy"
  if cmp -s "$page" "$copy"; then echo "CONTROL FAIL $name: the copy was not changed"; status=1; return; fi
  echo "== control: $name"
  check_page "$copy" >"$work/control.log"
  rules=$(sort -u "$failures" | tr '\n' ' ')
  if [[ $rules == "$rule " ]]; then
    echo "ok   refused by [$rule] alone: $(grep -m1 -F "FAIL [$rule]" "$work/control.log")"
  else
    echo "CONTROL FAIL $name: expected the failures of [$rule] alone, got: ${rules:-none}"
    sed 's/^/     /' "$work/control.log"
    status=1
  fi
}
# shellcheck disable=SC2016,SC2329 # run by control; the backticks are the page's
append_block() { printf '\n```sh\n%s\n```\n' "$1" >>"$2"; }
# shellcheck disable=SC2016,SC2329 # run by control; the backticks are the page's
append_fence() { printf '\n```%s\n%s\n```\n' "$1" "$2" >>"$3"; }
# shellcheck disable=SC2329 # run by control
edit() { sed -i -E "$1" "$2"; }

control "a command the release lacks" command append_block 'ckeri registry use --state-token aa.bb'
control "a flag the release lacks" flag edit 's/^(ckeri registry register .*)$/\1 --book-again yes/'
# shellcheck disable=SC2016 # the variables are the page's
control "a command the program cannot read as written" refusal edit 's/^(ckeri registry register .*) --kli-export "\$aid-kel\.cesr"/\1/'
control "a wrong package digest" package-digest edit '/amd64\.deb" \| sha256sum/ s/echo "[0-9a-f]{8}/echo "00000000/'
control "a wrong digest of the wrapper" kli-digest edit '/kli\.py" \| sha256sum/ s/echo "[0-9a-f]{8}/echo "00000000/'
control "a passcode on a command line" passcode append_block 'kli incept --name alice --alias alice --passcode 0123456789abcdefghijk'
control "a command in a block of another kind" fence append_fence bash 'ckeri registry use --state-token aa.bb'
control "a command behind a variable setting" command append_block 'SINGULAR_CONFIG=singular.json ckeri registry use --state-token aa.bb'
control "a page without its advance" step edit '/^ckeri registry advance /d'
control "a passcode flag split over two lines" passcode append_block $'kli incept --name alice --alias alice --pass\\\ncode 0123456789abcdefghijk'
control "a page that does not say where to read" settings edit '/CWT_KOIOS_URL=|^koios-url: /d'
control "a page without the folder's wallet" wallet edit '/^ckeri wallet create --out folder\.vault/d'
control "a vault no block creates" wallet append_block 'ckeri wallet address --signing-key-vault third.vault --network-magic 1'
control "a command with its name in quotes" command append_block '"ckeri" registry use --state-token aa.bb'
# shellcheck disable=SC2016 # the backticks are the page's
control "no command at all" no-command edit '/^ckeri /d; s/`ckeri [^`]*`/`the program`/g'

if [[ $status == 0 ]]; then echo "check-preprod-journey: the page passes, and each wrong copy is refused by its own rule"; fi
exit $status
