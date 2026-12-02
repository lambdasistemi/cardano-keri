#!/usr/bin/env bash
# the five registry commands take Singular's signer and provider spellings and end as Singular's command line ends.
# usage: scripts/check-ckeri-signer-flags.sh <ckeri>
#
# For each command: a valid native line is run first and must not be refused by the reader (so a refusal below can only be the
# varied option's); then each refusal is checked in full: nothing on standard output, the exit status, the first standard error line
# in full, a usage block, and the last line `Try 'ckeri registry <verb> --help'.` Taken bundle: status 10, bytes kept, nothing created.
# Not here (they need the staged run): a completed external bundle, status 19.
set -uo pipefail
ckeri=${1:?usage: check-ckeri-signer-flags.sh <ckeri>}
ckeri=$(realpath -- "$ckeri")
failed=0
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch" || exit 2
: >payment.skey

ref=aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3
script_address=addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822
payer=addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d
common=(--blueprint "$scratch/plutus.json" --release-identity "$scratch/identity.json" --reference-record "$scratch/references.json")
provider=(--koios-url http://koios.invalid --network-magic 42)

# the valid native line of each command, without a signer and without the provider
native() {
    case $1 in
        deploy) printf '%s\0' registry deploy --blueprint "$scratch/plutus.json" --release-identity-out "$scratch/o1.json" --reference-record-out "$scratch/o2.json" \
                    --registration-cost 1000000 --minimum-tip 500000 --process-time 90000 --booking-width 5000 \
                    --deposit 1000000000 --freeze-bond 5000000 --premium 2000000 --minimum-ada 2000000 --termination-carrier 1500000 ;;
        register) printf '%s\0' registry register "${common[@]}" --kli-export "$scratch/export.cesr" ;;
        advance) printf '%s\0' registry advance "${common[@]}" --aid Dexample --rotation-export "$scratch/rotation.cesr" ;;
        fold) printf '%s\0' registry fold "${common[@]}" --pending "$ref" ;;
        return) printf '%s\0' registry return "${common[@]}" --request "$ref" ;;
    esac
}

# run <outvar-prefix> <command...>: sets run_out, run_err, run_code
run() {
    run_out=$("$@" 2>"$scratch/err"); run_code=$?
    run_err=$(<"$scratch/err")
}

fail() { printf 'FAIL %s\n' "$*" >&2; failed=1; }

# control <verb>: the native line with a native signer and the provider is not refused by the reader
control() {
    local verb=$1 line
    mapfile -d '' line < <(native "$verb")
    run "$ckeri" "${line[@]}" --wallet-skey payment.skey "${provider[@]}"
    if [[ $run_code -eq 2 || $run_err == *"Missing option"* || $run_err == *"is not a flag singular reads"* ]]; then
        fail "$verb: the valid native line is refused by the reader (exit $run_code): $(head -n 1 <<<"$run_err")"
        return 1
    fi
    printf 'ok   %s: the valid native line passes the reader\n' "$verb"
}

# refused <verb> <name> <first-line-text> <extra args...>: the whole public output of one refusal
refused() {
    local verb=$1 name=$2 text=$3 line lines last
    shift 3
    mapfile -d '' line < <(native "$verb")
    run "$ckeri" "${line[@]}" "$@"
    mapfile -t lines <<<"$run_err"
    last=${lines[${#lines[@]}-1]}
    local ok=1
    [[ -z $run_out ]] || { fail "$verb $name: standard output is not empty: $run_out"; ok=0; }
    [[ $run_code -eq 2 ]] || { fail "$verb $name: exit $run_code, want 2"; ok=0; }
    [[ ${lines[0]} == "ckeri: $text" || ${lines[0]} == "singular: $text" ]] || { fail "$verb $name: first line is '${lines[0]}', want '$text' behind the program name"; ok=0; }
    [[ ${#lines[@]} -ge 3 ]] || { fail "$verb $name: no usage block between the diagnostic and the hint (${#lines[@]} lines)"; ok=0; }
    [[ $last == "Try 'ckeri registry $verb --help'." ]] || { fail "$verb $name: last line is '$last', want the --help hint"; ok=0; }
    [[ $ok -eq 1 ]] && printf 'ok   %s: %s\n' "$verb" "$name"
}

for verb in deploy register advance fold return; do
    control "$verb" || continue
    refused "$verb" "a key file and a vault" "--vault cannot be combined with --wallet-skey: a write takes exactly one signer" \
        --wallet-skey payment.skey --vault w.vault "${provider[@]}"
    refused "$verb" "a descriptor without a vault" "--passphrase-fd is meaningless without --vault: name the vault too" \
        --wallet-skey payment.skey --passphrase-fd 3 "${provider[@]}"
    refused "$verb" "the main network by magic" "mainnet is not supported" \
        --wallet-skey payment.skey --koios-url http://koios.invalid --network-magic 764824073
    refused "$verb" "a payer that pays a script" "--wallet-address $script_address pays a script, not a payment key: the bundle's signer must be a payment key" \
        --wallet-address "$script_address" --bundle "$scratch/new.bundle" "${provider[@]}"
    for spelling in --signing-key-file --funding-address --timeout-seconds; do
        refused "$verb" "$spelling is not a flag singular reads" "$spelling is not a flag singular reads" \
            --wallet-skey payment.skey "${provider[@]}" "$spelling" value
    done
    refused "$verb" "--node-socket was removed" "--node-socket was removed: singular uses Koios through --koios-url and optional --koios-token-file" \
        --wallet-skey payment.skey "${provider[@]}" --node-socket node.socket
    # a taken bundle: status 10, the bytes kept, nothing created; the refusal comes before any staging
    printf 'bytes of an earlier bundle' >"$scratch/taken.bundle"
    before=$(find "$scratch" | sort | xargs sha256sum 2>/dev/null | sha256sum)
    mapfile -d '' line < <(native "$verb")
    run "$ckeri" "${line[@]}" --wallet-address "$payer" --bundle "$scratch/taken.bundle" "${provider[@]}"
    after=$(find "$scratch" | sort | xargs sha256sum 2>/dev/null | sha256sum)
    if [[ $run_code -eq 10 && $run_err == *"the bundle file $scratch/taken.bundle already exists: name a new file, the bundle is created exclusively"* && $before == "$after" ]]; then
        printf 'ok   %s: a taken bundle ends 10, the bytes and the directory are as they were\n' "$verb"
    else
        fail "$verb: a taken bundle: exit $run_code (want 10), directory unchanged: $([[ $before == "$after" ]] && echo yes || echo no), stderr: $(head -n 1 <<<"$run_err")"
    fi
    rm -f "$scratch/taken.bundle"
done

# the supplied-state fold is retired; fold takes --pending only. Each retired option is isolated against the nominal fold line.
for option in --snapshot --snapshot-out; do
    refused fold "$option is retired" "$option is not a flag singular reads" --wallet-skey payment.skey "${provider[@]}" "$option" "$scratch/snapshot.json"
done
mapfile -d '' line < <(native fold)
run "$ckeri" "${line[@]}" --wallet-skey payment.skey "${provider[@]}" --request "$ref"
mapfile -t lines <<<"$run_err"
if [[ $run_code -eq 2 && -z $run_out && ( ${lines[0]} == "ckeri: --request is not accepted by "* || ${lines[0]} == "singular: --request is not accepted by "* ) \
      && ${lines[0]} != *invalid* && ${lines[0]} != *recogni* && ${lines[${#lines[@]}-1]} == "Try 'ckeri registry fold --help'." ]]; then
    printf 'ok   fold: --request is retired (not accepted by fold)\n'
else
    fail "fold: --request: exit $run_code (want 2), first line '${lines[0]}' (want it to say the option is not accepted by fold, not that its value is invalid)"
fi
# return keeps --request: the nominal return line carries it and passes the reader (checked by its control above)
exit $failed
