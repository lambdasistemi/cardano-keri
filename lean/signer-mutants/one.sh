#!/usr/bin/env bash
# usage: one.sh ID < edits   (blocks of three lines: file, old, new)
# MODE=semantic (default): the *_iff proofs are replaced by sorry first (the edit is made to the Prop and its mirror together);
#   phase B keeps every other proof and builds Protection; phase A also replaces the *_protection proofs and builds Controls, Burn and GuardControls.
# MODE=mirror: nothing is replaced; builds Protection, then Controls and Burn.
set -u
ID=$1
: "${MUT:?the work directory}"
W=$MUT/lean
P=$MUT/pristine
LOG=$MUT/log
mkdir -p $LOG
restore() { rm -rf $W/CardanoKeri/Signer && cp -r $P/Signer $W/CardanoKeri/Signer; }
restore
applied=0
while IFS= read -r file && IFS= read -r old && IFS= read -r new; do
  OLD="$old" NEW="$new" perl -0pi -e 'BEGIN{$o=$ENV{OLD};$n=$ENV{NEW}; $o=~s/¶/\n/g; $n=~s/¶/\n/g} $c=s/\Q$o\E/$n/; if($c!=1){print STDERR "APPLY-FAIL count=$c\n"; exit 3}' $W/CardanoKeri/Signer/$file || { echo "$ID NOT-APPLIED $file"; restore; exit 3; }
  applied=$((applied+1))
done
MODE=${MODE:-semantic}
if [ -n "${DRY:-}" ]; then echo "$ID applies edits=$applied"; restore; exit 0; fi
rm -f $LOG/$ID.*.log
start=$(date +%s)
code=0
build() { local tag=$1; shift; rm -rf $MUT/src_$tag; cp -r $W/CardanoKeri/Signer $MUT/src_$tag
  (cd $W && timeout 6000 ${HEAVY_LOCK:+flock $HEAVY_LOCK} nix shell --no-write-lock-file .#lean --command lake build "$@" > $LOG/$ID.$tag.log 2>&1) || code=1; }
if [ "$MODE" = mirror ]; then
  build M CardanoKeri.Signer.Protection
  [ $code -eq 0 ] && build N CardanoKeri.Signer.Controls CardanoKeri.Signer.Burn
else
  for f in $W/CardanoKeri/Signer/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff'; done
  build B CardanoKeri.Signer.Protection
  for f in $W/CardanoKeri/Signer/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff|\w+_protection'; done
  build A CardanoKeri.Signer.Controls CardanoKeri.Signer.Burn CardanoKeri.Signer.GuardControls
fi
secs=$(( $(date +%s) - start ))
if [ $code -eq 0 ]; then echo "$ID SURVIVED edits=$applied secs=$secs"; else
  decls=""
  for lg in $LOG/$ID.*.log; do tag=$(basename $lg .log); tag=${tag##*.}
    d=$(grep -E "^error: CardanoKeri/Signer/[A-Za-z]+\.lean:[0-9]+" $lg | sed -E 's/^error: CardanoKeri\/Signer\/([A-Za-z]+)\.lean:([0-9]+):.*/\1 \2/' | sort -u | while read f l; do awk -v L=$l 'NR<=L && /^(theorem|private theorem|def|abbrev|lemma) /{n=($1=="private")?$3:$2} NR==L{print n; exit}' $MUT/src_$tag/$f.lean | sed "s/^/$f./"; done | sort -u | head -12 | tr '\n' ' ')
    decls="$decls $d"
  done
  syn=$(cat $LOG/$ID.*.log | grep -cE "unexpected token|nknown (identifier|constant)")
  echo "$ID KILLED edits=$applied secs=$secs syntaxerrors=$syn by: $decls"
fi
restore
