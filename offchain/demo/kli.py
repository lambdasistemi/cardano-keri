"""kli of the demo shell and of the release: keripy 1.3.5's own command line, with six things done for the person.

One program, run in two ways. The demo shell runs this file and names the library and the witness pool it ships (DEMO_KLI_LIBSODIUM, DEMO_KLI_CONFIG).
The release's ckeri-kli-VERSION.py is this file behind a header that names what it needs, with RELEASE and BUILT_IN below filled in
(offchain/flake.nix); scripts/release/check-kli-file.sh compares the two. It is run with `uv run --script`, or by a Python that has keripy 1.3.5.

1. libsodium: pysodium finds it through ctypes.util.find_library, which finds nothing under the demo shell's PATH, so the library the
   shell ships is named here (the wrapper script of the shell passes its path in DEMO_KLI_LIBSODIUM). The release file takes the one the
   system has; with none, one line names the package to install.
2. The witness pool of the preprod deployment (deploy/preprod/witnesses.json), named once:
   - `kli init` with no --config-file loads the pool's three out-of-band introductions while it creates the keystore, so no `kli oobi resolve` follows;
   - `kli incept` with no --file takes the pool's witness list and threshold (two receipts of three) from an inception file made from the same manifest.
   Either default is dropped as soon as the person gives the flag themselves.
3. The passcode, asked at a hidden prompt, once per command. keripy 1.3.5 asks only after a first failed attempt, prints two lines of diagnosis
   (which land in a file when the output of `kli export` is redirected), and `kli incept` cannot ask at all: its retry finds the configuration
   file closed by the failed attempt ("File ... not opened").
4. The witness threshold of `kli rotate`. keripy computes a new threshold when a rotation is given none: 3 for three witnesses, so a plain
   rotation of an identifier incepted with two receipts of three asks for three. Here `kli rotate` keeps the identifier's own threshold when
   neither the command line nor its options file gives one and the rotation leaves the witnesses as they are, also when it names
   them all again. When it cuts, adds or replaces witnesses, keripy's default stands. No other command is touched, also where it rotates (a delegation confirmed, a credential registry).

5. A rotation after a stopped one. `kli rotate` stopped while the witnesses do not answer leaves an event the identifier holds and they have no receipt for; a
   second rotation on top of it may be one they cannot receipt, which leaves the identifier stuck. `kli rotate` refuses while the identifier's last event has fewer receipts
   than its threshold, and names the `kli witness submit` line that sends that event again, written the way the program was started (typed_name). With the threshold met and a receipt still missing, a witness may have missed the event and the next rotation may hang: one line says so, names the same command, and the rotation goes on. That command sends the last event only
   (keripy 1.3.5: app/cli/commands/witness/submit.py names no sequence number and app/agenting.py takes the last), so the line also says that after this rotation it
   no longer sends this event. The receipts are read where `kli status` reads them. An identifier with no
   witnesses needs none. One whose receipts cannot be read (a delegated identifier not yet approved has no accepted event) is not rotated either.

6. A passcode keripy cannot read, such as one with spaces between its groups. keripy's error for it holds the passcode, and it goes to the terminal. Before keripy turns a
   passcode into a key, the shell ends with one line that shows nothing of it, when the first 21 characters are fewer or are not all ones keripy reads. That is where every command
   passes, `kli init` and keripy's own second ask included. `kli passcode set` reads its new passcode on another path, which is as keripy has it.

keripy's own main runs unchanged. The library is named before keripy is imported; the pool and the passcode go into the namespace keripy's parser
returns, after the command line has been parsed and validated; a rotation is checked and given its threshold once the keystore is open and before any key
moves. The passcode, when the prompt asks for it, is read from the terminal (never from standard input), stored in the namespace's `bran`, and handed to the handler in
this process. It is therefore never in the arguments of the process (/proc/PID/cmdline), never in Python's sys.argv (an argument error
cannot print it), in no file and in no environment variable.
"""
import argparse
import ctypes.util
import importlib.metadata
import os
import re
import shlex
import shutil
import sys
import tempfile
import termios

# The release file has the next two lines filled in: the release it is from, and the files of the witness pool by name.
RELEASE = None
BUILT_IN = None
KERIPY = "1.3.5"

# the commands (by the module of their handler) that open an existing keystore and take --passcode
ASKS_PASSCODE = {"incept", "status", "export", "oobi.resolve", "rotate", "witness.submit"}
# what keripy makes its key from is the first 21 characters of a passcode, and these are the ones it can read there
READABLE = re.compile(r"[A-Za-z0-9_+/-]{21}")


def typed_name():
    """How the person types this program, for a line they are told to type: the way they started it. In the demo shell that is `kli`.

    The release file is started through uv or by a Python, and uv sets UV for what it runs. Without UV, a Python was given the file, and the line is
    that same command up to the file, whether or not the file may be executed. With UV, the line is the file's name when that word, on the person's
    PATH, is this file and uv is there for its first line to find, and `uv run --script FILE` otherwise."""
    if RELEASE is None:
        return "kli"
    if "UV" not in os.environ:
        return shlex.join(sys.orig_argv[: len(sys.orig_argv) - len(sys.argv) + 1])
    path = sys.argv[0]
    name = os.path.basename(path)
    # uv puts the script's environment, which has keripy's own `kli`, ahead of the person's PATH
    added = os.path.realpath(os.path.join(sys.prefix, "bin"))
    found = shutil.which(name, path=os.pathsep.join(entry for entry in os.get_exec_path() if os.path.realpath(entry) != added))
    uv = "uv" if shutil.which("uv") else os.environ["UV"]
    if uv == "uv" and found and os.path.samefile(found, path):
        return shlex.quote(name)
    return shlex.join([uv, "run", "--script", path])


def require_keripy():
    try:
        found = importlib.metadata.version("keri")
    except importlib.metadata.PackageNotFoundError:
        found = None
    if found != KERIPY:
        has = "there is none in this Python" if found is None else f"this Python has keripy {found}"
        sys.exit(f"ERR: kli needs keripy {KERIPY} and {has}. `uv run --script` on this file brings it and changes nothing you have installed")


def system_libsodium():
    """The names Fedora (26) and Debian and Ubuntu (23) ship it under, then what the system's own search finds."""
    for name in ("libsodium.so.26", "libsodium.so.23", "libsodium.so"):
        try:
            ctypes.CDLL(name)
            return name
        except OSError:
            pass
    found = ctypes.util.find_library("sodium")
    if found:
        return found
    sys.exit("ERR: libsodium is not installed, and kli needs it: the package is libsodium23 on Debian and Ubuntu, libsodium on Fedora")


require_keripy()
# read before keripy's parser is given `kli` as the program's name
PROGRAM = typed_name()
LIBSODIUM = os.environ.pop("DEMO_KLI_LIBSODIUM", None) or system_libsodium()
# after both checks: a person types this to learn whether what they installed works
if RELEASE and sys.argv[1:] == ["--version"]:
    print(f"{RELEASE}, kli of keripy {KERIPY}")
    sys.exit(0)
CONFIG = os.environ.pop("DEMO_KLI_CONFIG", None)

find_library = ctypes.util.find_library
ctypes.util.find_library = lambda name: LIBSODIUM if name in ("sodium", "libsodium") else find_library(name)

from keri.app import habbing  # noqa: E402
from keri.app.cli.commands import rotate  # noqa: E402
from keri.app.cli.kli import main  # noqa: E402
from keri.db import dbing  # noqa: E402

set_up_keystore = habbing.Habery.setup


def set_up_keystore_with_a_readable_passcode(keystore, **keywords):
    """Where every command turns a passcode into its key: a first ask, keripy's own second ask, --passcode, `kli init`."""
    bran = keywords.get("bran")
    if bran and not keywords.get("seed") and not READABLE.fullmatch(bran[:21]):
        sys.exit("ERR: that is not a passcode, and nothing of it is printed: a passcode is 21 or more letters and digits, with no spaces")
    set_up_keystore(keystore, **keywords)


habbing.Habery.setup = set_up_keystore_with_a_readable_passcode

prepare_rotation = rotate.RotateDoer.__init__



def option(flag, value):
    """A flag and its value as they are typed; a value that starts with a dash is bound to the flag, or it reads as a flag of its own."""
    return f"{flag}{'=' if value.startswith('-') else ' '}{shlex.quote(value)}"


def check_receipts(hab, name, base):
    """No rotation while the last event of the identifier has fewer witness receipts than its threshold, and one line before a rotation on top of an event
    that a witness has not receipted; the receipts are read where `kli status` reads them."""
    typed = " ".join([f"{PROGRAM} witness submit", option("--name", name), option("--alias", hab.name), *([option("--base", base)] if base else [])])
    try:
        last = hab.kever.serder
        receipts = len(hab.db.getWigs(dbing.dgKey(last.preb, last.saidb)))
        threshold = hab.kever.toader.num
        witnesses = len(hab.kever.wits)
    except Exception as error:
        raise ValueError(f"the witness receipts of {hab.name} cannot be read, so nothing was rotated: {error}") from error
    if receipts < threshold:
        raise ValueError(f"the last event of {hab.name} has {receipts} of the {threshold} witness receipts it needs, so nothing was rotated. Type `{typed}`, then rotate")
    if receipts < witnesses:  # the threshold is met: the person decides nothing, and is told what a rotation that hangs would have needed
        print(f"WARNING: the last event of {hab.name} has {receipts} of its {witnesses} witness receipts: a witness may have missed it, and this rotation may hang. "
              f"The line for that, to type before a rotation, is `{typed}`. After the rotation it no longer sends this event.", file=sys.stderr, flush=True)


def prepare_rotation_keeping_threshold(rotation, *arguments, **keywords):
    prepare_rotation(rotation, *arguments, **keywords)
    hab = rotation.hby.habByName(name=rotation.alias)
    if hab is None:  # keripy says that the alias is not one
        return
    check_receipts(hab, keywords["name"], keywords.get("base"))
    if rotation.toad is None and not (rotation.cuts or rotation.adds):
        if hab.kever.wits and set(rotation.wits or hab.kever.wits) == set(hab.kever.wits):
            rotation.toad = hab.kever.toader.num


rotate.RotateDoer.__init__ = prepare_rotation_keeping_threshold


def hidden_prompt(prompt):
    """One line from the controlling terminal with the echo off; no terminal, or echo that cannot be turned off, is a refusal.

    getpass would read standard input, echoing, when it cannot open the terminal or turn the echo off."""
    try:
        fd = os.open("/dev/tty", os.O_RDWR | os.O_NOCTTY)
    except OSError:
        sys.exit("ERR: the passcode is asked at a terminal and there is none here")
    try:
        saved = termios.tcgetattr(fd)
        silent = list(saved)
        silent[3] &= ~termios.ECHO
        try:
            termios.tcsetattr(fd, termios.TCSAFLUSH, silent)
        except termios.error:
            sys.exit("ERR: the terminal cannot turn the echo off, so the passcode is not asked")
        try:
            os.write(fd, prompt.encode())
            line = b""
            while not line.endswith(b"\n"):
                chunk = os.read(fd, 1)
                if not chunk:
                    break
                line += chunk
        finally:
            termios.tcsetattr(fd, termios.TCSAFLUSH, saved)
            os.write(fd, b"\n")
    finally:
        os.close(fd)
    return line.rstrip(b"\r\n").decode(errors="replace")


def run():
    with tempfile.TemporaryDirectory(prefix="kli-demo-") as staging:
        pool = CONFIG
        if pool is None:  # the release file: the pool it holds, written where keripy can read it
            pool = staging
            for name, content in BUILT_IN.items():
                with open(os.path.join(staging, name), "w") as held:
                    held.write(content)
        parse_args = argparse.ArgumentParser.parse_args

        def with_the_shells_defaults(parser, *arguments, **keywords):
            namespace = parse_args(parser, *arguments, **keywords)
            handler = getattr(namespace, "handler", None)
            if handler is None:  # a group or no command: keripy prints its help
                return namespace
            command = handler.__module__.removeprefix("keri.app.cli.commands.")
            if command == "init" and namespace.configFile is None and namespace.configDir is None:
                # keripy reads DIR/keri/cf/NAME.json and opens it for writing; a file it cannot open for writing is not read, with no message. The shell's files are read-only (the store keeps them so), so it gets a private copy that is not: the content only, never the mode (copyfile, not copy)
                os.makedirs(os.path.join(staging, "keri", "cf"))
                shutil.copyfile(os.path.join(pool, "preprod-witnesses.json"), os.path.join(staging, "keri", "cf", "preprod-witnesses.json"))
                namespace.configDir, namespace.configFile = staging, "preprod-witnesses"
            if command == "incept" and not namespace.file:
                namespace.file = os.path.join(pool, "preprod-witness-pool.json")
            if command in ASKS_PASSCODE and namespace.bran is None:
                namespace.bran = hidden_prompt("Passcode: ")
            return namespace

        argparse.ArgumentParser.parse_args = with_the_shells_defaults
        sys.argv[0] = "kli"
        return main()


sys.exit(run())
