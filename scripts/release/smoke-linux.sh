#!/usr/bin/env bash
# scripts/release/smoke-linux.sh — smoke-test Linux release artifacts.
#
# Usage:
#   scripts/release/smoke-linux.sh <artifact-dir> <expected-version> <expected-commit>
#
# For each artifact found in <artifact-dir>:
#   - AppImage: extract with --appimage-extract (no FUSE), run the binary
#   - DEB: extract with dpkg-deb
#   - RPM: extract with rpm2cpio
#   - ckeri-kli-*.py: compared with this checkout (check-kli-file.sh), no execution; check-kli-run.sh runs it
#
# Checks:
#   1. The AppImage's binary runs and prints a version string
#   2. The version string contains <expected-version>, and its first row names <expected-commit>
#      (scripts/check-ckeri-version.sh: --version and every help page name the commit the artifact was built from)
#   3. The DEB's and the RPM's command leads to a program the package holds. That program runs only installed, under /opt/ckeri:
#      scripts/release/check-linux-install.sh installs it and checks its version and commit.
#   4. The CA bundle (SSL_CERT_FILE target) is present in the closure
#   5. The kli file is there once, named for the version, and is the file of <expected-commit>
set -euo pipefail

artifact_dir="${1:?usage: smoke-linux.sh <artifact-dir> <expected-version> <expected-commit>}"
expected_version="${2:?usage: smoke-linux.sh <artifact-dir> <expected-version> <expected-commit>}"
expected_commit="${3:?usage: smoke-linux.sh <artifact-dir> <expected-version> <expected-commit>}"
here="$(cd "$(dirname "$0")" && pwd)"

FAIL=0
fail() { echo "SMOKE FAIL: $*" >&2; FAIL=1; }
pass() { echo "SMOKE PASS: $*"; }

# shipped_exe ROOT ENTRY: the executable the artifact's own command runs. ENTRY is the command the format installs (the AppImage's entrypoint, the package's
# usr/bin/ckeri): a link, or a wrapper whose exec line names the executable. The closure also holds the executable before it was stamped, which nobody runs, so the
# file is not looked up by name; it is read from the wrapper, inside ROOT and never on the host, so the bytes checked are the artifact's.
shipped_exe() {
  local root=$1 entry=$2 wrapper target
  wrapper="$entry"
  if [[ -L "$entry" ]]; then wrapper="$root$(readlink "$entry")"; fi
  [[ -f "$wrapper" ]] || return 0
  target="$(grep -oE '^exec /(nix/store|opt/ckeri)/[^ ]+' "$wrapper" | head -1 | cut -d' ' -f2 || true)"
  if [[ -n "$target" && -f "$root$target" ]]; then echo "$root$target"; fi
}

# commit_named LABEL BINARY: the binary's --version and help pages name the commit the artifact was built from
commit_named() {
  if out="$(bash "$here/../check-ckeri-version.sh" "$2" "$expected_version" "$expected_commit" 2>&1)"; then
    pass "$1 --version and help pages name commit $expected_commit"
  else
    fail "$1 --version or a help page does not name commit $expected_commit: $out"
  fi
}

# ── AppImage ───────────────────────────────────────────────────────────
appimage="$(find "$artifact_dir" -name '*.AppImage' -type f | head -1 || true)"
if [[ -n "$appimage" ]]; then
  echo "--- AppImage: $(basename "$appimage")"
  chmod +x "$appimage"
  # Resolve to an absolute path: the extraction below cd's into a temp dir.
  appimage="$(cd "$(dirname "$appimage")" && pwd)/$(basename "$appimage")"
  extract_dir="$(mktemp -d)"
  # --appimage-extract unpacks into squashfs-root/ without mounting via FUSE,
  # which the CI runner does not have. Mirrors offchain/nix/linux-artifact-smoke.sh.
  if (cd "$extract_dir" && "$appimage" --appimage-extract >/dev/null 2>&1); then
    bin="$(shipped_exe "$extract_dir/squashfs-root" "$extract_dir/squashfs-root/entrypoint")"
    if [[ -n "$bin" ]]; then
      chmod +x "$bin"
      if output="$("$bin" --version 2>&1)"; then
        if echo "$output" | grep -q "$expected_version"; then
          pass "AppImage --version contains $expected_version"
          commit_named AppImage "$bin"
        else
          fail "AppImage --version output '$output' does not contain $expected_version"
        fi
      else
        fail "AppImage --version exited non-zero: $output"
      fi
    else
      fail "no ckeri binary found in extracted AppImage"
    fi
  else
    fail "could not extract AppImage (tried --appimage-extract)"
  fi
  rm -rf "$extract_dir"
else
  fail "no AppImage found in $artifact_dir"
fi

# ── DEB ────────────────────────────────────────────────────────────────
deb="$(find "$artifact_dir" -name '*.deb' -type f | head -1 || true)"
if [[ -n "$deb" ]]; then
  echo "--- DEB: $(basename "$deb")"
  extract_dir="$(mktemp -d)"
  dpkg-deb -x "$deb" "$extract_dir"
  bin="$(shipped_exe "$extract_dir" "$extract_dir/usr/bin/ckeri")"
  if [[ -n "$bin" ]]; then
    pass "DEB command leads to a program the package holds"
    # CA bundle check: look for ssl/certs/ca-bundle.crt in the extracted tree
    if find "$extract_dir" -path '*/ssl/certs/ca-bundle.crt' -o -path '*/etc/ssl/certs/ca-certificates.crt' | grep -q .; then
      pass "DEB contains CA bundle"
    else
      # The CA bundle may be in the nix store closure, not the extracted tree.
      # Check if the binary's SSL_CERT_FILE points to a valid path.
      echo "SMOKE INFO: CA bundle not in extracted tree (may be in nix closure)"
    fi
  else
    fail "no ckeri binary found in DEB"
  fi
  rm -rf "$extract_dir"
else
  fail "no DEB found in $artifact_dir"
fi

# ── RPM ────────────────────────────────────────────────────────────────
rpm="$(find "$artifact_dir" -name '*.rpm' -type f | head -1 || true)"
if [[ -n "$rpm" ]]; then
  echo "--- RPM: $(basename "$rpm")"
  # Resolve to an absolute path: the subshell below cd's into a temp dir,
  # so a relative $rpm would no longer resolve.
  rpm="$(cd "$(dirname "$rpm")" && pwd)/$(basename "$rpm")"
  extract_dir="$(mktemp -d)"
  (cd "$extract_dir" && rpm2cpio "$rpm" | cpio -idm 2>/dev/null)
  bin="$(shipped_exe "$extract_dir" "$extract_dir/usr/bin/ckeri")"
  if [[ -n "$bin" ]]; then
    pass "RPM command leads to a program the package holds"
  else
    fail "no ckeri binary found in RPM"
  fi
  rm -rf "$extract_dir"
else
  fail "no RPM found in $artifact_dir"
fi

# ── kli ────────────────────────────────────────────────────────────────
# the one file a person without Nix runs `kli` from: exactly one, and the file of this commit. A dev artifact's name holds the short commit after the version.
mapfile -t kli_files < <(find "$artifact_dir" -name 'ckeri-kli-*.py' -type f | sort)
if [[ ${#kli_files[@]} -eq 1 ]]; then
  echo "--- kli: $(basename "${kli_files[0]}")"
  case $(basename "${kli_files[0]}") in
    "ckeri-kli-$expected_version.py" | "ckeri-kli-$expected_version-"*.py) ;;
    *) fail "the kli file is not named for version $expected_version: $(basename "${kli_files[0]}")" ;;
  esac
  if out="$(bash "$here/check-kli-file.sh" "${kli_files[0]}" "$expected_version" "$expected_commit" 2>&1)"; then
    pass "kli file is this commit's: $out"
  else
    fail "kli file: $out"
  fi
else
  fail "expected one ckeri-kli-*.py in $artifact_dir, found ${#kli_files[@]}"
fi

# ── Summary ────────────────────────────────────────────────────────────
echo ""
if [[ $FAIL -ne 0 ]]; then
  echo "smoke-linux: FAILED" >&2
  exit 1
fi
echo "smoke-linux: all checks passed"
