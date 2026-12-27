#!/usr/bin/env bash
# usage: one.sh ID < edits   (blocks of three lines: file, old, new)
#
# Applies the edits to a scratch copy of lean/CardanoKeri/Signer, builds, and prints one line:
#   ID SURVIVED edits=N secs=S
#   ID KILLED edits=N secs=S control: <declaration> evidence: <declaration>[<kind>,<role>,<stage>.<round>] ...
#   ID NOT-KILLED edits=N secs=S control: <declaration> evidence: ...
#   ID FAILS edits=N secs=S evidence: ...
# and exits 0. A row that could not be done prints one of these and exits non-zero:
#   ID NOT-APPLIED <why>   an edit was not made: the text does not occur exactly once, the source is missing or empty,
#                          the three lines of an edit are incomplete, or there is no edit at all (exit 3)
#   ID NOT-RUN <why>       the build never gave a result: the sources could not be restored, a helper of the harness
#                          failed, nix or lake did not start, the build stopped without a diagnostic of Lean, or it
#                          ran out of time (exit 4)
#
# CONTROL names the declaration that must fail (File.declaration), and only its evaluation to false is a kill. A build in which
# something else fails and the control does not is NOT-KILLED: some declarations fail in this harness whatever is
# edited, so a failure by itself is evidence of nothing. With no CONTROL the word is FAILS, which is no verdict.
#
# MODE=semantic (default): the *_iff proofs are replaced by sorry first (the edit is made to a
#   statement and its Bool mirror together); stage B builds Protection, stage A also replaces the
#   *_protection proofs and builds Controls, Burn, GuardControls and PaymentControls and Composition.
# MODE=mirror: nothing is replaced; stage M builds Protection, stage N builds Controls, Burn,
#   GuardControls, PaymentControls and Composition (an edit to a Bool mirror alone: its *_iff theorem is the kill).
#
# Isolation. A failing declaration stops the modules that import its module, and a helper whose
# proof breaks says nothing about the declarations that use it. So after a failed build every
# failing declaration is recorded, its proof replaced by sorry, and the stage is built again, up
# to ROUNDS times, until it builds. Each failing declaration is recorded with
#   kind: evaluation-false (`decide` proved the proposition false: a concrete transaction or
#         observation is judged the other way) or proof-break (any other error: the proof no longer
#         goes through, which says nothing of the statement). Where `signer_decide` stalls, its
#         message is that of its rewriting step and not a judgment: the proof is replaced by `decide`
#         alone and the next round records what `decide` says,
#   role: states (the declaration is, or its statement mentions, a declaration the edit lies in),
#         else helper (its name occurs in another declaration of the library) or leaf (it does not),
#   stage.round: where it failed (round 0 is the unisolated build).
# A guard is killed independently when a leaf fails by evaluation-false, or when a *_iff theorem
# fails (an edit to a Bool mirror alone makes its mirror theorem false).
set -u
ID=$1
: "${MUT:?the work directory: lean/ (a copy of the project), pristine/Signer (a copy of lean/CardanoKeri/Signer), log/; one.sh and sorry_iff.pl beside it}"
W=$MUT/lean
P=$MUT/pristine
LOG=$MUT/log
ROUNDS=${ROUNDS:-8}
mkdir -p $LOG
SIG=$W/CardanoKeri/Signer
# the pristine sources are there and none is empty, and the copy to be edited is replaced by them
restore() { [ -n "$(ls $P/Signer/*.lean 2>/dev/null)" ] && [ -z "$(find $P/Signer -name '*.lean' -empty)" ] && rm -rf $SIG && cp -r $P/Signer $SIG; }
notapplied() { echo "$ID NOT-APPLIED $*"; restore; exit 3; }
notrun() { echo "$ID NOT-RUN $*"; restore; exit 4; }
restore || notrun "the sources could not be restored from $P/Signer"
applied=0
EDITED=""
# The declaration an edit lies in: the line of the text, then the enclosing declaration.
edit_decl() { local ln; ln=$(OLD="$2" perl -0ne 'BEGIN{$o=$ENV{OLD}; $o=~s/¶/\n/g} if(($i=index($_,$o))>=0){ print((substr($_,0,$i)=~tr/\n//)+1) }' "$SIG/$1") || return 1; [ -z "$ln" ] || awk -v L=$ln 'NR<=L && /^(theorem|private theorem|def|abbrev|lemma) /{n=($1=="private")?$3:$2} NR==L{print n; exit}' "$SIG/$1"; }
# Replace the one occurrence of a text in a file; anything else is a failure.
apply() { OLD="$2" NEW="$3" perl -e '
  my $f = $ARGV[0]; open(my $h, "<", $f) or die "$f: $!\n"; local $/; my $s = <$h>; close $h;
  my ($o, $n) = @ENV{"OLD", "NEW"}; s/¶/\n/g for $o, $n;
  my $c = () = $s =~ /\Q$o\E/g; if ($c != 1) { print STDERR "APPLY-FAIL count=$c\n"; exit 3 }
  $s =~ s/\Q$o\E/$n/;
  open($h, ">", $f) or die "$f: $!\n"; print $h $s or die "$f: $!\n"; close $h or die "$f: $!\n"' "$SIG/$1"; }
while IFS= read -r file || [ -n "$file" ]; do
  { { IFS= read -r old || [ -n "$old" ]; } && { IFS= read -r new || [ -n "$new" ]; }; } || notapplied "$file (an edit of fewer than three lines)"
  [ -n "$file" ] && [ -f "$SIG/$file" ] && [ -s "$SIG/$file" ] || notapplied "$file (no such source, or an empty one)"
  [ -n "$old" ] || notapplied "$file (no text to replace)"
  decl=$(edit_decl "$file" "$old") || notrun "the declaration edited in $file could not be read"
  EDITED="$EDITED $decl"
  apply "$file" "$old" "$new" || notapplied "$file"
  applied=$((applied+1))
done
(( applied > 0 )) || notapplied "(no edit)"
MODE=${MODE:-semantic}
CLOSED=$(perl $MUT/closure.pl $SIG $EDITED) || notrun "closure.pl failed"
if [ -n "${DRY:-}" ]; then restore || notrun "the sources could not be restored"; echo "$ID applies edits=$applied edited:$EDITED"; exit 0; fi
rm -f $LOG/$ID.*
EV=$LOG/$ID.evidence
: > $EV
start=$(date +%s)
failed=0

# The declaration a failing position belongs to, from the source the build read.
decl_at() { awk -v L=$2 'NR<=L && /^(theorem|private theorem|def|abbrev|lemma) /{n=($1=="private")?$3:$2} NR==L{print n; exit}' $1; }

# A theorem whose whole proof is `signer_decide` (decide, then decide through the Bool mirrors) can
# stall: when `decide` fails and the rewriting to the mirrors has nothing to rewrite, the message is
# the rewriting's (`simp` made no progress) and says nothing of what `decide` found. Such a failure is
# no judgment yet: `decide` alone is asked in the next round.
refine_kind() {
  local file=$1 d=$2 kind=$3
  if [ "$kind" = evaluation-simp ]; then
    if D="$d" perl -0ne '$ok = 1 if /(?:theorem|lemma) \Q$ENV{D}\E\b(?:(?!\n\n).)*?:= by\s+signer_decide\s*(?:\n|\z)/s; END { exit($ok ? 0 : 1) }' "$file"; then echo stalled; else echo proof-break; fi
  else echo "$kind"; fi
}

# Replace the proof `signer_decide` of one theorem by `decide`, so that the next message is decide's own.
ask_decide() { D="$2" perl -0pi -e '$n += s/((?:theorem|lemma) \Q$ENV{D}\E\b(?:(?!\n\n).)*?:= by\s+)signer_decide(?=\s*(?:\n|\z))/${1}decide/s; END { die "no proof to ask\n" unless $n }' "$1"; }

# Whether the statement of a declaration (its text up to the `:=` that starts its proof) is, or mentions, a declaration an edit lies in.
states_edit() {
  local e
  for e in $CLOSED; do
    [ "$e" = "$2" ] && return 0
    D="$2" E="$e" perl -0ne '$ok = 1 if /(?:theorem|lemma) \Q$ENV{D}\E\b((?:(?!\n\n).)*?):=\s*(?:by\b|\n)/s && $1 =~ /(?<![\w`.])\Q$ENV{E}\E(?![\w`])/; END { exit($ok ? 0 : 1) }' "$1" && return 0
  done
  return 1
}

# The failing positions of a build log, with their kind: "File.lean:line kind".
failures() {
  awk '
    function flush() { if (cur != "") { print cur, kind; cur = "" } }
    /^error: CardanoKeri\/Signer\/[A-Za-z]+\.lean:[0-9]+:[0-9]+:/ {
      flush(); match($0, /Signer\/[A-Za-z]+\.lean:[0-9]+/); cur = substr($0, RSTART + 7, RLENGTH - 7); kind = ($0 ~ /proved that the proposition/) ? "evaluation-false" : ($0 ~ /`simp` made no progress/) ? "evaluation-simp" : "proof-break"; next }
    /^(error|warning|trace|info|Some required|✖|✔|⚠|-)/ { flush(); next }
    cur != "" && /proved that the proposition/ { kind = "evaluation-false" }
    END { flush() }' "$1"
}

# stage TAG TARGET... : build until it builds, replacing the proof of each failing declaration.
stage() {
  local tag=$1; shift
  local round=0
  while :; do
    local lg=$LOG/$ID.$tag.$round.log src=$MUT/src_$tag
    rm -rf $src && cp -r $SIG $src || notrun "stage $tag: the sources could not be copied"
    (cd $W && timeout ${BUILD_TIMEOUT:-6000} ${HEAVY_LOCK:+flock $HEAVY_LOCK} nix shell --no-write-lock-file .#lean --command lake build "$@" > $lg 2>&1)
    local status=$?
    [ $status -eq 0 ] && return 0
    # Lean's own failure: lake exits 1 and names a position in the signer's sources. Anything else is a build that never ran to a result.
    { [ $status -eq 1 ] && grep -qE '^error: CardanoKeri/Signer/[A-Za-z]+\.lean:[0-9]+:[0-9]+:' $lg; } || notrun "stage $tag round $round: exit $status without a result of Lean, see $lg"
    failed=1
    local names="" asked=""
    while read -r pos kind; do
      local f=${pos%%.lean:*} l=${pos##*:}
      local d; d=$(decl_at $src/$f.lean $l)
      [ -z "$d" ] && d="?"
      kind=$(refine_kind $src/$f.lean "$d" "$kind")
      if [ "$kind" = stalled ]; then
        ask_decide $SIG/$f.lean "$d" || notrun "the stalled proof of $d could not be asked again"
        asked=1; continue
      fi
      local uses; uses=$(cat $src/*.lean | D="$d" perl -0ne '$n++ while /(?<![`\w])\Q$ENV{D}\E(?![\w`])/g; END{print $n+0}')
      local role=leaf; [ "$uses" -gt 1 ] && role=helper
      if [ "$kind" = proof-break ] && states_edit $src/$f.lean "$d"; then role=states; fi
      if ! grep -q "^$f.$d \[$kind,$role,$tag.$round\]$" $EV 2>/dev/null; then echo "$f.$d [$kind,$role,$tag.$round]" >> $EV; fi
      names="$names${names:+|}$d"
    done < <(failures $lg | sort -u)
    round=$((round + 1))
    # A stalled proof just asked again is built once more, whatever ROUNDS and the other failures say.
    if [ -z "$asked" ] && { [ -z "$names" ] || [ $round -gt $ROUNDS ]; }; then echo "STAGE-NOT-ISOLATED $tag" >> $EV; return 1; fi
    [ -n "$names" ] || continue
    rm -rf $src && cp -r $SIG $src || notrun "stage $tag: the sources could not be copied"
    for f in $SIG/*.lean; do TERM=1 perl $MUT/sorry_iff.pl $f "$names" || notrun "sorry_iff.pl failed"; done
    # a declaration that is not a theorem cannot be isolated
    if diff -rq $src $SIG >/dev/null 2>&1 && [ -z "$asked" ]; then echo "STAGE-NOT-ISOLATED $tag (a failing declaration is not a theorem: $names)" >> $EV; return 1; fi
  done
}

TARGET_A="CardanoKeri.Signer.Controls CardanoKeri.Signer.Burn CardanoKeri.Signer.GuardControls CardanoKeri.Signer.PaymentControls CardanoKeri.Signer.Composition CardanoKeri.Signer.OutsideControls CardanoKeri.Signer.RuleLevels"
if [ "$MODE" = mirror ]; then
  stage M CardanoKeri.Signer.Protection
  stage N $TARGET_A
else
  for f in $SIG/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff' || notrun "sorry_iff.pl failed"; done
  stage B CardanoKeri.Signer.Protection
  for f in $SIG/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff|\w+_protection' || notrun "sorry_iff.pl failed"; done
  stage A $TARGET_A
fi
secs=$(( $(date +%s) - start ))
restore || notrun "the sources could not be restored"
if [ $failed -eq 0 ]; then echo "$ID SURVIVED edits=$applied secs=$secs"; else
  evidence=$(paste -sd' ' $EV)
  if [ -z "${CONTROL:-}" ]; then echo "$ID FAILS edits=$applied secs=$secs evidence: $evidence"
  elif grep -qF -- "$CONTROL [evaluation-false," $EV; then echo "$ID KILLED edits=$applied secs=$secs control: $CONTROL evidence: $evidence"
  else echo "$ID NOT-KILLED edits=$applied secs=$secs control: $CONTROL evidence: $evidence"; fi
fi
