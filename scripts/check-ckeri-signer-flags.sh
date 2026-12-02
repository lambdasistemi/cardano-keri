#!/usr/bin/env bash
# the five registry commands take Singular's signer and provider spellings and end as Singular's
# command line ends. Run against the packaged binary: scripts/check-ckeri-signer-flags.sh <ckeri>.
# It checks what the library-level spec cannot: the printed refusal, its hints and the exit status of the real process.
# Not covered here (they need the staged run): a taken bundle ends 10 and a completed external bundle ends 19.
set -uo pipefail
ckeri=${1:?usage: check-ckeri-signer-flags.sh <ckeri>}
failed=0
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# expect <name> <exit> <stderr-line-prefix> -- <command...>: the exit status and the first stderr line
expect() {
    local name=$1 want=$2 prefix=$3
    shift 4
    local err code first
    err=$("$@" 2>&1 >/dev/null) ; code=$?
    first=$(printf '%s\n' "$err" | head -n 1)
    if [[ $code -ne $want || $first != "$prefix"* ]]; then
        printf 'FAIL %s: exit %s (want %s); first stderr line: %s (want it to start with: %s)\n' "$name" "$code" "$want" "$first" "$prefix" >&2
        failed=1
    else
        printf 'ok   %s\n' "$name"
    fi
}

common=(--koios-url http://koios.invalid --network-magic 42 --blueprint "$scratch/plutus.json" \
        --release-identity "$scratch/identity.json" --reference-record "$scratch/references.json" --request aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3)
for command in register return; do
    expect "$command: a key file and a vault are one signer too many" 2 \
        "singular: --vault cannot be combined with --wallet-skey: a write takes exactly one signer" -- \
        "$ckeri" registry "$command" "${common[@]}" --wallet-skey "$scratch/k.skey" --vault "$scratch/w.vault"
    expect "$command: a descriptor without a vault" 2 \
        "singular: --passphrase-fd is meaningless without --vault: name the vault too" -- \
        "$ckeri" registry "$command" "${common[@]}" --wallet-skey "$scratch/k.skey" --passphrase-fd 3
    expect "$command: the main network by magic" 2 \
        "singular: mainnet is not supported" -- \
        "$ckeri" registry "$command" --koios-url http://koios.invalid --network-magic 764824073 --blueprint "$scratch/plutus.json" \
        --release-identity "$scratch/identity.json" --reference-record "$scratch/references.json" --request aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3 --wallet-skey "$scratch/k.skey"
    expect "$command: an old spelling is not a flag singular reads" 2 \
        "singular: --signing-key-file is not a flag singular reads" -- \
        "$ckeri" registry "$command" "${common[@]}" --signing-key-file "$scratch/k.skey"
    expect "$command: the node socket was removed" 2 \
        "singular: --node-socket was removed" -- \
        "$ckeri" registry "$command" "${common[@]}" --wallet-skey "$scratch/k.skey" --node-socket node.socket
done

# the supplied-state fold is retired with the node socket; the fold replays public history only (--pending).
foldcommon=(--koios-url http://koios.invalid --network-magic 42 --blueprint "$scratch/plutus.json" \
            --release-identity "$scratch/identity.json" --reference-record "$scratch/references.json" --pending aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3 --wallet-skey "$scratch/k.skey")
for option in --snapshot --snapshot-out; do
    expect "fold: $option is retired (the shared parser's unknown-option refusal)" 2 \
        "singular: $option is not a flag singular reads" -- \
        "$ckeri" registry fold "${foldcommon[@]}" "$option" "$scratch/snapshot.json"
done
expect "fold: --request is retired (the fold takes --pending)" 2 \
    "singular: --request" -- \
    "$ckeri" registry fold "${foldcommon[@]}" --request aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3
exit $failed
