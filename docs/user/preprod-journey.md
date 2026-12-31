# Register an identifier on preprod

This page is for someone who has never seen the project. At the end you have an identifier of your own, registered on Cardano's preprod test network, with its key changed once and the registry following the change. You need a Linux x86_64 machine and about 100 ada of preprod test money, most of which stays in the registry. You do not need Nix.

!!! warning "Test money only"
    The released `ckeri` is for test networks. Nothing here uses real ada, and the program refuses the main network.

Words this page uses:

- **identifier**: a name you control with your own keys, made with the KERI tool `kli`;
- **witness**: a server that signs a receipt for each event of your identifier it sees;
- **registry**: the list, on Cardano, of the identifiers it holds;
- **checkpoint**: your entry in the registry, holding your current key;
- **booking** and **folding**: you enter in two steps. You book a request; someone folds it into the registry. Here that someone is also you, with a second wallet.

```mermaid
flowchart TD
    make["Make an identifier"] -->|witnesses sign receipts| book["Book it, with your first wallet"]
    book -->|a booking waits| fold["Fold it, with your second wallet"]
    fold -->|the registry holds your key| read["Read its status"]
    read -->|when you want a new key| change["Change the key"]
    change -->|witnesses sign receipts| send["Send the change to the registry"]
    send -->|the registry holds the new key| again["Read its status again"]
```

Type one command at a time and read what it prints before the next one. [What was tried](#what-was-tried) says which steps have been run, and where.

## Install ckeri

Pick the release once. Every later line that needs it reads it from here:

```sh
version=0.15.0
```

Make one folder for this journey. Every command below is typed in it:

```sh
mkdir -p ~/ckeri-journey && cd ~/ckeri-journey
```

You need `curl`. If you do not have it, install it first; on Debian or Ubuntu:

```sh
sudo apt-get update && sudo apt-get install -y curl ca-certificates
```

Take one of the three packages. Each download is followed by a comparison with the digest of that file; go on only when it prints `OK`.

On Debian or Ubuntu:

```sh
curl -fsSLO "https://github.com/lambdasistemi/cardano-keri/releases/download/v$version/ckeri_${version}_amd64.deb"
echo "1bfa7a71add59af6d1b1dc3bb0527b51893f4a6c7fc312da108ed03c1453a48d  ckeri_${version}_amd64.deb" | sha256sum --check
sudo dpkg -i "ckeri_${version}_amd64.deb"
```

On Fedora and the like:

```sh
curl -fsSLO "https://github.com/lambdasistemi/cardano-keri/releases/download/v$version/ckeri-$version-1.x86_64.rpm"
echo "d237470f7dc5afe56a8e0b56e5d5543fb565dc0ca9fb49fbafd33032c5775db4  ckeri-$version-1.x86_64.rpm" | sha256sum --check
sudo rpm -U --nosignature "ckeri-$version-1.x86_64.rpm"
```

Anywhere else, the AppImage. It is one file; it needs FUSE and user namespaces:

```sh
curl -fsSLO "https://github.com/lambdasistemi/cardano-keri/releases/download/v$version/ckeri-$version-x86_64.AppImage"
echo "79debe351a61e9269f1a8acc3aa83fef41d7eb6c53d7803d191a820bcfd5112e  ckeri-$version-x86_64.AppImage" | sha256sum --check
chmod +x "ckeri-$version-x86_64.AppImage"
mkdir -p bin && ln -sf "$PWD/ckeri-$version-x86_64.AppImage" bin/ckeri
export PATH="$HOME/ckeri-journey/bin:$PATH"
```

The program stays in your journey folder, and a `ckeri` you may have elsewhere is not replaced. In a new terminal, type the last line again.

Then ask the program what it is:

```sh
ckeri --version
```

It prints two rows. The first holds the release you picked and the commit it was built from. If it names another release, another `ckeri` comes first in your shell; after installing a package, `export PATH="/usr/bin:$PATH"` puts the one you installed first.

## Install kli

`kli` is the command line of keripy, the KERI implementation in Python. Install the system's cryptography library and Python's virtual environments (Ubuntu names; on another system install the same two things):

```sh
sudo apt-get update && sudo apt-get install -y libsodium23 python3-venv
```

A plain `pip install keri==1.3.5` fails on Ubuntu 24.04, whose Python is 3.12.3 while one library keripy needs asks for 3.12.6 or later. `uv` fetches a suitable Python for keripy alone:

```sh
python3 -m venv ~/ckeri-journey/tools
~/ckeri-journey/tools/bin/pip install uv
UV_TOOL_DIR=~/ckeri-journey/uv-tools UV_TOOL_BIN_DIR=~/ckeri-journey/uv-bin ~/ckeri-journey/tools/bin/uv tool install --python 3.12.11 keri==1.3.5
```

keripy goes into your journey folder, so one you may have already is not replaced.

## The kli wrapper

`kli` as keripy ships it cannot ask for your passcode when it makes an identifier: it takes it only as a word on the command line, where other programs on the machine can read it. This project's wrapper, one Python file, asks at a hidden prompt instead. It also knows the three witnesses, and keeps your witness threshold when you change your key.

Fetch the file of the release you picked, and compare its digest before you use it:

```sh
curl -fsSLo kli.py "https://raw.githubusercontent.com/lambdasistemi/cardano-keri/v$version/offchain/demo/kli.py"
echo "7eb1bc5289a116f1f077eeca5ab75ab1dd980a1b9276edd98a0939b1b0d8a29d  kli.py" | sha256sum --check
```

The wrapper reads two small files. They name the project's three [preprod witnesses](preprod-witness-pool.md) and ask for two receipts of the three:

```sh
mkdir -p kli-settings
cat > kli-settings/preprod-witnesses.json <<'END'
{"dt": "2026-12-07T00:00:00.000000+00:00", "iurls": [
  "https://witness-1.preprod.plutimus.com/oobi/BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLI/controller",
  "https://witness-2.preprod.plutimus.com/oobi/BBkK9o9mMm_nIu5yl3x3L7ti8cYoKg-AoxpqQapMcE5B/controller",
  "https://witness-3.preprod.plutimus.com/oobi/BNP31dFWbqS_oUe2CUu24Ct7cQjpk3DscLzbpGT5OEz4/controller"
]}
END
cat > kli-settings/preprod-witness-pool.json <<'END'
{"transferable": true, "toad": 2, "icount": 1, "isith": 1, "ncount": 1, "nsith": 1, "wits": [
  "BCZT7to0flgH8Kb98kiOkexEJYNQcyhuldaS__c5QaLI",
  "BBkK9o9mMm_nIu5yl3x3L7ti8cYoKg-AoxpqQapMcE5B",
  "BNP31dFWbqS_oUe2CUu24Ct7cQjpk3DscLzbpGT5OEz4"
]}
END
```

Give your shell a `kli` command that runs the wrapper. In a new terminal, type this again and `cd ~/ckeri-journey`. The library path is Ubuntu's; elsewhere, name your own `libsodium.so`:

```sh
kli() {
  PYTHONWARNINGS=ignore DEMO_KLI_LIBSODIUM=/usr/lib/x86_64-linux-gnu/libsodium.so.23 DEMO_KLI_CONFIG="$HOME/ckeri-journey/kli-settings" \
    "$HOME/ckeri-journey/uv-tools/keri/bin/python" "$HOME/ckeri-journey/kli.py" "$@"
}
```

Your **passcode** locks the keys of your identifier on this machine. Choose 21 or more letters and digits, with no spaces and no hyphens, and keep it. `kli` asks for it at a hidden prompt, once for each command. Type it there and nowhere else.

## Tell ckeri where to look

Two settings say which network and where the program reads it. Koios is a public service that answers questions about the chain; this address needs no account. Type them in your shell, and again in a new terminal:

```sh
export CWT_KOIOS_URL=https://preprod.koios.rest/api/v1
export CWT_NETWORK_MAGIC=1
```

They hold for this shell alone, and win over a wallet settings file you may already have, which is left as it is.

A file in your journey folder says which registry. Its **state token** is all you need to use a registry someone else made:

```sh
cat > singular.json <<'END'
{"state-token": "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a.6b56fac716f80b9048315ccace119dab29a2367ddd9af92ee0c2dda464c95f2c"}
END
```

That registry is a test registry of this project, deployed on preprod on 21 December 2026. It works as long as the project leaves its published scripts unspent, and the next generation of contracts replaces it. Its terms:

| term | value | what it means for you |
|---|---|---|
| registration cost | 1 ada | paid with your booking; the fold gives it to the Cardano treasury |
| minimum tip | 0.5 ada | whoever folds your booking, or returns it, keeps it |
| process time | 6 minutes | how long at least your booking can be folded |
| booking width | 3.5 minutes | how long your booking has to reach the chain |
| fault bound | 0 | a change of key needs receipts from a plain majority of your witnesses |

## Wallets and test money

You use two wallets. The **controller** books, and later sends your change of key. The **folder** folds your booking. Whether one wallet can do both has not been tried.

Each wallet is a file holding a key, locked by a passphrase you type at a hidden prompt:

```sh
ckeri wallet create --out controller.vault --network-magic 1
```

It asks for a new passphrase twice and prints the wallet's address, which starts `addr_test1`. Keep the address.

```sh
ckeri wallet create --out folder.vault --network-magic 1
```

Ask the [Cardano test network faucet](https://docs.cardano.org/cardano-testnets/tools/faucet/) for test ada for each address, with the network **Preprod** selected. The faucet decides how much it sends, which may not be these figures: look at each balance before you go on.

| wallet | needs | what it pays | where the figure comes from |
|---|---|---|---|
| controller | 100 ada | 78.5 locked by the booking and 2.5 of fees; 1.5 of fees for the change of key, which pays 2 back to it | recorded on preprod, 26 December |
| folder | 20 ada | 0.75 of fee for the fold, of which the tip gives back 0.5 | recorded on preprod, 26 December |

To see that the money arrived, open `https://preprod.cardanoscan.io/address/<ADDRESS>` in a browser with your address in place of `<ADDRESS>`. To print an address again:

```sh
ckeri wallet address --signing-key-vault controller.vault --network-magic 1
```

## Make your identifier

Create the keystore that will hold your keys. It asks for your passcode twice, then greets the three witnesses; each should answer `succeeded`. If one does not, stop: that witness is not answering, and an identifier made now cannot be used. Start again later with another name in place of `alice`:

```sh
kli init --name alice
```

If it has not ended after 20 seconds, press Ctrl-C and type it again with the same passcode.

```sh
kli incept --name alice --alias alice
```

It asks for the passcode, waits for the witnesses, and prints `Prefix` followed by 44 characters starting with `E`. **That is your identifier.**

**The 20-second rule, for `kli incept` and `kli rotate`.** Each normally takes a few seconds. After 20, press Ctrl-C and ask the witnesses again for what you already made:

```sh
kli witness submit --name alice --alias alice
```

If this has not ended after 20 seconds either, press Ctrl-C and type it again. Never type `kli incept` or `kli rotate` a second time after stopping it. Look instead at what you have:

```sh
kli status --name alice --alias alice
```

`Identifier:` is your identifier, `Seq No: 0` says it has not changed yet, and `Receipts:` must be 2 or 3. With fewer, the witnesses are not answering: type `kli witness submit` again later.

Keep the identifier in your shell, pasting your own 44 characters:

```sh
aid=PASTE_YOUR_IDENTIFIER
```

Write the signed events to a file in the folder. It is named `<your identifier>-kel.cesr`:

```sh
kli export --name alice --alias alice --files
```

## Book it

**Read this before the command.** The booking locks 78.5 ada: a deposit of 77, the registration cost of 1 and the tip of 0.5. If your booking is folded, its deposit, 77 test ada here, goes into the checkpoint. A change of key can pay 2 of it to whoever sends it, and the guides describe no way for you to take the rest back.

**Write your balance down first.** Open `https://preprod.cardanoscan.io/address/<ADDRESS>` with your controller's address and write down what it holds. Whatever happens next, that figure tells you whether a booking of yours holds your ada. Ask the faucet for nothing more until your booking is folded.

Once your booking is on the chain you have at least six minutes to fold it. Have the next section ready before you book.

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export "$aid-kel.cesr" --deposit 77000000
```

It asks for the controller's passphrase, sends two transactions and prints `registry register success`, with `booking-output` and `deadline-ms`. Run this command once. Release 0.15.0 does not warn you of a booking of yours that is still waiting, so running it again can lock another 78.5 ada.

**If it ends without `success`, do not run it again.** Whatever it printed, look first: [Is a booking of mine waiting?](#is-a-booking-of-mine-waiting) If it printed a `booking-output` all the same, you may try the fold with it at once, since a fold books nothing.

Keep the booking, pasting the value of `booking-output`, which ends in `#0`:

```sh
request=PASTE_YOUR_BOOKING_OUTPUT
```

`deadline-ms` is the last moment your booking can be folded, in thousandths of a second. It is counted from the latest moment the booking could have reached the chain, not from the moment the summary appears. To read it as a time, paste it here:

```sh
deadline=PASTE_YOUR_DEADLINE_MS
date -d "@$((deadline / 1000))"
```

## Fold it

```sh
ckeri registry fold --signing-key-vault folder.vault --pending "$request"
```

It asks for the folder's passphrase and prints `registry fold success`, and under `folded` your booking. Keep `--pending`: without it the command folds whatever waits, other people's bookings too, and your folder pays the fee.

The registry is public and the tip goes to whoever folds, so somebody else may fold your booking first. If your fold ends without `success`, whatever it says, look: [Is a booking of mine waiting?](#is-a-booking-of-mine-waiting)

**If the deadline passes before the booking is folded**, the fold is refused. Take your booking back:

```sh
ckeri registry return --signing-key-vault folder.vault --request "$request"
```

| it prints | what you do |
|---|---|
| `registry return success` | 78 ada are back with the controller; the folder keeps the tip of 0.5 and pays the fee of the return, and the fees of the booking are spent. To book again, look first as the next section says, and write the new balance down |
| `deadline-not-reached` | the chain has not reached the deadline: wait as long as it says, and type the return again |
| `time-evidence-conflicts` | your clock says the deadline passed, the chain does not yet: wait a few minutes, and type the return again |
| `no-return-slot-yet` | the deadline is reached, and the provider's forecast shows no slot after the chain's tip to return in: wait a few minutes, and type the return again |
| `request-unavailable` | compare the value you pasted with the one the booking printed, character by character, since a mistyped one gets the same answer; then look as the next section says |
| anything else | look as the next section says |

## Is a booking of mine waiting?

Come here when a register, a fold or a return did not end with `success`, and before you book a second time. If everything has succeeded so far, go on to the section after this one.

1. Wait until 15 minutes have passed since the last command ended. A booking of release 0.15.0 has 3.5 minutes to reach the chain; the rest is room for the explorer and Koios to show it.
2. Look at the front page of `https://preprod.cardanoscan.io`: its latest block must be a few minutes old at most. Then open your controller's address there and read its balance.
3. Read your identifier:

```sh
ckeri status --aid "$aid"
```

If ada came to your controller's address from anywhere else since you wrote the balance down (the explorer lists it), take that amount off the balance first; what a return of your own booking brought back is not taken off.

| what you see | what it means | what you do |
|---|---|---|
| the status shows your key | you are in | go on to the section after this one |
| `checkpoint: none`, and the balance is about 78 ada or more below what you wrote down | a booking of yours holds them | **do not book.** Fold it, or return it after its deadline |
| `checkpoint: none`, and the balance is the same, or lower only by a few ada of fees | no booking holds your ada | you may book; write the new balance down first |
| anything else | nothing is settled | do not book; wait, and look again |

This look rests on the explorer. If it misleads you and you book a second time, another 78.5 test ada are locked until that booking is folded or returned.

**If you do not have the value of `booking-output`**, find it in the explorer: the newest transaction of your controller that took 78.5 ada or more out of it is your booking, and its output is that transaction's hash followed by `#0`. Put it in `request`, as above. You do not know its deadline then: try the fold first, and if that does not succeed, the return says how long is left.

## See your identifier in the registry

```sh
ckeri status --aid "$aid"
```

It signs nothing. It prints your current key, `sequence-number: 0`, your three witnesses, `witness-threshold: 2` and `links: complete`. Before your booking is folded it prints `checkpoint: none` instead.

## Change your key

First look at the receipts of your identifier:

```sh
kli status --name alice --alias alice
```

Change the key only with `Receipts: 3`: a witness that missed your first event can no longer be given it after the change. With `Receipts: 2`, send the event again, look again, and come back later if need be:

```sh
kli witness submit --name alice --alias alice
```

If this has not ended after 20 seconds, press Ctrl-C, look at the status, and try again later.

With three receipts, change the key:

```sh
kli rotate --name alice --alias alice
```

It prints `New Sequence No.  1` and your new public key. If it has not ended after 20 seconds, press Ctrl-C and use `kli witness submit` as above. **Never type `kli rotate` a second time.** Then look:

```sh
kli status --name alice --alias alice
```

Go on only when it says `Seq No: 1` and `Receipts:` 2 or 3. With fewer, type `kli witness submit` again later, not `kli rotate`. Then write the file again:

```sh
kli export --name alice --alias alice --files
```

Send the change to the registry. It asks for the controller's passphrase; the signed change in the file is what authorises it, the wallet only pays:

```sh
ckeri registry advance --signing-key-vault controller.vault --aid "$aid" --rotation-export "$aid-kel.cesr"
```

It prints `registry advance success` and `sequence: 0 -> 1`. Read your identifier once more:

```sh
ckeri status --aid "$aid"
```

`sequence-number: 1` and a new `current-key` under the same identifier: that is the whole journey.

## Another way: a registry of your own

The steps above use a registry that exists. Making one costs far more: about 478 test ada, of which 460.8 stay yours but are tied up in outputs that publish the registry's scripts. The controller needs at least 600 ada for this. The faucet decides how much it sends, so look at the balance first. Then:

```sh
ckeri registry deploy --signing-key-vault controller.vault --registration-cost 1000000 --minimum-tip 500000 --process-time 360000 --booking-width 210000 --max-equivocators 0
```

It sends ten transactions, one after the other, and prints `stateToken`. Put that value in place of the one in `singular.json`, then follow the same steps from the section on your identifier:

```sh
cat > singular.json <<'END'
{"state-token": "PASTE_YOUR_STATE_TOKEN"}
END
```

## What was tried

| step | tried |
|---|---|
| install the DEB, comparing the digest | 31 December, in a clean Ubuntu 24.04 without Nix |
| install the RPM or the AppImage | not tried outside the project's automated checks |
| install kli with uv, and fetch the wrapper | 31 December, same clean Ubuntu |
| make, export, read and change an identifier with the wrapper | 31 December, same clean Ubuntu, with test witnesses on that machine; with the project's three witnesses only the greeting of `kli init` |
| the same with the project's witnesses | recorded on preprod, 26 December, from the project's demo shell, built from the same release |
| the settings, and making a wallet | 31 December, clean Ubuntu |
| the faucet | not tried |
| book, fold and change of key | 31 December, clean Ubuntu, only up to the refusal of an empty wallet; success recorded on preprod, 26 December, with the same build from the demo shell |
| take a booking back | not tried with this release; only its refusal of a booking already gone, 31 December |
| look for a waiting booking by the balance | not tried: it is worked out from the amounts above, with no booking made |
| read an identifier with `ckeri status` | 31 December, clean Ubuntu, against the registry above |
| deploy a registry | 31 December, only up to the refusal of an empty wallet; not tried on preprod with this release |
