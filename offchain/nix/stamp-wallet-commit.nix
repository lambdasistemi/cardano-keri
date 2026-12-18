# The commit of the wallet library an executable embeds, written into a copy of
# the built executable.
#
# The Haskell build never knows the commit: committing would rebuild the whole
# package. The wallet library carries a fixed-width slot
# (Cardano.Wallet.Tools.Wallet.Identity.commitSlot) and this overwrites the
# slot's payload, so the cached build stays untouched, the result is the same
# executable byte for byte apart from the stamp, and `<program> --version` names
# the library's release and the commit it is pinned at.
{ pkgs }:
{ exe, program,
# the commit of cardano-wallet-tools the project pins
walletCommit, }:
pkgs.runCommand "${program}-stamped" {
  nativeBuildInputs = [ pkgs.coreutils pkgs.perl ];
  inherit walletCommit;
  passthru.unstamped = exe;
  meta.mainProgram = program;
} ''
  mkdir -p "$out/bin"
  cp ${exe}/bin/${program} "$out/bin/${program}"
  chmod u+w "$out/bin/${program}"
  perl -0777 -i -pe '
    BEGIN {
      $commit = $ENV{walletCommit};
      die "stamp: the wallet commit must be 1 to 64 characters without # or NUL\n"
        if length($commit) < 1 or length($commit) > 64 or $commit =~ /[#\0]/;
      $payload = $commit . ("#" x (64 - length($commit)));
    }
    $count += s/(CWT-COMMIT-SLOT-V1:)unknown#{57}/$1$payload/g;
    END { die "stamp: expected one wallet commit slot, found $count\n" unless $count == 1 }
  ' "$out/bin/${program}"
  # the stamp changes bytes, never the size
  [ "$(stat -c %s "$out/bin/${program}")" = "$(stat -c %s ${exe}/bin/${program})" ]
''
