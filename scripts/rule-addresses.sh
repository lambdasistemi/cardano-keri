#!/usr/bin/env bash
# The addresses the checks of the rules write into a graph; sourced by check-refund-address-rule.sh and check-booking-refund-rule.sh.
#
# An address is written KIND:DIGIT[+STAKE]: `key:1+key:7` is the payment key 11…1 with the staking key 77…7, `script:1` the payment script 11…1 alone, `key:1+pointer` a key with a pointer.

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
