#!/usr/bin/env python3
"""The signer's journey page (docs/user/signer-journey.md) against the released wallet cwt.

  check-signer-journey.py commands [--page FILE]   every cwt command and flag the page names exists in the release
  check-signer-journey.py view     [--page FILE] [--captured DIR]   the views and refusals on the page are what the release prints now
  check-signer-journey.py write                    write the captured files the page includes (run it after a package or a release moves)
  check-signer-journey.py --self-test              both checks, and controls that each can fail

`cwt` is taken from the PATH and must be the release the page names (RELEASE, its tag commit RELEASE_COMMIT): the hosted job runs this under the flake of
tools/signer-journey, which builds cwt from that tag.

commands: the statements of the page are read (fenced blocks, continuation lines joined, and inline code; the files the page includes count as part of it). Each
`cwt` statement's command words must be commands of cwt (read from the `Commands:` list of the help of the command before it), and each --flag of the statement must
be in the help of the command. Every other --flag in inline code must be a flag of some command the page names. Each `ckeri wallet` statement is read the same way
against docs/wallet.md, the page the mounted tree renders for itself. The commands and flags of cwt that `ckeri wallet` lacks are listed on the page in one
line, `<!-- ckeri-wallet-lacks: ... -->`, and the check requires that list to be exactly what the page uses and the mounted tree lacks, so a line that stops being true
(the tree gained the command) fails here. The check refuses to pass on a page that names fewer than four distinct cwt commands.

view: the captured files under docs-includes/signer-journey/ are written again from the committed packages (rules-packages/) with this cwt, into a folder of their own,
and compared byte for byte with the committed ones; the page must include each of them and carry no copy of a view typed by hand.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASE = "0.9.1"
RELEASE_COMMIT = "c9a6c019d6b4bfffe31483ae108277538b90d013"
PAGE = ROOT / "docs/user/signer-journey.md"
CAPTURED = ROOT / "docs-includes/signer-journey"
WALLET_PAGE = ROOT / "docs/wallet.md"
NETWORK_MAGIC = "42"
# the test signing key of the end-to-end journeys: 32 bytes of 0x5a, which the examples of the packages name as their payer
KEY_FILE = '{"type":"PaymentSigningKeyShelley_ed25519","description":"","cborHex":"5820' + "5a" * 32 + '"}\n'

FAILURES = []


def fail(message):
    FAILURES.append(message)
    print(f"FAIL: {message}", file=sys.stderr)


def run(argv, cwd=None, env=None):
    done = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True)
    return done.returncode, done.stdout, done.stderr


def clean_env(home):
    """What a signer's shell holds for cwt: no wallet configuration, no variables of the wallet."""
    return {"PATH": os.environ["PATH"], "HOME": str(home), "XDG_CONFIG_HOME": str(Path(home) / "config"), "LC_ALL": "C.UTF-8"}


# ---------------------------------------------------------------- the release

def check_release():
    code, out, err = run(["cwt", "--version"])
    expected = f"cwt {RELEASE}-commit-{RELEASE_COMMIT}"
    if code != 0 or out.split() != expected.split():
        fail(f"cwt is not the release {RELEASE}: `cwt --version` printed {out.strip()!r} (exit {code}), expected {expected!r}")
        return False
    return True


# ---------------------------------------------------------------- the commands

_help_cache = {}


def help_of(words):
    key = tuple(words)
    if key not in _help_cache:
        code, out, err = run(["cwt", *words, "--help"], env=clean_env(tempfile.gettempdir()))
        _help_cache[key] = (code, out + err)
    return _help_cache[key]


def subcommands(words):
    """The commands `cwt WORDS --help` lists under `Commands:`; none for a command that is a leaf."""
    code, text = help_of(words)
    if code != 0:
        return None
    names, inside = [], False
    for line in text.splitlines():
        if line.startswith("Commands:"):
            inside = True
            continue
        if inside:
            m = re.match(r"^  ([a-z][a-z-]*)\s{2,}\S", line)
            if m:
                names.append(m.group(1))
            elif line.strip() == "" or not line.startswith(" "):
                inside = False
    return names


def has_flag(text, flag):
    return re.search(r"(?<![\w-])" + re.escape(flag) + r"(?![\w-])", text) is not None


SNIPPET = re.compile(r'^\s*--8<--\s+"([^"]+)"\s*$')


def expand(page_text):
    """The page with each included file in its place."""
    out = []
    for line in page_text.splitlines():
        m = SNIPPET.match(line)
        if m:
            out.extend((ROOT / m.group(1)).read_text(encoding="utf-8").splitlines())
        else:
            out.append(line)
    return out


def statements(lines):
    """Every command line the page shows: ($ lines of a block, every line of a bash block, continuation lines joined) and every inline code span."""
    found, fence, info = [], False, ""
    pending = ""
    for line in lines:
        if line.startswith("```"):
            if not fence:
                fence, info = True, line[3:].strip().split()[0] if line[3:].strip() else ""
            else:
                fence = False
            pending = ""
            continue
        if fence:
            if info in ("mermaid", "turtle"):
                continue
            text = line
            if pending:
                text = pending + " " + text.strip()
                pending = ""
            if text.endswith("\\"):
                pending = text[:-1].rstrip()
                continue
            is_command = text.startswith("$ ") or info in ("bash", "sh")
            if is_command:
                found.append(re.sub(r"\s#\s.*$", "", text[2:] if text.startswith("$ ") else text))
        else:
            for span in re.findall(r"`([^`\n]+)`", line):
                found.append(span)
    return found


STOP = re.compile(r"^(\||\|\||;|&&|\)|>|>>|2>|2>&1|<|\d*<\(|<<<?)")


def command_after(statement, program):
    """The tokens after the word `program` in a statement, up to a shell operator; None when the word is not there."""
    tokens = statement.split()
    for i, t in enumerate(tokens):
        if t == program or (program == "ckeri wallet" and t == "ckeri" and tokens[i + 1:i + 2] == ["wallet"]):
            start = i + (2 if program == "ckeri wallet" else 1)
            rest = []
            for token in tokens[start:]:
                if STOP.match(token):
                    break
                rest.append(token.strip("\"';`"))
            return rest
    return None


def words_and_flags(tokens):
    flags = [t.split("=")[0] for t in tokens if t.startswith("-") and len(t) > 1 and not t[1].isdigit()]
    return [t for t in tokens if not t.startswith("-")], flags


def wallet_sections():
    """docs/wallet.md by command: {('sign',): text, ('bundle', 'check'): text, ...} from the headings `## `ckeri wallet WORDS``."""
    sections, key = {}, None
    for line in WALLET_PAGE.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^## `ckeri wallet(?: ([a-z -]+))?`$", line)
        if m:
            key = tuple((m.group(1) or "").split())
            sections[key] = ""
        elif line.startswith("## "):
            key = None
        elif key is not None:
            sections[key] += line + "\n"
    return sections


def check_commands(page):
    text = page.read_text(encoding="utf-8")
    lines = expand(text)
    stmts = statements(lines)
    seen, lacks = set(), set()
    flags_named = set()
    sections = wallet_sections()
    for s in stmts:
        tokens = command_after(s, "cwt")
        if tokens:
            words, flags = [], []
            known = subcommands([])
            path = []
            rest = tokens
            while rest and known is not None and rest[0] in known:
                path.append(rest[0])
                rest = rest[1:]
                known = subcommands(path)
            if not path:
                fail(f"`cwt {' '.join(tokens)}`: {tokens[0] if tokens else '(nothing)'!r} is not a command of cwt {RELEASE}")
                continue
            code, helptext = help_of(path)
            if code != 0:
                fail(f"`cwt {' '.join(path)} --help` exited {code}")
                continue
            _, flags = words_and_flags(rest)
            seen.add(" ".join(path))
            for f in flags:
                flags_named.add(f)
                if not has_flag(helptext, f):
                    fail(f"`cwt {' '.join(path)}` has no flag {f} in cwt {RELEASE}")
                elif tuple(path) not in sections:
                    lacks.add(" ".join(path))
                elif not has_flag(sections[tuple(path)], f):
                    lacks.add(f"{' '.join(path)} {f}")
            if tuple(path) not in sections:
                lacks.add(" ".join(path))
            continue
        tokens = command_after(s, "ckeri wallet")
        if tokens:
            path, rest = [], tokens
            while rest and not rest[0].startswith("-"):
                if (*path, rest[0]) in sections:
                    path.append(rest[0])
                    rest = rest[1:]
                else:
                    break
            if tuple(path) not in sections or not path:
                fail(f"`ckeri wallet {' '.join(tokens)}`: no such command in docs/wallet.md, the page of the mounted tree")
                continue
            _, flags = words_and_flags(rest)
            for f in flags:
                if not has_flag(sections[tuple(path)], f):
                    fail(f"`ckeri wallet {' '.join(path)}` has no flag {f} in the mounted tree (docs/wallet.md)")
    # inline --flag spans: a flag of some command the page names
    for line in lines:
        for span in re.findall(r"`(--[a-z][a-z-]*)`", line):
            flags_named.add(span)
    helps = "\n".join(help_of(c.split())[1] for c in seen)
    for f in sorted(flags_named):
        if not has_flag(helps, f):
            fail(f"the flag {f} is named on the page and is a flag of none of the cwt commands it names")
    if len(seen) < 4:
        fail(f"the page names {len(seen)} distinct cwt commands ({', '.join(sorted(seen))}); a page of this journey names at least four, so the sweep is not empty")
    marker = re.search(r"<!-- ckeri-wallet-lacks: (.*?) -->", text)
    declared = {x.strip() for x in marker.group(1).split(";") if x.strip()} if marker else None
    if declared is None:
        fail("the page has no line `<!-- ckeri-wallet-lacks: ... -->` listing what `ckeri wallet` does not have yet")
    else:
        for item in sorted(lacks - declared):
            fail(f"the page uses `cwt {item}`, which the mounted tree of ckeri wallet lacks, and the page does not say so in its ckeri-wallet-lacks line")
        for item in sorted(declared - lacks):
            fail(f"the page says `ckeri wallet` lacks `{item}` and either the mounted tree has it now or the page no longer uses it: the line is not true")
        for item in sorted(declared):
            if f"`{item}`" not in text.replace("`cwt ", "`"):
                fail(f"the ckeri-wallet-lacks line names `{item}` and no sentence of the page does")
    print(f"commands: {len(stmts)} statements, {len(seen)} cwt commands ({', '.join(sorted(seen))}), {len(flags_named)} flags")


# ---------------------------------------------------------------- the captured views

def cbor_end(b, p):
    ib = b[p]
    major, info = ib >> 5, ib & 31
    p += 1
    if info < 24:
        n = info
    elif info in (24, 25, 26, 27):
        w = 1 << (info - 24)
        n = int.from_bytes(b[p:p + w], "big")
        p += w
    elif info == 31:
        n = None
    else:
        raise ValueError("not CBOR")
    if major in (0, 1, 7):
        return p
    if major in (2, 3):
        if n is None:
            while b[p] != 0xFF:
                p = cbor_end(b, p)
            return p + 1
        return p + n
    if major == 6:
        return cbor_end(b, p)
    per = 2 if major == 5 else 1
    if n is None:
        while b[p] != 0xFF:
            for _ in range(per):
                p = cbor_end(b, p)
        return p + 1
    for _ in range(n * per):
        p = cbor_end(b, p)
    return p


def identity_of(tx_hex):
    tx = bytes.fromhex(tx_hex)
    if tx[0] != 0x84:
        raise ValueError("not a complete transaction")
    return hashlib.blake2b(tx[1:cbor_end(tx, 1)], digest_size=32).hexdigest()


def write_bundle(path, package, example, signer):
    """A version 2 bundle of one transaction: the example, with the package's producer as the evidence of what it spends."""
    def envelope(h):
        return {"type": "Unwitnessed Tx ConwayEra", "description": "Ledger Cddl Format", "cborHex": h}
    tx = (package / example).read_text().strip()
    producer = (package / "examples/producer.hex").read_text().strip()
    bundle = {"version": 2, "command": "registry rules-package example", "networkMagic": int(NETWORK_MAGIC), "signers": [signer], "stateToken": None,
              "transactions": [{"identity": identity_of(tx), "envelope": envelope(tx), "deadline": None, "effects": []}],
              "producers": [{"identity": identity_of(producer), "envelope": envelope(producer)}]}
    path.write_text(json.dumps(bundle, indent=2) + "\n")


# the examples the page shows: (file name, package, example, what the page does with it)
CASES = [
    ("view-payments", "other-steps", "examples/nothing-but-payments/honest.hex", "sign"),
    ("view-scripts", "other-steps", "examples/no-foreign-script-carried/honest.hex", "sign"),
    ("view-burn", "burn-step", "examples/attestation-burn-only-chosen/honest.hex", "sign"),
    ("refusal-stranger-output", "other-steps", "examples/nothing-but-payments/stranger-output.hex", "sign"),
    ("refusal-burn-of-another", "burn-step", "examples/attestation-burn-only-chosen/burn-of-another-asset.hex", "sign"),
    ("bundle-check-without-the-payer", "other-steps", "examples/nothing-but-payments/honest.hex", "bundle-check"),
    ("offline-signing", "other-steps", "examples/nothing-but-payments/honest.hex", "offline"),
]


def render(command, code, out, err, extra=""):
    """One captured file: the command, what it wrote to standard error, to standard output, and its exit status."""
    parts = [f"$ {command}"]
    if err:
        parts.append(err.rstrip("\n"))
    if out:
        parts.append(out.rstrip("\n"))
    if extra:
        parts.append(extra)
    parts.append(f"exit status: {code}")
    return "\n".join(parts) + "\n"


def capture(dest):
    """Write the captured files into dest from the committed packages, with this cwt, in a folder of their own."""
    dest = Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="signer-journey-"))
    try:
        home = work / "home"
        home.mkdir()
        env = clean_env(home)
        (work / "signer.skey").write_text(KEY_FILE)
        key = ["--signing-key", "signer.skey", "--network-magic", NETWORK_MAGIC]
        code, overlay, err = run(["cwt", "local-overlay", *key], cwd=work, env=env)
        if code != 0:
            fail(f"cwt local-overlay exited {code}: {err.strip()}")
            return
        (work / "me.overlay.ttl").write_text(overlay)
        (dest / "local-overlay.txt").write_text(render(f"cwt local-overlay {' '.join(key)} > me.overlay.ttl", code, overlay, err))
        code, address, err = run(["cwt", "address", *key], cwd=work, env=env)
        if code != 0:
            fail(f"cwt address exited {code}: {err.strip()}")
            return
        address = address.strip()
        (dest / "address.txt").write_text(render(f"cwt address {' '.join(key)}", code, address, err))
        for name, pkg, example, how in CASES:
            package = ROOT / "rules-packages" / pkg
            # the folder a signer fetched: the whole package, examples included, as the registry publishes it
            shutil.rmtree(work / "registry-package", ignore_errors=True)
            shutil.copytree(package, work / "registry-package")
            bundle = work / "step.bundle"
            write_bundle(bundle, package, example, address)
            # the identity the registry publishes for its package: what the wallet reads from the folder, before anything is pinned
            _, _, check_err = run(["cwt", "bundle", "check", bundle.name, "--rules", "registry-package"], cwd=work, env=env)
            m = re.search(r"^rule set: \S+ \S+ (sha256:[0-9a-f]{64})", check_err, re.M)
            if not m:
                fail(f"{name}: cwt bundle check named no rule set identity: {check_err.strip()}")
                continue
            identity = m.group(1)
            rules = ["--rules", "registry-package", "--rules-identity", identity]
            if how == "bundle-check":
                command = ["cwt", "bundle", "check", bundle.name, *rules]
                code, out, err = run(command, cwd=work, env=env)
                (dest / f"{name}.txt").write_text(render(" ".join(command), code, out, err))
                continue
            sign = ["cwt", "sign", bundle.name, *rules, "--local-overlay", "me.overlay.ttl", *key, "--out", "witnesses"]
            if how == "offline":
                # no network at all: a network namespace with a loopback that is down; the witness is written beside the bundle and listed
                command = ["unshare", "-rn", *sign]
                code, out, err = run(command, cwd=work, env=env)
                listing = ""
                if (work / "witnesses").is_dir():
                    listing = "$ ls witnesses\n" + "\n".join(sorted(p.name for p in (work / "witnesses").iterdir()))
                (dest / f"{name}.txt").write_text(render(" ".join(command), code, out, err, listing))
                shutil.rmtree(work / "witnesses", ignore_errors=True)
                continue
            code, out, err = run(sign, cwd=work, env=env)
            (dest / f"{name}.txt").write_text(render(" ".join(sign), code, out, err))
            shutil.rmtree(work / "witnesses", ignore_errors=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)


EXPECTED_STATUS = {"view-payments": 0, "view-scripts": 0, "view-burn": 0, "refusal-stranger-output": 25, "refusal-burn-of-another": 25,
                   "bundle-check-without-the-payer": 22, "offline-signing": 0, "local-overlay": 0, "address": 0}


def check_view(page, captured):
    with tempfile.TemporaryDirectory(prefix="signer-journey-fresh-") as fresh:
        capture(fresh)
        fresh = Path(fresh)
        now = {p.name: p.read_text() for p in fresh.iterdir()}
        committed = {p.name: p.read_text() for p in Path(captured).iterdir()} if Path(captured).is_dir() else {}
    for name, status in EXPECTED_STATUS.items():
        text = now.get(f"{name}.txt")
        if text is None:
            fail(f"the release wrote no capture for {name}")
        elif not text.rstrip("\n").endswith(f"exit status: {status}"):
            fail(f"{name}: expected {status}, got {text.rstrip().splitlines()[-1]!r}")
    for name in sorted(set(now) | set(committed)):
        if name not in committed:
            fail(f"{name}: written by the release and not committed under {captured}")
        elif name not in now:
            fail(f"{name}: committed under {captured} and written by nothing")
        elif now[name] != committed[name]:
            first = next((i for i, (a, b) in enumerate(zip(now[name].splitlines(), committed[name].splitlines())) if a != b), None)
            where = f"line {first + 1}" if first is not None else "the number of lines"
            fail(f"{name}: the page's capture differs from what cwt {RELEASE} prints now ({where}); run `scripts/check-signer-journey.py write`")
    text = Path(page).read_text(encoding="utf-8")
    included = set(re.findall(r'^\s*--8<--\s+"[^"]*/([^"/]+)"\s*$', text, re.M))
    for name in sorted(committed):
        if name not in included:
            fail(f"{name} is not included on the page")
    for name in sorted(included - set(committed)):
        fail(f"the page includes {name}, which is not captured")
    for line in text.splitlines():
        if re.match(r"^(transaction \d+ of \d+: [0-9a-f]{64}|rule set: \S+ \S+ sha256:)", line.strip()):
            fail(f"the page carries a view typed by hand: {line.strip()[:60]!r}")
    print(f"view: {len(now)} captured files regenerated with cwt {RELEASE} and compared with {captured}")


# ---------------------------------------------------------------- the controls

def self_test():
    """Each check passes on the committed page, and fails on a planted fault of its own kind."""
    global FAILURES
    if not check_release():
        return
    for mode in ("commands", "view"):
        FAILURES = []
        (check_commands if mode == "commands" else lambda p: check_view(p, CAPTURED))(PAGE)
        if FAILURES:
            return
    base = PAGE.read_text(encoding="utf-8")
    controls = []
    with tempfile.TemporaryDirectory(prefix="signer-journey-control-") as tmp:
        tmp = Path(tmp)

        def page(name, text):
            p = tmp / name
            p.write_text(text, encoding="utf-8")
            return p

        controls.append(("commands: a flag the release lacks", "commands", page("flag.md", base.replace("--local-overlay me.overlay.ttl", "--local-overlay me.overlay.ttl --no-such-flag", 1)
                                                                                 if "--local-overlay me.overlay.ttl" in base else base + "\n```bash\ncwt sign x.bundle --no-such-flag\n```\n"), "no flag --no-such-flag"))
        controls.append(("commands: a command the release lacks", "commands", page("command.md", base + "\n```bash\ncwt no-such-command --help\n```\n"), "is not a command of cwt"))
        controls.append(("commands: a ckeri wallet command the mounted tree lacks", "commands", page("wallet.md", base + "\n```bash\nckeri wallet local-overlay --network-magic 42\n```\n"), "no such command in docs/wallet.md"))
        controls.append(("commands: a lacks line that is not true", "commands", page("lacks.md", re.sub(r"<!-- ckeri-wallet-lacks: ", "<!-- ckeri-wallet-lacks: seal; ", base, count=1)), "is not true"))
        # a one-character change of the captured view, in a copy of the captured files that the page of the copy includes
        views = tmp / "docs-includes/signer-journey"
        shutil.copytree(CAPTURED, views)
        victim = views / "view-payments.txt"
        victim.write_text(victim.read_text().replace("fee 200000 lovelace", "fee 200001 lovelace", 1))
        controls.append(("view: one character of a view changed", "view", page("view.md", base), "view-payments.txt: the page's capture differs", views))
        stale = tmp / "stale"
        shutil.copytree(CAPTURED, stale)
        (stale / "refusal-stranger-output.txt").write_text((stale / "refusal-stranger-output.txt").read_text().replace("exit status: 25", "exit status: 0"))
        controls.append(("view: a refusal recorded as a success", "view", page("refusal.md", base), "refusal-stranger-output.txt: the page's capture differs", stale))
        typed = page("typed.md", base + "\n```text\ntransaction 1 of 1: " + "0" * 64 + "\n```\n")
        controls.append(("view: a view typed by hand on the page", "view", typed, "typed by hand", CAPTURED))
        for control in controls:
            label, mode, p, needle = control[:4]
            FAILURES = []
            saved = sys.stderr
            sys.stderr = open(os.devnull, "w")
            try:
                (check_commands(p) if mode == "commands" else check_view(p, control[4]))
            finally:
                sys.stderr.close()
                sys.stderr = saved
            if not any(needle in f for f in FAILURES):
                print(f"FAIL: control not caught: {label} (wanted a failure containing {needle!r}, got {FAILURES[:2]})", file=sys.stderr)
                FAILURES = ["a control passed"]
                return
            print(f"control ok: {label}")
    FAILURES = []


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["commands", "view", "write", "self-test"])
    ap.add_argument("--page", default=str(PAGE))
    ap.add_argument("--captured", default=str(CAPTURED), help="the folder of captured files the page includes (view)")
    args = ap.parse_args(["self-test" if a == "--self-test" else a for a in argv])
    if args.mode == "self-test":
        self_test()
    else:
        if not check_release():
            return 1
        if args.mode == "commands":
            check_commands(Path(args.page))
        elif args.mode == "view":
            check_view(Path(args.page), Path(args.captured))
        else:
            shutil.rmtree(CAPTURED, ignore_errors=True)
            capture(CAPTURED)
            print(f"wrote {CAPTURED}")
    return 1 if FAILURES else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
