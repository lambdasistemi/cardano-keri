#!/usr/bin/env bash
# rules/a-booking-refunds-the-signer.shacl.ttl, run by cq-rdf over a booking a local network accepted, with the signer's address and the refund address of its request replaced (issue 754).
#
# The cases are the rows of lean/CardanoKeri/Signer/BookingRefundControls.lean, and what a graph can hold beside them: each of the six kinds of address (a payment key or script, with no staking part, a staking
# key or a staking script) against each other, a pointer, an address the transaction shows only in an input or only in an output, and a datum the graph does not give.
#
# A refund is called somebody else's only with the address it goes to, kind and hash, and only when the signer's own address was seen; the cases ask for the exact address in the message.
#
# Controls: the same cases pass under a rule that never fires; and for each part of the reading, the rule with that part edited out judges a case otherwise.
#
# Usage: check-booking-refund-rule.sh RULES_DIR ADDRESSES, the second scripts/rule-addresses.sh
set -euo pipefail

rules=${1:?usage: check-booking-refund-rule.sh RULES_DIR ADDRESSES}
addresses=${2:?usage: check-booking-refund-rule.sh RULES_DIR ADDRESSES}
rule=$rules/a-booking-refunds-the-signer.shacl.ttl
captured=$rules/fixtures/ada-at-the-application/booking-with-more-ada.ttl
fixtures=$rules/fixtures/signer
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
mkdir "$work/rule" "$work/no-rules" "$work/cases"
cp "$rule" "$work/rule/"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"
# shellcheck source=scripts/rule-addresses.sh
. "$addresses"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# judge SHAPES GRAPH: what is reported, one "OUTPUT WORD" a line, sorted. Nothing when the graph conforms. A run that neither conforms nor reports ends the check.
judge() {
    local status=0 report
    report=$(cq-rdf shacl --shapes "$1" <"$2" 2>&1) || status=$?
    case $status in
    0) ;;
    1)
        grep -Eq 'sh:conforms +false' <<<"$report" || { echo "$report" >&2; exit 2; }
        perl -e '
            my @words = (
                [qr/^the refund address of a booking cannot be read/, "unreadable"],
                [qr/cannot be checked: the datum of an output/, "no-datum"],
                [qr/cannot be checked: no input and no output/, "signer-not-shown"],
                [qr/^the overlay names no payer/, "no-payer"],
                [qr/^the overlay names no application script/, "no-application"]);
            local $/; my $report = <STDIN>;
            for my $result (split /sh:result \[/, $report) {
                my ($message) = $result =~ /sh:resultMessage "([^"]*)"/ or next;
                my ($index) = $result =~ /sh:value <urn:cardano:utxo:[0-9a-f]+:(\d+)>/;
                my ($word) = map { $$_[1] } grep { $message =~ $$_[0] } @words;
                # the address the message names, written as the cases write one: the digit of a hash that repeats it, else the hash
                if ($message =~ /^a booking refunds an address that is not yours: the payment (key|script) ([0-9a-f]{56}) with (?:no staking part|the staking (key|script) ([0-9a-f]{56}))\. The deposit you pay goes back there\. If you mean to give the refund away, sign without the package\.$/) {
                    my ($kind, $hash, $stake, $staking) = ($1, $2, $3, $4);
                    s/^(.)\1{55}$/$1/ for $hash, $staking // ();
                    $word = "theirs $kind:$hash" . ($stake ? "+$stake:$staking" : "");
                }
                print $index // "step", " ", $word // "other:$message", "\n";
            }' <<<"$report" | sort -u
        ;;
    *)
        echo "$report" >&2
        exit 2
        ;;
    esac
}

# the captured transaction: its request is the output 0; everything of the signer's is at one address
tx=$(grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$captured" | head -1)
id=${tx#<urn:cardano:tx:}
id=${id%>}
utxo="<urn:cardano:utxo:$id"
application=$(perl -0ne '/<urn:cardano:utxo:\Q'"$id"'\E:0> a cardano:Output .*?cardano:atAddress _:70([0-9a-f]{56})Addr/s && print $1' "$captured")
[ "${#application}" -eq 56 ] || { echo "FAIL the captured request is at no script" >&2; exit 2; }
# the names of the harness, with the application at the script the captured request is at
named=$(grep -A2 '^_:ckeri_application a cardano:Identifier' "$fixtures/registration-booking.overlay.ttl" | grep -oE '[0-9a-f]{56}')
sed "s/$named/$application/g" "$fixtures/registration-booking.overlay.ttl" >"$work/names.src.ttl"
cq-rdf overlay --in "$work/names.src.ttl" >"$work/names.ttl"
grep -q "$application" "$work/names.ttl" || { echo "FAIL the application is not named" >&2; exit 2; }

cases=()
declare -A want_of
nl=$'\n'
# booked LABEL WANTED SIGNER REFUND [EDIT [SECOND]]: the booking of SIGNER whose request names REFUND. EDIT is a substitution made in the graph, where $ENV{signers} is the node of the signer's address and
# $ENV{refunds} the one of the refund address; SECOND the refund address of a second request, at the output 9.
booked() {
    local label=$1 wanted=$2 signer=$3 owed=$4 edit=${5:-} second=${6:-} spec key
    local -x signers=_:at_${signer//[^a-z0-9]/_} refunds=_:at_${owed//[^a-z0-9]/_}
    key=${signer#*:}
    key=$(digits "${key:0:1}")
    {
        request=_:${id}_plutusData_outputDatum1_f0v_f3v perl -0pe '
            s/^\Q$ENV{request}\E(_\w+)? .*?\.\n(?=\n|\z)//msg or die "no refund address\n";
            s/cardano:atAddress _:60[0-9a-f]{56}Addr/cardano:atAddress $ENV{signers}/g or die "nothing of the signer\n";
        ' "$captured"
        echo
        address_datum "_:${id}_plutusData_outputDatum1_f0v_f3v" "$owed"
        if [ -n "$second" ]; then
            echo "$tx cardano:hasOutput $utxo:9> . $utxo:9> a cardano:Output ; cardano:hasIndex 9 ; cardano:atAddress _:70${application}Addr ; cardano:hasDatum _:second ."
            echo "_:second cardano:hasPlutusData _:second_request . _:second_request a cardano:PlutusConstr ; cardano:constrIndex 1 ; cardano:hasField _:second_0 ."
            echo "_:second_0 cardano:fieldIndex 0 ; cardano:fieldValue _:second_0v . _:second_0v a cardano:PlutusConstr ; cardano:constrIndex 0 ; cardano:hasField _:second_3 ."
            echo "_:second_3 cardano:fieldIndex 3 ; cardano:fieldValue _:second_3v ."
            address_datum _:second_3v "$second"
        fi
        for spec in $(printf '%s\n' "$signer" "$owed" key:5 | sort -u); do address "$spec"; done
        cat "$work/names.ttl"
        key=$key signer=$signer perl -pe 's/bytesHex "[0-9a-f]*"/bytesHex "$ENV{key}"/; s/rdfs:label "addr[^"]*"/rdfs:label "$ENV{signer}"/' "$fixtures/registration-booking.local-overlay.ttl" >"$work/signer.src.ttl"
        cq-rdf overlay --in "$work/signer.src.ttl"
    } >"$work/graph.ttl"
    if [ -n "$edit" ]; then
        perl -0pe "($edit)"' or die "the edit changed nothing\n"' "$work/graph.ttl" >"$work/edited.ttl"
        mv "$work/edited.ttl" "$work/graph.ttl"
    fi
    [ -z "${want_of[$label]+x}" ] || { echo "FAIL two cases are called $label" >&2; exit 2; }
    cases+=("$label")
    want_of[$label]=$wanted
    mv "$work/graph.ttl" "$work/cases/${#cases[@]}.ttl"
}

# where the signer's own address is read: OUTPUTS puts the outputs at it at a stranger's key, INPUTS hides what the inputs spend, TO_REFUND puts the outputs at the refund address
# shellcheck disable=SC2016  # perl reads the groups
outputs='s/(^<urn:cardano:utxo:[0-9a-f]+:[1-8]> a cardano:Output .*?cardano:atAddress )\Q$ENV{signers}\E(?=\s)/$1_:at_key_5/msg'
# shellcheck disable=SC2016  # perl reads the groups
inputs='s/_input(\d+) cardano:resolvedTo /_input$1 cardano:resolvedElsewhere /g'
to_refund=${outputs/_:at_key_5/\$ENV\{refunds\}}

### every kind of address: against each other, with other bytes, and seen in one place only
kinds=(key:4 key:4+key:7 key:4+script:7 script:4 script:4+key:7 script:4+script:7)
for owed in "${kinds[@]}"; do
    for signer in "${kinds[@]}"; do
        wanted="0 theirs $owed"
        [ "$owed" != "$signer" ] || wanted=''
        booked "the signer is $signer, the refund goes to $owed" "$wanted" "$signer" "$owed"
    done
    other=${owed/:4/:6}
    booked "the signer is $owed, the refund goes to other payment bytes, $other" "0 theirs $other" "$owed" "$other"
    if [ "$owed" != "${owed%+*}" ]; then booked "the signer is $owed, the refund goes to other staking bytes, ${owed/:7/:8}" "0 theirs ${owed/:7/:8}" "$owed" "${owed/:7/:8}"; fi
    booked "only an input shows the signer's $owed" "" "$owed" "$owed" "$outputs"
    booked "only an output shows the signer's $owed" "" "$owed" "$owed" "$inputs"
    booked "only an input shows the signer's $owed, the refund goes to $other" "0 theirs $other" "$owed" "$other" "$outputs"
    booked "only an output shows the signer's $owed, the refund goes to $other" "0 theirs $other" "$owed" "$other" "$inputs"
    # nothing to compare with: nothing is said of whose the refund is, be it the signer's or not
    booked "nothing shows the signer's $owed" "0 signer-not-shown" "$owed" "$owed" "$inputs and $outputs"
    booked "nothing shows the signer's $owed, the refund goes to $other" "0 signer-not-shown" "$owed" "$other" "$inputs and $outputs"
    # an address the overlay does not name is not the signer's, whoever placed an output there
    booked "an output is at $other, which the refund names, the signer is $owed" "0 theirs $other" "$owed" "$other" "$to_refund"
done
booked "only an output at the refund address is shown, and it is not the signer's" "0 signer-not-shown" key:4 key:4+key:8 "$inputs and $to_refund"
### two requests
staked=key:4+key:7
booked "two requests, both refund the signer" "" key:4 key:4 "" key:4
booked "two requests, the second refunds somebody else" "9 theirs key:6" key:4 key:4 "" key:6
booked "two requests, the first refunds somebody else" "0 theirs key:6" key:4 key:6 "" key:4
booked "two requests, both refund somebody else" "0 theirs key:6${nl}9 theirs script:4" key:4 key:6 "" script:4
booked "two requests with staking keys, the second refunds a stranger's" "9 theirs key:4+key:8" $staked $staked "" key:4+key:8
### a pointer
booked "a pointer" "0 unreadable" key:4 key:4+pointer
booked "a signer with a pointer, the key alone" "0 theirs key:4" key:4+pointer key:4
booked "a signer with a pointer, the script alone" "0 theirs script:4" script:4+pointer script:4
# shellcheck disable=SC2016  # perl reads the groups
{
    ### what cannot be read
    payment='outputDatum1_f0v_f3v_payment a cardano:PlutusConstr ; cardano:constrIndex'
    staking='outputDatum1_f0v_f3v_credential a cardano:PlutusConstr ; cardano:constrIndex'
    booked "a payment credential of a third kind" "0 unreadable" key:4 key:4 "s/($payment) 0/\$1 2/"
    booked "the same with a staking key" "0 unreadable" $staked $staked "s/($payment) 0/\$1 2/"
    booked "a staking credential of a third kind" "0 unreadable" $staked $staked "s/($staking) 0/\$1 2/"
    booked "a request whose refund field is missing" "0 unreadable" key:4 key:4 's/(outputDatum1_f0v_f3 cardano:fieldIndex) 3/$1 33/'
    booked "the datum is not given" "0 no-datum" key:4 key:4 's/cardano:hasPlutusData _:\w+_plutusData_outputDatum1 /cardano:hasNoPlutusData _:none /'
    ### the overlay
    booked "no signer is named" "step no-payer" key:4 key:4 's/rdfs:label "signer.payer"/rdfs:label "removed"/g'
    booked "no signer is named, the refund goes to another key" "step no-payer" key:4 key:6 's/rdfs:label "signer.payer"/rdfs:label "removed"/g'
    booked "no application is named" "step no-application" key:4 key:6 's/rdfs:label "ckeri.application"/rdfs:label "removed"/g'
    ### what is not a request: another datum at the application, and the same datum at a key
    another='s/(plutusData_outputDatum1 a cardano:PlutusConstr ;\s+cardano:constrIndex) 1/$1 0/'
    elsewhere='s/(^<urn:cardano:utxo:[0-9a-f]+:0> a cardano:Output .*?cardano:atAddress )\S+/$1_:at_key_5/ms'
    ungiven='s/cardano:hasPlutusData _:\w+_plutusData_outputDatum1 /cardano:hasNoPlutusData _:none /'
    for place in "another datum at the application|$another" "the same datum at a key|$elsewhere"; do
        for owed in "${kinds[@]}"; do booked "${place%%|*}, for another's $owed" "" key:6 "$owed" "${place#*|}"; done
        booked "${place%%|*}, a pointer" "" key:4 key:4+pointer "${place#*|}"
        booked "${place%%|*}, nothing shows the signer's address" "" key:4 key:4 "$inputs and $outputs and ${place#*|}"
    done
    booked "an output at the application with no datum (a termination booking)" "" key:4 key:6 's/^(<urn:cardano:utxo:[0-9a-f]+:0> a cardano:Output .*?)cardano:hasDatum /$1cardano:hasNoDatum /ms'
    booked "a datum that is not given, at a key" "" key:4 key:4 "$ungiven and $elsewhere"
}

# all_judged SHAPES DIR: each case judged under SHAPES, its reports in DIR, eight at a time
export -f judge
all_judged() {
    mkdir -p "$2"
    # shellcheck disable=SC2016  # the inner shell expands them
    seq "${#cases[@]}" | xargs -P 8 -I{} bash -c 'set -euo pipefail; judge "$1" "$2/{}.ttl" >"$3/{}"' _ "$1" "$work/cases" "$2" || { echo "FAIL a case was not judged" >&2; exit 2; }
}
[ "${#cases[@]}" -ge 120 ] || { echo "FAIL only ${#cases[@]} cases were built" >&2; exit 2; }
all_judged "$work/rule" "$work/judged"
all_judged "$work/no-rules" "$work/silent"
n=0
for label in "${cases[@]}"; do
    n=$((n + 1))
    got=$(cat "$work/judged/$n")
    if [ "$got" = "${want_of[$label]}" ]; then
        echo "ok   $label: $(echo "${want_of[$label]:-passes}" | paste -sd, | sed 's/,/, /g')"
    else
        fail "$label: wanted '$(echo "${want_of[$label]:-a pass}" | paste -sd,)', reported '$(echo "$got" | paste -sd,)'"
    fi
    [ ! -s "$work/silent/$n" ] || fail "$label: reported under a rule that never fires"
done

### the booking recorded before the graph gave a datum is refused, not passed unread
{ cat "$fixtures/registration-booking.unaltered.ttl"; cq-rdf overlay --in "$fixtures/registration-booking.overlay.ttl"; cq-rdf overlay --in "$fixtures/registration-booking.local-overlay.ttl"; } >"$work/older.ttl"
got=$(judge "$work/rule" "$work/older.ttl")
if [ "$got" = "0 no-datum" ]; then echo "ok   a recording that does not give the datum: no-datum"; else fail "a recording that does not give the datum: '$got'"; fi

### a booking a local network accepted, as built: the signer paid it and another key gets the refund
another=$rules/fixtures/booking-for-another/booking.ttl
at=$(perl -0ne '/<urn:cardano:utxo:[0-9a-f]+:0> a cardano:Output .*?cardano:atAddress _:70([0-9a-f]{56})Addr/s && print $1' "$another")
[ "${#at}" -eq 56 ] || { echo "FAIL the request of $another is at no script" >&2; exit 2; }
sed "s/$named/$at/g" "$fixtures/registration-booking.overlay.ttl" >"$work/another.src.ttl"
{ cat "$another"; cq-rdf overlay --in "$work/another.src.ttl"; cq-rdf overlay --in "$fixtures/registration-booking.local-overlay.ttl"; } >"$work/another.ttl"
got=$(judge "$work/rule" "$work/another.ttl")
stranger=5498007601236973ef3d082b6e7c6c92636b0d68ca23e29149e4dcd1
if [ "$got" = "0 theirs key:$stranger" ]; then echo "ok   a booking a local network accepted, which refunds another key: theirs"; else fail "a booking a local network accepted, which refunds another key: '$got'"; fi
got=$(judge "$work/no-rules" "$work/another.ttl")
[ -z "$got" ] || fail "the same booking: reported under a rule that never fires"

### no part of the reading is idle: with it edited out of one constraint, that constraint alone judges a case otherwise
# alone CONSTRAINT [NAME]: the rule with that constraint only, with the edit NAME made in it; nothing when the edit does not apply there
alone() {
    constraint=$1 name=${2:-} perl -0ne '
        my ($head, @parts) = split /(?=^  sh:sparql \[)/m;
        my $shown = sub { my $where = shift; s/^        FILTER NOT EXISTS \{\n(?:(?!^        \}).)*?\Q$where\E(?:(?!^        \}\n).)*^        \}\n//ms };
        my $seen = sub { my $where = shift; s/^          FILTER NOT EXISTS \{\n(?:(?!^          \}).)*?\Q$where\E(?:(?!^          \}\n).)*^          \}\n//ms };
        my %edits = (
            "the address of an output" => sub { $shown->("\$this cardano:hasOutput ?shown") },
            "the address of an input" => sub { $shown->("\$this cardano:hasInput ?shown") },
            "a staking part that is not asked" => sub { s/^ *FILTER NOT EXISTS \{ \?ownAddress cardano:hasStakeCredential [^\n]*\n//mg },
            "a pointer of the signer" => sub { s/^ *FILTER NOT EXISTS \{ \?ownAddress cardano:hasStakePointer [^\n]*\n//mg },
            "that the overlay names the address" => sub { s/^ *\?ownEntity a cardano:Entity ; rdfs:label \?ownText [^\n]*\n//mg },
            "that the signer was seen" => sub { s/^        FILTER NOT EXISTS \{\n          \$this a cardano:Transaction \..*?^        \}\n//ms },
            "the outputs that show the signer" => sub { $seen->("\$this cardano:hasOutput ?shown") },
            "the inputs that show the signer" => sub { $seen->("\$this cardano:hasInput ?shown") },
            "the bytes of a payment part" => sub { s/("Payment\w+" ; cardano:bytesHex) \?refundHash/$1 ?anyHash/g },
            "the bytes of a staking part" => sub { s/("Stake\w+" ; cardano:bytesHex) \?refundStakingHash/$1 ?anyHash/g },
            "the kind of a payment part" => sub { s/cardano:leafType "Payment\w+"/cardano:leafType ?anyKind/g },
            "the kind of a staking part" => sub { s/cardano:leafType "Stake\w+"/cardano:leafType ?anyStakeKind/g },
            "the kind of the payment part of a refund" => sub { s/(\?refundPayment a cardano:PlutusConstr) ; cardano:constrIndex [01]/$1/g },
            "the kind of the staking part of a refund" => sub { s/(\?refundStaking a cardano:PlutusConstr) ; cardano:constrIndex [01]/$1/g },
            "that a refund has a staking part or none" => sub { s/(\?refundStake a cardano:PlutusConstr) ; cardano:constrIndex 1/$1/g },
            "that a payment part is a key or a script" => sub { s/^ *FILTER \(\?refundKind = 0 \|\| \?refundKind = 1\)\n//mg },
            "that a staking part is a key or a script" => sub { s/^ *FILTER \(\?refundStakingKind = 0 \|\| \?refundStakingKind = 1\)\n//mg },
            "the script an output is at" => sub { s/^ *\?script a cardano:Entity ; rdfs:label "ckeri\.application" [^\n]*\n//mg },
            "the kind of a datum" => sub { s/(\?request a cardano:PlutusConstr) ; cardano:constrIndex 1/$1/g });
        $_ = $parts[$ENV{constraint} - 1];
        if ($ENV{name}) {
            my $edit = $edits{$ENV{name}} or die "no edit $ENV{name}\n";
            my $before = $_;
            $edit->();
            exit if $_ eq $before;
        }
        s/;\s*\z/.\n/;
        print $head, $_' "$rule"
}
# otherwise SHAPES DIR CASE: end the search when the case is judged otherwise under SHAPES than DIR holds, and say which; a case that is not judged ends it too, with a file SHAPES.failed
otherwise() {
    local got
    got=$(judge "$1" "$work/cases/$3.ttl") || { touch "$1.failed"; exit 255; }
    [ "$got" = "$(cat "$2/$3")" ] || { echo "$3" >>"$1.found"; exit 255; }
}
export -f otherwise
export work
constraints=$(grep -c '^  sh:sparql \[' "$rule")
names=("the address of an output" "the address of an input" "a staking part that is not asked" "a pointer of the signer" "that the overlay names the address" "that the signer was seen"
    "the outputs that show the signer" "the inputs that show the signer" "the bytes of a payment part" "the bytes of a staking part" "the kind of a payment part" "the kind of a staking part"
    "the kind of the payment part of a refund" "the kind of the staking part of a refund" "that a refund has a staking part or none" "that a payment part is a key or a script" "that a staking part is a key or a script"
    "the script an output is at" "the kind of a datum")
edited=0
declare -A used
for constraint in $(seq "$constraints"); do
    dir=$work/alone/$constraint
    mkdir -p "$dir/rule"
    alone "$constraint" >"$dir/rule/rule.shacl.ttl"
    message=$(sed -n 's/^ *sh:message "\([^"]*\)".*/\1/p' "$dir/rule/rule.shacl.ttl" | cut -c1-140)
    all_judged "$dir/rule" "$dir/judged"
    [ -n "$(find "$dir/judged" -type f -size +0 -print -quit)" ] || fail "no case is reported by: $message"
    for name in "${names[@]}"; do
        edit=$dir/${name// /-}
        mkdir -p "$edit"
        alone "$constraint" "$name" >"$edit/rule.shacl.ttl"
        [ -s "$edit/rule.shacl.ttl" ] || continue
        edited=$((edited + 1))
        used[$name]=1
        # shellcheck disable=SC2016  # the inner shell expands them
        seq "${#cases[@]}" | xargs -P 8 -I{} bash -c 'otherwise "$1" "$2" {}' _ "$edit" "$dir/judged" 2>"$edit.log" || true
        [ ! -e "$edit.failed" ] || { cat "$edit.log" >&2; echo "FAIL a case was not judged without $name by: $message" >&2; exit 2; }
        if [ -s "$edit.found" ]; then
            echo "ok   without $name (control), judged otherwise: ${cases[$(head -1 "$edit.found") - 1]}; by: $message"
        else
            fail "without $name, every case is judged the same by: $message"
        fi
    done
done
for name in "${names[@]}"; do [ -n "${used[$name]:-}" ] || fail "no constraint has $name to leave out"; done
[ "$constraints" -eq 11 ] && [ "$edited" -ge 70 ] || fail "$edited edits of $constraints constraints ran: the rule is read in other places than this check knows"

if [ "$failures" -ne 0 ]; then
    echo "$failures failures" >&2
    exit 1
fi
echo "the refund address of a booking: ${#cases[@]} transactions are judged as they must be; $edited edits of the reading, one at a time, each change a judgment"
