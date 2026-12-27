#!/usr/bin/env bash
# How rules/nothing-but-payments.shacl.ttl reads the address a refund is owed to: the whole of it, its staking key or script included. Run by cq-rdf over the return and the conviction of
# rules/fixtures/signer, each with the owed address, the payments and the payer replaced (issue 769).
#
# The cases are the rows of the table in lean/CardanoKeri/Signer/WholeAddressControls.lean, and what a graph can hold beside them: a staking script with the bytes of the staking key, a pointer, a
# payment script. An address is written KIND:DIGIT[+STAKE]: `key:1+key:7` is the payment key 11…1 with the staking key 77…7.
#
# Controls: the same cases pass under a rule that never fires; and for each place where the rule reads a staking part, the rule with that place edited out judges a case wrongly.
#
# Usage: check-refund-address-rule.sh RULES_DIR
set -euo pipefail

rules=${1:?usage: check-refund-address-rule.sh RULES_DIR}
fixtures=$rules/fixtures/signer
rule=$rules/nothing-but-payments.shacl.ttl
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
mkdir "$work/rule" "$work/no-rules" "$work/cases"
cp "$rule" "$work/rule/"
cp "$rules/fixtures/never-fires.shacl.ttl" "$work/no-rules/"

fail() {
    echo "FAIL $*" >&2
    failures=$((failures + 1))
}

# judge SHAPES GRAPH: what is reported, one "WHERE WHAT" a line, sorted: the index of the output, `return` for a spent request, `step` for the transaction, and a word for the message. Nothing when
# the graph conforms. A run that neither conforms nor reports ends the check.
judge() {
    local status=0 report
    report=$(cq-rdf shacl --shapes "$1" <"$2" 2>&1) || status=$?
    case $status in
    0) ;;
    1)
        grep -Eq 'sh:conforms +false' <<<"$report" || { echo "$report" >&2; exit 2; }
        perl -e '
            my @words = (
                [qr/an output pays a return to an address the request does not name/, "another-address"],
                [qr/a payment carries a token or a stake reference/, "token-or-stake"],
                [qr/a return is not paid at the refund address its request names/, "unpaid"],
                [qr/a return does not pay its refund address exactly what it owes/, "amount"],
                [qr/an output repays a request whose refund address cannot be read/, "unreadable"],
                [qr/at the payer.s payment key is at an address other than the payer.s own/, "payers-key-elsewhere"],
                [qr/the checkpoint refund of a conviction is not at the refund address/, "another-address"],
                [qr/the checkpoint refund of a conviction is missing/, "unpaid"],
                [qr/the amount of a return.s refund cannot be checked: the configuration record/, "no-configuration-record"],
                [qr/the amount of a return.s refund cannot be checked: the overlay does not name/, "no-configuration-token"],
                [qr/the amount of a return.s refund cannot be checked: the request names another registry/, "another-registry"],
                [qr/it carries no datum/, "no-datum"]);
            local $/; my $report = <STDIN>;
            for my $result (split /sh:result \[/, $report) {
                my ($message) = $result =~ /sh:resultMessage "([^"]*)"/ or next;
                my ($index) = $result =~ /sh:value <urn:cardano:utxo:[0-9a-f]+:(\d+)>/;
                my $where = defined $index ? $index : $message =~ /^a return / ? "return" : "step";
                my ($word) = map { $$_[1] } grep { $message =~ $$_[0] } @words;
                print "$where ", $word // "other:$message", "\n";
            }' <<<"$report" | sort -u
        ;;
    *)
        echo "$report" >&2
        exit 2
        ;;
    esac
}

digits() { printf "$1%.0s" $(seq 56); }

# address SPEC: the Turtle of the address SPEC, whose node is _:at_SPEC with every sign replaced by _. Its text is SPEC itself: the rule only compares it with the text of the payer's address.
address() {
    local spec=$1 node payment kind stake='' stake_kind='' nibble hash id
    node=_:at_${spec//[^a-z0-9]/_}
    payment=${spec%%+*}
    kind=${payment%%:*}
    hash=$(digits "${payment#*:}")
    [ "$payment" = "$spec" ] || stake=${spec#*+}
    stake_kind=${stake%%:*}
    case $kind,$stake_kind in
    key,) nibble=6 ;; script,) nibble=7 ;;
    key,key) nibble=0 ;; script,key) nibble=1 ;; key,script) nibble=2 ;; script,script) nibble=3 ;;
    key,pointer) nibble=4 ;; script,pointer) nibble=5 ;;
    esac
    local -A payments=([key]=PaymentKey [script]=PaymentScript) stakes=([key]=StakeKey [script]=StakeScript)
    echo "$node a cardano:Address ; cardano:bech32 \"$spec\" ; cardano:network 0 ; cardano:hasPaymentCredential ${node}_payment ."
    id="<urn:cardano:id:${payments[$kind]}:$hash>"
    echo "${node}_payment a cardano:PaymentCredential ; cardano:hasIdentifier $id ."
    echo "$id a cardano:Identifier ; cardano:leafType \"${payments[$kind]}\" ; cardano:bytesHex \"$hash\" ."
    case $stake_kind in
    key | script)
        echo "$node cardano:hasStakeCredential ${node}_stake ; cardano:addressBytesHex \"${nibble}0$hash$(digits "${stake#*:}")\" ."
        id="<urn:cardano:id:${stakes[$stake_kind]}:$(digits "${stake#*:}")>"
        echo "${node}_stake a cardano:StakeCredential ; cardano:hasIdentifier $id ."
        echo "$id a cardano:Identifier ; cardano:leafType \"${stakes[$stake_kind]}\" ; cardano:bytesHex \"$(digits "${stake#*:}")\" ."
        ;;
    pointer)
        echo "$node cardano:hasStakePointer ${node}_pointer ; cardano:addressBytesHex \"${nibble}0${hash}010000\" ."
        echo "${node}_pointer a cardano:StakePointer ; cardano:pointerSlot 1 ; cardano:pointerTransactionIndex 0 ; cardano:pointerCertificateIndex 0 ."
        ;;
    '') echo "$node cardano:addressBytesHex \"${nibble}0$hash\" ." ;;
    esac
}
# address_datum NODE SPEC: the Turtle of the same address as the datum of a request holds it, at NODE.
address_datum() {
    local node=$1 spec=$2 payment stake='' kind
    local -A index=([key]=0 [script]=1)
    payment=${spec%%+*}
    [ "$payment" = "$spec" ] || stake=${spec#*+}
    echo "$node a cardano:PlutusConstr ; cardano:constrIndex 0 ; cardano:hasField ${node}_0 ; cardano:hasField ${node}_1 ."
    echo "${node}_0 cardano:fieldIndex 0 ; cardano:fieldValue ${node}_payment ."
    echo "${node}_1 cardano:fieldIndex 1 ; cardano:fieldValue ${node}_stake ."
    credential_datum "${node}_payment" "${index[${payment%%:*}]}" "$(digits "${payment#*:}")"
    kind=${stake%%:*}
    case $kind in
    '') echo "${node}_stake a cardano:PlutusConstr ; cardano:constrIndex 1 ." ;;
    *)
        echo "${node}_stake a cardano:PlutusConstr ; cardano:constrIndex 0 ; cardano:hasField ${node}_some . ${node}_some cardano:fieldIndex 0 ; cardano:fieldValue ${node}_reference ."
        if [ "$kind" = pointer ]; then
            echo "${node}_reference a cardano:PlutusConstr ; cardano:constrIndex 1 ; cardano:hasField ${node}_slot . ${node}_slot cardano:fieldIndex 0 ; cardano:fieldValue ${node}_slot_value ."
            echo "${node}_slot_value a cardano:PlutusInteger ; cardano:integerValue 1 ."
        else
            echo "${node}_reference a cardano:PlutusConstr ; cardano:constrIndex 0 ; cardano:hasField ${node}_inline . ${node}_inline cardano:fieldIndex 0 ; cardano:fieldValue ${node}_credential ."
            credential_datum "${node}_credential" "${index[$kind]}" "$(digits "${stake#*:}")"
        fi
        ;;
    esac
}
credential_datum() {
    echo "$1 a cardano:PlutusConstr ; cardano:constrIndex $2 ; cardano:hasField $1_0 . $1_0 cardano:fieldIndex 0 ; cardano:fieldValue $1_0v . $1_0v a cardano:PlutusBytes ; cardano:bytesHex \"$3\" ."
}
# names STEP PAYER: the overlay of STEP, then the signer's own with PAYER as the payer.
names() {
    local step=$1 payer=$2 key
    key=$(digits "$(cut -c5 <<<"$payer")")
    [ -s "$work/$step.names.ttl" ] || cq-rdf overlay --in "$fixtures/$step.overlay.ttl" >"$work/$step.names.ttl"
    cat "$work/$step.names.ttl"
    key=$key payer=$payer perl -pe 's/bytesHex "[0-9a-f]*"/bytesHex "$ENV{key}"/; s/rdfs:label "addr[^"]*"/rdfs:label "$ENV{payer}"/' "$fixtures/$step.local-overlay.ttl" >"$work/payer.src.ttl"
    cq-rdf overlay --in "$work/payer.src.ttl"
}

cases=()
declare -A graph_of want_of
# keep LABEL WANTED: a case, its graph in $work/graph.ttl; WANTED is what is to be reported, or nothing.
keep() {
    cases+=("$1")
    want_of[$1]=$2
    graph_of[$1]=$work/cases/${#cases[@]}.ttl
    mv "$work/graph.ttl" "${graph_of[$1]}"
}

### the return of a request: it owes 1013 ada, in the output 0; the payer's change is the output 1
step=request-return
tx=$(grep -oE '^<urn:cardano:tx:[0-9a-f]+>' "$fixtures/$step.unaltered.ttl" | head -1)
prefix=${tx#<urn:cardano:tx:}
prefix=_:${prefix%>}
utxo="<urn:cardano:utxo:${prefix#_:}"
owed=1013000000
# returned LABEL WANTED PAYER OWED PAYMENT...: the return with the refund address OWED and the outputs PAYMENT, each ADDRESS=AMOUNT, with `,token` for a token beside the ada and `,bare` for no
# datum. The first is the output 0, the others the outputs from 9 on.
returned() {
    local label=$1 wanted=$2 payer=$3 owner=$4 n=0 index at rest amount spec
    shift 4
    {
        # the fixture without the address of its request's refund, without its output 0, and with its change at the payer
        prefix=$prefix utxo="$utxo" change="_:at_${payer//[^a-z0-9]/_}" perl -0pe '
            s/^\Q$ENV{prefix}\E_plutusData_resolvedInputDatum1_f0v_f3v(_\w+)? .*?\.\n(?=\n|\z)//msg;
            s/^\Q$ENV{utxo}\E:0> a cardano:Output .*?\.\n(?=\n)//ms or die "no output 0\n";
            s/(^\Q$ENV{utxo}\E:1> a cardano:Output .*?cardano:atAddress )\S+/$1$ENV{change}/ms or die "no output 1\n";
        ' "$fixtures/$step.unaltered.ttl"
        echo
        address_datum "${prefix}_plutusData_resolvedInputDatum1_f0v_f3v" "$owner"
        for payment in "$@"; do
            at=${payment%%=*}
            rest=${payment#*=}
            amount=${rest%%,*}
            if [ "$n" -eq 0 ]; then index=0; else index=$((8 + n)); fi
            n=$((n + 1))
            echo "$tx cardano:hasOutput $utxo:$index> . $utxo:$index> a cardano:Output ; cardano:hasIndex $index ; cardano:atAddress _:at_${at//[^a-z0-9]/_} ; cardano:lovelace $amount ."
            case $rest in *,bare*) ;; *) echo "$utxo:$index> cardano:hasDatum ${prefix}_outputDatum1 ." ;; esac
            case $rest in *,token*) echo "$utxo:$index> cardano:hasAssetValue _:token_beside_$index . _:token_beside_$index a cardano:Asset ." ;; esac
        done
        for spec in $(printf '%s\n' "$payer" "$owner" "${@%%=*}" | sort -u); do address "$spec"; done
        names $step "$payer"
    } >"$work/graph.ttl"
    if [ -n "${edit:-}" ]; then
        perl -0pe "($edit)"' or die "the edit changed nothing\n"' "$work/graph.ttl" >"$work/edited.ttl"
        mv "$work/edited.ttl" "$work/graph.ttl"
    fi
    keep "$label" "$wanted"
}
nl=$'\n'
staked=key:4+key:7
returned "owed to a key alone, paid there" "" key:6 key:4 key:4=$owed
returned "owed to an address with a staking key, paid there" "" key:6 $staked $staked=$owed
returned "the same in two payments" "" key:6 $staked $staked=1000000000 $staked=13000000
returned "owed to an address with a staking script, paid there" "" key:6 key:4+script:7 key:4+script:7=$owed
returned "owed to a script with a staking key, paid there" "" key:6 script:4+key:7 script:4+key:7=$owed
returned "owed to a script with a staking script, paid there" "" key:6 script:4+script:7 script:4+script:7=$owed
returned "owed to a script alone, paid there" "" key:6 script:4 script:4=$owed
returned "owed to an address with a staking key, paid at the key alone" "0 another-address${nl}return unpaid" key:6 $staked key:4=$owed
returned "the same, paid with another staking key" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 $staked key:4+key:8=$owed
returned "the same, paid with a staking script of the same bytes" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 $staked key:4+script:7=$owed
returned "owed to a staking script, paid with a staking key of the same bytes" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 key:4+script:7 $staked=$owed
returned "owed to an address with a staking key, paid at a script of the key's bytes" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 $staked script:4+key:7=$owed
returned "owed to an address with a staking key, paid at another key" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 $staked key:5+key:7=$owed
returned "owed to an address with a staking key, paid at a pointer" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 $staked key:4+pointer=$owed
returned "owed to a key alone, paid with a staking key" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 key:4 $staked=$owed
returned "owed to a key alone, paid at a pointer" "0 another-address${nl}0 token-or-stake${nl}return unpaid" key:6 key:4 key:4+pointer=$owed
returned "owed to an address with a staking key, one lovelace less" "return amount" key:6 $staked $staked=$((owed - 1))
returned "owed to an address with a staking key, one lovelace more" "return amount" key:6 $staked $staked=$((owed + 1))
returned "paid in full, and more with another staking key" "9 another-address${nl}9 token-or-stake" key:6 $staked $staked=$owed key:4+key:8=5000000
returned "the same, more with a staking script of the same bytes" "9 another-address${nl}9 token-or-stake" key:6 $staked $staked=$owed key:4+script:7=5000000
returned "the same, more at a script of the key's bytes" "9 another-address${nl}9 token-or-stake" key:6 $staked $staked=$owed script:4+key:7=5000000
returned "owed to a key alone, paid in full, and more with a staking key" "9 another-address${nl}9 token-or-stake" key:6 key:4 key:4=$owed key:4+key:8=5000000
returned "the same, more at a pointer" "9 another-address${nl}9 token-or-stake" key:6 key:4 key:4=$owed key:4+pointer=5000000
returned "paid in full, and more there with no datum" "9 no-datum${nl}9 token-or-stake" key:6 $staked $staked=$owed $staked=5000000,bare
returned "owed to an address with a staking key, paid with a token beside" "0 token-or-stake${nl}return unpaid" key:6 $staked $staked=$owed,token
returned "owed to a pointer, paid there" "0 another-address${nl}0 token-or-stake${nl}0 unreadable${nl}return unpaid" key:6 key:4+pointer key:4+pointer=$owed
# the payer is owed the refund: the amount is free at the payer's own whole address, and at the payer's key alone; at the payer's key with a stranger's staking key it is exact
returned "owed to the payer's whole address, one lovelace more" "" $staked $staked $staked=$((owed + 1))
returned "owed to the payer's key alone, one lovelace more" "" key:4 key:4 key:4=$((owed + 1))
returned "owed to the payer's key alone, the payer has a staking key, one lovelace more" "" $staked key:4 key:4=$((owed + 1))
returned "owed to the payer's key with a stranger's staking key" "" key:4+key:8 $staked $staked=$owed
returned "the same, one lovelace more" "return amount" key:4+key:8 $staked $staked=$((owed + 1))
returned "the same, with a token beside" "0 payers-key-elsewhere${nl}return unpaid" key:4+key:8 $staked $staked=$owed,token
returned "owed to the payer's key with a staking key, the payer has none" "" key:4 $staked $staked=$owed
returned "the same, a lovelace more" "return amount" key:4 $staked $staked=$((owed + 1))
returned "the same, paid at the payer's key alone" "return unpaid" key:4 $staked key:4=$owed
returned "owed to the payer's key and staking key as a script, one lovelace more" "return amount" $staked key:4+script:7 key:4+script:7=$((owed + 1))
returned "owed to a script of the payer's bytes, one lovelace more" "return amount" $staked script:4+key:7 script:4+key:7=$((owed + 1))
# at the payer's key, with a staking part that is not the payer's: passed only when it is the whole owed address
returned "owed to the payer's key alone, paid there with a staking key" "0 another-address${nl}0 payers-key-elsewhere" key:4 key:4 key:4+key:8=$owed
returned "owed to the payer's key alone, paid there at a pointer" "0 another-address${nl}0 payers-key-elsewhere" key:4 key:4 key:4+pointer=$owed
returned "owed to the payer's key with a staking key, paid there with another" "0 another-address${nl}0 payers-key-elsewhere${nl}return unpaid" key:4 $staked key:4+key:8=$owed
returned "owed to the payer's key with a staking script, paid there with a staking key of the same bytes" "0 another-address${nl}0 payers-key-elsewhere${nl}return unpaid" key:4 key:4+script:7 $staked=$owed
returned "owed to a script of the payer's bytes, paid at the payer's key" "0 another-address${nl}0 payers-key-elsewhere${nl}return unpaid" key:4 script:4+key:7 $staked=$owed
returned "owed to a stranger, and more at the payer's key with a stranger's staking key" "9 another-address${nl}9 payers-key-elsewhere" key:6 $staked $staked=$owed key:6+key:8=5000000

# what the exact amount is read from is asked for in the same cases as the amount: not at the payer's own whole address, and at the payer's key with a stranger's staking key
# shellcheck disable=SC2016  # perl reads the group of the last edit
for missing in 'no-configuration-token|s/rdfs:label "ckeri.registry-configuration"/rdfs:label "removed"/g' \
    'no-configuration-record|s/cardano:hasReferenceInput /cardano:hasNoReferenceInput /g' \
    'another-registry|s/(resolvedInputDatum1_f0v_f0v_f1v a cardano:PlutusBytes ;\s+cardano:bytesHex ")[^"]*/${1}00/'; do
    edit=${missing#*|}
    word=${missing%%|*}
    returned "owed to the payer's whole address, $word" "" $staked $staked $staked=$owed
    returned "owed to the payer's key with a stranger's staking key, $word" "step $word" key:4+key:8 $staked $staked=$owed
    returned "owed to the payer's key and staking key as a script, $word" "step $word" $staked key:4+script:7 key:4+script:7=$owed
    returned "owed to a script of the payer's bytes, $word" "step $word" $staked script:4+key:7 script:4+key:7=$owed
done
edit=

### the refund of a convicted checkpoint: 6 ada at the committed address, in the output 3; the output 0 of the fixture is reported whatever the case (its file names it)
step=checkpoint-convict
convicted() {
    local label=$1 wanted=$2 payer=$3 owner=$4 paid=$5 bytes spec
    bytes=$(address "$owner" | grep -o 'addressBytesHex "[^"]*"' | cut -d'"' -f2)
    {
        bytes=$bytes paid=_:at_${paid//[^a-z0-9]/_} change="_:at_${payer//[^a-z0-9]/_}" perl -0pe '
            s/(resolvedInputDatum3_f0v_f6v a cardano:PlutusBytes ;\s+cardano:bytesHex ")[^"]*/$1$ENV{bytes}/ or die "no committed address\n";
            s/(^<urn:cardano:utxo:[0-9a-f]+:3> a cardano:Output .*?cardano:atAddress )\S+/$1$ENV{paid}/ms or die "no output 3\n";
            s/(^<urn:cardano:utxo:[0-9a-f]+:4> a cardano:Output .*?cardano:atAddress )\S+/$1$ENV{change}/ms or die "no output 4\n";
        ' "$fixtures/$step.unaltered.ttl"
        echo
        for spec in $(printf '%s\n' "$payer" "$owner" "$paid" | sort -u); do address "$spec"; done
        names $step "$payer"
    } >"$work/graph.ttl"
    keep "$label" "0 no-datum${wanted:+$nl$wanted}"
}
convicted "a conviction's refund owed to a key alone, paid there" "" key:6 key:4 key:4
convicted "a conviction's refund owed to an address with a staking key, paid there" "" key:6 $staked $staked
convicted "a conviction's refund owed to an address with a staking script, paid there" "" key:6 key:4+script:7 key:4+script:7
convicted "a conviction's refund paid with another staking key" "3 another-address${nl}step unpaid" key:6 $staked key:4+key:8
convicted "a conviction's refund paid at the key alone" "3 another-address${nl}step unpaid" key:6 $staked key:4
convicted "a conviction's refund owed to the payer's key with a staking key, the payer has none" "" key:4 $staked $staked
convicted "a conviction's refund paid at the payer's key with a stranger's staking key" "3 payers-key-elsewhere${nl}step unpaid" key:4+key:9 $staked key:4+key:8

# all_judged SHAPES DIR: each case judged under SHAPES, its reports in DIR, eight at a time
export -f judge
all_judged() {
    mkdir -p "$2"
    # shellcheck disable=SC2016  # the inner shell expands them
    seq "${#cases[@]}" | xargs -P 8 -I{} bash -c 'set -euo pipefail; judge "$1" "$2/{}.ttl" >"$3/{}"' _ "$1" "$work/cases" "$2" || { echo "FAIL a case was not judged" >&2; exit 2; }
}
[ "${#cases[@]}" -ge 62 ] || { echo "FAIL only ${#cases[@]} cases were built" >&2; exit 2; }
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

### no reading of an address is idle: with it edited out of one constraint, that constraint alone judges a case otherwise
# alone CONSTRAINT [NAME]: the rule with that constraint only, with the edit NAME made in it; nothing when the edit does not apply there
alone() {
    constraint=$1 name=${2:-} perl -0ne '
        my ($head, @parts) = split /(?=^  sh:sparql \[)/m;
        my %edits = (
            "a staking part that is not owed" => sub { s/^ *FILTER NOT EXISTS \{ \?refundStake cardano:constrIndex 1 \. [^\n]*\n//mg },
            "a staking part that is owed" => sub { s/^( *)FILTER NOT EXISTS \{\n *\?refundStake cardano:constrIndex \?refundStakeGiven \..*?^\1\}\n//msg },
            "the kind of a staking part" => sub { s/^ *FILTER \(\?refundStakingKind = [01] \|\| \?(?:whole|payers)StakeKind = "\w+"\)\n//mg },
            "the kind of a payment part" => sub { s/^ *FILTER \(\?refundKind = [01] \|\| \?(?:whole|payers)Kind = "\w+"\)\n//mg },
            "a pointer" => sub { s/^ *FILTER NOT EXISTS \{ \?\w+ cardano:hasStakePointer \?wholePointer \}\n//mg });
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
constraints=$(grep -c '^  sh:sparql \[' "$rule")
read_alone=0
edited=0
for constraint in $(seq "$constraints"); do
    dir=$work/alone/$constraint
    mkdir -p "$dir/rule"
    alone "$constraint" >"$dir/rule/rule.shacl.ttl"
    # the constraints that read the parts of an owed address
    grep -Eq '\?wholePayment |\?refundStakingKind ' "$dir/rule/rule.shacl.ttl" || continue
    message=$(sed -n 's/^ *sh:message "\([^"]*\)".*/\1/p' "$dir/rule/rule.shacl.ttl" | cut -c1-110)
    all_judged "$dir/rule" "$dir/judged"
    read_alone=$((read_alone + 1))
    [ -n "$(find "$dir/judged" -type f -size +0 -print -quit)" ] || fail "no case is reported by: $message"
    for name in "a staking part that is not owed" "a staking part that is owed" "the kind of a staking part" "the kind of a payment part" "a pointer"; do
        edit=$dir/${name// /-}
        mkdir -p "$edit"
        alone "$constraint" "$name" >"$edit/rule.shacl.ttl"
        [ -s "$edit/rule.shacl.ttl" ] || continue
        edited=$((edited + 1))
        all_judged "$edit" "$edit.judged"
        status=0
        differing=$(diff -rq "$dir/judged" "$edit.judged") || status=$?
        case $status in
        0) fail "without $name, every case is judged the same by: $message" ;;
        1) echo "ok   without $name (control): $(wc -l <<<"$differing") cases are judged otherwise by: $message" ;;
        *) echo "FAIL the judgments could not be compared" >&2; exit 2 ;;
        esac
    done
done
[ "$read_alone" -ge 9 ] && [ "$edited" -ge 33 ] || fail "only $edited edits of $read_alone constraints ran: the rule reads the parts of an address in fewer places than this check knows"

if [ "$failures" -ne 0 ]; then
    echo "$failures failures" >&2
    exit 1
fi
echo "the address of a refund: ${#cases[@]} transactions are judged as they must be; $edited edits of how its parts are read, one at a time, each change a judgment"
