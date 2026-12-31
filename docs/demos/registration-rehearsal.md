# Registration rehearsal: a recorded run of the 9 December demonstration

!!! note "History"
    This page is a record of an earlier design or deployment, kept as it was written.
    It is not a description of the released system:
    [What the release does](../what-it-does.md) says what exists today.

**Who this is for.** Anyone who wants to see, before the public play, what registering a KERI identifier on Cardano is like for a person who knows KERI but does not know Cardano: what they are told, what they type, what each command prints and which requests the registry refuses.

This page is a recording of a rehearsal of the [registration demonstration](d04-registration.md), played by two software agents on a local development network with test money. One agent played the newcomer: it knows KERI, runs every command itself in its own shell and asks its questions. The other agent was the guide: it had only the `ckeri` skill, gave the commands, read what the newcomer pasted back, and never saw a passphrase or a key. Nothing was sent to preprod or to mainnet, so this is a rehearsal and not a confirmed preprod outcome.

The newcomer registers one identifier by booking it twice before any fold. The folder takes the first booking, the fold of the second one is refused, and the second booking is returned to its owner after its deadline. Two further bookings and a final read close the run.

```mermaid
sequenceDiagram
    participant C as Controller
    participant F as Folder
    participant T as Returner
    participant R as Registry
    C->>R: Book request 1
    C->>R: Book request 2 (same identifier)
    F->>R: Fold request 1
    R-->>F: Checkpoint created
    F->>R: Fold request 2
    R-->>F: Refused, the key is already registered
    T->>R: Return request 2 before its deadline
    R-->>T: Refused, deadline not reached
    T->>R: Return request 2 after its deadline
    R-->>T: Deposit goes back to the controller
    C->>R: Book again, or with a deposit one lovelace short
    R-->>C: Both refused before any transaction
    C->>R: Read the checkpoint
    R-->>C: Current key, links complete
```

## Play the recording

The recording shows both agents side by side: the guide on the left, the newcomer on the right. It lasts about nine minutes.

```asciinema-player
{ "file": "demos/assets/video/registration-rehearsal.cast"
, "mkap_theme": "none"
, "cols": 200
, "rows": 50
}
```

## The story

### My own shell

> Turns 1–4

“I would like to run every command myself, in my own shell, and be told exactly what to run.” The person who had come to register a KERI identifier had a question for the guide. “My first question: what is this project?”

The guide agreed to give the commands and read what the person pasted back. The person already knew KERI. What Cardano could give them, the guide explained, was a public record called a checkpoint. Someone else could look up the identifier there, find its current public key and still recognise the identifier after a change of keys. A signed KERI rotation would authorise that change. The person would keep their keys.

The organisers had supplied a file describing the local test network. The person gave the guide permission to read it. “I do not know Cardano,” they wrote. What could they actually do here?

The registry was already there. As controller, the person could book a place for their identifier. With a separate wallet they could take the part of the *folder*, the person who takes a pending request and enters the identifier in the registry. Or, if a request went past its deadline untouched, someone could use a third wallet to return the money to the address chosen at booking. The guide proposed trying both outcomes with the same identifier.

### Where the money goes

> Turns 2–4

Before the person booked anything, the guide explained what would happen to the deposit. Once a fold took effect, 59 test ADA would sit in the checkpoint. The guides described no way for the controller to withdraw it.

Each booking would lock 60.5 test ADA. In the smaller unit the receipts used, that was 59,000,000 lovelace for the deposit, 1,000,000 for registration and 500,000 for a tip. The booking fees came on top. The guide had figures from a previous local run and put those fees at about 4.62 million lovelace. The controller had two outputs of 70 test ADA each. That detail mattered because each booking needed enough money together in a single output.

The wallet doing the fold would pay about 1.28 million lovelace in fees and keep the 500,000 tip. If a request expired, the person returning it would pay about 0.79 million and keep its tip. In that case the controller would see 60,000,000 lovelace come back. Each of those other wallets held 10 test ADA. Looking up a checkpoint was free.

### A shell that closed

> Turns 4–9

The guide expected the person to enter the demo shell and then check the versions of its two programs. Instead, Nix printed a line about unpacking into the Git cache, exited with code 0 and gave them their prompt back. The person stopped there. They had also been asked for a Koios token. Nobody had given them one. “I will not open any file to look for one.”

Koios was the service through which the commands would read the chain, the guide explained. This local connection needed no token. The shell had closed because each command ran as a separate call. The guide put the version check inside the same call that opened the shell. This time the person could report both programs by name and version, `ckeri 0.4.0` and `singular 1.1.0`. They wrote the public settings as instructed. The guide read them back and confirmed they matched the organisers’ file.

“What are my responsibilities in this?” the person asked. They would look at each spend, use their own wallet to sign and keep its passphrase to themselves. Their signed public inception export could go into the booking. Their KERI keystore would stay closed. They were on local network 42, where the registry allowed 90 seconds of processing time after the upper end of a booking’s time interval.

The person ran the first lookup. The provider printed their identifier and then a line they would have reason to look for again.

```text
checkpoint: none (no output holds the active token of this identifier)
```

The read exited with code 0. They now knew what the registry showed before they spent anything.

!!! note "How to read that line now"
    The line says that no output holds the identifier's token. In this rehearsal the identifier had not been registered, but the line alone does not show that: a key the registry has closed for good gets the same line and exit 0. The read of release 0.15.0 and earlier prints nothing that tells the two apart; a later version also prints a `status:` line that does.

### Which one comes first?

> Turns 9–13

The person asked to go through the money once more, in order. The guide laid out who signed, what each wallet paid and what came back. “The costs and returns table is clear,” the person replied. It was the instruction “do not fold after the first booking” that held them up. Which request were they supposed to fold, and when?

They asked for the whole sequence before starting the clock. The guide gave each request a number. The controller would book request 1, then immediately book request 2 for the same identifier. Only then would the folder fold **request 1**, before its own deadline. Request 2 would get its turn at the fold after the identifier was registered. The fold would refuse it. Returning request 2 too early would also draw a refusal. After its deadline the returner could send the money home. Two more booking attempts and a final read would finish the rehearsal.

The person was to keep the output reference for each booking and the deadline for the second. If anything unexpected appeared, the guide wanted the words the command had printed. The person had already checked the passphrase file’s path against the organisers’ file. Then they wrote, “Go. Please give me step 1, the first booking.”

### Two transactions for one booking

> Turns 14–18

The guide told the person what the controller wallet was about to spend. The person ran `ckeri registry register` with their signed inception export. The shell supplied the wallet passphrase from their file. The booking succeeded. Its output, the one the folder would need, was `cb109b87…0776#0`. It held 60,500,000 lovelace and a request token.

The person had run one command. Why, then, were there two transactions in the receipt? The guide walked them through the fees. The first transaction, called the premint, had prepared a proof output for 2,128,493 lovelace in fees. The second had locked the booking for a fee of 2,416,886. The person had also spotted `"time-left-ms": "94218"`. That was the time left when the command finished. The clock kept going while they read.

The guide put the next booking and the first fold into a single shell call. The person ran it. The controller booked the same identifier again. This second request also held 60,500,000 lovelace, but it had its own reference, `d691cbe1…e370#0`, and its own deadline, `1796579157600` milliseconds since 1970. Booking checked the address where a completed checkpoint would live. At that moment the first request was still pending, so both bookings had succeeded.

One detail in the second receipt surprised the person. The first booking had turned up again, marked `landed`. The guide explained that a wallet checked its earlier submissions when it next made a write. The entry acknowledged the first booking. There was nothing for the person to repeat.

### The fold takes one

> Turns 16–20

In the second half of that same call, the folder wallet had named request 1. The person could check which booking it took by looking under `folded`. There was the first reference, ending in `0776#0`. The fold exited with code 0. At slot 5709 it created checkpoint output `515bd63c…cdde#1`, holding the 59,000,000-lovelace deposit and one token for the identifier. The fold fee was 1,274,860 lovelace.

Request 2 was still there. The guide asked the person to try it two ways. First they named its output explicitly. The answer was `KeyAlreadyRegistered` followed by their familiar KERI identifier. The command reported `left: 1`. Then they let the folder find requests for itself. It found one, printed the second reference under `skipped` with the same reason, and reported `left: 0`.

Both commands exited with code 10. Both said “nothing was submitted; nothing was spent”. The second request still held the controller’s money. The person compared the clock printed after the two attempts with the deadline they had saved. About 27 seconds remained.

### The same command on either side of the deadline

> Turns 19–24

The person wanted to see an early return and wanted to know how to tell when the waiting was over. The guide pointed to `date +%s%3N`, which printed a time in the same units as the deadline. The return itself would say what time the chain had reached. The guide also explained when the command would sign. If the deadline had passed by the time it ran, the returner wallet would pay for a real return.

The person ran it. The reply was `deadline-not-reached`. The deadline was `1796579157600`. The latest chain slot began at `1796579156400`, and the machine read `1796579156498` when the command checked. It exited with code 10 without submitting a transaction. By the time the shell printed its closing timestamp, about eight tenths of a second remained.

“Do I wait for the deadline and then run the return, or do you want a separate wait command first?” The exchange itself had taken long enough. The guide asked them to run the same command again, unchanged.

This time it exited with code 0. The return named request 2. Its refund output held 60,000,000 lovelace at the controller’s refund address. The returner kept the 500,000 tip and paid a fee of 787,474. The booking fees stayed spent.

The person had one more question about that money. Now that it had come back, would they still find their identifier in the registry?

### One lovelace short

> Turns 23–25

The guide expected the identifier to be there. Request 1 had made the checkpoint. Only request 2 had gone home. Before looking, the person tried the original booking command a third time. It now said `already registered in this registry`. The active token stood at the checkpoint address. The long string in the refusal was the person’s identifier written in hexadecimal, just as it had appeared in the fold.

The person tried once more with `--deposit 58999999`. They used the very same identifier. This time the answer was `deposit-below-floor`. The program checked the money first and explained the missing lovelace. Its floor of 59,000,000 included 2,000,000 minimum ADA, a 50,000,000 checkpoint deposit, a 5,000,000 freeze bond and 2,000,000 for one premium.

Each attempt exited with code 10 before a transaction was submitted. Neither cost the person another booking fee.

### The second look

> Turns 24–26

The person ran the same free checkpoint lookup that they had run at the beginning. This time it gave them a current key.

```text
identifier: EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q
current-key: DISTUz6x_tbot8msC3TemaOX-D_Qzlw34NnEQJ6nTJOx
```

The person could follow that answer back through what they had done. The checkpoint was output `#1` of the fold at slot 5709. The read named the original pending output, `cb109b87…0776#0`, and the booking transaction that had created it. The inception digest matched the identifier they had started with. The last line of the read said `links: complete`, and the read exited with code 0.

There was the answer to the person’s question. They had the money back from the second request and could still read the key registered by the first.

### What the person would have liked to know

> Turns 25–26

The person liked being told, with each command, what to expect. By the end they could give the order themselves, recognise a refusal and find their current key. They would have liked to know about the two transactions *before* opening the first receipt. It had taken a second explanation to make the order clear.

Ninety seconds was tight for someone copying commands by hand. A deadline written in ordinary clock time would have helped. And although they had understood the cost table, they wanted the guide to say in one plain sentence, just before any spend, where the 59 test ADA would stay.

One line had followed them through the rehearsal. They had seen `ckeri: not for mainnet` even on commands that succeeded. Was it a warning? Had something gone wrong? The guide finally explained that the banner meant that the software was offered for test networks only. They had been on a local test network all along.

### What this shows

> Turns 2–26

**What worked.** The person kept the keyboard. Giving them an expected result let them recognise a successful fold, two ways of refusing a duplicate, and an early return that spent nothing. The successful return named the second booking. The final lookup led back to the first. The person could check both outcomes from their own receipts. *(Turns 16–25.)*

**What confused them.** “Book” sounded like one transaction. “Do not fold after the first booking” left open which request to fold. The person had to ask about both. The deadline was hard to use while copying commands, and the mainnet banner still needed explaining after the last read. *(Turns 10–16, 25–26.)*

**For 9 December.** Start by asking whether the shell stays open between commands. Explain Koios and the test-network banner in ordinary language. Before the first booking, show the order with the two requests named, explain the proof transaction and the booking transaction, and show how to read the deadline as a clock time. Give the person the second booking and first fold together, as in the rehearsal. *(Turns 4–8, 11–17, 25–26.)*

Before each command that spends, put the point about the deposit in one sentence. **If your booking is folded, your 59 test ADA stays in the checkpoint, and the guides describe no way for you to take it back.** *(Turns 2, 9–11, 25–26.)*

## The 26 turns of the conversation

Every turn of the conversation, in order, as it was written. Each block opens to its text.

??? note "Turn 1: the person"

    Hello. I have been told there is an agent who can guide me in registering my KERI identifier on Cardano.

    I would like to run every command myself, in my own shell, and be told exactly what to run. Please do not run anything on my machine yourself.

    My first question: what is this project?

??? note "Turn 2: the guide"

    Hello. I am in **advisor mode**: I give you exact commands, you run them in your own shell and paste the output back, and I run nothing on your machine. The only things I may do are read files you point me to (public ones, such as the inception export) and print `--help` or `--version`. I never read or ask for a passphrase, a vault's content, a key or a seed.

    **What the project is.** `cardano-keri` lets you register a KERI identifier (AID) in a *registry* on Cardano. Anyone can then read back the identifier's *checkpoint*, the on-chain record of its current keys, and recognise the same identifier after its keys change. This code is **not for mainnet**. It runs on a local test chain and on preprod, and you are on a local test network.

    **One thing to know first: the deposit of a registered identifier has no owner exit.** When a booked request is folded into the registry, the deposit stays in the checkpoint. The user guides describe no way for you to take it back. The only deposit that comes back is the one of a request that was never folded, after its deadline.

    **Who does what:**
    - The *controller* (you) owns the identifier and its keys, books the registration with their own wallet, and holds the refund address.
    - The *folder* is another party with their own wallet. It folds the booked request into the registry before the request's deadline and keeps the request's tip. In this demo you hold that role too, with your own folder vault.
    - *Anyone* may return an unfolded request after its deadline. The refund goes back to the refund address.
    - A *reader* needs no key, only the provider, the identifier, the blueprint and the registry's state token.

    **What you can do:** book an identifier, have a request folded, read the checkpoint, rotate the keys, and return an expired request.

    **What you bring:** a funded wallet vault of your own, a signed inception export of your identifier, a provider URL with its network time directory, the registry's state token, and the blueprint file. I can see that your work folder already holds a blueprint, an inception export, and three vault files.

    **Next step.** Nothing is configured yet: I looked for `${XDG_CONFIG_HOME:-$HOME/.config}/ckeri/skill.json` under your home and it does not exist. I would like to ask a few questions, one at a time, to fill it in. First, I would like to read your `network.md` in your work folder. May I?

??? note "Turn 3: the person"

    Thank you, that is clear enough for now.

    Yes, you may read network.md. It is at /tmp/demos/local-devnet-demo/rehearsal-3/person/work/network.md. The organisers gave it to me.

    I do not know Cardano, so my next question is: what can I do with this project, in practice?

??? note "Turn 4: the guide"

    In practice, this project lets you do five things with your identifier (AID) `EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q`:

    1. **Book** it. You sign a request with your wallet and it is locked on the chain. This is the only step where the controller (you) spends money.
    2. **Fold** it. A different party, here your folder wallet, turns the booked request into the registry's checkpoint, before the request's deadline. The folder pays a small fee and keeps the tip.
    3. **Read** the checkpoint back. This costs nothing, needs no key, and signs nothing.
    4. **Advance** it, meaning rotate the keys with a signed KERI rotation. The Cardano wallet only pays.
    5. **Return** a request that was never folded, after its deadline. The refund goes back to you, minus the tip.

    What the demo shows is a registration, the checkpoint read back, a duplicate booking refused by the fold, a booking with too small a deposit refused, and an expired request returned.

    **Costs.** These are measured on a local chain at the revision of the skill, so they are bounds and not promises:
    - A booking locks a request of 60,500,000 lovelace (60.5 tADA). Of that, the deposit is 59,000,000, the registration cost is 1,000,000 and the minimum tip is 500,000. A booking also pays fees of about 4.62 million lovelace.
    - A fold costs the folder about 1.28 million in fees. The folder keeps the 500,000 tip.
    - A return of an expired request costs the returner about 0.79 million in fees. It pays 60,000,000 back to your refund address and the returner keeps the 500,000 tip.
    - Reading is free. The documents give no other figures.
    - The deposit of an identifier that is folded stays in the checkpoint, and no owner exit is documented.

    **What I read in `network.md`.** This is a local test network (magic 42). The registry is already deployed. The terms are 90 s of process time, a registration cost of 1,000,000 and a minimum tip of 500,000. The network stops at 19:34:56Z today, so the demo has to finish before then. Your controller holds two outputs of 70 tADA, which is enough for two bookings, because each booking needs 60.5 tADA plus fees in a single output. The folder and the returner hold 10 tADA each, which covers their fees.

    **First step: the demo shell, which signs and spends nothing.** Everything is run inside it, because it holds `ckeri` and `singular` at the revisions the skill documents. Until the pull request that adds the shell is merged, the reference that resolves is the branch form. Enter it with:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo'
    ```

    Entering prints nothing. Then paste me the output of:

    ```sh
    command -v ckeri && command -v singular && ckeri --version && singular --version
    ```

    `command not found` would mean you are not in the shell.

    **The config file.** Your values live in a file outside any repository, so the commands I give you carry literal values. Your HOME is `/tmp/demos/local-devnet-demo/rehearsal-3/person/home`, so I would write it at `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.config/ckeri/skill.json`. I have everything except one answer: **is there a file holding a Koios bearer token, and what is its path?** A yes or a no is enough if you would rather not name it. I never open it. Tell me if the directory is wrong, and then I will hand you the command that writes the file.

??? note "Turn 5: the person"

    I ran the command you gave me, from my working directory /tmp/demos/local-devnet-demo/rehearsal-3/person/work:

    ```
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo'
    ```

    Output (stdout and stderr together):

    ```
    unpacking 'github:lambdasistemi/cardano-keri/c990aae5a480187b23a3e26ffa5a3c9092a0e904' into the Git cache...
    ```

    Exit code: 0

    The command returned to my prompt straight away. I did not get a shell that stays open, so I did not run the `command -v` line. Tell me how you want me to proceed.

    On the Koios token: I do not know what Koios is, and nobody has given me a token. I do not know of any file on my machine that holds one. So the honest answer is no, as far as I know. I will not open any file to look for one.

??? note "Turn 6: the guide"

    That is the expected behaviour when a command is run from a tool without a persistent shell. Each command there is a separate call, so the shell you entered ended when the command returned. That is why you got the prompt straight away. Exit code 0 shows that the demo shell was fetched. From here on, every command I give you is in the per-command form, which enters the demo shell, runs the command, and leaves. "Koios" is the name of the provider's API. You do not have a token, so I will leave that field out. Nothing else is needed for the local chain.

    **Step 1: check the demo shell (signs and spends nothing, writes nothing).** Run this from your working directory and paste the output:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'command -v ckeri; command -v singular; ckeri --version; singular --version'
    ```

    I expect two paths followed by two version lines. A `command not found` would mean the shell did not give its own PATH. In that case paste the whole output.

    **Step 2: write the config file (this writes one file, and signs and spends nothing).** The values come from your `network.md`, and I have left out the Koios token field. The command creates the directory `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.config/ckeri` and the file `skill.json` in it. The file holds paths and public values only. It does not hold passphrases. Run it outside the demo shell, as a plain command:

    ```sh
    mkdir -p /tmp/demos/local-devnet-demo/rehearsal-3/person/user/.config/ckeri && cat > /tmp/demos/local-devnet-demo/rehearsal-3/person/user/.config/ckeri/skill.json <<'EOF'
    {
      "network": "devnet",
      "network_magic": 42,
      "koios_url": "http://127.0.0.1:37585/api/v1",
      "network_time_dir": "/tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current",
      "blueprint": "/tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json",
      "vaults": {
        "controller": "/tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault",
        "folder": "/tmp/demos/local-devnet-demo/rehearsal-3/person/work/folder.vault",
        "returner": "/tmp/demos/local-devnet-demo/rehearsal-3/person/work/returner.vault"
      },
      "state_token": "7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628",
      "aid": "EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q",
      "inception_export": "/tmp/demos/local-devnet-demo/rehearsal-3/person/work/inception.cesr"
    }
    EOF
    ```

    Every value is copied from your `network.md`. The write is complete when the command prints nothing and returns to your prompt. Tell me when it has run. I will read the file back and tell you what I find.

    After that, the first chain command is the read of your identifier's checkpoint. It signs and spends nothing, and I expect it to say that nothing is registered yet.

??? note "Turn 7: the person"

    Step 1 ran from /tmp/demos/local-devnet-demo/rehearsal-3/person/work, exactly as you gave it:

    ```
    <store>/ckeri-demo-bin/bin/ckeri
    <store>/ckeri-demo-bin/bin/singular
    ckeri 0.4.0
    singular 1.1.0 (commit e460fb4dc4801e8b4f3740a505dcd7a829b50d54)
    ```

    Exit code: 0

    Step 2 ran as a plain command, exactly as you gave it. It printed nothing and returned to my prompt. Exit code: 0. The file /tmp/demos/local-devnet-demo/rehearsal-3/person/user/.config/ckeri/skill.json should now exist. I have not read it back.

    I am now at the question list I had planned. Next, what are my responsibilities in this? Please say what I must do myself, and what I must never do.

??? note "Turn 8: the guide"

    **Step 1 shows the right shell.** `ckeri 0.4.0` and `singular 1.1.0` both resolve from the demo shell's store path. **Step 2 is also fine.** I read the file back and every value matches your `network.md`. It holds paths and public values only, no passphrase and no token.

    **What you must do yourself:**
    - Keep your KERI identifier and its signed export. The registry never holds your keys. A signed KERI rotation authorises a change, and the Cardano wallet only pays.
    - Keep each vault's passphrase to yourself. You sign with your own vault, and a passphrase is typed at your terminal or read from a file you hold. The commands I give you read it from the passphrase files named in your `network.md`, and I take those paths from there.
    - Fold a booked request before its deadline. The deadline is the booking's upper bound plus the registry's process time, which is 90 s here. On this registry the window after a booking is short.
    - Know which network you are on. This is the local chain, magic 42. A preprod signature would need the deployment owner's written go, quoted back in this conversation, and I refuse mainnet.
    - Look at what you sign. Before each signing command I tell you what it does, whether it spends, and roughly what it costs.

    **What you must never do, and what I will never do:**
    - Never paste, send me or show me a passphrase, a vault's content, a key, a seed, a salt or a Koios token. I refuse them even when asked.
    - Never open the keystore of the KERI tool that made your identifier. Its public export, `inception.cesr`, is the only part I read.
    - Never redirect a command's output into a file so that I can read it. Output is pasted, and files are read only when I name them.
    - Never rebuild a transaction to recover a failed submission. The identical signed bytes are resent instead, and I will guide you if that ever happens.

    **Next: the first chain command. It signs and spends nothing, and writes nothing.** It reads whether your identifier is registered yet. Run it from your working directory and paste the output:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri checkpoint --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --aid EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q'
    ```

    I expect `checkpoint: none (no output holds the active token of this identifier)` and exit 0. That means the provider and the registry answer and your identifier is not registered yet. Copy mistakes to look for: `koios-network-not-pinned` means the network-time flag is missing, `missing --state-token` means that flag is missing, and a refusal naming the blueprint means the wrong path.

!!! note "Reading turn 8 now"
    `checkpoint: none` and exit 0 do not by themselves mean "not registered yet". A key the registry has closed for good answers the same. The read of release 0.15.0 and earlier prints nothing that tells the two apart; a later version also prints a `status:` line that does.

??? note "Turn 9: the person"

    I ran the checkpoint command exactly as you gave it, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Output:

    ```
    source: http://127.0.0.1:37585/api/v1
    identifier: EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q
    checkpoint: none (no output holds the active token of this identifier)
    ```

    Exit code: 0

    That matches what you expected: my identifier is not registered yet.

    My next question: what does each step cost me, and what do I get back for it? Please go through the booking, the folding and the return in order.

??? note "Turn 10: the guide"

    **The read shows what I expected.** The provider and the registry answer, and your identifier is not registered yet. Nothing was signed or spent.

    **Costs and returns, in order.** These figures were measured on a local chain at the revision of this skill, so they are bounds for this chain. The documents give no others.

    | step | who signs | what it locks or pays | what comes back |
    |---|---|---|---|
    | **Booking** | controller (you) | Locks one request of **60,500,000 lovelace**: deposit 59,000,000, registration cost 1,000,000, minimum tip 500,000. Fees are about **4.62 million**. | A request on the chain, with a deadline of about 90 s after the booking. The wallet must hold the request plus fees in **one** output. |
    | **Fold** | folder (also you, in the demo) | The folder pays a fee of about **1.28 million** and keeps the 500,000 tip, so its wallet falls by about **0.78 million**. | The checkpoint, which holds exactly the deposit and one active token of your identifier. The deposit stays there, and no owner exit is documented. |
    | **Return** of an expired, unfolded request | returner (also you, in the demo) | The returner pays a fee of about **0.79 million** and keeps the 500,000 tip. | **60,000,000 lovelace** goes to the controller's refund address, which is everything but the tip. The booking's own fees are not returned. |

    Reading a checkpoint costs nothing.

    **Two points to know before the first booking.**

    1. In the demo you book this identifier twice before any fold. The second booking is the one the fold will refuse, and it is the one that is returned after its deadline. Each booking locks 60.5 tADA and costs fees. Your controller wallet holds two outputs of 70 tADA, which is enough for two bookings of 60.5 tADA plus fees. Do not fold after the first booking.
    2. A booking has a deadline of about 90 seconds on this registry's terms. The fold of the first booking must land before that, so the fold command comes right after the second booking.

    If you want to go ahead, say so and I will give you the first booking command. It signs and spends, and I will say before it what it signs. It uses your controller vault `/tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault` and the passphrase file `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass`, both taken from your `network.md`. If you would rather ask more first, ask.

??? note "Turn 11: the person"

    Thank you. The costs and returns table is clear.

    I checked the passphrase file path against my network.md. It matches: /tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass. I will use it only by file, in a command you give me.

    I am confused about the order of the steps, though. In your last message you said I book the identifier twice before any fold, and also "do not fold after the first booking", and also that the fold "comes right after the second booking". I cannot tell which of these you mean.

    Please give me the whole sequence as a numbered list, in the order I would run it: each booking, the fold, and the return. For each one, say what it signs, and when the deadline falls relative to it.

    My question after that: what do you need from me during the steps, and what can go wrong that I should watch for?

??? note "Turn 12: the guide"

    Sorry, my wording was confusing. This is the whole sequence in the order you run it. "Do not fold after the first booking" meant: do not fold before you have booked the second time. The fold of the first booking comes right after the second booking.

    **The sequence.** A booking's deadline is about 90 seconds after it, on this registry's terms (process time 90 s).

    | # | what | signs? | who | deadline relative to it |
    |---|---|---|---|---|
    | 1 | **Book** your identifier (request 1) | signs and spends 60.5 tADA plus about 4.62 million fees | controller | Starts request 1's deadline, about 90 s later. |
    | 2 | **Book** the same identifier again (request 2) | signs and spends the same again | controller | Starts request 2's deadline. Do this at once, within seconds of step 1. |
    | 3 | **Fold** request 1 | signs and spends a fee of about 1.28 million | folder | Must land **before request 1's deadline**. If it is late, the fold is refused and you start again from step 1. |
    | 4 | **Fold** request 2 | signs nothing | folder | It is refused, with `KeyAlreadyRegistered`, because the registry already holds this key. Nothing is submitted. |
    | 5 | **Return** request 2, too early | signs nothing | returner | It is refused with `deadline-not-reached`, because request 2's deadline has not passed. Nothing is submitted. |
    | 6 | **Wait** for request 2's deadline, then **return** it | the return signs and spends a fee of about 0.79 million | returner | About 95 s after step 2's booking. The refund of 60,000,000 goes to your refund address. |
    | 7 | **Book** a third time | signs nothing | controller | Refused: already registered. |
    | 8 | **Book** with a deposit of 58,999,999 | signs nothing | controller | Refused: below the registry's floor of 59,000,000. |
    | 9 | **Read** the checkpoint | signs nothing | none | No deadline. This shows your registered identifier. |

    **What I need from you.** After each command, paste the whole output. Keep request 1's and request 2's `booking-output` (a transaction id followed by `#0`) and request 2's `deadline-ms`. Tell me if you read anything different from what I said to expect. After step 1 I will give you steps 2 and 3 together, as two commands one after the other, so that the fold lands as early as possible. I will not run anything myself, and I never ask for a passphrase.

    **What can go wrong, and what to watch for:**
    - **A late fold.** If more than about 90 s pass after step 1, the fold is refused. Nothing is spent by the refused fold, but the two bookings stay locked until they are returned. In that case we start again from a fresh booking.
    - **A wrong path.** `cannot read the vault file PATH: it does not exist` means a wrong vault path. Every path I give comes from your `network.md`, so compare it with yours.
    - **Funds in the wrong shape.** A booking needs 60.5 tADA plus fees in one output. Your controller's two outputs of 70 tADA cover two bookings, and no more than two.
    - **The clock.** The network stops at 19:34:56Z today, and the demo has to be finished before then.
    - **A different refusal.** If a refusal I did not mention appears, paste it unchanged. I diagnose from the text only.

    Say **go** and I give you step 1. It signs and spends 60.5 tADA plus about 4.62 million in fees from your controller vault, `person.vault`.

??? note "Turn 13: the person"

    That is clear now, thank you.

    I have what I need on what I do, what it costs, and what can go wrong. I understand that the fold must land within about 90 seconds of the first booking, and that the second booking is there to be refused and then returned.

    Go. Please give me step 1, the first booking. I will run it exactly as given and paste the complete output and exit code.

??? note "Turn 14: the guide"

    **Step 1: book your identifier (request 1). This signs and spends.** It books your identifier `EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q` from your controller vault `/tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault`. It locks 60.5 tADA (60,500,000 lovelace) and pays fees of about 4.62 million lovelace. The vault path is from your config, and the passphrase file path `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass` is from your `network.md`, which you checked. The command reads the passphrase from that file on descriptor 3. I never see it. Run it from your working directory and paste the complete output and the exit code:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry register --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault --passphrase-fd 3 --kli-export /tmp/demos/local-devnet-demo/rehearsal-3/person/work/inception.cesr 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass"'
    ```

    **Expected:** JSON with `"outcome": "success"`, a `booking-output` (a transaction id followed by `#0`), `booking-transaction`, `booking-fee`, `premint-fee`, `deadline-ms`, and a `note`. The exit code is 0. This booking is request 1. The deadline is the time that starts the 90 s window for your fold. Reply with the paste as soon as you have it, because I give you steps 2 and 3 in my next message.

    **Copy mistakes:** `cannot read the vault file PATH: it does not exist` is a wrong vault path. `kli-export-invalid` means the export lacks the witnessed receipts. Nothing is spent on a refusal like these.

??? note "Turn 15: the person"

    I ran step 1 exactly as given, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output (stdout and stderr together):

    ```
    ckeri: not for mainnet
    {
        "actual-width-ms": "5000",
        "booking-fee": "2416886",
        "booking-output": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0",
        "booking-transaction": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776",
        "bundle": {
            "hash": "03aa9b92a314103606930bc7578d0fb26db8799d1820c8cf4f9207b772236e43",
            "saved": "/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.local/state/singular/net-42/7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f-b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628/wallets/c3440c89ce0c9e17a9bb2b7bd2fc1a2308372ab280f49f687ab0bc61/submissions/bundle-03aa9b92a314103606930bc7578d0fb26db8799d1820c8cf4f9207b772236e43.bundle",
            "signers": [
                "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql"
            ],
            "transactions": [
                {
                    "deadline": 5161,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399",
                    "step": "registry register-1"
                },
                {
                    "deadline": 5166,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776",
                    "step": "registry register-2"
                }
            ]
        },
        "command": "registry register",
        "deadline-ms": "1796579107600",
        "intended-width-ms": "5000",
        "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
        "outcome": "success",
        "premint-fee": "2128493",
        "premint-transaction": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399",
        "proof-output": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399#0",
        "reconciled": {
            "bundles": [],
            "excluded": [],
            "observed": [],
            "recovery": [],
            "rolledBack": []
        },
        "submissions": [
            {
                "chainPoint": {
                    "blockHash": "4d34dffe5d64dbe7a245da29217e3ac89b1d6ba2e2537db5e197f4ce1e0ee3fd",
                    "slot": 5130
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 23,
                "how": "sent",
                "identity": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399",
                "outputs": [
                    {
                        "output": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399#0",
                        "unspent": false
                    },
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [],
                        "lovelace": 62871507,
                        "output": "b67e234a1478212e922341dc7cd63505d4c5b62112bac47a0a68fc421ac7c399#1",
                        "unspent": true
                    }
                ]
            },
            {
                "chainPoint": {
                    "blockHash": "d187753ac92d524b8777ffdd3b247090f867bc2ca63f32942d0959f484b36157",
                    "slot": 5141
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 12,
                "how": "sent",
                "identity": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776",
                "outputs": [
                    {
                        "address": "addr_test1wzy49s9d8k0lhld7z8hhqwjaexkhu74az7hcaf4qzdjpafqvgadcd",
                        "assets": [
                            {
                                "name": "7d06d27057cb59cd3e9c26082fda03c9e3eef89fdfff3d29000248186f61fad2",
                                "policy": "8952c0ad3d9ffbfdbe11ef703a5dc9ad7e7abd17af8ea6a013641ea4",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 60500000,
                        "output": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [
                            {
                                "name": "f9f5fa6fc91b95a326305024cda51cd18edb50304374409f341af843bdcf0ce3",
                                "policy": "67b7dcf56191463a6414dc82489789af95183347e3ce9d74e3813c37",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 1142150,
                        "output": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#1",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [],
                        "lovelace": 10940964,
                        "output": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#2",
                        "unspent": true
                    }
                ]
            }
        ],
        "time-left-ms": "94218",
        "validity-interval-ms": "1796579012600..1796579017600",
        "validity-interval-slots": "5116..5166"
    }
    exit=0
    ```

    Two things I noticed, for your records:

    - The output says "premint-transaction" and "booking-transaction" are two different things, and the submissions list has two entries. You described the booking as one step. I have not acted on this.
    - The output shows "time-left-ms": "94218". So the fold window is open now.

    I am ready for steps 2 and 3. Give them to me.

??? note "Turn 16: the guide"

    **Step 1 worked.** The outcome is `success` and the exit code is 0. **Request 1** is `cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0`. Its output holds 60,500,000 lovelace and the request token. Its `deadline-ms` is `1796579107600`.

    Your two observations are right:
    - **Two transactions.** The one command sends two. The *premint* (fee 2,128,493) prepares a proof output, and the *booking* (fee 2,416,886) then locks the request. Together the fees are about 4.55 million, within the bound I gave. The `booking-output` is the one that matters.
    - **The window.** `time-left-ms` was 94,218 when the command finished, and it has been running since. Run the next message's command **now**.

    **Steps 2 and 3, as one command (both sign and spend).** Step 2 books the same identifier again (request 2) with your controller vault `person.vault`. It locks another 60.5 tADA and pays about 4.5 million in fees. It uses your second 70 tADA output, which is the one that fits a request. Step 3 folds request 1 with your folder vault `folder.vault` and its passphrase file `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/folder.pass` (from your `network.md`). It costs a fee of about 1.28 million and the folder keeps the 500,000 tip. The two are joined by `;`, so the fold is still tried if the second booking fails. The `echo` lines print each exit code. Run it from your working directory and paste the complete output:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry register --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault --passphrase-fd 3 --kli-export /tmp/demos/local-devnet-demo/rehearsal-3/person/work/inception.cesr 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass"; echo "register exit=$?"; ckeri registry fold --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/folder.vault --passphrase-fd 3 --pending cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/folder.pass"; echo "fold exit=$?"'
    ```

    **Expected:**
    - **Booking.** `"outcome": "success"`, exit 0, and a **different** `booking-output`, which is request 2. Keep it with its `deadline-ms`.
    - **Fold.** `"outcome": "success"`, a `fold-transaction`, `folded` listing request 1's output `cb109b87…0776#0`, `left` 0, and exit 0.
    - **If the fold is refused.** If it says the deadline has passed, the window ran out. Paste it and we start again from a fresh booking.

??? note "Turn 17: the person"

    I ran the combined command exactly as you gave it, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output, stdout and stderr together:

    ```
    ckeri: not for mainnet
    {
        "actual-width-ms": "5000",
        "booking-fee": "2417092",
        "booking-output": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0",
        "booking-transaction": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370",
        "bundle": {
            "hash": "5f635df062ade56a5082b1baf71496ed08550490924c7b776e225939c176333c",
            "saved": "/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.local/state/singular/net-42/7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f-b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628/wallets/c3440c89ce0c9e17a9bb2b7bd2fc1a2308372ab280f49f687ab0bc61/submissions/bundle-5f635df062ade56a5082b1baf71496ed08550490924c7b776e225939c176333c.bundle",
            "signers": [
                "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql"
            ],
            "transactions": [
                {
                    "deadline": 5661,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b",
                    "step": "registry register-1"
                },
                {
                    "deadline": 5666,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370",
                    "step": "registry register-2"
                }
            ]
        },
        "command": "registry register",
        "deadline-ms": "1796579157600",
        "intended-width-ms": "5000",
        "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
        "outcome": "success",
        "premint-fee": "2128493",
        "premint-transaction": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b",
        "proof-output": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b#0",
        "reconciled": {
            "bundles": [
                {
                    "hash": "03aa9b92a314103606930bc7578d0fb26db8799d1820c8cf4f9207b772236e43",
                    "state": "landed"
                }
            ],
            "excluded": [],
            "observed": [],
            "recovery": [],
            "rolledBack": []
        },
        "submissions": [
            {
                "chainPoint": {
                    "blockHash": "75aef3d5cc61bd250841566565aa7e1be700d626e2409d8285471309724b0de3",
                    "slot": 5631
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 24,
                "how": "sent",
                "identity": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b",
                "outputs": [
                    {
                        "output": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b#0",
                        "unspent": false
                    },
                    {
                        "output": "5ebc80140908d709921b84b47ecd55005e8256dcd256ea8b55987d5bc6cf0b1b#1",
                        "unspent": false
                    }
                ]
            },
            {
                "chainPoint": {
                    "blockHash": "9ff5cc8f3b158dbbaa2023bf526f2f032907878f307ce1e3928c9e370047b48c",
                    "slot": 5643
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 12,
                "how": "sent",
                "identity": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370",
                "outputs": [
                    {
                        "address": "addr_test1wzy49s9d8k0lhld7z8hhqwjaexkhu74az7hcaf4qzdjpafqvgadcd",
                        "assets": [
                            {
                                "name": "494b23636437a34f6f1848086c00980c6e42884e0bfd6728c1ec7b549190d54f",
                                "policy": "8952c0ad3d9ffbfdbe11ef703a5dc9ad7e7abd17af8ea6a013641ea4",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 60500000,
                        "output": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [
                            {
                                "name": "e17e7e23565e28544db3f23b9d5d414856d0fadc98e691daa26962be1bcb8e51",
                                "policy": "67b7dcf56191463a6414dc82489789af95183347e3ce9d74e3813c37",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 1142150,
                        "output": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#1",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [],
                        "lovelace": 7624736,
                        "output": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#2",
                        "unspent": true
                    }
                ]
            }
        ],
        "time-left-ms": "94257",
        "validity-interval-ms": "1796579062600..1796579067600",
        "validity-interval-slots": "5616..5666"
    }
    register exit=0
    ckeri: not for mainnet
    {
        "bundle": {
            "hash": "ba8cfa47baeb6aef240d78af6ae8165514fabe310fa1d45b6123e8ec365721d5",
            "saved": "/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.local/state/singular/net-42/7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f-b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628/wallets/68d2e7d6798606e781e3b40870a2dcd479321917a45cfec7b27bc3ca/submissions/bundle-ba8cfa47baeb6aef240d78af6ae8165514fabe310fa1d45b6123e8ec365721d5.bundle",
            "signers": [
                "addr_test1vp5d9e7k0xrqdeupuw6qsu9zmn28jvsez7j9elk8kfau8jsyw83gm"
            ],
            "transactions": [
                {
                    "deadline": 5999,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde",
                    "step": "registry fold-1"
                }
            ]
        },
        "command": "registry fold",
        "fold-fee": "1274860",
        "fold-outputs": [
            "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#0",
            "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#1",
            "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#2"
        ],
        "fold-transaction": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde",
        "folded": [
            {
                "key": "454e39785f4933476842705671355269432d34376377636475687a664f7a78775a6d32437153725345663351",
                "kind": "registration",
                "output": "cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0"
            }
        ],
        "left": "0",
        "outcome": "success",
        "reconciled": {
            "bundles": [],
            "excluded": [],
            "observed": [],
            "recovery": [],
            "rolledBack": []
        },
        "registry-state": "rebuilt from the public history of its state token",
        "skipped": [],
        "submissions": [
            {
                "chainPoint": {
                    "blockHash": "16426f55364d9c71e3f997dccbef24fe6c1600ac97e13b58a1f10814adad83ab",
                    "slot": 5709
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 12,
                "how": "sent",
                "identity": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde",
                "outputs": [
                    {
                        "address": "addr_test1wp7cpf8jfm73z9ca3ja6nt2xelmek3zt6yckgv9uqrcd2lcknasu3",
                        "assets": [
                            {
                                "name": "b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628",
                                "policy": "7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 3000000,
                        "output": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#0",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1wq8qxv26ypd52v34c9mafguujc9t8awfx0u7yh8t8300fjcdazn85",
                        "assets": [
                            {
                                "name": "b50d1026c6abc36892e13f86fef26343f5cae3b018aa02ce5f876afb94192868",
                                "policy": "7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f",
                                "quantity": 1
                            }
                        ],
                        "lovelace": 59000000,
                        "output": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#1",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vp5d9e7k0xrqdeupuw6qsu9zmn28jvsez7j9elk8kfau8jsyw83gm",
                        "assets": [],
                        "lovelace": 9225140,
                        "output": "515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#2",
                        "unspent": true
                    }
                ]
            }
        ]
    }
    fold exit=0
    ```

    Notes from my side:

    - Request 2 is `d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0`, with `deadline-ms` `1796579157600`.
    - The fold reports `folded` with request 1's output `cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0`, `left` `0`, and exit 0.
    - In the first block of output, `reconciled.bundles` lists the bundle `03aa9b92…6e43` with state `landed`. That is the bundle from step 1. I did not expect step 1's bundle to show up here, and I have not acted on it.

    Ready for the next step.

??? note "Turn 18: the guide"

    **Steps 2 and 3 worked.**
    - **Step 2.** Request 2 is `d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0`, and its `deadline-ms` is `1796579157600`.
    - **Step 3.** The fold printed `"outcome": "success"`, `left` 0, and exit 0. `folded[0].output` is request 1, `cb109b87…0776#0`. The checkpoint output `515bd63c…cdde#1` holds 59,000,000 lovelace, which is the deposit, and it carries one token of your identifier. The fold fee was 1,274,860 lovelace. The `key` in `folded` is your identifier as bytes: the ASCII of `EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q` in hex. That is the key under which the registry holds it, and the same hex appears in the "already registered" refusal later.
    - **The `landed` bundle.** The line `reconciled.bundles … "state": "landed"` is harmless. A write reconciles the journal of its own wallet first, and this entry is step 1's bundle, now recorded as confirmed on the chain. Nothing is needed from you.

    **Step 4: the fold refuses the duplicate. This signs nothing and spends nothing.** It folds request 2 with your folder vault, `folder.vault`, and its passphrase file `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/folder.pass`. The command runs twice: first with `--pending` naming request 2, then without it, so the fold looks for requests itself. The `date` before and after prints the current time in milliseconds, so that I can compare it with request 2's deadline `1796579157600`. Run it from your working directory and paste the complete output:

    ```sh
    date +%s%3N; nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry fold --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/folder.vault --passphrase-fd 3 --pending d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/folder.pass"; echo "fold pending exit=$?"; ckeri registry fold --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/folder.vault --passphrase-fd 3 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/folder.pass"; echo "fold discovered exit=$?"'; date +%s%3N
    ```

    **Expected:**
    - **With `--pending`:** exit 10, `registry fold refused before anything was submitted: KeyAlreadyRegistered "EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q"`, `left: 1`, and `nothing was submitted; nothing was spent`.
    - **Without `--pending`:** exit 10, `no request can be folded: 1 request was found and it is refused for the reason listed below`, then `skipped: d691cbe1…e370#0 UnfoldableRequest (KeyAlreadyRegistered …)`, `left: 0`, and `nothing was submitted; nothing was spent`.

    A retry would change nothing for that request. If request 2's deadline has already passed when this runs, the refusal may name the deadline instead. In that case paste it as it is.

    **Next (step 5), after your paste:** the return of request 2 is refused if its deadline has not passed yet. If it has, the same command is the return of step 6, and it signs and spends. The two `date` values tell us which case we are in, so I will decide from them.

??? note "Turn 19: the person"

    I ran step 4 exactly as given, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output:

    ```
    1796579123789
    ckeri: not for mainnet
    {
        "command": "registry fold",
        "outcome": "client-refusal",
        "reason": "ckeri: registry fold refused before anything was submitted: KeyAlreadyRegistered \"EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q\"\nleft: 1\nnothing was submitted; nothing was spent\n"
    }
    fold pending exit=10
    ckeri: not for mainnet
    {
        "command": "registry fold",
        "outcome": "client-refusal",
        "reason": "ckeri: registry fold refused before anything was submitted: no request can be folded: 1 request was found and it is refused for the reason listed below\nskipped: d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0 UnfoldableRequest (KeyAlreadyRegistered \"EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q\")\nleft: 0\nnothing was submitted; nothing was spent\n"
    }
    fold discovered exit=10
    1796579129867
    ```

    Exit codes: the first fold 10, the second fold 10.

    Both refusals came back as you described. Before the run the time was 1796579123789, and after it 1796579129867. Request 2's deadline is 1796579157600, so about 27 seconds were left when the run ended.

    Next: what does the return of request 2 look like before its deadline, and how do I know when the deadline has passed?

??? note "Turn 20: the guide"

    **Step 4 is confirmed.** Both folds were refused in the command, before anything was submitted, with exit 10 and `KeyAlreadyRegistered` for your identifier. This is the registry's rule that each key is held once. Request 2 stays locked on the chain. Nothing was spent.

    **How to know the deadline has passed.** Request 2's deadline is `1796579157600` (milliseconds since 1970). Your `date +%s%3N` is the clock to compare it with. The time is past the deadline when `date +%s%3N` prints a number larger than `1796579157600`. At the end of step 4 you had about 27 seconds left. The return command also tells you itself. Before the deadline it refuses and prints the deadline and the time it read.

    **Step 5: the return of request 2 before its deadline.** The command uses your returner vault `returner.vault` and its passphrase file `/tmp/demos/local-devnet-demo/rehearsal-3/person/user/returner.pass`, both from your `network.md`. **It signs and spends only if the deadline has passed by the time it runs.** In that case it is the return of step 6 and it succeeds. The returner pays a fee of about 0.79 million lovelace and keeps the 500,000 tip, and 60,000,000 goes to your refund address. Before the deadline it refuses and spends nothing. Run it now, from your working directory, and paste the complete output:

    ```sh
    date +%s%3N; nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry return --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/returner.vault --passphrase-fd 3 --request d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/returner.pass"; echo "return exit=$?"'; date +%s%3N
    ```

    **Expected before the deadline:** exit 10, `registry return refused by the command, before any transaction: deadline-not-reached: the request's deadline is 1796579157600 ms, the chain's tip slot starts at … ms and the machine reads … ms; the request can be returned from 1796579157600 ms`, and `nothing was submitted; nothing was spent`.

    **If it has already passed:** exit 0, `"outcome": "success"`, a `return-transaction`, a `refund-lovelace` of 60,000,000, a `tip-lovelace` of 500,000, a `return-fee`, and a `return-request` equal to request 2. In that case we skip the wait of step 6. If the refusal comes, I will then give you a wait command, which signs and spends nothing, and then the return again.

??? note "Turn 21: the person"

    I ran step 5 exactly as given, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output:

    ```
    1796579153817
    ckeri: not for mainnet
    {
        "command": "registry return",
        "outcome": "client-refusal",
        "reason": "ckeri: registry return refused by the command, before any transaction: deadline-not-reached: the request's deadline is 1796579157600 ms, the chain's tip slot starts at 1796579156400 ms and the machine reads 1796579156498 ms; the request can be returned from 1796579157600 ms\nnothing was submitted; nothing was spent\n"
    }
    return exit=10
    1796579156752
    ```

    Exit code: 10

    It refused, as you expected. Nothing was submitted and nothing was spent. The clock read 1796579153817 before the run and 1796579156752 after it. The deadline is 1796579157600, so the return was refused with about 0.8 seconds still to go.

    Before I go on, I want to be sure I understand the next step. Do I wait for the deadline and then run the return, or do you want a separate wait command first? I will do exactly what you tell me.

??? note "Turn 22: the guide"

    **Step 5 is confirmed.** The return was refused in the command with `deadline-not-reached`, before any transaction, with exit 10. It shows the deadline `1796579157600` and the chain's tip slot at `1796579156400`. The refusal compares both clocks.

    **You do not need a separate wait command.** The deadline was 0.8 seconds away when step 5 ended, and the time it takes to read this message is longer than that. Run the return of request 2 again now, unchanged, as the same command.

    **Step 6: the return of request 2, after its deadline. This signs and spends.** It uses your returner vault `returner.vault` and its passphrase file `returner.pass`, both from your `network.md`. The returner pays a fee of about 0.79 million lovelace and keeps the 500,000 tip. **60,000,000 lovelace goes to your controller's refund address.** The booking fees are not returned. Run it from your working directory and paste the complete output:

    ```sh
    date +%s%3N; nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry return --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/returner.vault --passphrase-fd 3 --request d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/returner.pass"; echo "return exit=$?"'; date +%s%3N
    ```

    **Expected:** exit 0, `"outcome": "success"`, a `return-transaction`, a `refund-address` (the controller's, `addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql`), `refund-lovelace` 60,000,000, `tip-lovelace` 500,000, a `return-fee`, and a `return-request` equal to request 2. Please note the return transaction, the refund and the tip.

    **If it refuses again with `deadline-not-reached`:** the chain's tip had not yet reached the deadline. Paste it and I will give you a short `sleep`, which signs and spends nothing, followed by the same command. If it refuses for another reason, paste it unchanged.

??? note "Turn 23: the person"

    I ran step 6 exactly as given, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output:

    ```
    1796579187667
    ckeri: not for mainnet
    {
        "bundle": {
            "hash": "2e5c61c0ebbd62e3ef2705c08e40a00a5d7be562a00b975d9a205f5eb0cf543b",
            "saved": "/tmp/demos/local-devnet-demo/rehearsal-3/person/user/.local/state/singular/net-42/7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f-b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628/wallets/ee5f573e9cbe376a9e280574f1fcb74ff0d2de9c952c35e5ae2bafc9/submissions/bundle-2e5c61c0ebbd62e3ef2705c08e40a00a5d7be562a00b975d9a205f5eb0cf543b.bundle",
            "signers": [
                "addr_test1vrh974e7njlrw6579qzhfu0uka8lp5k7nj2jcd094c46ljgqynr70"
            ],
            "transactions": [
                {
                    "deadline": 6944,
                    "effects": [
                        "the first output matches the complete output prepared by the command"
                    ],
                    "identity": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d",
                    "step": "registry return-1"
                }
            ]
        },
        "command": "registry return",
        "deadline-ms": "1796579157600",
        "outcome": "success",
        "reconciled": {
            "bundles": [],
            "excluded": [],
            "observed": [],
            "recovery": [],
            "rolledBack": []
        },
        "refund-address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
        "refund-lovelace": "60000000",
        "refund-output": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d#0",
        "return-fee": "787474",
        "return-request": "d691cbe19f56f18131ab05ae2652b5061597dbdfec9af495191121c2c08de370#0",
        "return-transaction": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d",
        "submissions": [
            {
                "chainPoint": {
                    "blockHash": "1f1d0a233e372f28432240fc445edfa5e5523586b5a66e2f14834df447704ef8",
                    "slot": 6909
                },
                "claims": [
                    "the first output matches the complete output prepared by the command"
                ],
                "confirmations": 12,
                "how": "sent",
                "identity": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d",
                "outputs": [
                    {
                        "address": "addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql",
                        "assets": [],
                        "lovelace": 60000000,
                        "output": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d#0",
                        "unspent": true
                    },
                    {
                        "address": "addr_test1vrh974e7njlrw6579qzhfu0uka8lp5k7nj2jcd094c46ljgqynr70",
                        "assets": [],
                        "lovelace": 9712526,
                        "output": "93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d#1",
                        "unspent": true
                    }
                ]
            }
        ],
        "tip-lovelace": "500000",
        "validity-interval-ms": "1796579190400..1796579195400",
        "validity-interval-slots": "6894..6944"
    }
    return exit=0
    1796579193568
    ```

    Exit code: 0

    The return went through. The refund of 60,000,000 went to the controller's refund address, addr_test1vrp5gryfecxfu9afhv4hh5hurg3ssde2k2q0f8mg02ctccgm2ftql. The tip was 500,000 and the return fee was 787,474. The return transaction is 93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d.

    What is left to show, as I understand it: the booking with a deposit that is too small, a third booking, and the read-back of my registered checkpoint. What do you need me to run for the read-back, and does the checkpoint read still show my identifier as registered after the return?

??? note "Turn 24: the guide"

    **Step 6 is confirmed.**
    - **Outcome.** The return printed `"outcome": "success"` and exit 0. `return-request` is request 2, `d691cbe1…e370#0`.
    - **Values to keep.** The return transaction is `93e492bb3731527f686f24c2ad739c3ef22afb3ee4d0fc78e9313f1bedf43d4d`, the refund is 60,000,000 lovelace to your refund address, and the tip is 500,000. The return fee was 787,474, which fits the measured bound of about 0.79 million.
    - **Your remaining question.** Yes, the read-back will still show your identifier as registered. The registration comes from request 1, which the fold turned into the checkpoint. The return concerned request 2 only, so it did not touch the checkpoint.

    **Steps 7 to 9 in one command.** Steps 7 and 8 are refused in the command itself, so they sign nothing and spend nothing. Step 9 reads and signs nothing. Together they:
    - **Step 7:** repeat the booking of step 1 with your controller vault `person.vault`. It is refused because your identifier is already registered.
    - **Step 8:** repeat the booking with `--deposit 58999999`, one lovelace below the registry's floor of 59,000,000. It is refused for a deposit below the floor. This uses your registered identifier itself, because the command checks the deposit floor before it checks the registration. If the floor is not what I say, the refusal prints the real number.
    - **Step 9:** read the checkpoint back. This is the command of your first check.

    The commands are joined by `;`, and each exit code is echoed. Run it from your working directory and paste the complete output:

    ```sh
    nix develop --ignore-environment --keep HOME --keep TERM 'github:lambdasistemi/cardano-keri/docs/ckeri-skill?dir=offchain#demo' --command bash -c 'ckeri registry register --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault --passphrase-fd 3 --kli-export /tmp/demos/local-devnet-demo/rehearsal-3/person/work/inception.cesr 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass"; echo "step 7 exit=$?"; ckeri registry register --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --vault /tmp/demos/local-devnet-demo/rehearsal-3/person/work/person.vault --passphrase-fd 3 --kli-export /tmp/demos/local-devnet-demo/rehearsal-3/person/work/inception.cesr --deposit 58999999 3<"/tmp/demos/local-devnet-demo/rehearsal-3/person/user/vault.pass"; echo "step 8 exit=$?"; ckeri checkpoint --koios-url http://127.0.0.1:37585/api/v1 --network-time /tmp/demos/local-devnet-demo/rehearsal-3/net/tmp/cardano-e2e-ec92721064633/facade-time/current --network-magic 42 --blueprint /tmp/demos/local-devnet-demo/rehearsal-3/person/work/blueprint.json --state-token 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f.b750882df301fd8050f1210d778598c9dc17ea2bde4fd1c6bfdf215b9ebf4628 --aid EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q; echo "step 9 exit=$?"'
    ```

    **Expected:**
    - **Step 7:** exit 10, `registry register refused by the command, before any transaction: already registered in this registry: the active token of 454e39…3351 stands at the checkpoint validator's address`, and `nothing was submitted; nothing was spent`. The hex is your identifier as bytes, as in the fold.
    - **Step 8:** exit 10, `deposit-below-floor: the requested deposit of 58999999 lovelace is below the registry's initial floor of 59000000 lovelace …; nothing was staged, signed or sent`, and `nothing was submitted; nothing was spent`.
    - **Step 9:** exit 0, with `identifier`, `current-key`, `checkpoint-output`, `checkpoint-token-policy` and `checkpoint-token-name`, a `fold-transaction` equal to `515bd63c…cdde`, a `fold-chain-point`, a `pending-output` equal to request 1, `booking-transaction`, an `inception-digest` equal to your identifier, and `links: complete`. `links: not linked` with `failed-link:` would not be a verified read, so paste it and we stop there.

    **If a refusal differs.** If step 7 or 8 does something other than refuse, for example prints a booking with `"outcome": "success"`, it has spent 60.5 tADA. Paste it and do not run anything else.

??? note "Turn 25: the person"

    END

    I ran the last command exactly as given, from /tmp/demos/local-devnet-demo/rehearsal-3/person/work. Complete output:

    ```
    ckeri: not for mainnet
    {
        "command": "registry register",
        "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
        "outcome": "client-refusal",
        "reason": "ckeri: registry register refused by the command, before any transaction: already registered in this registry: the active token of 454e39785f4933476842705671355269432d34376377636475687a664f7a78775a6d32437153725345663351 stands at the checkpoint validator's address\nnothing was submitted; nothing was spent\n"
    }
    step 7 exit=10
    ckeri: not for mainnet
    {
        "command": "registry register",
        "note": "this checks the registry's checkpoint address only: it cannot see a terminal key or another pending booking of this identity; the fold is where a duplicate is stopped",
        "outcome": "client-refusal",
        "reason": "ckeri: registry register refused by the command, before any transaction: deposit-below-floor: the requested deposit of 58999999 lovelace is below the registry's initial floor of 59000000 lovelace (minimum ADA 2000000 + checkpoint deposit 50000000 + freeze bond 5000000 + one premium 2000000); nothing was staged, signed or sent\nnothing was submitted; nothing was spent\n"
    }
    step 8 exit=10
    source: http://127.0.0.1:37585/api/v1
    identifier: EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q
    current-key: DISTUz6x_tbot8msC3TemaOX-D_Qzlw34NnEQJ6nTJOx
    checkpoint-output: 515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde#1
    checkpoint-token-policy: 7d80a4f24efd11171d8cbba9ad46cff79b444bd1316430bc00f0d57f
    checkpoint-token-name: b50d1026c6abc36892e13f86fef26343f5cae3b018aa02ce5f876afb94192868
    fold-transaction: 515bd63c0d67030cb9e93637231b38420fb61c593587119a6b9302c1ac46cdde
    fold-chain-point: slot 5709 block 16426f55364d9c71e3f997dccbef24fe6c1600ac97e13b58a1f10814adad83ab
    pending-output: cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776#0
    booking-transaction: cb109b87de67a87c81c3212099a88a607eebf76b2f4fedbaa915baada1950776
    booking-output-index: 0
    inception-digest: EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q
    links: complete
    step 9 exit=0
    ```

    Exit codes: step 7 was 10, step 8 was 10, step 9 was 0. Both refusals say nothing was submitted and nothing was spent.

    My impressions, as the person:

    - Clear: the sequence in your later messages (book, book, fold, refused duplicate, return, refused booking, read-back). Each command was followed by what to expect, and the refusals matched those expectations. The read-back shows `links: complete` and the identifier's current key.
    - Confusing at first: the first description of the booking said "book your identifier", but the output shows two transactions (a proof step and the booking). It only became clear once I pasted the output and you explained it. I would want that stated up front.
    - Confusing at first: the order of the two bookings and the fold. Your first wording was contradictory, and I needed a second explanation before I was sure.
    - The 90-second fold window is very tight for someone copying commands by hand. I would want the deadline shown in plain time, not only in milliseconds, before the first booking.
    - The money is the part I would want explained more plainly. Before I booked, I understood that 59 tADA of the deposit stays locked in the registry after a fold, with no documented way back. I would want that said in one plain sentence before any command that spends, not only in the cost table.
    - I would also want a plain explanation of what "not for mainnet" means for me. It appeared in every command's output and I did not know whether it was a warning or an error.

??? note "Turn 26: the guide"

    **All three results match.**
    - **Step 7.** The booking is refused as already registered. The hex in the refusal is your identifier as bytes, the same as the `key` of the fold.
    - **Step 8.** The booking is refused for a deposit of 58,999,999 against the floor of 59,000,000. The floor is made of 2,000,000 minimum ADA, 50,000,000 checkpoint deposit, 5,000,000 freeze bond and 2,000,000 for one premium.
    - **Step 9.** `links: complete`. `fold-transaction` is `515bd63c…cdde`, `pending-output` is request 1, and `inception-digest` is your identifier. This is the registered checkpoint, read through the provider.

    **What to keep:** the identifier `EN9x_I3GhBpVq5RiC-47cwcduhzfOzxwZm2CqSrSEf3Q`; the two bookings `cb109b87…0776#0` and `d691cbe1…e370#0`; the fold `515bd63c…cdde` with the checkpoint output `515bd63c…cdde#1`; the refused duplicate fold of request 2; the return `93e492bb…3d4d` with a refund of 60,000,000 and a tip of 500,000; the refused deposit of 58,999,999; and the checkpoint read at slot 5709.

    **On your impressions:**
    - **The two transactions of a booking, the order of the steps, and the 90-second window.** I should have said all three before the first command. The window is shown only in milliseconds and I should have given it as a time.
    - **The deposit.** I should have said in one plain sentence, before the first booking, that the 59 tADA of a folded identifier stays in the checkpoint and the documents describe no way back.
    - **`ckeri: not for mainnet`.** It is a banner, not an error. The documents say this code is not offered for mainnet, and the line appears in every command's output. The documents say nothing more about it.

    This session is finished. Nothing was left running, and no secret was read.

