#!/usr/bin/env bash
# The comparison of names/run.sh against the model itself and against differences planted in copies
# of it. Every planted difference must be refused, with its class and its name.
# usage: selftest.sh [LEAN-DIR]      LEAN-DIR: the lean/ directory to copy (default: this one)
# The built lean/ directory is copied twice; with less than 15 GB free it does not start.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
base=$(cd "${1:-$here/..}" && pwd)
target=CardanoKeri/Signer/RuleLevels.lean
outputs=CardanoKeri/Signer/OutsideOutputs.lean
leaf=CardanoKeri/AbandonmentExamples.lean
vendored=retired-singular/SingularRetired/Lemmas/Refunds.lean
root=CardanoKeri.lean
ns=CardanoKeri.Signer
pn=CardanoKeri.PlantedNames
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
free=$(df --output=avail -k "$work" | tail -n 1 | tr -d ' ')
(( free >= 15 * 1024 * 1024 )) || { echo "selftest: less than 15 GB free under $work, not starting"; exit 1; }
build() { (cd "$1" && lake build CardanoKeri CardanoKeriStatements CardanoKeriFreshness > "$work/build.log" 2>&1) || { tail -40 "$work/build.log"; echo "selftest: $1 does not build"; exit 1; }; }
build "$base"
pin=$(grep -o '"rev": *"[0-9a-f]\{40\}"' "$base/lake-manifest.json" | sed 's/.*: *"//; s/"//')
# Two copies: the planted differences are in the second, or between the two.
a=$work/a
b=$work/b
cp -a "$base" "$a"
cp -a "$base" "$b"

# Replace one text of a file of the second copy; the text must occur exactly once.
edit() { # file old new
    OLD=$2 NEW=$3 perl -0pi -e 'BEGIN { $n = 0 } $n += s/\Q$ENV{OLD}\E/$ENV{NEW}/g; END { die "planted edit matched $n times: $ENV{OLD}\n" unless $n == 1 }' "$b/$1"
}
# These files of the second copy as the model has them again.
restore() { (cd "$base" && cp -p --parents -- "$@" "$b/"); }
# A module of planted declarations, of one name in both copies; the declarations are read from stdin.
planted() { # copy [further import]
    local dir=$work/$1
    { printf 'import Singular.Model\nimport Singular.Model.Fold\n'; [ -z "${2:-}" ] || printf 'import %s\n' "$2"; printf '\nnamespace %s\n\n' "$pn"; cat; printf '\nend %s\n' "$pn"; } > "$dir/CardanoKeri/PlantedNames.lean"
    grep -Fqx "import $pn" "$dir/$root" || sed -i "1i import $pn" "$dir/$root"
    build "$dir"
}
# grep that may find nothing; any other failure of grep stops the self-test.
matching() { local got=0; grep "$@" || got=$?; (( got < 2 )) || { echo "selftest: grep failed" >&2; exit 2; }; }

failures=0
checks=0
# expect LABEL EXIT OLD NEW MAP ALLOW LINE...   every LINE must be a whole line of the output
expect() {
    local label=$1 code=$2 old=$3 new=$4 map=$5 allow=$6 got=0 line missing=()
    shift 6
    checks=$((checks + 1))
    printf '%b' "$map" > "$work/map"
    printf '%b' "$allow" > "$work/allow"
    bash "$here/run.sh" "$old" "$new" "$work/map" "$work/allow" > "$work/out" 2>&1 || got=$?
    for line in "$@"; do grep -Fxq -- "$line" "$work/out" || missing+=("$line"); done
    if [ "$got" != "$code" ] || (( ${#missing[@]} )); then
        failures=$((failures + 1))
        echo "FAILED  $label: exit $got, expected $code"
        for line in "${missing[@]}"; do echo "        no line: $line"; done
        head -20 "$work/out" | sed 's/^/        | /'
    else
        echo "ok      $label: exit $got, $(grep -E '^compared ' "$work/out" || head -1 "$work/out")"
    fi
}
# only LABEL LINE...   the last output has no difference line beside these, compared as whole lines
only() {
    local label=$1 lines other
    shift
    checks=$((checks + 1))
    printf '%s\n' "$@" > "$work/allowed"
    lines=$(matching -E '^(missing|new|kind|type|value|constructors|reused|text only|indent only|refused) ' "$work/out")
    other=$(matching -vxF -f "$work/allowed" <<< "$lines")
    if [ -n "$other" ]; then failures=$((failures + 1)); echo "FAILED  $label: other differences"; head -20 <<< "$other" | sed 's/^/        | /'; else echo "ok      $label"; fi
}

expect "the model against itself" 0 "$base" "$base" "" ""
checks=$((checks + 1))
if grep -qE '^compared [1-9][0-9]{2,} declarations' "$work/out"; then echo "ok      it says how many declarations it compared"; else failures=$((failures + 1)); echo "FAILED  no count of compared declarations"; fi

# A link is not a source that can be compared: here it leads to another file on each side.
link=retired-singular/SingularRetired/PlantedLink.lean
printf 'def PlanPrice.fee : Nat := 1\n' > "$work/first-target.lean"
printf 'def PlanPrice.fee : Nat := 2\n' > "$work/second-target.lean"
ln -s "$work/first-target.lean" "$a/$link"
ln -s "$work/second-target.lean" "$b/$link"
expect "a link among the foundations" 1 "$a" "$b" "" "" \
    "refused the old directory has a link or a special file among its sources: $link" \
    "refused the new directory has a link or a special file among its sources: $link"
rm -- "$a/$link" "$b/$link"

# Differences in the model's own declarations.
edit "$target" '(fee : Nat) (refused : ¬ Admitted levels v step b fee) :' '(fee : Nat) (refused : ¬ Admitted levels v step b fee) (_planted : True) :'
edit "$target" 'lovelace := 20000000' 'lovelace := 21000000'
perl -0pi -e 'BEGIN { $n = 0 } $n += s/\/-- A signer who turns the warning.*?\nend Outside\n/theorem planted_added : True := trivial\n\nend Outside\n/s; END { die "planted removal matched $n times\n" unless $n == 1 }' "$b/$target"
build "$b"
expect "a hypothesis, a value, a theorem removed and one added" 1 "$base" "$b" "" "" \
    "type $ns.stricter_never_admits_a_refused" \
    "value $ns.Outside.wastefulBeside" \
    "missing $ns.Outside.a_stricter_signer_refuses_more" \
    "new $ns.Outside.planted_added"
# The removed theorem was the only one to unfold `level`, so its equation lemmas go with it: the
# compiler generates them where a proof asks, and nothing may be left over on either side.
only "  and nothing else" \
    "type $ns.stricter_never_admits_a_refused" "value $ns.Outside.wastefulBeside" \
    "missing $ns.Outside.a_stricter_signer_refuses_more" "new $ns.Outside.planted_added" \
    "missing $ns.level.eq_1" "missing $ns.level.eq_2" "missing $ns.level.eq_3" "missing $ns.level.eq_4" \
    "missing $ns.level.eq_5" "missing $ns.level.eq_6" "missing $ns.level.eq_7"
restore "$target"

edit "$target" $'  | refuses\n  | warns\n' $'  | warns\n  | refuses\n'
build "$b"
expect "two constructors in the other order" 1 "$base" "$b" "" "" "constructors $ns.Level"
restore "$target"

edit "$outputs" $'structure StakingCertificate where\n  bytes : Nat\n  deposit : Nat\n' $'structure StakingCertificate where\n  deposit : Nat\n  bytes : Nat\n'
build "$b"
expect "two fields of one type in the other order" 1 "$base" "$b" "" "" "constructors $ns.StakingCertificate"
restore "$outputs"

perl -0pi -e 'BEGIN { $n = 0 } $n += s/\bhighFee\b/heavyFee/g; END { die "nothing renamed\n" unless $n }' "$b/$target"
build "$b"
rename="$ns.Row.highFee → $ns.Row.heavyFee\n"
text="$ns.instReprRow.repr\t6\t$ns.Row.highFee\t$ns.Row.heavyFee\n"
expect "a constructor renamed and left out of the map" 1 "$base" "$b" "" "" \
    "missing $ns.Row.highFee" "new $ns.Row.heavyFee"
expect "a text of a derived instance that no allowance names" 1 "$base" "$b" "$rename" "" \
    "text only $ns.instReprRow.repr #6: \"$ns.Row.highFee\" → \"$ns.Row.heavyFee\""
only "  and nothing else" "text only $ns.instReprRow.repr #6: \"$ns.Row.highFee\" → \"$ns.Row.heavyFee\""
expect "the same with its allowance" 0 "$base" "$b" "$rename" "$text"
expect "an allowance that matches nothing" 1 "$base" "$b" "$rename" "$text$ns.instReprRow.repr\t1\tabsent\tabsent\n" \
    "refused allowance matches nothing: $ns.instReprRow.repr 1 absent absent"
expect "two entries of the map on one new name" 1 "$base" "$b" "$rename$ns.Row.votes → $ns.Row.heavyFee\n" "$text" \
    "refused two old names on one new name: $ns.Row.heavyFee"
expect "an old name given to another theorem" 1 "$base" "$base" "$ns.stricter_never_admits_a_refused → $ns.admitted_iff_the_two_statements\n" "" \
    "refused new name is that of another old declaration: $ns.admitted_iff_the_two_statements"
expect "an old name the old build has not" 1 "$base" "$base" "$ns.planted_absent → $ns.planted_other\n" "" \
    "refused old name not in the old build: $ns.planted_absent" "refused new name not in the new build: $ns.planted_other"
restore "$target"

# Builds that are not what their sources say.
printf '/-! Planted: never built. -/\n' > "$b/CardanoKeri/PlantedUnbuilt.lean"
expect "a source module that was not built" 1 "$base" "$b" "" "" "refused not built in the new directory: CardanoKeri.PlantedUnbuilt"
rm -- "$b/CardanoKeri/PlantedUnbuilt.lean"

# No library reaches the module once the root does not import it, so its old compiled file stays.
edit "$root" $'import CardanoKeri.AbandonmentExamples\n' ''
edit "$leaf" '(empty : p.nextKeys = []) :' '(empty : p.nextKeys = []) (_planted : True) :'
build "$b"
expect "a module changed after it was last built, reached by no library" 1 "$base" "$b" "" "" \
    "refused the new directory is not built from its present sources"
restore "$root" "$leaf"

# Declarations planted in one module of both copies.
planted a <<'EOF'
theorem text (s : String) (h : s = "live") : s = "live" := h
EOF
planted b <<'EOF'
theorem text (s : String) (h : s = "lost") : s = "lost" := h
EOF
expect "a text in the statement of a theorem, with an allowance for it" 1 "$a" "$b" "" \
    "$pn.text\t1\tlive\tlost\n$pn.text\t2\tlive\tlost\n" "type $pn.text"

planted a <<'EOF'
def twice (s : String) : Bool × String := (s == "live", "live")
EOF
planted b <<'EOF'
def twice (s : String) : Bool × String := (s == "lost", "lost")
EOF
expect "one text twice, the label allowed and not the decision" 1 "$a" "$b" "" "$pn.twice\t2\tlive\tlost\n" \
    "text only $pn.twice #1: \"live\" → \"lost\"" "allowed text $pn.twice #2: \"live\" → \"lost\""
expect "  and each of the two allowed" 0 "$a" "$b" "" "$pn.twice\t1\tlive\tlost\n$pn.twice\t2\tlive\tlost\n"

planted a <<'EOF'
theorem A : True := trivial
theorem B : 0 = 0 := rfl
theorem A.t : True := trivial
theorem B.sub.t : 0 = 0 := rfl
EOF
planted b <<'EOF'
theorem B.sub : True := trivial
theorem C : 0 = 0 := rfl
theorem B.sub.t : True := trivial
theorem C.sub.t : 0 = 0 := rfl
EOF
lines="$pn.A → $pn.B.sub\n$pn.B → $pn.C\n"
expect "declarations written under renamed names, left out of the map" 1 "$a" "$b" "$lines" "" \
    "refused written by hand under a renamed name, it needs a line of its own: $pn.A.t" \
    "refused written by hand under a renamed name, it needs a line of its own: $pn.B.sub.t" \
    "refused new name is that of another old declaration: $pn.B.sub.t"
expect "  and with their lines, where an old name lives on" 1 "$a" "$b" \
    "$lines$pn.A.t → $pn.B.sub.t\n$pn.B.sub.t → $pn.C.sub.t\n" "" \
    "refused new name is that of another old declaration: $pn.B.sub.t"

planted a <<'EOF'
structure Pair where
  first : Nat
  second : Nat
  deriving Repr
def Pair.sum (p : Pair) : Nat := p.first + p.second
EOF
planted b <<'EOF'
structure Couple where
  first : Nat
  second : Nat
  deriving Repr
def Couple.sum (p : Couple) : Nat := p.first + p.second
EOF
lines="$pn.Pair → $pn.Couple\n$pn.instReprPair → $pn.instReprCouple\n"
expect "a type renamed: what the compiler derives follows, a definition of its own does not" 1 "$a" "$b" "$lines" "" \
    "refused written by hand under a renamed name, it needs a line of its own: $pn.Pair.sum"
only "  and nothing else" "refused written by hand under a renamed name, it needs a line of its own: $pn.Pair.sum"
expect "  and with its line, the moves listed" 0 "$a" "$b" "$lines$pn.Pair.sum → $pn.Couple.sum\n" "" \
    "moved $pn.Pair → $pn.Couple (given)" \
    "moved $pn.Pair.first → $pn.Couple.first (derived)" \
    "moved $pn.Pair.sum → $pn.Couple.sum (given)"

planted a <<'EOF'
def _root_.Singular.Oracle : Nat := 0
def destination (d : Singular.Oracle.Destination) : Singular.Oracle.Destination := d
EOF
planted b <<'EOF'
def _root_.Singular : Nat := 0
def destination (d : Singular.Destination) : Singular.Destination := d
EOF
expect "a constant of Singular under a mapped name is not moved" 1 "$a" "$b" "Singular.Oracle → Singular\n" "" \
    "type $pn.destination" "value $pn.destination"

# Two different names that print the same.
planted a <<'EOF'
def A.«label✝» : String := "live"
def «A.label✝» (s : String) : Bool := s == "live"
EOF
planted b <<'EOF'
def A.«label✝» : String := "lost"
def «A.label✝» (s : String) : Bool := s == "lost"
EOF
expect "one allowance line that two declarations match" 1 "$a" "$b" "" "$pn.A.label✝\t1\tlive\tlost\n" \
    "refused allowance used twice: $pn.A.label✝ 1 live lost"

# The one number that may differ: the indent of a derived printing function, by the field's name.
planted a <<'P'
structure Slot where
  short : Nat
  rest : Nat
  deriving Repr
P
planted b <<'P'
structure Slot where
  longerName : Nat
  rest : Nat
  deriving Repr
P
slot="$pn.Slot.short → $pn.Slot.longerName\n"
label="$pn.instReprSlot.repr\t2\tshort\tlongerName\n"
expect "a field renamed to a longer name, its indent allowed" 0 "$a" "$b" "$slot" "$label$pn.instReprSlot.repr\t1\t9\t14\n" \
    "allowed indent $pn.instReprSlot.repr #1: 9 → 14"
expect "  and the same without the line of the indent" 1 "$a" "$b" "$slot" "$label" \
    "indent only $pn.instReprSlot.repr #1: 9 → 14"
only "    and nothing else" "indent only $pn.instReprSlot.repr #1: 9 → 14"

# A number that no derived printing function holds: an ordinary definition, and a printing function
# written by hand in the shape of a derived one.
planted a <<'P'
def wide : Std.Format := Std.Format.nest 20 (Std.Format.text "x")
structure Box where
  short : Nat
def instReprBox.repr (x : Box) (_ : Nat) : Std.Format := Std.Format.nest 9 (_root_.repr x.short)
instance instReprBox : Repr Box := ⟨instReprBox.repr⟩
P
planted b <<'P'
def wide : Std.Format := Std.Format.nest 22 (Std.Format.text "x")
structure Box where
  longerName : Nat
def instReprBox.repr (x : Box) (_ : Nat) : Std.Format := Std.Format.nest 14 (_root_.repr x.longerName)
instance instReprBox : Repr Box := ⟨instReprBox.repr⟩
P
expect "a number of an ordinary definition and of a written printer, with lines for them" 1 "$a" "$b" \
    "$pn.Box.short → $pn.Box.longerName\n" "$pn.wide\t1\t20\t22\n$pn.instReprBox.repr\t1\t9\t14\n" \
    "value $pn.wide" "value $pn.instReprBox.repr" \
    "refused allowance matches nothing: $pn.wide 1 20 22" "refused allowance matches nothing: $pn.instReprBox.repr 1 9 14"

# The compiler indents by the name as it prints it, guillemets included: that is not the length of
# the field's name plus four, and no line permits it.
planted a <<'P'
structure Slot where
  short : Nat
  deriving Repr
P
planted b <<'P'
structure Slot where
  «longer name» : Nat
  deriving Repr
P
expect "an indent of a derived printer that is not the length of the name plus four" 1 "$a" "$b" \
    "$pn.Slot.short → $pn.Slot.«longer name»\n" "$pn.instReprSlot.repr\t2\tshort\t«longer name»\n$pn.instReprSlot.repr\t1\t9\t17\n" \
    "value $pn.instReprSlot.repr" "refused allowance matches nothing: $pn.instReprSlot.repr 1 9 17"

planted a <<'EOF'
def same : Nat := 0
EOF
planted b Std.Data.TreeMap.Raw <<'EOF'
def same : Nat := 0
EOF
expect "one more foreign module on one side" 1 "$a" "$b" "" "" \
    "refused the two builds load different modules, only the new one: Std.Data.TreeMap.Raw"

planted a <<'EOF'
def size : Nat := 0
EOF
planted b <<'EOF'
abbrev size : Nat := 0
EOF
expect "a definition made an abbreviation" 1 "$a" "$b" "" "" "kind $pn.size (definition, now abbreviation)"

planted a <<'EOF'
def careful : Nat := 0
EOF
planted b <<'EOF'
unsafe def careful : Nat := 0
EOF
expect "a definition made unsafe" 1 "$a" "$b" "" "" "kind $pn.careful (definition, now unsafe definition)"

planted a <<'EOF'
def chosen : Inhabited Nat := ⟨0⟩
EOF
planted b <<'EOF'
def chosen : Inhabited Nat := ⟨0⟩
attribute [instance] chosen
EOF
expect "a definition registered as an instance" 1 "$a" "$b" "" "" \
    "kind $pn.chosen (definition, now definition, registered as an instance at priority 1000)"

planted a <<'EOF'
theorem bound (n : Nat) : n = n := rfl
theorem passed (n : Nat) : n = n := rfl
def universes.{u, v} (α : Type u) (β : Type v) : Type (max u v) := α × β
theorem stated : True := trivial
EOF
planted b <<'EOF'
theorem bound (m : Nat) : m = m := rfl
theorem passed {n : Nat} : n = n := rfl
def universes.{v, u} (α : Type u) (β : Type v) : Type (max u v) := α × β
def stated : True := trivial
EOF
expect "an argument made implicit, a universe moved, a kind changed" 1 "$a" "$b" "" "" \
    "type $pn.passed" "type $pn.universes" "value $pn.universes" "kind $pn.stated (theorem, now definition)"
only "  and nothing for a renamed bound variable" \
    "type $pn.passed" "type $pn.universes" "value $pn.universes" "kind $pn.stated (theorem, now definition)"
rm -- "$b/CardanoKeri/PlantedNames.lean"
restore "$root"
# The first copy has had its last check.
rm -rf -- "$a"

# Builds on other foundations. These are refused before anything is built or loaded.
printf '\n-- planted\n' >> "$b/lakefile.lean"
expect "another lakefile" 1 "$base" "$b" "" "" "refused the two builds differ in lakefile.lean"
restore lakefile.lean

printf '\nplanted\n' >> "$b/.lake/packages/singular/AGENTS.md"
expect "a changed file in the checkout of Singular" 1 "$base" "$b" "" "" \
    "refused the Singular checkout of the new directory has a changed file: AGENTS.md"
git -C "$b/.lake/packages/singular" checkout -q -- AGENTS.md

git -C "$b/.lake/packages/singular" -c user.name=planted -c user.email=planted@example.invalid \
    -c commit.gpgsign=false commit -q --allow-empty -m planted
expect "Singular checked out at another revision" 1 "$base" "$b" "" "" \
    "refused the Singular checkout of the new directory is not at the pinned revision $pin"
git -C "$b/.lake/packages/singular" reset -q --hard "$pin"

printf '\ndef SingularRetired.plantedFoundation : Nat := 0\n' >> "$b/$vendored"
expect "one definition more in a module of vendored theorems" 1 "$base" "$b" "" "" \
    "refused the two builds differ in $vendored"
rm -rf -- "$b"

echo "$checks checks, $failures failed"
(( failures == 0 ))
