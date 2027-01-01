#!/usr/bin/env bash
# the six registry commands take Singular's signer and provider spellings and end as
# Singular's command line ends.
#   scripts/check-ckeri-signer-flags.sh <ckeri>      the gate, on the packaged command
#   scripts/check-ckeri-signer-flags.sh --self-test   the gate's own admission control: it must pass a conforming command and fail each
#                                                     of six wrong ones (wrong output on standard output, a fabricated usage line, a fold
#                                                     refusal naming another command, a nominal start that fails, a taken bundle that is
#                                                     edited, a taken bundle that leaves a file behind)
#
# Per command: a valid native line is run first; the gate asks that it get past the reader to the command's first read (it names the
# blueprint path given), not merely that the reader did not refuse it. Then each refusal is checked whole: standard output empty (a file
# of size 0, not a command substitution), exit 2, the first standard error line in full, `Usage: ckeri registry <verb>` as the second,
# continuation lines non-empty, `Try 'ckeri registry <verb> --help'.` as the last, and nothing else. A taken bundle ends 10 with its
# bytes kept and the working directory unchanged (captures live outside it). The fold retirement probes run only after the fold control
# passed. A completed external bundle (status 19) belongs to the staged-success gate.
set -uo pipefail

# the environment variables the shared wallet settings replaced, each with the sentence that refuses it after the words "NAME was removed: " (the setting that replaces it is in the sentence)
provider_sentence() { printf "give %s, set %s, or put the key in the wallet configuration file" "$1" "$2"; }
retired_variables=(
  "CKERI_NODE_SOCKET|ckeri reads the chain through Koios: $(provider_sentence --koios-url CWT_KOIOS_URL)"
  "CKERI_KOIOS_URL|$(provider_sentence --koios-url CWT_KOIOS_URL)"
  "CKERI_KOIOS_TOKEN_FILE|$(provider_sentence --koios-token-file CWT_KOIOS_TOKEN_FILE)"
  "CKERI_NETWORK_MAGIC|$(provider_sentence --network-magic CWT_NETWORK_MAGIC)"
  "CKERI_NETWORK_TIME|$(provider_sentence --network-time CWT_NETWORK_TIME)"
  "CKERI_SIGNING_KEY_FILE|$(provider_sentence --signing-key CWT_SIGNING_KEY)"
  "CKERI_VAULT|$(provider_sentence --signing-key-vault CWT_SIGNING_KEY_VAULT)"
  "CKERI_FUNDING_ADDRESS|the address of the signing key pays; no address is named apart from it"
  "SINGULAR_NODE_SOCKET|singular uses Koios through --koios-url and optional --koios-token-file"
  "SINGULAR_KOIOS_URL|the network and the Koios provider come from the wallet settings, as --koios-url, --koios-token-file, --network-magic and --network-time, or CWT_KOIOS_URL, CWT_KOIOS_TOKEN_FILE, CWT_NETWORK_MAGIC and CWT_NETWORK_TIME, or the wallet configuration file"
  "SINGULAR_VAULT|$(provider_sentence --signing-key-vault CWT_SIGNING_KEY_VAULT)"
  "SINGULAR_PASSPHRASE|set CWT_PASSPHRASE (a development network only), or give --passphrase-fd"
)
# the fake command reads them as one text, one entry per line
RETIRED_TEXT=$(printf "%s\n" "${retired_variables[@]}")
export RETIRED_TEXT

# the command group of a verb: the six registry commands, and the three attestation commands that spend
group_of() { case $1 in publish|mint|burn) echo attestation ;; *) echo registry ;; esac; }

gate() {
    local ckeri
    ckeri=$(realpath -- "$1")
    local failed=0
    local golden=${CKERI_GATE_GOLDEN:-$(dirname "$(realpath -- "$0")")/../offchain/cli-test/golden}
    local work cap
    work=$(mktemp -d) cap=$(mktemp -d)
    cd "$work" || return 2
    # a valid key file envelope (32 bytes), so the command can get past the signer to its first read
    printf '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820%s"}\n' "$(printf '41%.0s' {1..32})" >payment.skey
    local ref=aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899#3
    local script_address=addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822
    local mainnet_address=addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8
    local payer=addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d
    local common=(--blueprint "$work/plutus.json" --state-token aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)
    local provider=(--koios-url http://koios.invalid --network-magic 42)
    local fold_ok=0

    native() {
        case $1 in
            deploy) printf '%s\0' registry deploy --blueprint "$work/plutus.json" --release-identity-out "$work/o1.json" --reference-record-out "$work/o2.json" \
                        --registration-cost 1000000 --minimum-tip 1500000 --process-time 90000 --booking-width 5000 \
                        --max-equivocators 1 ;;
            register) printf '%s\0' registry register "${common[@]}" --kli-export "$work/export.cesr" ;;
            advance) printf '%s\0' registry advance "${common[@]}" --aid Dexample --rotation-export "$work/rotation.cesr" ;;
            lift) printf '%s\0' registry lift "${common[@]}" --aid Dexample --rotation-export "$work/rotation.cesr" ;;
            claim) printf '%s\0' registry claim "${common[@]}" --aid Dexample --rotation-export "$work/rotation.cesr" ;;
            settle) printf '%s\0' registry settle "${common[@]}" --aid Dexample ;;
            fold) printf '%s\0' registry fold "${common[@]}" --pending "$ref" ;;
            return) printf '%s\0' registry return "${common[@]}" --request "$ref" ;;
            publish) printf '%s\0' attestation publish "${common[@]}" --attestation-reference-out "$work/reference.json" ;;
            mint) printf '%s\0' attestation mint "${common[@]}" --aid Dexample --replies "$work/replies.cesr" --attestation-reference "$work/reference.json" ;;
            burn) printf '%s\0' attestation burn "${common[@]}" --token-name aabbccdd --attestation-reference "$work/reference.json" ;;
        esac
    }
    fail() { printf 'FAIL %s\n' "$*" >&2; failed=$((failed + 1)); }
    # run <command...>: the captures live in $cap, outside the tree the checks watch
    run() { "$@" >"$cap/out" 2>"$cap/err"; run_code=$?; mapfile -t err_lines <"$cap/err"; }
    tree_digest() { (cd "$work" && find . -type f | LC_ALL=C sort | while read -r f; do printf '%s %s\n' "$f" "$(sha256sum <"$f")"; done; find . | LC_ALL=C sort) | sha256sum; }

    # a command ends as Singular's write ends: one JSON receipt on standard output, the class's exit status (10, a client refusal), nothing but the
    # banner on standard error. The valid line names a blueprint that is not there, and the receipt says so: the command, the outcome, the path given and
    # the sentence that nothing was submitted, at the output boundary, in a file of its own (the captures are files, not substitutions).
    receipt_is_the_refusal() {
        local verb=$1
        [[ $run_code -eq 10 ]] || return 1
        [[ $(grep -c '^{$' "$cap/out") == 1 && $(grep -c '^}$' "$cap/out") == 1 && $(grep -c . "$cap/out") == 6 ]] || return 1
        grep -qx "    \"command\": \"$(group_of "$verb") $verb\"," "$cap/out" || return 1
        grep -qx '    "outcome": "client-refusal",' "$cap/out" || return 1
        grep -qF -- "    \"reason\": \"blueprint-unreadable: $work/plutus.json: " "$cap/out" || return 1
        grep -qx '    "spend": "nothing was submitted; nothing was spent"' "$cap/out" || return 1
        [[ ${#err_lines[@]} -eq 1 && ${err_lines[0]} == "ckeri: not for mainnet" ]]
    }

    control() {
        local verb=$1 line
        mapfile -d '' line < <(native "$verb")
        run "$ckeri" "${line[@]}" --signing-key payment.skey "${provider[@]}"
        if receipt_is_the_refusal "$verb"; then
            printf 'ok   %s: the valid native line gets past the reader to the blueprint read and ends as a client refusal receipt, exit 10\n' "$verb"
            return 0
        fi
        fail "$verb: the valid native line does not end as the client-refusal receipt naming the blueprint (exit $run_code): $(head -c 300 "$cap/out" | tr '\n' ' ') | ${err_lines[*]:-}"
        return 1
    }

    # refused <verb> <name> <first-line-text> <extra...>
    refused() {
        local verb=$1 name=$2 text=$3 line n last i ok=1
        shift 3
        mapfile -d '' line < <(native "$verb")
        run env ${refused_env:-} "$ckeri" "${line[@]}" "$@"
        n=${#err_lines[@]}
        last=${err_lines[$((n - 1))]:-}
        [[ ! -s $cap/out ]] || { fail "$verb $name: standard output is not empty ($(wc -c <"$cap/out") bytes)"; ok=0; }
        [[ $run_code -eq 2 ]] || { fail "$verb $name: exit $run_code, want 2"; ok=0; }
        [[ ${err_lines[0]:-} == "ckeri: $text" ]] || { fail "$verb $name: first line is '${err_lines[0]:-}', want 'ckeri: $text'"; ok=0; }
        [[ ${err_lines[1]:-} == "Usage: ckeri $(group_of "$verb") $verb"* ]] || { fail "$verb $name: second line is '${err_lines[1]:-}', want the usage of 'ckeri $(group_of "$verb") $verb'"; ok=0; }
        for ((i = 2; i < n - 1; i++)); do
            [[ -n ${err_lines[$i]} && ${err_lines[$i]} == " "* ]] || { fail "$verb $name: line $((i + 1)) is not a usage continuation: '${err_lines[$i]}'"; ok=0; }
        done
        [[ $last == "Try 'ckeri $(group_of "$verb") $verb --help'." ]] || { fail "$verb $name: last line is '$last', want the --help hint"; ok=0; }
        [[ $ok -eq 1 ]] && printf 'ok   %s: %s\n' "$verb" "$name"
    }


    # A main-network address under a test magic is refused by the reader before any provider read, build or write. Each command is run with a fresh and with
    # an existing bundle path: the process exits 2, standard output is empty, standard error is byte for byte the diagnostic followed by the usage and the hint
    # of the command (the per-command golden of the shared renderer), and the working directory is as it was; an existing bundle keeps its bytes.
    mainnet_probe() {
        local verb=$1 state=$2 bundle line before after expected ok=1
        bundle=$work/net-$state.bundle
        [[ $state == existing ]] && printf 'bytes of an earlier bundle' >"$bundle"
        mapfile -d '' line < <(native "$verb")
        before=$(tree_digest)
        run "$ckeri" "${line[@]}" --wallet-address "$mainnet_address" --bundle "$bundle" "${provider[@]}"
        after=$(tree_digest)
        expected=$cap/expected
        {
            printf 'ckeri: --wallet-address %s is a main-network address, but --network-magic 42 names a test network\n' "$mainnet_address"
            cat "$golden/refusal-tail-$verb.txt"
        } >"$expected"
        [[ $run_code -eq 2 ]] || { fail "$verb main-network address ($state bundle): exit $run_code, want 2"; ok=0; }
        [[ ! -s $cap/out ]] || { fail "$verb main-network address ($state bundle): standard output is not empty"; ok=0; }
        cmp -s "$cap/err" "$expected" || { fail "$verb main-network address ($state bundle): standard error is not the diagnostic, usage and hint expected"; ok=0; }
        [[ $before == "$after" ]] || { fail "$verb main-network address ($state bundle): the working directory changed"; ok=0; }
        if [[ $state == fresh ]]; then
            [[ ! -e $bundle ]] || { fail "$verb main-network address (fresh bundle): the bundle was written"; ok=0; }
        else
            [[ $(<"$bundle") == 'bytes of an earlier bundle' ]] || { fail "$verb main-network address (existing bundle): the bundle was edited"; ok=0; }
            rm -f "$bundle"
        fi
        [[ $ok -eq 1 ]] && printf 'ok   %s: a main-network address on a test magic, %s bundle: exit 2, exact standard error, nothing written\n' "$verb" "$state"
        return 0
    }

    # An existing bundle path is refused through Singular's own failure path: the receipt of a refusal by the client on standard output, nothing on standard
    # error, status 10, whatever the terminal's encoding (a name its encoding cannot decode shows as U+FFFD in the receipt, as in Singular's), and every file as it was.
    taken_locale_probe() {
        local verb=$1 locale=$2 name=$3 bundle line before after ok=1 shown expected
        bundle=$work/$name
        printf 'bytes of an earlier bundle' >"$bundle"
        mapfile -d '' line < <(native "$verb")
        before=$(tree_digest)
        run env LC_ALL="$locale" "$ckeri" "${line[@]}" --wallet-address "$payer" --bundle "$bundle" "${provider[@]}"
        after=$(tree_digest)
        shown=$name
        [[ $locale == C ]] && shown=$(printf %s "$name" | LC_ALL=C perl -pe 's/[\x80-\xff]/\xef\xbf\xbd/g')
        expected=$cap/expected
        printf '{\n    "command": "%s %s",\n    "outcome": "client-refusal",\n    "reason": "the bundle file %s already exists: name a new file, the bundle is created exclusively"\n}\n' "$(group_of "$verb")" "$verb" "$work/$shown" >"$expected"
        [[ $run_code -eq 10 ]] || { fail "$verb taken bundle under $locale ($name): exit $run_code, want 10"; ok=0; }
        [[ ! -s $cap/err ]] || { fail "$verb taken bundle under $locale ($name): standard error is not empty"; ok=0; }
        cmp -s "$cap/out" "$expected" || { fail "$verb taken bundle under $locale ($name): standard output is not the refusal receipt expected"; ok=0; }
        [[ $before == "$after" && $(<"$bundle") == 'bytes of an earlier bundle' ]] || { fail "$verb taken bundle under $locale ($name): a file changed"; ok=0; }
        rm -f "$bundle"
        [[ $ok -eq 1 ]] && printf 'ok   %s: a taken bundle under %s (%s): exit 10, the refusal receipt on standard output, standard error empty, every file as it was\n' "$verb" "$locale" "$name"
        return 0
    }
    local verb spelling option
    for verb in deploy register advance lift claim settle fold return publish mint burn; do
        control "$verb" || continue
        [[ $verb == fold ]] && fold_ok=1
        refused "$verb" "a key file and a vault" "Unrecognised args: --signing-key-vault w.vault" \
            --signing-key payment.skey --signing-key-vault w.vault "${provider[@]}"
        refused "$verb" "a descriptor without a vault" "Unrecognised args: --passphrase-fd 3" \
            --signing-key payment.skey --passphrase-fd 3 "${provider[@]}"
        refused "$verb" "the main network by magic" "mainnet is not supported" \
            --signing-key payment.skey --koios-url http://koios.invalid --network-magic 764824073
        refused "$verb" "a payer that pays a script" "--wallet-address $script_address pays a script, not a payment key: the bundle's signer must be a payment key" \
            --wallet-address "$script_address" --bundle "$work/new.bundle" "${provider[@]}"
        # the retained address-network refusal is the reader's class (2) and style, run right after the reader returns the external signer,
        # before any provider read, build or write: a main-network address on a test magic. The provider is not reachable (koios.invalid) and nothing is created.
        mainnet_probe "$verb" fresh
        mainnet_probe "$verb" existing
        for spelling in --signing-key-file --funding-address --timeout-seconds; do
            refused "$verb" "$spelling is not a flag ckeri reads" "$spelling is not a flag ckeri reads" \
                --signing-key payment.skey "${provider[@]}" "$spelling" value
        done
        refused "$verb" "--node-socket was removed" "--node-socket was removed: singular uses Koios through --koios-url and optional --koios-token-file" \
            --signing-key payment.skey "${provider[@]}" --node-socket node.socket
        taken_locale_probe "$verb" C taken.bundle
        taken_locale_probe "$verb" C.UTF-8 taken.bundle
        taken_locale_probe "$verb" C $'b\xc3\xbc\xc3\xb1dle.bundle'
        taken_locale_probe "$verb" C.UTF-8 $'b\xc3\xbc\xc3\xb1dle.bundle'
    done

    # --confirm-timeout is refused by name until the submit core carries it; the refusal is the reader class, standard output empty
    for verb in deploy register advance lift claim settle fold return publish mint burn; do
        refused "$verb" "--confirm-timeout is refused by name" "--confirm-timeout is not accepted by $(group_of "$verb") $verb" \
            --signing-key payment.skey "${provider[@]}" --confirm-timeout 5
    done
    # each retired variable alone is refused by name, before the command, in the reader class
    local variable sentence entry
    for entry in "${retired_variables[@]}"; do
        variable=${entry%%|*}
        sentence=${entry#*|}
        refused_env="$variable=x" refused return "$variable is refused by name, with what replaces it" "$variable was removed: $sentence" \
            --signing-key payment.skey "${provider[@]}"
    done
    # each removed flag is refused by name with the flag that replaces it
    refused return "--wallet-skey is refused by name, with what replaces it" "--wallet-skey was removed: $(provider_sentence --signing-key CWT_SIGNING_KEY)" --wallet-skey payment.skey "${provider[@]}"
    refused return "--vault is refused by name, with what replaces it" "--vault was removed: $(provider_sentence --signing-key-vault CWT_SIGNING_KEY_VAULT)" --vault w.vault "${provider[@]}"
    # the registry entry is listed in the top-level help
    run "$ckeri" --help
    grep -q "^  registry " "$cap/out" || fail "the top-level help does not list the registry command"
    grep -q "^  attestation " "$cap/out" || fail "the top-level help does not list the attestation command"
    # the supplied-state fold is retired. Each retired option is isolated against the nominal fold line, and only after its control passed.
    if [[ $fold_ok -eq 1 ]]; then
        for option in --snapshot --snapshot-out; do
            refused fold "$option is retired" "$option is not a flag ckeri reads" --signing-key payment.skey "${provider[@]}" "$option" "$work/snapshot.json"
        done
        refused fold "--request is retired (fold takes --pending)" "--request is not accepted by registry fold" --signing-key payment.skey "${provider[@]}" --request "$ref"
    else
        fail "fold: the retirement probes are not run: the nominal fold control did not pass"
    fi
    cd / && rm -rf "$work" "$cap"
    return "$failed"
}

# the gate's own admission control: a conforming fake and six wrong ones
fake_ckeri() {
    cat <<'FAKE'
#!/usr/bin/env bash
mode=${FAKE_MODE:-good}
mapfile -t RETIRED_ENTRIES <<<"$RETIRED_TEXT"
verb=$2
group=$1
all=" $* "
usage_block() {
    [[ $mode == fabricated-usage ]] && echo "a middle line made up by the fake" >&2 || echo "Usage: ckeri $group $verb [OPTIONS]" >&2
    echo "Try 'ckeri $group $verb --help'." >&2
}
refuse() { echo "ckeri: $1" >&2; usage_block; [[ $mode == stdout-noise ]] && printf '\n'; exit 2; }
blueprint=; prev=; for a in "$@"; do [[ $prev == --blueprint ]] && blueprint=$a; prev=$a; done
bundle=; prev=; for a in "$@"; do [[ $prev == --bundle ]] && bundle=$a; prev=$a; done
if [[ -n $bundle && -e $bundle && $all != *" addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8 "* ]]; then
    [[ $mode == bundle-edited ]] && printf 'x' >>"$bundle"
    [[ $mode == bundle-extra-file ]] && : >"$(dirname "$bundle")/left-behind"
    if [[ $mode == locale-crash && ${LC_ALL:-} == C && $bundle != "$(printf %s "$bundle" | tr -cd '\000-\177')" ]]; then printf "ckeri: the bundle file " >&2; exit 1; fi
    shown=$bundle
    [[ ${LC_ALL:-} == C ]] && shown=$(printf %s "$bundle" | LC_ALL=C perl -pe 's/[\x80-\xff]/\xef\xbf\xbd/g')
    receipt=$(printf '{\n    "command": "%s %s",\n    "outcome": "client-refusal",\n    "reason": "the bundle file %s already exists: name a new file, the bundle is created exclusively"\n}' "$group" "$verb" "$shown")
    if [[ $mode == receipt-on-stderr ]]; then echo "$receipt" >&2; else echo "$receipt"; fi
    [[ $mode == taken-status-one ]] && exit 1
    exit 10
fi
for s in --signing-key-file --funding-address --timeout-seconds; do [[ $all == *" $s "* ]] && refuse "$s is not a flag ckeri reads"; done
if [[ $all == *" --confirm-timeout "* ]]; then
    [[ $mode == confirm-timeout-taken ]] || refuse "--confirm-timeout is not accepted by $group $verb"
fi
for entry in "${RETIRED_ENTRIES[@]}"; do
    v=${entry%%|*}
    if [[ -n ${!v:-} ]]; then
        [[ $mode == retired-variable-ignored ]] || refuse "$v was removed: ${entry#*|}"
    fi
done
for flag in --wallet-skey --vault; do
    if [[ $all == *" $flag "* ]]; then
        case $flag in
            --wallet-skey) refuse "$flag was removed: give --signing-key, set CWT_SIGNING_KEY, or put the key in the wallet configuration file" ;;
            *) refuse "$flag was removed: give --signing-key-vault, set CWT_SIGNING_KEY_VAULT, or put the key in the wallet configuration file" ;;
        esac
    fi
done
if [[ ${1:-} == --help ]]; then
    [[ $mode == help-without-registry ]] || echo "  registry     Operate a registry"; echo "  attestation  Attest the freshness of a checkpoint"
    exit 0
fi
[[ $all == *" --node-socket "* ]] && refuse "--node-socket was removed: singular uses Koios through --koios-url and optional --koios-token-file"
if [[ $verb == fold ]]; then
    [[ $all == *" --snapshot-out "* ]] && refuse "--snapshot-out is not a flag ckeri reads"
    [[ $all == *" --snapshot "* ]] && refuse "--snapshot is not a flag ckeri reads"
    if [[ $all == *" --request "* ]]; then
        [[ $mode == request-names-return ]] && refuse "--request is not accepted by registry return"
        refuse "--request is not accepted by registry fold"
    fi
fi
[[ $all == *" --signing-key "* && $all == *" --signing-key-vault "* ]] && refuse "Unrecognised args: --signing-key-vault w.vault"
[[ $all == *" --passphrase-fd "* && $all != *" --signing-key-vault "* ]] && refuse "Unrecognised args: --passphrase-fd 3"
[[ $all == *" 764824073 "* ]] && refuse "mainnet is not supported"
for a in "$@"; do [[ $a == addr_test1wqxpdsfvar9xppev4h25t5fg9uraeya46g4pxnjyy564wdqhr6822 ]] && refuse "--wallet-address $a pays a script, not a payment key: the bundle's signer must be a payment key"; done
for a in "$@"; do
    if [[ $a == addr1vx2fxv2umyhttkxyxp8x0dlpdt3k6cwng5pxj3jhsydzers66hrl8 ]]; then
        [[ $mode == address-old-text ]] && refuse "funding address must use addr_test"
        if [[ $mode == address-exit-10 ]]; then echo "ckeri: --wallet-address $a is a main-network address, but --network-magic 42 names a test network" >&2; usage_block; exit 10; fi
        refuse "--wallet-address $a is a main-network address, but --network-magic 42 names a test network"
    fi
done
if [[ $mode == startup-fails ]]; then echo "startup error" >&2; exit 127; fi
echo "ckeri: not for mainnet" >&2
command="$group $verb"; outcome=client-refusal; path=$blueprint
[[ $mode == deploy-wrong-command ]] && command="registry nothing"
[[ $mode == deploy-wrong-outcome ]] && outcome=success
[[ $mode == deploy-wrong-path ]] && path=/elsewhere/plutus.json
receipt=$(printf '{\n    "command": "%s",\n    "outcome": "%s",\n    "reason": "blueprint-unreadable: %s: no such file",\n    "spend": "nothing was submitted; nothing was spent"\n}' "$command" "$outcome" "$path")
if [[ $mode == deploy-receipt-on-stderr ]]; then echo "$receipt" >&2; else echo "$receipt"; fi
[[ $mode == deploy-two-documents ]] && echo "$receipt"
[[ $mode == deploy-wrong-exit ]] && exit 1
exit 10
FAKE
}

self_test() {
    local dir bad=0 mode
    dir=$(mktemp -d)
    mkdir "$dir/golden"
    for mode in deploy register advance lift claim settle fold return publish mint burn; do
        printf "Usage: ckeri %s %s [OPTIONS]\nTry 'ckeri %s %s --help'.\n" "$(group_of "$mode")" "$mode" "$(group_of "$mode")" "$mode" >"$dir/golden/refusal-tail-$mode.txt"
    done
    export CKERI_GATE_GOLDEN=$dir/golden
    fake_ckeri >"$dir/ckeri"; chmod +x "$dir/ckeri"
    if FAKE_MODE=good gate "$dir/ckeri" >"$dir/good.log" 2>&1; then
        echo "ok   the gate passes a conforming command"
    else
        echo "FAIL the gate fails a conforming command:" >&2; cat "$dir/good.log" >&2; bad=1
    fi
    for mode in deploy-wrong-command deploy-wrong-outcome deploy-wrong-path deploy-wrong-exit deploy-receipt-on-stderr deploy-two-documents stdout-noise fabricated-usage request-names-return startup-fails bundle-edited bundle-extra-file address-old-text address-exit-10 locale-crash receipt-on-stderr taken-status-one confirm-timeout-taken retired-variable-ignored help-without-registry; do
        if FAKE_MODE=$mode gate "$dir/ckeri" >"$dir/$mode.log" 2>&1; then
            echo "FAIL the gate passes a wrong command ($mode)" >&2; bad=1
        else
            echo "ok   the gate fails the wrong command: $mode ($(grep -c '^FAIL' "$dir/$mode.log") failures)"
        fi
    done
    rm -rf "$dir"
    return $bad
}

case ${1:?usage: check-ckeri-signer-flags.sh <ckeri> | --self-test} in
    --self-test) self_test ;;
    *) gate "$1" ;;
esac
exit $?
