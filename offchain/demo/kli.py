"""kli of the demo shell: keripy 1.3.5's own command line, with three things done for the person.

1. libsodium: pysodium finds it through ctypes.util.find_library, which finds nothing under the demo shell's PATH, so the library the
   shell ships is named here (the wrapper script of the shell passes its path in DEMO_KLI_LIBSODIUM).
2. The witness pool of the preprod deployment (deploy/preprod/witnesses.json), named once:
   - `kli init` with no --config-file loads the pool's three out-of-band introductions while it creates the keystore, so no `kli oobi resolve` follows;
   - `kli incept` with no --file takes the pool's witness list and threshold (two receipts of three) from the shell's inception file.
   Either default is dropped as soon as the person gives the flag themselves.
3. The passcode, asked at a hidden prompt, once per command. keripy 1.3.5 asks only after a first failed attempt, prints two lines of diagnosis
   (which land in a file when the output of `kli export` is redirected), and `kli incept` cannot ask at all: its retry finds the configuration
   file closed by the failed attempt ("File ... not opened"). The passcode is read here with getpass (the terminal, echo off) and handed to
   keripy as an element of this process's sys.argv: it is not in the command line of the process (/proc/PID/cmdline holds the arguments the
   process was started with), in no file and in no environment variable.
"""
import ctypes.util
import getpass
import os
import shutil
import sys
import tempfile

LIBSODIUM = os.environ.pop("DEMO_KLI_LIBSODIUM")
CONFIG = os.environ.pop("DEMO_KLI_CONFIG")
# the subcommands that open an existing keystore and take --passcode
ASKS_PASSCODE = {"incept", "status", "export", "oobi", "rotate"}

find_library = ctypes.util.find_library
ctypes.util.find_library = lambda name: LIBSODIUM if name in ("sodium", "libsodium") else find_library(name)

from keri.app.cli.kli import main  # noqa: E402


def given(arguments, *flags):
    return any(a == f or a.startswith(f + "=") for a in arguments for f in flags)


def prepared(arguments, staging):
    """The arguments to run keripy with: the person's own, then what the shell adds."""
    subcommand = next((a for a in arguments if not a.startswith("-")), None)
    extra = []
    if subcommand == "init" and not given(arguments, "--config-file", "--config-dir", "-c", "-h", "--help"):
        # keripy reads DIR/keri/cf/NAME.json and opens it for writing, so it gets a private copy (the shell's files are read-only)
        os.makedirs(os.path.join(staging, "keri", "cf"))
        shutil.copy(os.path.join(CONFIG, "preprod-witnesses.json"), os.path.join(staging, "keri", "cf", "preprod-witnesses.json"))
        extra += ["--config-dir", staging, "--config-file", "preprod-witnesses"]
    if subcommand == "incept" and not given(arguments, "--file", "-f", "-h", "--help"):
        extra += ["--file", os.path.join(CONFIG, "preprod-witness-pool.json")]
    if subcommand in ASKS_PASSCODE and not given(arguments, "--passcode", "-p", "--nopasscode", "-h", "--help"):
        extra += ["--passcode", getpass.getpass("Passcode: ")]
    return arguments + extra


with tempfile.TemporaryDirectory(prefix="kli-demo-") as staging:
    sys.argv = ["kli"] + prepared(sys.argv[1:], staging)
    status = main()
sys.exit(status)
