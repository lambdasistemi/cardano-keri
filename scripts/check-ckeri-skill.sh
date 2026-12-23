#!/usr/bin/env bash
# The ckeri agent skill names only commands and flags that the built binaries have.
#   check-ckeri-skill.sh SKILL_DIR CKERI SINGULAR KLI DEMO_SETTINGS DEVNET      the check
#   check-ckeri-skill.sh --self-test SKILL_DIR CKERI SINGULAR KLI DEMO_SETTINGS DEVNET   the check, and controls that it can fail
#
# Every `ckeri ...`, `singular ...` and `kli ...` statement in SKILL.md and references/*.md (fenced blocks, continuation lines joined, and inline code) is read:
# its command words must be commands of the binary (ckeri's from `ckeri --help`, `ckeri registry COMMAND` from the usage that command prints, singular's
# from `singular --help`, kli's from `kli --help`, the demo shell's keripy 1.3.5), and each --flag of the statement must be in that command's own help. The demo shell's two other
# programs are judged the same way by their own help: `demo-settings` takes flags only, `devnet` the commands its usage lines name. Every other --flag in the skill (prose, tables) must be a
# flag of some command of these programs. The check refuses to pass when it found no statement, or fewer than six distinct commands.
set -uo pipefail

# the tools this check reads with: one that is missing fails the check, it never makes a sweep silently empty
for tool in awk cp grep mktemp mv sed sha1sum sort tr yq; do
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
skill=${1:?usage: check-ckeri-skill.sh [--self-test] SKILL_DIR CKERI SINGULAR KLI DEMO_SETTINGS DEVNET}
ckeri=${2:?}
singular=${3:?}
kli=${4:?}
demo_settings=${5:?}
devnet=${6:?}
work=$(mktemp -d)
trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT

# the help of a command is read once for the whole run, controls included (each control runs this script again and shares the directory)
cache=${CKERI_SKILL_CHECK_CACHE:-$work/cache}
export CKERI_SKILL_CHECK_CACHE=$cache
mkdir -p "$cache"
help_of() { # help_of BINARY WORDS...: the help text, whatever the exit status
  local bin=$1 file tmp
  shift
  file=$cache/$(printf '%s' "$bin $*" | sha1sum | cut -c1-20)
  if [[ ! -f $file ]]; then
    # renamed into place: controls running side by side share this cache. The name is bound here: in the redirection of a program,
    # BASHPID would be the program's own
    tmp=$file.tmp$BASHPID
    XDG_STATE_HOME=$work/state "$bin" "$@" --help >"$tmp" 2>&1
    echo "$? $bin $*" >"$file.status.tmp$BASHPID"
    mv "$file.status.tmp$BASHPID" "$file.status"
    mv "$tmp" "$file"
  fi
  cat "$file"
}
# the names in the command list of a help page: ckeri heads it "Available commands:", the wallet mounted under `ckeri wallet` heads it "Commands:"
command_names() { sed -nE '/^(Available commands|Commands):[[:space:]]*$/,/^$/p' | awk 'NR>1 && NF {print $1}'; }
commands_under() { # commands_under WORDS...: the commands the help of that ckeri command path lists, as words on one line, none for a leaf
  help_of "$ckeri" "$@" | command_names | tr '\n' ' '
}
flags_in() { grep -oE -- '--[a-z][a-z0-9-]*' | sort -u; }

frontmatter() { # the SKILL.md frontmatter must parse as YAML, name the folder (or SKILL_NAME) and give a description
  local dir=$1 f=$1/SKILL.md name desc
  name=$(yq --front-matter=extract -r .name "$f" 2>&1) || {
    echo "FAIL SKILL.md: the frontmatter is not valid YAML: $name" >&2
    return 1
  }
  desc=$(yq --front-matter=extract -r .description "$f" 2>&1) || {
    echo "FAIL SKILL.md: the frontmatter is not valid YAML: $desc" >&2
    return 1
  }
  [[ $name == "${SKILL_NAME:-$(basename "$dir")}" ]] || {
    echo "FAIL SKILL.md: the frontmatter name '$name' is not the folder name" >&2
    return 1
  }
  [[ ${#desc} -gt 60 ]] || {
    echo "FAIL SKILL.md: the frontmatter description is empty or too short" >&2
    return 1
  }
  echo "frontmatter: valid YAML, name $name, description ${#desc} characters"
}
frontmatter "$skill" || exit 1

# the command words each binary has
ckeri_top=$(help_of "$ckeri" | command_names)
singular_cmds=$(help_of "$singular" | sed -n '/^All commands:/,/^$/p' | sed 1d | sed -E 's/^ *singular //; s/  .*//' | sed -E 's/ +$//' | grep -v '^$')
# the registry commands are the ones the program's own list names for it; each must answer with its own usage
registry_subs=$(help_of "$ckeri" | sed -nE 's/^ +registry +Operate a registry: ([^;]*);.*/\1/p' | tr -d ',')
# the attestation commands, the same way: each answers with a usage of its own, and the skill must name each of them (a command the skill never mentions is a command nobody is told of)
attestation_subs=$(help_of "$ckeri" | sed -nE 's/^ +attestation +[^:]*: ([^;]*);.*/\1/p' | tr -d ',')
for sub in $attestation_subs; do
  help_of "$ckeri" attestation "$sub" | grep -q "^Usage: ckeri attestation $sub" || {
    echo "FAIL: ckeri attestation $sub has no usage of its own" >&2
    exit 1
  }
done
[[ -n $attestation_subs ]] || {
  echo "FAIL: ckeri's help names no attestation command" >&2
  exit 1
}
# the wallet commands: the tree of cardano-wallet-tools mounted under `wallet`, each answering with a usage of its own that names the invocation
wallet_subs=$(commands_under wallet)
[[ -n $wallet_subs ]] || {
  echo "FAIL: ckeri wallet names no command" >&2
  exit 1
}
for sub in $wallet_subs; do
  help_of "$ckeri" wallet "$sub" | grep -q "^Usage: ckeri wallet $sub" || {
    echo "FAIL: ckeri wallet $sub has no usage of its own" >&2
    exit 1
  }
done
for sub in $registry_subs; do
  help_of "$ckeri" registry "$sub" | grep -q "^Usage: ckeri registry $sub" || {
    echo "FAIL: ckeri registry $sub has no usage of its own" >&2
    exit 1
  }
done
[[ -n $registry_subs ]] || {
  echo "FAIL: ckeri's help names no registry command" >&2
  exit 1
}
[[ -n $ckeri_top && -n $singular_cmds ]] || {
  echo "FAIL: the help of the binaries gave no command list"
  exit 1
}

# kli's commands (the names under "command" of its help; a group lists its own the same way)
kli_names() { sed -n '/^  command$/,$p' | sed 1d | awk 'NF {print $1}'; }
kli_top=$(help_of "$kli" | kli_names)
kli_subs() { help_of "$kli" "$1" | kli_names; }
[[ -n $kli_top ]] || {
  echo "FAIL: the help of kli gave no command list"
  exit 1
}
# the allowed flags of a command path ("ckeri status", "ckeri registry fold", "singular wallet sign"), read from its own help
declare -A allowed
allowed_for() { # allowed_for BIN-NAME WORDS...
  local name=$1 key bin
  shift
  key="$name $*"
  if [[ -z ${allowed[$key]+x} ]]; then
    case $name in ckeri) bin=$ckeri ;; kli) bin=$kli ;; demo-settings) bin=$demo_settings ;; devnet) bin=$devnet ;; *) bin=$singular ;; esac
    allowed[$key]=$(help_of "$bin" "$@" | flags_in | tr '\n' ' ')
  fi
  printf '%s' "${allowed[$key]}"
}

# the demo shell's two other programs: their flags come from their own help, and devnet's commands from its usage lines
devnet_cmds=$(help_of "$devnet" | sed -nE 's/^(Usage:)? +devnet ([a-z][a-z-]*).*/\2/p')
[[ -n $devnet_cmds && -n $(allowed_for demo-settings) && -n $(allowed_for devnet) ]] || {
  echo "FAIL: the help of demo-settings or devnet gave no flags or no command" >&2
  exit 1
}

usage_of() { # usage_of BIN WORDS...: the usage block of the command's own --help, on one line
  local bin=$1
  shift
  help_of "$bin" "$@" | awk '/^Usage:/{u=1} u&&/^$/{exit} u{printf "%s ", $0}' | sed -E 's/ +/ /g'
}
normalise_tokens() { # normalise_tokens: from the global array tokens, drop shell redirections (N>file, N>>file, N<file, N>&M, N<&M, >file, <file, &>file, and a separate target word) and cut the line at a pipe, a list separator or a comment
  local t skip=0 norm=()
  for t in "${tokens[@]}"; do
    if [[ $skip -eq 1 ]]; then
      skip=0
      continue
    fi
    case $t in
      '|' | '||' | '&&' | ';' | '#'*) break ;;
      '<'[A-Za-z_-]*'>') norm+=("$t") ;; # a placeholder such as <address>
      [0-9]'>' | [0-9]'>>' | [0-9]'<' | '>' | '>>' | '<' | '&>' | '&>>') skip=1 ;;
      [0-9]'>&'* | [0-9]'<&'* | '>&'* | '<&'* | [0-9]'>>'?* | [0-9]'>'?* | [0-9]'<'?* | '&>>'?* | '&>'?* | '>>'?* | '>'?* | '<'?*) ;;
      *) norm+=("$t") ;;
    esac
  done
  tokens=("${norm[@]}")
}

walk_operands() { # walk_operands BIN PATH-WORDS... -- TOKENS...: print why the tokens after the command path do not fit the command's own usage, or nothing
  local bin=$1 usage flat valued many declared count=0 t name
  shift
  local path=()
  while [[ $1 != -- ]]; do
    path+=("$1")
    shift
  done
  shift
  usage=$(usage_of "$bin" "${path[@]}")
  flat=$usage
  # the options that take a value: an option name followed by an uppercase value word in the usage
  valued=" $(grep -oE -- '--[a-z][a-z0-9-]* [A-Z][A-Za-z0-9_.#-]*' <<<"$usage" | awk '{print $1}' | tr '\n' ' ')"
  # the operands: uppercase words of the usage outside every option group and option value
  while :; do
    local prev=$flat
    flat=$(sed -E 's/\[[^][]*--[^][]*\]//g' <<<"$flat")
    [[ $flat != "$prev" ]] || break
  done
  flat=$(sed -E 's/--[a-z][a-z0-9-]* [A-Z][A-Za-z0-9_.#-]*//g; s/--[a-z][a-z0-9-]*//g' <<<"$flat")
  declared=$(grep -oE '[A-Z][A-Z0-9_]+(\.\.\.)?' <<<"$flat" | grep -c . || true)
  many=0
  grep -qE '[A-Z][A-Z0-9_]+\.\.\.' <<<"$flat" && many=1
  while [[ $# -gt 0 ]]; do
    t=$1
    shift
    case $t in
      --*=*) ;;
      --*)
        name=$t
        name=${name#\"}
        if [[ $valued == *" $name "* ]]; then shift || true; fi
        ;;
      '|'* | '>'* | '<'* | '&'* | ';'* | '#'* | [0-9]'<'* | [0-9]'>'*) break ;;
      *) count=$((count + 1)) ;;
    esac
  done
  if [[ $many -eq 0 && $count -gt $declared ]]; then
    echo "takes $declared operand(s) and the line gives $count"
  fi
}

# every statement of the skill, one per line, after the name of the file
statements() {
  local f
  for f in "$skill"/SKILL.md "$skill"/references/*.md; do
    [[ -f $f ]] || continue
    awk -v file="$(basename "$f")" '
      /^```/ { fence = !fence; if (!fence && buf != "") { print file "\t" buf; buf = "" } ; next }
      fence {
        line = $0
        if (line ~ /\\$/) { sub(/\\$/, "", line); buf = buf " " line; next }
        buf = buf " " line
        print file "\t" buf; buf = ""
        next
      }
      {
        rest = $0
        while (match(rest, /`[^`]+`/)) {
          print file "\t" substr(rest, RSTART + 1, RLENGTH - 2)
          rest = substr(rest, RSTART + RLENGTH)
        }
      }' "$f"
  done
}

failures=0
checked=0
declare -A seen_commands
fail() {
  echo "FAIL $*" >&2
  failures=$((failures + 1))
}

while IFS=$'\t' read -r file statement; do
  # normalise the way the guides spell the binaries
  statement=${statement//\"\$ckeri\"/ckeri}
  statement=${statement//\$ckeri/ckeri}
  statement=${statement//\"\$singular\"/singular}
  statement=${statement//\$singular/singular}
  read -ra tokens <<<"$statement"
  normalise_tokens
  [[ ${#tokens[@]} -gt 0 ]] || continue
  bin=${tokens[0]}
  [[ $bin == ckeri || $bin == singular || $bin == kli || $bin == demo-settings || $bin == devnet ]] || continue
  words=()
  for t in "${tokens[@]:1}"; do
    [[ $t == -* || $t == "<"*">" ]] && break
    words+=("$t")
  done
  checked=$((checked + 1))
  path=("${words[@]}")
  if [[ $bin == demo-settings || $bin == devnet ]]; then
    if [[ ${#words[@]} -gt 0 ]] && ! { [[ $bin == devnet ]] && grep -qxF "${words[0]}" <<<"$devnet_cmds"; }; then
      fail "$file: $bin has no command '${words[0]}': $statement"
      continue
    fi
    seen_commands["$bin${words[0]:+ ${words[0]}}"]=1
    allow=$(allowed_for "$bin")
    for t in "${tokens[@]:1}"; do
      if [[ $t =~ ^\"?(--[a-z][a-z0-9-]*) ]]; then
        flag=${BASH_REMATCH[1]}
        [[ " $allow " == *" $flag "* ]] || fail "$file: '$bin' has no flag $flag: $statement"
      fi
    done
    continue
  fi
  if [[ $bin == kli ]]; then
    # kli is keripy's: the first word must be one of its commands and, for a group (oobi), the second one of the group's; each flag is in the leaf's own help
    [[ ${#words[@]} -gt 0 ]] || continue
    grep -qxF "${words[0]}" <<<"$kli_top" || {
      fail "$file: kli has no command '${words[0]}': $statement"
      continue
    }
    path=("${words[0]}")
    if [[ ${#words[@]} -gt 1 ]] && grep -qxF "${words[1]}" <<<"$(kli_subs "${words[0]}")"; then
      path+=("${words[1]}")
    elif [[ -n $(kli_subs "${words[0]}") ]]; then
      fail "$file: kli ${words[0]} has no command '${words[1]:-}': $statement"
      continue
    fi
    seen_commands["kli ${path[*]}"]=1
    allow=$(allowed_for kli "${path[@]}")
    for t in "${tokens[@]:1}"; do
      if [[ $t =~ ^\"?(--[a-z][a-z0-9-]*) ]]; then
        flag=${BASH_REMATCH[1]}
        [[ " $allow " == *" $flag "* ]] || fail "$file: 'kli ${path[*]}' has no flag $flag: $statement"
      fi
    done
    continue
  fi
  if [[ $bin == ckeri ]]; then
    [[ ${#path[@]} -gt 0 ]] || {
      [[ $statement == *--* ]] || continue
      path=()
    }
    if [[ ${#path[@]} -gt 0 ]]; then
      grep -qxF "${path[0]}" <<<"$ckeri_top" || {
        fail "$file: ckeri has no command '${path[0]}': $statement"
        continue
      }
      if [[ ${path[0]} == registry && ${#path[@]} -gt 1 ]]; then
        [[ " $registry_subs " == *" ${path[1]} "* ]] || {
          fail "$file: ckeri registry has no command '${path[1]}': $statement"
          continue
        }
        path=("${path[0]}" "${path[1]}")
      elif [[ ${path[0]} == attestation && ${#path[@]} -gt 1 ]]; then
        [[ " $attestation_subs " == *" ${path[1]} "* ]] || {
          fail "$file: ckeri attestation has no command '${path[1]}': $statement"
          continue
        }
        path=("${path[0]}" "${path[1]}")
      elif [[ ${path[0]} == wallet && ${#path[@]} -gt 1 ]]; then
        # every word of the command path must be a command the built program lists at that depth; a leaf's words after it are operands
        walked=(wallet)
        broken=""
        for ((i = 1; i < ${#path[@]}; i++)); do
          subs=$(commands_under wallet "${walked[@]:1}")
          [[ -n $subs ]] || break
          [[ " $subs " == *" ${path[i]} "* ]] || {
            broken="${walked[*]} has no command '${path[i]}'"
            break
          }
          walked+=("${path[i]}")
        done
        if [[ -n $broken ]]; then
          fail "$file: ckeri $broken: $statement"
          continue
        fi
        path=("${walked[@]}")
      else
        path=("${path[0]}")
      fi
    fi
  else
    # singular: the whole path must be a listed command; a bare group word is accepted only when it is all the statement says
    found=""
    for n in 3 2 1; do
      [[ ${#path[@]} -ge $n ]] || continue
      candidate="${path[*]:0:$n}"
      if grep -qxF "$candidate" <<<"$singular_cmds"; then
        found=$candidate
        break
      fi
    done
    if [[ -z $found && ${#path[@]} -eq 1 ]] && grep -qE "^${path[0]} " <<<"$singular_cmds"; then found=${path[0]}; fi
    if [[ -z $found && ${#path[@]} -gt 0 ]]; then
      fail "$file: singular has no command '${path[*]}': $statement"
      continue
    fi
    read -ra path <<<"$found"
  fi
  # the rest of the line is walked against the leaf's own usage (options, their values, declared operands)
  if [[ ${#path[@]} -gt 0 ]] && { [[ $bin == singular ]] && grep -qxF "${path[*]}" <<<"$singular_cmds" || [[ $bin == ckeri ]]; }; then
    why=$(walk_operands "$([[ $bin == ckeri ]] && echo "$ckeri" || echo "$singular")" "${path[@]}" -- "${tokens[@]:$((1 + ${#path[@]}))}")
    if [[ -n $why ]]; then
      fail "$file: '$bin ${path[*]}' $why: $statement"
      continue
    fi
  fi
  seen_commands["$bin ${path[*]:-}"]=1
  allow=$(allowed_for "$bin" "${path[@]}")
  for t in "${tokens[@]:1}"; do
    if [[ $t =~ ^\"?(--[a-z][a-z0-9-]*) ]]; then
      flag=${BASH_REMATCH[1]}
      [[ " $allow " == *" $flag "* ]] || fail "$file: '$bin ${path[*]:-}' has no flag $flag: $statement"
    fi
  done
done < <(statements)

# a flag anywhere in the skill must belong to some command of the programs
# (inline code spans, and lines of a code block, that start with `nix ` are another program's command line and are not judged; a nix flag on a ckeri or singular line is still refused)
union=""
union+=" $(allowed_for ckeri)"
while IFS= read -r c; do
  [[ -n $c && $c != registry && $c != attestation ]] || continue
  union+=" $(allowed_for ckeri "$c")"
done <<<"$ckeri_top"
for sub in $registry_subs; do union+=" $(allowed_for ckeri registry "$sub")"; done
for sub in $attestation_subs; do union+=" $(allowed_for ckeri attestation "$sub")"; done
for sub in $wallet_subs; do union+=" $(allowed_for ckeri wallet "$sub")"; done
for sub in $(commands_under wallet bundle); do union+=" $(allowed_for ckeri wallet bundle "$sub")"; done
while IFS= read -r c; do
  [[ -n $c ]] || continue
  read -ra p <<<"$c"
  union+=" $(allowed_for singular "${p[@]}")"
done <<<"$singular_cmds"
union+=" $(allowed_for singular)"
union+=" $(allowed_for demo-settings) $(allowed_for devnet)"
while IFS= read -r c; do
  [[ -n $c ]] || continue
  union+=" $(allowed_for kli "$c")"
  while IFS= read -r s; do
    [[ -n $s ]] || continue
    union+=" $(allowed_for kli "$c" "$s")"
  done <<<"$(kli_subs "$c")"
done <<<"$kli_top"
for f in "$skill"/SKILL.md "$skill"/references/*.md; do
  [[ -f $f ]] || continue
  # shellcheck disable=SC2016
  while IFS= read -r flag; do
    [[ " $union " == *" $flag "* ]] || fail "$(basename "$f"): the flag $flag is a flag of no command of the skill's programs"
  done < <(sed -E 's/`nix [^`]*`//g' <"$f" | sed -E '/^nix /d' | sed -E '/removed/{s/--wallet-skey//g; s/--vault([^-a-z]|$)/\1/g}' | flags_in)
done

# every attestation command is named by the skill: the statement of one, with its flags, is what tells a person it exists
for sub in $attestation_subs; do
  [[ -n ${seen_commands["ckeri attestation $sub"]:-} ]] || fail "the skill names no 'ckeri attestation $sub': the command is in the built help and in no statement of the skill"
done

# the wallet commands that sign and send a bundle are what the runbooks tell a person to run: each is named by a statement of the skill
for sub in sign submit; do
  [[ -n ${seen_commands["ckeri wallet $sub"]:-} ]] || fail "the skill names no 'ckeri wallet $sub': the command is in the built help and in no statement of the skill"
done
# a help that failed is no help: every help read by this run must have answered with status 0
for status_file in "$cache"/*.status; do
  [[ -f $status_file ]] || continue
  read -r code described <"$status_file"
  [[ $code -eq 0 ]] || fail "the help '$described --help' failed with status $code"
done
distinct=${#seen_commands[@]}
echo "statements read: $checked; distinct commands: $distinct (${!seen_commands[*]})"
if [[ $checked -eq 0 || $distinct -lt 6 ]]; then
  echo "FAIL: the check found $checked statements and $distinct distinct commands: it would pass on nothing" >&2
  exit 1
fi
if [[ $failures -ne 0 ]]; then
  echo "$failures failure(s)" >&2
  exit 1
fi

if [[ $selftest -eq 1 ]]; then
  # The controls: the check can fail. Each is a run of this script over its own copy of the skill, with a folder, a HOME and a TMPDIR of its own, at most
  # CKERI_SKILL_CHECK_JOBS of them at once (four: the host is shared, and each is one busy shell). They share the cache of helps, which is written by renaming.
  jobs_at_once=${CKERI_SKILL_CHECK_JOBS:-4}
  running=0
  launched=()
  declare -A name_of=() ended=() ran=() # pid to name; name to the exit status waited for; the control_ functions that were launched
  side_by_side() { # side_by_side NAME FUNCTION [ARGUMENT...]: run FUNCTION ARGUMENT... NAME FOLDER as one control, keeping its output and status
    local name=$1 dir=$work/control-$1
    shift
    mkdir "$dir" "$dir/home" "$dir/tmp" || { echo "FAIL: two controls are named '$name'" >&2; exit 1; }
    launched+=("$name")
    ran[$1]=1
    [[ $running -lt $jobs_at_once ]] || reap
    (
      export HOME=$dir/home TMPDIR=$dir/tmp
      "$@" "$name" "$dir" >"$dir/log" 2>&1
      status=$?
      echo "$status" >"$dir/status" || exit 1
      exit "$status"
    ) &
    name_of[$!]=$name
    running=$((running + 1))
  }
  reap() { # wait for one control to end and keep its exit status
    local finished status=0
    wait -n -p finished || status=$?
    [[ -z ${finished:-} ]] || ended[${name_of[$finished]}]=$status
    running=$((running - 1))
  }
  passed() { # passed NAME: the control was waited for and ended with success, and its status file holds exactly 0; anything else is a failure
    local file=$work/control-$1/status
    [[ ${ended[$1]:-} == 0 && -f $file && $(<"$file") == 0 ]]
  }
  never_launched() { # the control_ functions defined here that were never launched
    local f
    for f in $(declare -F | awk '$3 ~ /^control_/ {print $3}'); do [[ -n ${ran[$f]:-} ]] || echo "$f"; done
  }

  # The runner fails closed. Each case runs in a subshell of its own, so that nothing of it is left among the controls.
  runner_refuses() { # runner_refuses NAME FUNCTION: a control that runs FUNCTION is counted as failed
    (
      side_by_side "$1" "$2"
      while [[ $running -gt 0 ]]; do reap; done
      ! passed "$1"
    ) 2>/dev/null || { echo "FAIL: the runner counts the control '$1' as passed" >&2; exit 1; }
    echo "runner: $1 is counted as failed"
  }
  verdict_refuses() { # verdict_refuses NAME EXIT-STATUS STATUS-FILE-TEXT: a control that ended and wrote so is counted as failed
    (
      mkdir "$work/control-$1" || exit 1
      printf '%s' "$3" >"$work/control-$1/status"
      ended[$1]=$2
      ! passed "$1"
    ) || { echo "FAIL: the runner counts the control '$1' as passed" >&2; exit 1; }
    echo "runner: $1 is counted as failed"
  }
  killed_before() { kill -KILL "$BASHPID"; }
  # the status is then written under a file size of zero: the shell dies writing it and leaves an empty status file
  killed_writing() { ulimit -f 0; }
  runner_refuses killed-before-its-status killed_before
  runner_refuses killed-writing-its-status killed_writing
  verdict_refuses empty-status-after-success 0 ''
  verdict_refuses zero-status-after-failure 1 0
  verdict_refuses odd-status-after-success 0 00

  skill_copy() { # skill_copy FOLDER: a writable copy of the skill in it, whose path is printed
    local copy
    copy=$1/$(basename "$skill")
    mkdir -p "$copy"
    cp -r "$skill"/. "$copy"/
    chmod -R u+w "$copy"
    echo "$copy"
  }
  refused() { # refused NAME FOLDER SKILL CKERI NEEDLE: this script over SKILL with CKERI fails, and says NEEDLE
    local rc=0
    bash "$0" "$3" "$4" "$singular" "$kli" "$demo_settings" "$devnet" >"$2/run.out" 2>&1 || rc=$?
    if [[ $rc -eq 0 ]]; then
      echo "FAIL: the control '$1' passed: the check cannot fail" >&2
      exit 1
    fi
    # a refusal of this script exits 1: a checker that was killed, or broke, has refused nothing whatever it printed
    [[ $rc -eq 1 ]] && grep -qF -- "$5" "$2/run.out" || {
      echo "FAIL: the control '$1' ended with status $rc, not with a refusal that says: $5" >&2
      cat "$2/run.out" >&2
      exit 1
    }
  }

  # a copy of the skill whose frontmatter is not YAML
  control_broken_frontmatter() { # NAME FOLDER
    local copy
    copy=$(skill_copy "$2")
    sed -i -E '/^description: >-$/{N;s/^description: >-\n  (.*)$/description: \1: x/}' "$copy/SKILL.md"
    refused "$1" "$2" "$copy" "$ckeri" "not valid YAML"
    echo "control $1: refused, naming the YAML error"
  }
  # a copy of the skill with one invented flag, command or operand: refused, naming it
  control_invented() { # LINE NEEDLE NAME FOLDER
    local copy
    copy=$(skill_copy "$4")
    printf '\n%s\n' "$1" >>"$copy/SKILL.md"
    refused "$3" "$4" "$copy" "$ckeri" "$2"
    echo "control $3: refused, naming $2"
  }
  # a help that fails is refused: a ckeri whose `wallet sign --help` exits with status 3 (and prints a usage, so nothing else is wrong) fails the check, naming the help
  control_failing_help() { # NAME FOLDER
    local broken=$2/broken-ckeri
    # the interpreter is the bash running this check: a wrapper that asks /usr/bin/env for it cannot start where there is none (the Nix build sandbox)
    printf '#!%s\nif [ "$*" = "wallet sign --help" ]; then "%s" "$@"; exit 3; fi\nexec "%s" "$@"\n' "$BASH" "$ckeri" "$ckeri" >"$broken"
    chmod +x "$broken"
    CKERI_SKILL_CHECK_CACHE=$2/cache refused "$1" "$2" "$skill" "$broken" "wallet sign --help' failed with status 3"
    echo "control $1: refused, naming the help and its status"
  }
  # a skill that names none of a command the built help has is refused, naming the command
  control_unnamed() { # SED-ADDRESS NAMED NAME FOLDER
    local copy
    copy=$(skill_copy "$4")
    sed -i "/$1/d" "$copy"/SKILL.md "$copy"/references/*.md
    refused "$3" "$4" "$copy" "$ckeri" "the skill names no '$2'"
    echo "control $3: refused, naming $2"
  }
  control_operand_after_leaf() { # NAME FOLDER
    local copy
    copy=$(skill_copy "$2")
    # shellcheck disable=SC2016
    printf '\n`ckeri wallet sign bundle.json --signing-key-vault v.vault` and `ckeri wallet submit bundle.json --witnesses w.json --koios-url http://x --network-magic 42` and `singular registry inspect --key my-key 2>/dev/null` and `ckeri wallet sign --signing-key-vault v.vault 3<passphrase bundle.json 2>&1`\n' >>"$copy/SKILL.md"
    bash "$0" "$copy" "$ckeri" "$singular" "$kli" "$demo_settings" "$devnet" >"$2/run.out" 2>&1 || {
      echo "FAIL: a valid operand after wallet sign and submit was refused" >&2
      cat "$2/run.out" >&2
      exit 1
    }
    echo "control $1: accepted (the valid bundle lines of wallet sign and submit)"
  }

  side_by_side broken-frontmatter control_broken_frontmatter
  for control in "invented-flag:\`ckeri registry fold --frobnicate\`:--frobnicate" \
    "invented-subcommand:\`ckeri registry frobnicate\`:frobnicate" \
    "nix-flag-on-a-program-line:\`ckeri status --ignore-environment\`:--ignore-environment" \
    "capitalised-registry-word:\`ckeri registry History\`:History" \
    "nested-unknown-wallet:\`ckeri wallet frobnicate\`:frobnicate" \
    "extra-word-after-ckeri-leaf:\`ckeri registry fold history\`:history" \
    "extra-word-after-singular-leaf:\`singular registry inspect history\`:history" \
    "capitalised-wallet-word:\`ckeri wallet History\`:History" \
    "redirection-hides-extra-word:\`singular registry inspect --key my-key 2>/dev/null history\`:history" \
    "extra-word-after-option:\`singular registry inspect --key my-key history\`:history" \
    "capitalised-extra-word:\`singular registry inspect History\`:History" \
    "invented-word-at-depth-three:\`ckeri wallet bundle frobnicate\`:frobnicate" \
    "extra-bundle-operand:\`ckeri wallet sign bundle.json --signing-key-vault v.vault extra\`:extra" \
    "invented-wallet-flag:\`ckeri wallet submit --frobnicate-witnesses\`:--frobnicate-witnesses" \
    "removed-wallet-flag:\`ckeri wallet sign bundle.json --vault v.vault\`:--vault" \
    "removed-singular-command:\`singular submit bundle.json\`:submit" \
    "invented-kli-flag:\`kli incept --frobnicate-witnesses\`:--frobnicate-witnesses" \
    "invented-kli-command:\`kli frobnicate --name x\`:frobnicate" \
    "invented-demo-settings-flag:\`demo-settings --frobnicate\`:--frobnicate" \
    "flag-of-another-program-on-demo-settings:\`demo-settings --signing-key-vault v.vault\`:'demo-settings' has no flag --signing-key-vault" \
    "invented-demo-settings-word:\`demo-settings frobnicate\`:demo-settings has no command 'frobnicate'" \
    "invented-devnet-flag:\`devnet --frobnicate-witnesses\`:--frobnicate-witnesses" \
    "flag-of-another-program-on-devnet:\`devnet --koios-url x\`:'devnet' has no flag --koios-url" \
    "invented-devnet-command:\`devnet frobnicate\`:devnet has no command 'frobnicate'"; do
    name=${control%%:*}
    rest=${control#*:}
    side_by_side "$name" control_invented "${rest%:*}" "${rest##*:}"
  done
  side_by_side failing-help control_failing_help
  side_by_side unnamed-attestation-command control_unnamed 'attestation burn' 'ckeri attestation burn'
  side_by_side unnamed-wallet-command control_unnamed 'ckeri wallet sign' 'ckeri wallet sign'
  side_by_side operand-after-leaf control_operand_after_leaf

  while [[ $running -gt 0 ]]; do reap; done
  failed=()
  # each control's output whole, one after the other, in the order they are named above
  for name in "${launched[@]}"; do
    cat "$work/control-$name/log"
    passed "$name" || failed+=("$name")
  done
  # every control defined here was launched
  (
    control_never_launched() { :; }
    never_launched | grep -qx control_never_launched
  ) || { echo "FAIL: a control function that was never launched is not reported" >&2; exit 1; }
  echo "runner: a control function defined and never launched is reported"
  for name in $(never_launched); do
    failed+=("$name (defined, never launched)")
  done
  echo "controls run: ${#launched[@]}, at most $jobs_at_once at once"
  [[ ${#failed[@]} -eq 0 ]] || {
    echo "FAIL: ${#failed[@]} control(s) failed: ${failed[*]}" >&2
    exit 1
  }
fi
echo "ok: every ckeri, singular, kli, demo-settings and devnet command and flag of the skill is in the built help"
