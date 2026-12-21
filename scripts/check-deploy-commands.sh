#!/usr/bin/env bash
# The `ckeri registry deploy` commands of the guides are accepted by the built ckeri, and choose fault bound 0 (#908).
#   check-deploy-commands.sh DOCS_DIR SKILL_DIR CKERI BLUEPRINT                 the check
#   check-deploy-commands.sh --self-test DOCS_DIR SKILL_DIR CKERI BLUEPRINT     the check, and controls that it can fail
#
# Every statement of a fenced block of docs/ and skills/ckeri/ that runs `ckeri registry deploy` (continuation lines joined, the arrays the page
# defines in an earlier block expanded) is run with the built ckeri, against a provider that does not answer. The judge is the binary: its own
# argument checks and the registry term checks (`scripts-refused: ...`, which come before any chain read) refuse a statement that cannot deploy;
# a statement they accept goes on to read the chain and stops there (`node-unavailable`, exit 12). Nothing of what the binary accepts is written
# in this script: no amount, no limit. A statement refused by the binary, or answered in any other way, fails the check with what the binary said.
#
# The fault bound is the one thing this script does judge itself, because it is a documentation rule and not a rule of the binary: a statement uses
# `--max-equivocators 0`, or another number beside a comment line of the same fenced block that says why:
#   # --max-equivocators 1: the demo registry was deployed with one
#
# Placeholders are substituted by the name of the variable (a vault, a passphrase file, a blueprint, a provider address, the network time); a variable
# this script does not know fails the check, so a new placeholder is never run as its own name.
#
# Excluded, in plain sight: the pages that record a deployment already made (docs/architecture/*-preprod-record.md) stay as they were run, with the
# terms of that day. The check prints each excluded page and how many deploy statements it holds. It refuses to pass when it found no statement.
set -uo pipefail

for tool in awk cp grep mktemp sed sort tr; do
  command -v "$tool" >/dev/null || {
    echo "FAIL: the tool $tool is not on the PATH of this check" >&2
    exit 1
  }
done

selftest=0
if [[ ${1:-} == --self-test ]]; then
  selftest=1
  shift
fi
docs=${1:?usage: check-deploy-commands.sh [--self-test] DOCS_DIR SKILL_DIR CKERI BLUEPRINT}
skill=${2:?}
ckeri=${3:?}
blueprint=${4:?}
work=$(mktemp -d)
trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT

# the test values every statement is run with: a vault made now, a passphrase file, a provider that does not answer, no chain
vault=$work/test.vault
passfile=$work/test.pass
printf 'deploy-check-passphrase\n' >"$passfile"
printf 'deploy-check-passphrase\ndeploy-check-passphrase\n' |
  XDG_STATE_HOME=$work/state "$ckeri" wallet create --out "$vault" --network-magic 42 --passphrase-fd 0 >"$work/vault.out" 2>&1 || {
  echo "FAIL: the check could not make its test vault: $(cat "$work/vault.out")" >&2
  exit 1
}
mkdir -p "$work/networktime"
dead_provider=http://127.0.0.1:1

substitute() { # substitute TOKEN: the token with its variable replaced by the test value of that name, or "?" when the name is not known
  local t=$1 name
  if [[ $t =~ ^\"?\$\{?([A-Za-z_][A-Za-z0-9_]*)(\[@\])?(:[?=+-][^}]*)?\}?\"?$ ]]; then
    name=${BASH_REMATCH[1]}
    case $name in
      ckeri) printf '%s' "$ckeri" ;;
      *PASSPHRASE*FILE* | *PASS*FILE*) printf '%s' "$passfile" ;;
      MAX_EQUIVOCATORS*) printf 0 ;;
      *VAULT*) printf '%s' "$vault" ;;
      *BLUEPRINT* | blueprint) printf '%s' "$blueprint" ;;
      *KOIOS*URL* | *PROVIDER*URL*) printf '%s' "$dead_provider" ;;
      *NETWORK_TIME* | *NETWORK_TIME_DIR*) printf '%s' "$work/networktime" ;;
      *) printf '?' ;;
    esac
  else
    printf '%s' "${t//\"/}"
  fi
}

# the statements, with the arrays of their page: ARRAY and STATEMENT lines, tab separated
sweep() { # sweep DIR...
  local dir f
  for dir in "$@"; do
    while IFS= read -r f; do
      awk -v file="$f" '
        function flush(   i) {
          for (i = 1; i <= n; i++) print "STATEMENT\t" file "\t" line[i] "\t," reasons "\t" stmt[i]
          n = 0; reasons = ""
        }
        /^```/ { if (fence) flush(); fence = !fence; buf = ""; next }
        fence {
          t = $0
          if (t ~ /^[ \t]*#/) {
            # a reason belongs to the value it names: ",1,3," holds the reasons written for a bound of 1 and of 3
            if (t ~ /^[ \t]*#[ \t]*--max-equivocators[ \t]+[0-9]+:[ \t]*[^ \t]/) {
              v = t; sub(/^[ \t]*#[ \t]*--max-equivocators[ \t]+/, "", v); sub(/:.*/, "", v)
              reasons = reasons v ","
            }
            next
          }
          if (t ~ /\\[ \t]*$/) { sub(/\\[ \t]*$/, "", t); if (buf == "") start = NR; buf = buf " " t; next }
          if (buf == "") start = NR
          buf = buf " " t
          s = buf; buf = ""
          if (s ~ /^[ \t]*[a-z_]+=\(.*\)[ \t]*$/) {
            name = s; sub(/^[ \t]*/, "", name); sub(/=.*/, "", name)
            val = s; sub(/^[^(]*\(/, "", val); sub(/\)[ \t]*$/, "", val)
            print "ARRAY\t" file "\t" name "\t" val "\t" start
            next
          }
          # every deploy statement of the line: the line is cut at its list separators and each part that runs a ckeri registry deploy is one statement
          gsub(/[ \t]*(&&|[|][|]|;|[|])[ \t]*/, "\001", s)
          np = split(s, parts, "\001")
          for (k = 1; k <= np; k++)
            if (parts[k] ~ /(^|[ \t])[^ \t]*[Cc][Kk][Ee][Rr][Ii][^ \t]*[ \t]+registry[ \t]+deploy([ \t]|$)/) { n++; line[n] = start; stmt[n] = parts[k] }
        }' "$f"
    done < <(find "$dir" -name '*.md' | sort)
  done
}

excluded() { # excluded PATH: a page that records a deployment already made
  [[ $1 == */docs/architecture/*-preprod-record.md || $1 == docs/architecture/*-preprod-record.md || $1 == */architecture/*-preprod-record.md ]]
}

run_sweep() { # run_sweep DOCS SKILL: judge every statement; prints one line each; returns the number of failures in $failures, statements in $checked
  failures=0
  checked=0
  declare -A arrays arrdefs
  local kind file a b c d
  local -a rows=()
  while IFS=$'\t' read -r kind file a b c; do
    if [[ $kind == ARRAY ]]; then
      arrdefs["$file|$a"]+="$c "
      arrays["$file|$a|$c"]=$b
      continue
    fi
    # STATEMENT file line reason statement: the read above put file=file, a=line, b=reason, c=statement
    rows+=("$file"$'\t'"$a"$'\t'"$b"$'\t'"$c")
  done < <(sweep "$1" "$2")
  local row line reason statement shown
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r file line reason statement <<<"$row"
    if excluded "$file"; then
      echo "excluded (records a deployment already made): $file:$line"
      continue
    fi
    checked=$((checked + 1))
    shown="$file:$line"
    # the arrays of the page, then the tokens
    local expanded=$statement name
    while [[ $expanded =~ \"\$\{([a-z_]+)\[@\]\"?\} ]] || [[ $expanded =~ \"\$\{([a-z_]+)\[@\]\}\" ]]; do
      name=${BASH_REMATCH[1]}
      # the definition in effect at the statement: the last one that starts before it, in this page
      local def_line best=""
      for def_line in ${arrdefs["$file|$name"]:-}; do
        [[ $def_line -lt $line ]] && best=$def_line
      done
      if [[ -z $best ]]; then
        echo "FAIL $shown: the array $name is not defined before the statement in a fenced block of the page" >&2
        failures=$((failures + 1))
        continue 2
      fi
      expanded=${expanded//\"\$\{$name\[@\]\}\"/${arrays["$file|$name|$best"]}}
    done
    local -a tokens=() argv=() words=()
    read -ra words <<<"$expanded"
    # the words before `registry deploy`: a prompt and variable assignments may precede the program word, nothing else
    local t p=-1 i program="" prefix_ok=1
    for ((i = 0; i + 1 < ${#words[@]}; i++)); do
      if [[ ${words[i]} == registry && ${words[i + 1]} == deploy ]]; then
        p=$i
        break
      fi
    done
    for ((i = 0; i < p - 1; i++)); do
      [[ ${words[i]} == '$' || ${words[i]} =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || prefix_ok=0
    done
    if [[ $p -lt 1 || $prefix_ok -eq 0 ]]; then
      echo "FAIL $shown: not read as a ckeri registry deploy statement: $statement" >&2
      failures=$((failures + 1))
      continue
    fi
    # the program word is the one before `registry`; it is run as the built ckeri whatever the page calls it
    argv=("$ckeri" registry deploy)
    tokens=("${words[p - 1]}" registry deploy)
    for t in "${words[@]:p+2}"; do
      case $t in
        [0-9]'<'* | [0-9]'>'* | '<'* | '>'*) continue ;;
      esac
      tokens+=("$t")
      argv+=("$(substitute "$t")")
    done
    local bad=0 problems=0
    for i in "${!argv[@]}"; do
      if [[ ${argv[i]} == '?' || ${argv[i]} == *'$'* || ${argv[i]} == *'<'*'>'* ]]; then
        echo "FAIL $shown: a placeholder this check has no test value for (${tokens[i]}): $statement" >&2
        bad=1
      fi
    done
    if [[ $bad -eq 1 ]]; then
      failures=$((failures + 1))
      continue
    fi
    # the fault bound: this script's own rule, judged on what the page writes (a variable is run as 0 and is not a bound written down).
    # Every occurrence is judged, and a reason counts for the value it names and for no other.
    local bound bounds=0
    for ((i = 0; i < ${#tokens[@]}; i++)); do
      bound=""
      if [[ ${tokens[i]} == --max-equivocators ]]; then
        bound=${tokens[i + 1]:-}
      elif [[ ${tokens[i]} == --max-equivocators=* ]]; then
        bound=${tokens[i]#*=}
      else
        continue
      fi
      bound=${bound//\"/}
      bounds=$((bounds + 1))
      if [[ ! $bound =~ ^[0-9]+$ ]]; then
        echo "FAIL $shown: the fault bound is not written as a number ('$bound'): a guide says 0 itself, or another number with its reason: $statement" >&2
        problems=1
      elif [[ $bound != 0 && $reason != *",$bound,"* ]]; then
        echo "FAIL $shown: the fault bound is $bound and the block gives no reason for $bound (a comment line '# --max-equivocators $bound: why' in the same fenced block): $statement" >&2
        problems=1
      fi
    done
    if [[ $bounds -eq 0 ]]; then
      echo "FAIL $shown: the statement gives no --max-equivocators, so the fault bound is not the guide's choice: $statement" >&2
      problems=1
    fi
    # the binary is the judge of everything else; a vault the page names by a relative file name is made under that name, in the folder of the run
    mkdir -p "$work/run"
    for ((i = 1; i < ${#argv[@]}; i++)); do
      if [[ ${argv[i]} == --signing-key-vault && ${argv[i + 1]:-} != /* ]]; then cp "$vault" "$work/run/${argv[i + 1]}"; fi
    done
    local out status
    out=$(
      cd "$work/run" &&
        XDG_STATE_HOME=$work/state CWT_KOIOS_URL=$dead_provider CWT_NETWORK_MAGIC=42 CWT_SIGNING_KEY_VAULT=$vault CWT_PASSPHRASE=deploy-check-passphrase \
          "$ckeri" "${argv[@]:1}" 3<"$passfile" 2>&1
    )
    status=$?
    if [[ $status -eq 12 && $out == *'"outcome": "node-unavailable"'* ]]; then
      echo "accepted by the built ckeri (stopped at the chain read, exit $status): $shown"
    elif [[ $out == *'"outcome": "client-refusal"'* || $status -eq 2 ]]; then
      local why
      why=$(grep -m1 -E '"reason"|^Usage|rror|nvalid|issing' <<<"$out" | sed -E 's/^ +//')
      echo "FAIL $shown: refused by the built ckeri (exit $status): $why :: $statement" >&2
      problems=1
    else
      echo "FAIL $shown: neither accepted nor refused as expected (exit $status): $(head -c 400 <<<"$out") :: $statement" >&2
      problems=1
    fi
    failures=$((failures + problems))
  done
}
run_sweep "$docs" "$skill"
while IFS= read -r page; do
  echo "excluded by rule (a page that records a deployment already made, left as it was run): ${page#$docs/} holds $(grep -c "registry deploy" "$page") mention(s) of registry deploy"
done < <(find "$docs" -name '*-preprod-record.md' -path '*/architecture/*' | sort)
echo "deploy statements read: $checked; failures: $failures"
if [[ $checked -eq 0 ]]; then
  echo "FAIL: the sweep found no deploy statement in $docs and $skill: it would pass on nothing" >&2
  exit 1
fi
if [[ $failures -ne 0 ]]; then
  echo "$failures failure(s)" >&2
  exit 1
fi

if [[ $selftest -eq 1 ]]; then
  # each control is a copy of the guides with one statement changed; the check run on it must fail, naming what it found
  control() { # control NAME EXPECTED_TEXT SED_EXPRESSION FILE: the copy with the sed applied to FILE (a path under the copy), the check must fail with EXPECTED_TEXT
    local name=$1 expected=$2 expr=$3 rel=$4 dir=$work/control-$1 out
    mkdir -p "$dir"
    cp -r "$docs" "$dir/docs"
    cp -r "$skill" "$dir/skill"
    chmod -R u+w "$dir"
    sed -i -E "$expr" "$dir/$rel"
    if cmp -s "$dir/$rel" "$( [[ $rel == docs/* ]] && echo "$docs/${rel#docs/}" || echo "$skill/${rel#skill/}")"; then
      echo "FAIL control $name: the edit changed nothing, so the control tests nothing" >&2
      exit 1
    fi
    out=$(bash "$0" "$dir/docs" "$dir/skill" "$ckeri" "$blueprint" 2>&1)
    if [[ $? -eq 0 || $out != *"$expected"* ]]; then
      echo "FAIL control $name: the check did not fail with '$expected': $out" >&2
      exit 1
    fi
    echo "control $name: fails as it must ($expected)"
  }
  journey=docs/user/registry-journey.md
  # the minimum ADA that the validator refuses
  control minimum-ada-2000000 "the application's minimum ADA is not the checkpoint validator's" 's/--minimum-ada [0-9]+/--minimum-ada 2000000/' "$journey"
  # the tip that, with the termination carrier, no longer fits the minimum ADA
  control tip-too-large "termination carrier and the tip exceed the minimum ADA" 's/--minimum-tip [0-9]+/--minimum-tip 3600000/' "$journey"
  # a fault bound other than 0, no reason
  control fault-bound-one-without-reason "the fault bound is 1 and the block gives no reason for 1" 's/--max-equivocators [0-9]+/--max-equivocators 1/' "$journey"
  # an option the command does not have
  control invented-flag "refused by the built ckeri" 's/--booking-width/--booking-widht/' "$journey"
  # a reason written for 0 does not excuse a bound of 1 in the same block
  control reason-for-another-value "the block gives no reason for 1" 's/--max-equivocators [0-9]+/--max-equivocators 1/; s/^(```bash)$/\1\n# --max-equivocators 0: a reason that belongs to another value/' "$journey"
  # a second deploy after && on the same line is read as well
  control second-deploy-after-and "the application's minimum ADA is not the checkpoint validator's" 's/[|] tee deploy.json/\&\& ckeri registry deploy --signing-key-vault controller.vault --registration-cost 1000000 --minimum-tip 500000 --process-time 90000 --booking-width 5000 --minimum-ada 2000000 --max-equivocators 0/' "$journey"
  # a deploy spelled with braces is found as well
  control braced-program-word "the application's minimum ADA is not the checkpoint validator's" 's/"[$]ckeri" registry deploy/"${ckeri}" registry deploy/; s/--minimum-ada [0-9]+/--minimum-ada 2000000/' "$journey"
  # a bound written twice is judged each time
  control bound-written-twice "the block gives no reason for 1" 's/--max-equivocators 0/--max-equivocators 0 --max-equivocators 1/' "$journey"
  # the array in effect is the one defined before the statement: a misspelt option in the chain array, with a correct copy of it in a later block, must be refused
  control array-defined-later "refused by the built ckeri" 's/^chain=\(--koios-url/chain=(--koios-urll/; s/^## Book the registration and fold the public request$/```bash\nchain=(--koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42)\n```\n\n&/' "$journey"
  # a variable the check knows nothing of
  control unknown-variable "no test value for" 's/--registration-cost [0-9]+/--registration-cost "$SOME_COST"/' "$journey"
  # a fault bound other than 0 WITH a reason passes: the reason is what the check looks for, so a control with one must not fail on it
  dir=$work/control-reasoned
  mkdir -p "$dir"
  cp -r "$docs" "$dir/docs"
  cp -r "$skill" "$dir/skill"
  chmod -R u+w "$dir"
  sed -i -E 's/--max-equivocators [0-9]+/--max-equivocators 1/; s/^(```bash)$/\1\n# --max-equivocators 1: this control says why/' "$dir/$journey"
  if ! bash "$0" "$dir/docs" "$dir/skill" "$ckeri" "$blueprint" >"$work/reasoned.out" 2>&1; then
    echo "FAIL control reasoned-fault-bound: a bound of 1 with a reason in its block was refused: $(tail -3 "$work/reasoned.out")" >&2
    exit 1
  fi
  echo "control reasoned-fault-bound: passes with the reason (so the reason is what the check reads)"
  # a sweep that finds no statement fails
  mkdir -p "$work/empty-docs" "$work/empty-skill"
  if bash "$0" "$work/empty-docs" "$work/empty-skill" "$ckeri" "$blueprint" >"$work/empty.out" 2>&1; then
    echo "FAIL control empty-sweep: a sweep with no statement passed" >&2
    exit 1
  fi
  echo "control empty-sweep: fails as it must"
fi
