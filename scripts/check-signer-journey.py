#!/usr/bin/env python3
"""The signer's journey page (docs/user/signer-journey.md) against the released wallet cwt.

  check-signer-journey.py commands [--page FILE]   every cwt command and flag the page names exists in the release
  check-signer-journey.py view     [--page FILE]   the views and refusals on the page are what the release prints now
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
RELEASE = "0.13.1"
RELEASE_COMMIT = "6917aba3ebf734ac710fbabe3538b7983bf53618"
MOUNTED = "0.2.0"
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

def mounted_commit():
    """The commit of cardano-wallet-tools that ckeri mounts as `ckeri wallet`: the pin of offchain/cabal.project."""
    text = (ROOT / "offchain/cabal.project").read_text(encoding="utf-8")
    m = re.search(r"location: https://github.com/lambdasistemi/cardano-wallet-tools\s*\n\s*tag: ([0-9a-f]{40})", text)
    return m.group(1) if m else None


def check_release():
    ok = True
    code, out, err = run(["cwt", "--version"])
    expected = f"cwt {RELEASE}-commit-{RELEASE_COMMIT}"
    if code != 0 or out.split() != expected.split():
        fail(f"cwt is not the release {RELEASE}: `cwt --version` printed {out.strip()!r} (exit {code}), expected {expected!r}")
        ok = False
    # the release that ckeri wallet mounts, built by the same flake from the commit offchain/cabal.project pins: when that pin moves, the page's section on it is rewritten
    commit = mounted_commit()
    code, out, err = run(["cwt-mounted", "--version"])
    if commit is None:
        fail("offchain/cabal.project pins no cardano-wallet-tools commit")
        ok = False
    elif code != 0 or out.split()[1:2] != [f"{MOUNTED}-commit-{commit}"]:
        fail(f"cwt-mounted is not the release ckeri wallet mounts ({MOUNTED}, commit {commit}): `cwt-mounted --version` printed {out.strip()!r} (exit {code})")
        ok = False
    return ok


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


# where a command ends: a shell operator, a subshell, a diagram label's end or line break, the end of an arrow
SEGMENT_END = re.compile(r"&&|\|\||\||;|\$\(|\(|\)|`|<br\s*/?>|\[|\]|-->")
# a redirection ends the words of a command
REDIRECTION = re.compile(r"^(>|>>|\d*>(&\d)?|<|<<<?|\d*<\()")
CWT_WORD = re.compile(r"(?<![\w./:-])cwt(?![\w:-])")
WALLET_WORDS = re.compile(r"(?<![\w./:-])ckeri\s+wallet(?![\w-])")


def sources(lines):
    """Every piece of the page that is not running prose, derived from its markup and not from a list of places: each line of a fenced block (whatever its kind: a
    shell block, an output, a diagram), continuation lines joined, and each inline code span. And the prose that is left, for the one rule it must obey."""
    code, prose, fence, pending = [], [], False, ""
    for line in lines:
        if line.lstrip().startswith("```"):
            fence = not fence
            if pending:
                code.append(pending)
            pending = ""
            continue
        if fence:
            text = pending + " " + line.strip() if pending else line
            pending = ""
            if text.endswith("\\"):
                pending = text[:-1].rstrip()
                continue
            code.append(text)
        else:
            code.extend(re.findall(r"`([^`\n]+)`", line))
            prose.append(re.sub(r"`[^`\n]+`", " ", line))
    if pending:
        code.append(pending)
    return code, prose


def invocations(code):
    """(program, words) for every `cwt` and every `ckeri wallet` anywhere in the code pieces, each command of a compound line on its own; `words` is what follows the
    program up to the end of the command."""
    found = []
    for piece in code:
        for segment in SEGMENT_END.split(piece):
            for program, pattern in (("cwt", CWT_WORD), ("ckeri wallet", WALLET_WORDS)):
                for m in pattern.finditer(segment):
                    words = []
                    for token in segment[m.end():].split():
                        if REDIRECTION.match(token):
                            break
                        words.append(token.strip("\"';"))
                    found.append((program, [w for w in words if w]))
    return found


def is_flag(token):
    return token.startswith("-") and len(token) > 1 and not token[1].isdigit()


def takes_value(text, flag):
    """Whether the help text shows the flag with a value after it (`--rules DIR`), and not alone (`--help  Show this help text`)."""
    return re.search(r"(?<![\w-])" + re.escape(flag) + r"\s+[A-Z][A-Z0-9_]*(?![A-Za-z])", text) is not None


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


class CwtTree:
    """The commands of the cwt on the PATH, read from its help."""
    name = "cwt"

    def children(self, path):
        return subcommands(path) or []

    def text(self, path):
        code, text = help_of(path)
        return text if code == 0 else None


class WalletTree:
    """The commands of the mounted tree, read from docs/wallet.md."""
    name = "ckeri wallet"

    def __init__(self):
        self.sections = wallet_sections()

    def children(self, path):
        n = len(path)
        return sorted({k[n] for k in self.sections if len(k) > n and k[:n] == tuple(path)})

    def text(self, path):
        return self.sections.get(tuple(path))


def read_statement(tokens, tree):
    """Walk the tokens down the tree of commands. Returns (path, flags, errors): the path of the command reached, every flag of the statement and the faults found.

    A word where the tree has commands must be one of them (a prefix is not enough: `bundle chekc` is refused), and every flag, whatever follows it, is a flag of the
    command reached. A flag that the help shows with a value takes the next word as its value."""
    path, flags, errors, i = [], [], [], 0
    while i < len(tokens):
        t = tokens[i]
        if is_flag(t):
            name = t.split("=")[0]
            flags.append(name)
            text = tree.text(path) or ""
            if "=" not in t and takes_value(text, name):
                i += 1
        else:
            kids = tree.children(path)
            if kids:
                if t in kids:
                    path.append(t)
                else:
                    errors.append(f"{t!r} is not a command of `{tree.name}{(' ' + ' '.join(path)) if path else ''}` (its commands: {', '.join(kids)})")
                    break
        i += 1
    return path, flags, errors


def check_commands(page):
    text = page.read_text(encoding="utf-8")
    lines = expand(text)
    code, prose = sources(lines)
    found = invocations(code)
    seen, lacks, flags_named, bare = set(), set(), set(), []
    cwt_tree, wallet = CwtTree(), WalletTree()
    # the one rule for prose: an invocation is code, so that it is read; a `cwt` or a `ckeri wallet` followed by a command or a flag outside code is refused
    commands = set(cwt_tree.children([]))
    for line in prose:
        for m in CWT_WORD.finditer(line):
            nxt = line[m.end():].split()[:1]
            if nxt and (nxt[0] in commands or is_flag(nxt[0])):
                fail(f"an invocation is written as prose, where it is not read: {line.strip()[max(0, m.start() - 20):m.end() + 30]!r}; put it in code")
        for m in WALLET_WORDS.finditer(line):
            nxt = line[m.end():].split()[:1]
            if nxt and (nxt[0] in wallet.children([]) or is_flag(nxt[0])):
                fail(f"an invocation is written as prose, where it is not read: {line.strip()[max(0, m.start() - 20):m.end() + 30]!r}; put it in code")
    for program, tokens in found:
        if not tokens:
            continue  # the program named, with no command: a mention
        if program == "cwt":
            path, flags, errors = read_statement(tokens, cwt_tree)
            for e in errors:
                fail(f"`cwt {' '.join(tokens)}`: {e}")
            if errors:
                continue
            helptext = cwt_tree.text(path)
            if helptext is None:
                fail(f"`cwt {' '.join(path)} --help` failed")
                continue
            if path:
                seen.add(" ".join(path))
            for f in flags:
                flags_named.add(f)
                if not has_flag(helptext, f):
                    fail(f"`cwt {' '.join(path)}` has no flag {f} in cwt {RELEASE}")
                elif path and wallet.text(path) is None:
                    lacks.add(" ".join(path))
                elif path and not has_flag(wallet.text(path), f):
                    lacks.add(f"{' '.join(path)} {f}")
            if path and wallet.text(path) is None:
                lacks.add(" ".join(path))
        else:
            path, flags, errors = read_statement(tokens, wallet)
            for e in errors:
                fail(f"`ckeri wallet {' '.join(tokens)}`: {e} (docs/wallet.md, the page of the mounted tree)")
            if errors:
                continue
            for f in flags:
                if not has_flag(wallet.text(path) or "", f):
                    fail(f"`ckeri wallet {' '.join(path)}` has no flag {f} in the mounted tree (docs/wallet.md)")
    # a span of inline code that is a flag with its value (`--signing-key-vault alice.age`): each flag of it is a flag of some command the page names
    for line in lines:
        if line.startswith("```"):
            continue
        for span in re.findall(r"`(--[^`\n]+)`", line):
            bare.extend(t.split("=")[0] for t in span.split() if t.startswith("--"))
    helps = "\n".join(help_of(c.split())[1] for c in seen)
    for f in sorted(set(bare) - set(flags_named)):
        flags_named.add(f)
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
    print(f"commands: {len(found)} invocations, {len(seen)} cwt commands ({', '.join(sorted(seen))}), {len(flags_named)} flags")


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
    ("bundle-check-honest", "other-steps", "examples/nothing-but-payments/honest.hex", "bundle-check"),
    ("bundle-check-refused", "other-steps", "examples/nothing-but-payments/stranger-output.hex", "bundle-check"),
    ("offline-signing", "other-steps", "examples/nothing-but-payments/honest.hex", "offline"),
    ("ckeri-wallet-version-2-bundle", "other-steps", "examples/nothing-but-payments/honest.hex", "mounted"),
]


def render(command, code, out, err, extra="", note=""):
    """One captured file: the command, what it wrote to standard error, to standard output, and its exit status."""
    parts = [f"$ {command}"]
    if note:
        parts.append(f"# {note}")
    if err:
        parts.append(err.rstrip("\n"))
    if out:
        parts.append(out.rstrip("\n"))
    if extra:
        parts.append(extra)
    parts.append(f"exit status: {code}")
    return "\n".join(parts) + "\n"


OFFLINE_RAN = ["Nix sandbox"]
DETAILS = {}


def unshare_allowed():
    """Whether this machine allows `unshare -rn` (a hosted runner may refuse user namespaces)."""
    return run(["unshare", "-rn", "true"])[0] == 0


def isolation_fault(interfaces, home):
    """None when the build saw only the loopback interface and no home directory, else what it saw. `interfaces` and `home` are what the derivation wrote
    (None when it wrote nothing)."""
    if interfaces is None or home is None:
        return "the build did not record the network interfaces and the home directory it saw"
    names = interfaces.split()
    if names != ["lo"]:
        return f"the build saw the network interfaces {names}, not only `lo`: Nix's sandbox is off on this machine"
    if home.strip() != "absent":
        return "the build had a home directory"
    return None


def offline_in_nix_sandbox(work, args):
    """`cwt sign` run inside a Nix build: its sandbox has no network and no home. The bundle, the package, the overlay and the key are copied into the build's input, so
    what is run is what the reader has in the folder. Returns (exit status, standard output, standard error, the witness files written)."""
    inp = work / "offline-input"
    shutil.rmtree(inp, ignore_errors=True)
    inp.mkdir()
    for name in ("step.bundle", "me.overlay.ttl", "signer.skey"):
        shutil.copy(work / name, inp / name)
    shutil.copytree(work / "registry-package", inp / "registry-package")
    (inp / "argv").write_text("\n".join(args) + "\n")
    extra = os.environ.get("SIGNER_JOURNEY_NIX_OPTIONS", "").split()  # a way to show the isolation check red, e.g. `--option sandbox false`
    if extra:
        (inp / "nonce").write_text(" ".join(extra))  # a build of its own: an output built under the sandbox is not reused
    expr = (f'let f = builtins.getFlake "path:{ROOT / "tools/signer-journey"}"; '
            f'in f.lib.x86_64-linux.offlineSign (builtins.path {{ path = "{inp}"; name = "offline-input"; }})')
    code, out, err = run(["nix", "build", "--impure", "--no-link", "--print-out-paths", "--no-write-lock-file", *extra, "--expr", expr])
    if code != 0:
        fail(f"the Nix build that runs `cwt sign` with no network failed (exit {code}): {err.strip()[-600:]}")
        return 1, "", "", []
    result = Path(out.strip().splitlines()[-1])
    seen = lambda name: (result / name).read_text() if (result / name).exists() else None
    fault = isolation_fault(seen("interfaces"), seen("home"))
    if fault:
        fail(f"offline-signing: {fault}")
    names = (result / "listing").read_text().split() if (result / "listing").exists() else []
    return int((result / "status").read_text()), (result / "stdout").read_text(), (result / "stderr").read_text(), sorted(names)


def capture(dest):
    """Write the captured files into dest from the committed packages, with this cwt, in a folder of their own."""
    OFFLINE_RAN[:] = ["Nix sandbox"]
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
            if how == "mounted":
                command = ["cwt", "sign", bundle.name, "--signing-key", "signer.skey", "--network-magic", NETWORK_MAGIC, "--out", "witnesses"]
                code, out, err = run(["cwt-mounted", *command[1:]], cwd=work, env=env)
                (dest / f"{name}.txt").write_text(render(" ".join(command), code, out, err, note=f"run with the release {MOUNTED} that is mounted as ckeri wallet"))
                continue
            # the identity the registry publishes for its package: what the wallet reads from the folder, before anything is pinned
            _, _, check_err = run(["cwt", "bundle", "check", bundle.name, "--rules", "registry-package"], cwd=work, env=env)
            m = re.search(r"^rule set: \S+ \S+ (sha256:[0-9a-f]{64})", check_err, re.M)
            if not m:
                fail(f"{name}: cwt bundle check named no rule set identity: {check_err.strip()}")
                continue
            identity = m.group(1)
            rules = ["--rules", "registry-package", "--rules-identity", identity]
            if how == "bundle-check":
                command = ["cwt", "bundle", "check", bundle.name, *rules, "--local-overlay", "me.overlay.ttl"]
                code, out, err = run(command, cwd=work, env=env)
                (dest / f"{name}.txt").write_text(render(" ".join(command), code, out, err))
                continue
            sign = ["cwt", "sign", bundle.name, *rules, "--local-overlay", "me.overlay.ttl", *key, "--out", "witnesses"]
            if how == "offline":
                # no network at all: a network namespace with a loopback that is down; the witness is written beside the bundle and listed
                # its own destination: `cwt sign` refuses to write a witness file that exists, and the transaction was signed in the step before
                args = [*sign[1:-1], "offline-witnesses"]
                command = ["unshare", "-rn", "cwt", *args]
                code, out, err, names = offline_in_nix_sandbox(work, args)
                if unshare_allowed():
                    # where user namespaces are allowed, the command the page shows is run as well and must print the same
                    c2, o2, e2 = run(command, cwd=work, env=env)
                    names2 = sorted(p.name for p in (work / "offline-witnesses").iterdir()) if (work / "offline-witnesses").is_dir() else []
                    if (c2, o2, e2, names2) != (code, out, err, names):
                        fail(f"{name}: `unshare -rn cwt sign` and the Nix sandbox print different things (exit {c2} and {code})")
                    OFFLINE_RAN.append("unshare -rn")
                listing = "$ ls offline-witnesses\n" + "\n".join(names) if names else ""
                (dest / f"{name}.txt").write_text(render(" ".join(command), code, out, err, listing))
                DETAILS[name] = (code, err)
                continue
            code, out, err = run(sign, cwd=work, env=env)
            (dest / f"{name}.txt").write_text(render(" ".join(sign), code, out, err))
            DETAILS[name] = (code, err)
    finally:
        shutil.rmtree(work, ignore_errors=True)


EXPECTED_STATUS = {"view-payments": 0, "view-scripts": 0, "view-burn": 0, "refusal-stranger-output": 25, "refusal-burn-of-another": 25,
                   "bundle-check-honest": 0, "bundle-check-refused": 22, "offline-signing": 0, "local-overlay": 0, "address": 0,
                   "ckeri-wallet-version-2-bundle": 25}


def included_files(text):
    """The real file of each include of the page, in the order of the page: a path is read from the root of the repository, as the snippet extension of mkdocs reads it."""
    return [(ROOT / m.group(1)).resolve() for m in re.finditer(r'^\s*--8<--\s+"([^"]+)"\s*$', text, re.M)]


def check_view(page):
    """The files the page includes, each resolved to its real path, are the files the release writes now, byte for byte; every file the release writes is included."""
    with tempfile.TemporaryDirectory(prefix="signer-journey-fresh-") as fresh:
        capture(fresh)
        now = {p.name: p.read_text() for p in Path(fresh).iterdir()}
    for name, status in EXPECTED_STATUS.items():
        text = now.get(f"{name}.txt")
        if text is None:
            fail(f"the release wrote no capture for {name}")
        elif not text.rstrip("\n").endswith(f"exit status: {status}"):
            code, err = DETAILS.get(name, ("?", ""))
            fail(f"{name}: expected {status}, got {text.rstrip().splitlines()[-1]!r}; what the command wrote to standard error: {err.strip()[-800:]!r}")
    text = Path(page).read_text(encoding="utf-8")
    files = included_files(text)
    included = set()
    for f in files:
        if not f.is_file():
            fail(f"the page includes {f}, which is not a file")
            continue
        if f.name not in now:
            fail(f"the page includes {f.name}, which the release does not write")
            continue
        included.add(f.name)
        if f.read_text() != now[f.name]:
            theirs = f.read_text().splitlines()
            first = next((i for i, (a, b) in enumerate(zip(now[f.name].splitlines(), theirs)) if a != b), None)
            where = f"line {first + 1}" if first is not None else "the number of lines"
            fail(f"{f.name}: the file the page includes ({f}) differs from what cwt {RELEASE} prints now ({where}); run `scripts/check-signer-journey.py write`")
    for name in sorted(set(now) - included):
        fail(f"{name}: written by the release and not included on the page")
    for orphan in sorted(p.name for p in CAPTURED.iterdir() if p.is_file() and p.resolve() not in set(files)):
        fail(f"{orphan}: committed under {CAPTURED} and not included on the page")
    for line in text.splitlines():
        if re.match(r"^(transaction \d+ of \d+: [0-9a-f]{64}|rule set: \S+ \S+ sha256:)", line.strip()):
            fail(f"the page carries a view typed by hand: {line.strip()[:60]!r}")
    print(f"view: {len(now)} captured files regenerated with cwt {RELEASE}; {len(files)} includes of the page resolved and compared; the offline step run by: {', '.join(OFFLINE_RAN)}")


# ---------------------------------------------------------------- the controls

def self_test():
    """Each check passes on the committed page, and fails on a planted fault of its own kind."""
    global FAILURES
    if not check_release():
        return
    check_commands(PAGE)
    check_view(PAGE)
    if FAILURES:
        return
    base = PAGE.read_text(encoding="utf-8")
    inc = "docs-includes/signer-journey/"
    controls = []
    with tempfile.TemporaryDirectory(prefix="signer-journey-control-") as tmp:
        tmp = Path(tmp)

        def page(name, text):
            p = tmp / name
            p.write_text(text, encoding="utf-8")
            return p

        def with_copy_of_captured(name, edit):
            """A page whose includes are a copy of the captured files, one of which is changed by `edit`: the copy is elsewhere and its names are the same."""
            folder = tmp / name
            shutil.copytree(CAPTURED, folder)
            edit(folder)
            return page(name + ".md", base.replace(inc, str(folder) + "/"))

        def change(file, old, new):
            def edit(folder):
                f = folder / file
                text = f.read_text()
                assert old in text, f"the control's edit does not apply to {file}"
                f.write_text(text.replace(old, new, 1))
            return edit

        def appended(fence):
            return base + "\n" + fence + "\n"

        controls.append(("commands: a flag the release lacks", "commands", page("flag.md", appended("```bash\ncwt sign x.bundle --no-such-flag\n```")), "no flag --no-such-flag"))
        controls.append(("commands: a command the release lacks", "commands", page("command.md", appended("```bash\ncwt no-such-command --help\n```")), "is not a command of"))
        controls.append(("commands: a misspelled subcommand", "commands", page("typo.md", appended("```bash\ncwt bundle chekc step.bundle\n```")), "'chekc' is not a command of `cwt bundle`"))
        controls.append(("commands: a misspelled flag with a value in inline code", "commands", page("inline.md", appended("Use `--signing-key-vualt alice.age` here.")), "--signing-key-vualt is named on the page"))
        controls.append(("commands: a misspelled flag with a value in a statement", "commands", page("value.md", appended("```bash\ncwt sign x.bundle --signing-key-vualt alice.age\n```")), "no flag --signing-key-vualt"))
        controls.append(("commands: a ckeri wallet command the mounted tree lacks", "commands", page("wallet.md", appended("```bash\nckeri wallet local-overlay --network-magic 42\n```")), "'local-overlay' is not a command of `ckeri wallet`"))
        controls.append(("commands: a misspelled ckeri wallet subcommand", "commands", page("wallet-typo.md", appended("```bash\nckeri wallet bundle chekc step.bundle\n```")), "'chekc' is not a command of `ckeri wallet bundle`"))
        label = '"cwt sign<br/>rules, then the view"'
        assert label in base, "the control's edit does not apply: the diagram label of the page has changed"
        controls.append(("commands: a misspelled command in a diagram label", "commands", page("diagram.md", base.replace(label, '"cwt sgin<br/>rules, then the view"')), "'sgin' is not a command of"))
        controls.append(("commands: a second command after && on one line", "commands", page("and.md", appended("```bash\ncwt address --signing-key k --network-magic 42 && cwt bundle chekc y\n```")), "'chekc' is not a command of `cwt bundle`"))
        controls.append(("commands: a second command after ; on one line", "commands", page("semi.md", appended("```bash\ncwt address --signing-key k --network-magic 42; cwt sgin y\n```")), "'sgin' is not a command of"))
        controls.append(("commands: a second command after a pipe", "commands", page("pipe.md", appended("```bash\ncwt local-overlay --signing-key k --network-magic 42 | cwt no-such\n```")), "'no-such' is not a command of"))
        controls.append(("commands: a second ckeri wallet command after && on one line", "commands", page("wallet-and.md", appended("```bash\ncwt address --signing-key k --network-magic 42 && ckeri wallet bundle chekc y\n```")), "'chekc' is not a command of `ckeri wallet bundle`"))
        controls.append(("commands: an invocation in inline code after a subshell", "commands", page("subshell.md", appended("Use `x=$(cwt sgin y)` here.")), "'sgin' is not a command of"))
        controls.append(("commands: an invocation written as prose", "commands", page("prose.md", appended("Then run cwt sign to check it.")), "written as prose"))
        controls.append(("commands: a misspelled overlay flag of bundle check", "commands", page("overlay-flag.md", appended("```bash\ncwt bundle check x.bundle --local-overlya me.overlay.ttl\n```")), "no flag --local-overlya"))
        controls.append(("commands: bundle check --local-overlay that the lacks line does not name", "commands", page("lacks-overlay.md", base.replace("; bundle check --local-overlay -->", " -->")), "bundle check --local-overlay"))
        controls.append(("commands: a lacks line that is not true", "commands", page("lacks.md", re.sub(r"<!-- ckeri-wallet-lacks: ", "<!-- ckeri-wallet-lacks: seal; ", base, count=1)), "is not true"))
        controls.append(("view: one digit of a view changed, in a copy elsewhere with the same names", "view",
                         with_copy_of_captured("copy-digit", change("view-payments.txt", "fee 200000 lovelace", "fee 200001 lovelace")), "view-payments.txt: the file the page includes"))
        controls.append(("view: a refusal recorded as a success", "view",
                         with_copy_of_captured("copy-status", change("refusal-stranger-output.txt", "exit status: 25", "exit status: 0")), "refusal-stranger-output.txt: the file the page includes"))
        controls.append(("view: a view typed by hand on the page", "view", page("typed.md", appended("```text\ntransaction 1 of 1: " + "0" * 64 + "\n```")), "typed by hand"))
        controls.append(("view: a captured file the page does not include", "view", page("dropped.md", base.replace('--8<-- "' + inc + 'view-burn.txt"', "")), "view-burn.txt: written by the release and not included"))
        for label, mode, p, needle in controls:
            FAILURES = []
            saved = sys.stderr
            sys.stderr = open(os.devnull, "w")
            try:
                (check_commands(p) if mode == "commands" else check_view(p))
            finally:
                sys.stderr.close()
                sys.stderr = saved
            if not any(needle in f for f in FAILURES):
                print(f"FAIL: control not caught: {label} (wanted a failure containing {needle!r}, got {FAILURES[:3]})", file=sys.stderr)
                FAILURES = ["a control passed"]
                return
            print(f"control ok: {label}")
        for label, interfaces, home, needle in [
            ("offline: a build that saw a second network interface", "lo\neth0\n", "absent\n", "eth0"),
            ("offline: a build that had a home directory", "lo\n", "present\n", "home directory"),
            ("offline: a build that recorded nothing", None, None, "did not record"),
        ]:
            fault = isolation_fault(interfaces, home)
            if not fault or needle not in fault:
                print(f"FAIL: control not caught: {label} (got {fault!r})", file=sys.stderr)
                FAILURES = ["a control passed"]
                return
            print(f"control ok: {label}")
        if isolation_fault("lo\n", "absent\n") is not None:
            print("FAIL: the isolation check refuses a build that saw only lo and no home", file=sys.stderr)
            FAILURES = ["a control passed"]
            return
        print(f"{len(controls) + 3} controls, each caught by its own planted fault")
    FAILURES = []


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["commands", "view", "write", "self-test"])
    ap.add_argument("--page", default=str(PAGE))
    args = ap.parse_args(["self-test" if a == "--self-test" else a for a in argv])
    if args.mode == "self-test":
        self_test()
    else:
        if not check_release():
            return 1
        if args.mode == "commands":
            check_commands(Path(args.page))
        elif args.mode == "view":
            check_view(Path(args.page))
        else:
            shutil.rmtree(CAPTURED, ignore_errors=True)
            capture(CAPTURED)
            print(f"wrote {CAPTURED}")
    return 1 if FAILURES else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
