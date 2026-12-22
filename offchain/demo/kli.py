"""kli of the demo shell: keripy 1.3.5's own command line, with four things done for the person.

1. libsodium: pysodium finds it through ctypes.util.find_library, which finds nothing under the demo shell's PATH, so the library the
   shell ships is named here (the wrapper script of the shell passes its path in DEMO_KLI_LIBSODIUM).
2. The witness pool of the preprod deployment (deploy/preprod/witnesses.json), named once:
   - `kli init` with no --config-file loads the pool's three out-of-band introductions while it creates the keystore, so no `kli oobi resolve` follows;
   - `kli incept` with no --file takes the pool's witness list and threshold (two receipts of three) from the shell's inception file.
   Either default is dropped as soon as the person gives the flag themselves.
3. The passcode, asked at a hidden prompt, once per command. keripy 1.3.5 asks only after a first failed attempt, prints two lines of diagnosis
   (which land in a file when the output of `kli export` is redirected), and `kli incept` cannot ask at all: its retry finds the configuration
   file closed by the failed attempt ("File ... not opened").
4. The witness threshold of `kli rotate`. keripy computes a new threshold when a rotation is given none: 3 for three witnesses, so a plain
   rotation of an identifier incepted with two receipts of three asks for three. Here `kli rotate` keeps the identifier's own threshold when
   neither the command line nor its options file gives one and the rotation leaves the witnesses as they are, also when it names
   them all again. When it cuts, adds or replaces witnesses, keripy's default stands. No other command is touched, also where it rotates (a delegation confirmed, a credential registry).

keripy's own main runs unchanged. The library is named before keripy is imported; the pool and the passcode go into the namespace keripy's parser
returns, after the command line has been parsed and validated; the threshold is given to the rotation once the keystore is open and before any key
moves. The passcode, when the prompt asks for it, is read from the terminal (never from standard input), stored in the namespace's `bran`, and handed to the handler in
this process. It is therefore never in the arguments of the process (/proc/PID/cmdline), never in Python's sys.argv (an argument error
cannot print it), in no file and in no environment variable.
"""
import argparse
import ctypes.util
import os
import shutil
import sys
import tempfile
import termios

LIBSODIUM = os.environ.pop("DEMO_KLI_LIBSODIUM")
CONFIG = os.environ.pop("DEMO_KLI_CONFIG")
# the commands (by the module of their handler) that open an existing keystore and take --passcode
ASKS_PASSCODE = {"incept", "status", "export", "oobi.resolve", "rotate"}

find_library = ctypes.util.find_library
ctypes.util.find_library = lambda name: LIBSODIUM if name in ("sodium", "libsodium") else find_library(name)

from keri.app.cli.commands import rotate  # noqa: E402
from keri.app.cli.kli import main  # noqa: E402

prepare_rotation = rotate.RotateDoer.__init__


def prepare_rotation_keeping_threshold(rotation, *arguments, **keywords):
    prepare_rotation(rotation, *arguments, **keywords)
    if rotation.toad is None and not (rotation.cuts or rotation.adds):
        hab = rotation.hby.habByName(name=rotation.alias)
        if hab is not None and hab.kever.wits and set(rotation.wits or hab.kever.wits) == set(hab.kever.wits):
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
    return line.rstrip(b"\r\n").decode()


def run():
    with tempfile.TemporaryDirectory(prefix="kli-demo-") as staging:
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
                shutil.copyfile(os.path.join(CONFIG, "preprod-witnesses.json"), os.path.join(staging, "keri", "cf", "preprod-witnesses.json"))
                namespace.configDir, namespace.configFile = staging, "preprod-witnesses"
            if command == "incept" and not namespace.file:
                namespace.file = os.path.join(CONFIG, "preprod-witness-pool.json")
            if command in ASKS_PASSCODE and namespace.bran is None:
                namespace.bran = hidden_prompt("Passcode: ")
            return namespace

        argparse.ArgumentParser.parse_args = with_the_shells_defaults
        sys.argv[0] = "kli"
        return main()


sys.exit(run())
