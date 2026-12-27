#!/usr/bin/env bash
# usage: one.sh ID < edits   (blocks of three lines: file, old, new)
#
# Applies the edits to a scratch copy of lean/CardanoKeri/Signer, builds, and prints one line:
#   ID SURVIVED edits=N secs=S
#   ID KILLED edits=N secs=S control: <declaration> evidence: <declaration>[<kind>,<role>,<stage>.<round>] ...
#   ID NOT-KILLED edits=N secs=S control: <declaration> evidence: ...
#   ID FAILS edits=N secs=S evidence: ...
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
#         goes through, which says nothing of the statement),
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
restore() { rm -rf $SIG && cp -r $P/Signer $SIG; }
restore
applied=0
EDITED=""
# The declaration an edit lies in: the line of the text, then the enclosing declaration.
edit_decl() { local ln; ln=$(OLD="$2" perl -0ne 'BEGIN{$o=$ENV{OLD}; $o=~s/¶/\n/g} if(($i=index($_,$o))>=0){ print((substr($_,0,$i)=~tr/\n//)+1) }' "$SIG/$1"); [ -n "$ln" ] && awk -v L=$ln 'NR<=L && /^(theorem|private theorem|def|abbrev|lemma) /{n=($1=="private")?$3:$2} NR==L{print n; exit}' "$SIG/$1"; }
while IFS= read -r file && IFS= read -r old && IFS= read -r new; do
  EDITED="$EDITED $(edit_decl "$file" "$old")"
  OLD="$old" NEW="$new" perl -0pi -e 'BEGIN{$o=$ENV{OLD};$n=$ENV{NEW}; $o=~s/¶/\n/g; $n=~s/¶/\n/g} $c = () = /\Q$o\E/g; if($c!=1){print STDERR "APPLY-FAIL count=$c\n"; exit 3} s/\Q$o\E/$n/' $SIG/$file || { echo "$ID NOT-APPLIED $file"; restore; exit 3; }
  applied=$((applied+1))
done
MODE=${MODE:-semantic}
CLOSED=$(perl $MUT/closure.pl $SIG $EDITED)
if [ -n "${DRY:-}" ]; then echo "$ID applies edits=$applied edited:$EDITED"; restore; exit 0; fi
rm -f $LOG/$ID.*
EV=$LOG/$ID.evidence
: > $EV
start=$(date +%s)
failed=0

# The declaration a failing position belongs to, from the source the build read.
decl_at() { awk -v L=$2 'NR<=L && /^(theorem|private theorem|def|abbrev|lemma) /{n=($1=="private")?$3:$2} NR==L{print n; exit}' $1; }

# A theorem whose whole proof is `signer_decide` (decide, then decide through the Bool mirrors) fails
# when the concrete statement is judged false; the tactic then reports the last of its two attempts
# (`simp` made no progress) as often as the first. Such a failure is an evaluation, not a broken proof.
refine_kind() {
  local file=$1 d=$2 kind=$3
  if [ "$kind" = evaluation-simp ]; then
    if D="$d" perl -0ne '$ok = 1 if /(?:theorem|lemma) \Q$ENV{D}\E\b(?:(?!\n\n).)*?:= by\s+signer_decide\s*(?:\n|\z)/s; END { exit($ok ? 0 : 1) }' "$file"; then echo evaluation-false; else echo proof-break; fi
  else echo "$kind"; fi
}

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
    rm -rf $src; cp -r $SIG $src
    if (cd $W && timeout 6000 ${HEAVY_LOCK:+flock $HEAVY_LOCK} nix shell --no-write-lock-file .#lean --command lake build "$@" > $lg 2>&1); then return 0; fi
    failed=1
    local names=""
    while read -r pos kind; do
      local f=${pos%%.lean:*} l=${pos##*:}
      local d; d=$(decl_at $src/$f.lean $l)
      [ -z "$d" ] && d="?"
      kind=$(refine_kind $src/$f.lean "$d" "$kind")
      local uses; uses=$(cat $src/*.lean | D="$d" perl -0ne '$n++ while /(?<![`\w])\Q$ENV{D}\E(?![\w`])/g; END{print $n+0}')
      local role=leaf; [ "$uses" -gt 1 ] && role=helper
      if [ "$kind" = proof-break ] && states_edit $src/$f.lean "$d"; then role=states; fi
      if ! grep -q "^$f.$d \[$kind,$role,$tag.$round\]$" $EV 2>/dev/null; then echo "$f.$d [$kind,$role,$tag.$round]" >> $EV; fi
      names="$names${names:+|}$d"
    done < <(failures $lg | sort -u)
    round=$((round + 1))
    if [ -z "$names" ] || [ $round -gt $ROUNDS ]; then echo "STAGE-NOT-ISOLATED $tag" >> $EV; return 1; fi
    for f in $SIG/*.lean; do TERM=1 perl $MUT/sorry_iff.pl $f "$names"; done
    # a declaration that is not a theorem cannot be isolated
    if ! diff -rq $src $SIG >/dev/null 2>&1; then :; else echo "STAGE-NOT-ISOLATED $tag (a failing declaration is not a theorem: $names)" >> $EV; return 1; fi
  done
}

TARGET_A="CardanoKeri.Signer.Controls CardanoKeri.Signer.Burn CardanoKeri.Signer.GuardControls CardanoKeri.Signer.PaymentControls CardanoKeri.Signer.Composition CardanoKeri.Signer.OutsideControls CardanoKeri.Signer.RuleLevels"
if [ "$MODE" = mirror ]; then
  stage M CardanoKeri.Signer.Protection
  stage N $TARGET_A
else
  for f in $SIG/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff'; done
  stage B CardanoKeri.Signer.Protection
  for f in $SIG/*.lean; do perl $MUT/sorry_iff.pl $f '\w+_iff|\w+_protection'; done
  stage A $TARGET_A
fi
secs=$(( $(date +%s) - start ))
if [ $failed -eq 0 ]; then echo "$ID SURVIVED edits=$applied secs=$secs"; else
  evidence=$(paste -sd' ' $EV)
  if [ -z "${CONTROL:-}" ]; then echo "$ID FAILS edits=$applied secs=$secs evidence: $evidence"
  elif grep -qF -- "$CONTROL [evaluation-false," $EV; then echo "$ID KILLED edits=$applied secs=$secs control: $CONTROL evidence: $evidence"
  else echo "$ID NOT-KILLED edits=$applied secs=$secs control: $CONTROL evidence: $evidence"; fi
fi
restore
