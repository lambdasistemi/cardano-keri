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
    make["Make an identifier"] -->|three witnesses sign receipts| book["Book it, with your first wallet"]
    book -->|a booking waits| fold["Fold it, with your second wallet"]
    fold -->|the registry holds your key| read["Read its status"]
    read -->|when you want a new key| change["Change the key"]
    change -->|three witnesses sign receipts| send["Send the change to the registry"]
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
mkdir -p ~/.local/bin && cp "ckeri-$version-x86_64.AppImage" ~/.local/bin/ckeri && export PATH="$HOME/.local/bin:$PATH"
```

Then ask the program what it is:

```sh
ckeri --version
```

It prints two rows. The first holds the release you picked and the commit it was built from.

## Install kli

`kli` is the command line of keripy, the KERI implementation in Python. Install the system's cryptography library and Python's virtual environments (Ubuntu names; on another system install the same two things):

```sh
sudo apt-get update && sudo apt-get install -y libsodium23 python3-venv curl
```

A plain `pip install keri==1.3.5` fails on Ubuntu 24.04, whose Python is 3.12.3 while one library keripy needs asks for 3.12.6 or later. `uv` fetches a suitable Python for keripy alone:

```sh
python3 -m venv ~/ckeri-journey/tools
~/ckeri-journey/tools/bin/pip install uv
~/ckeri-journey/tools/bin/uv tool install --python 3.12.11 keri==1.3.5
```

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
    "$(~/ckeri-journey/tools/bin/uv tool dir)/keri/bin/python" "$HOME/ckeri-journey/kli.py" "$@"
}
```

Your **passcode** locks the keys of your identifier on this machine. Choose 21 or more letters and digits, with no spaces and no hyphens, and keep it. `kli` asks for it at a hidden prompt, once for each command. Type it there and nowhere else.

## The two settings files

The first says which network and where the program reads it. Koios is a public service that answers questions about the chain; this address needs no account:

```sh
mkdir -p ~/.config/cwt
cat > ~/.config/cwt/config.yaml <<'END'
koios-url: https://preprod.koios.rest/api/v1
network-magic: 1
END
```

The second says which registry. Its **state token** is all you need to use a registry someone else made:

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

Ask the [Cardano test network faucet](https://docs.cardano.org/cardano-testnets/tools/faucet/) for test ada for each address, with the network **Preprod** selected:

| wallet | ask for | what it pays | where the figure comes from |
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

Never type `kli incept` or `kli rotate` a second time after stopping it. Look instead at what you have:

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

After your booking is on the chain you have about six minutes to fold it. Have the next section ready before you book.

```sh
ckeri registry register --signing-key-vault controller.vault --kli-export "$aid-kel.cesr" --deposit 77000000
```

It asks for the controller's passphrase, sends two transactions and prints `registry register success`, with `booking-output` and `deadline-ms`. Only a summary that says `success` shows a booking. Run this command once: a second booking locks another deposit.

Keep the booking, pasting the value of `booking-output`, which ends in `#0`:

```sh
request=PASTE_YOUR_BOOKING_OUTPUT
```

`deadline-ms` is the deadline in thousandths of a second. To read it as a time, paste it here:

```sh
deadline=PASTE_YOUR_DEADLINE_MS
date -d "@$((deadline / 1000))"
```

## Fold it

```sh
ckeri registry fold --signing-key-vault folder.vault --pending "$request"
```

It asks for the folder's passphrase and prints `registry fold success`, and under `folded` your booking. Keep `--pending`: without it the command folds whatever waits, other people's bookings too, and your folder pays the fee.

**If the deadline passed**, the fold is refused. Take your booking back:

```sh
ckeri registry return --signing-key-vault folder.vault --request "$request"
```

Before the deadline this refuses and says how long is left. After it, 78 ada go back to the controller, and the folder keeps the tip of 0.5 and pays the fee of the return. The fees of the booking are spent. Then book again from the section above.

## See your identifier in the registry

```sh
ckeri status --aid "$aid"
```

It signs nothing. It prints your current key, `sequence-number: 0`, your three witnesses, `witness-threshold: 2` and `links: complete`. Before your booking is folded it prints `checkpoint: none` instead.

## Change your key

First look that your identifier's last event has its receipts:

```sh
kli status --name alice --alias alice
```

With `Receipts: 2` or `3`, change the key. The 20-second rule applies:

```sh
kli rotate --name alice --alias alice
```

It prints `New Sequence No.  1` and your new public key. Check it, then write the file again:

```sh
kli status --name alice --alias alice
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

The steps above use a registry that exists. Making one costs far more: about 478 test ada, of which 460.8 stay yours but are tied up in outputs that publish the registry's scripts. Ask the faucet for at least 600 ada for the controller, then:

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
| the two settings files, and making a wallet | 31 December, clean Ubuntu |
| the faucet | not tried |
| book, fold and change of key | 31 December, clean Ubuntu, only up to the refusal of an empty wallet; success recorded on preprod, 26 December, with the same build from the demo shell |
| take a booking back | not tried with this release |
| read an identifier with `ckeri status` | 31 December, clean Ubuntu, against the registry above |
| deploy a registry | 31 December, only up to the refusal of an empty wallet; not tried on preprod with this release |
