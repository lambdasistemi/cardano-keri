# The demo on any chain, and a terminal that speaks plainly

## Story

As a person showing the demo, on a local development chain or on preprod, I want the demo shell to write and check my settings for that chain, the page to lead me in order, and the commands to print words I understand, so that I go from an empty HOME to a registered identifier without writing a file by hand or asking what a line means.

## Facts the change builds on

From a rehearsal of 0.14.0 on a local chain from an empty HOME: every write succeeded at the first try, and six gaps were noted.

- `demo-settings` (`offchain/demo/demo-settings.sh`) writes preprod's provider and magic only. On a local chain the settings were YAML written by hand; two lines ran together, and the first wallet command ended with a parser's message.
- `demo-settings --state-token TOKEN --force`, which the page gives after the deploy, replaces a local chain's settings with preprod's.
- Nothing shows or checks the present settings.
- The deploy's transactions can expire when an epoch of the chain has 100 slots; the page asks for 500 and does not say how to see it. The network time's genesis, which every registry command reads, holds the epoch length.
- On a terminal the registry commands ask Singular's tracing for its most detailed level (`terminalTraceLevel` in `Registry/Write.hs`): lines such as `how  read journal transactions via haskell-lockness`. The command's end is printed twice, by the tracing and by the summary.

## Requirements

- **settings-of-any-chain**: `demo-settings` takes the provider's address, the network magic and the network time folder, and writes them to the wallet configuration file; with none of them it writes preprod's, as before. A chain that is not preprod needs what its commands need, and a missing one is named. Mainnet is refused.
- **token-alone**: `--state-token` by itself changes the state token and nothing else, on any chain, without `--force`; every other setting, of either file, is kept. The script reads no JSON, so it writes `singular.json` only when the file is absent or holds nothing but `{}` or one state token; a file with anything else is left as it is and refused in one line that names the file and prints none of its content.
- **shown-and-checked**: `demo-settings --show` shows the present settings of both files and says which are missing or unknown; nothing secret is printed. It is what the page gives before the first command that spends.
- **epoch-length-said**: `ckeri registry deploy` refuses, before anything is built or sent, a chain where its transactions would expire before it has sent them: too short from this moment, judged on how long a body built now can still reach the chain. It says how long that is, how long the deploy needs, and what to do (wait that long, or start the chain with longer epochs). If the life of a body cannot be known, it does not refuse. The need is a bound derived from measured runs, with its margin, written beside the constant.
- **stopped-deploy-says**: when a deploy ends after at least one of its transactions was accepted, the terminal says why it stopped (its time ran out when the ledger's answer is the closed validity window, otherwise the reason of the ledger or of the wallet), how many of its transactions are on the chain (one whose fate is not known is counted neither as landed nor as lost), that their fees are spent and the ada in the published scripts is tied up; with no transaction unknown, that the same command can be typed again, publishes everything anew and so needs the whole amount again; with a fate unknown or the count not known, to look on the chain for what is unknown first, by its identifier where the run has it, and only then what running it again costs. Exit statuses, classes and receipts do not change.
- **local-chain-in-order**: the demo page has the local chain's way from the empty folder to the last step, in order, beside preprod's; each command is typed as it stands; no file is written by hand; the chain is started with epochs that suffice.
- **plain-terminal**: with no trace flag, a registry or attestation command prints on a terminal at most one line for each transaction it sends, in words that need no knowledge of the program, and its summary once. The detail is there with `--trace how`, unchanged. Receipts, exit statuses and what is printed off a terminal do not change.
- **pages-follow**: the skill, the guide, the settings page and the page of refusals say what holds now; "the shell holds no `mkdir`" is corrected.

## Model position

Below the model: settings, a refusal before a run, and what a terminal shows. No transition, value, validator or script hash changes.

## Out of scope

A `ckeri settings` command, which reads the settings with the readers of the program itself and asks the provider whether it answers and is that network: it follows in a later release, and `demo-settings --show` says that it asks no provider.

The devnet program itself, Singular's tracing, and preprod's own steps where they are right.
