# Check a transaction before you sign it

Alice holds several freshness attestations of her identifier and wants to burn one of them. She does not build the transaction herself: someone, or some program, hands her an unsigned [bundle](../wallet.md) and asks for her signature. A burn needs no evidence on chain, so the validators accept a transaction that burns every attestation she holds as readily as one that burns the one she chose. What protects the others is what Alice checks before she signs.

`ckeri` ships rules for that check, and a command that writes the file the rules need:

- as a holder of attestations, Alice names the attestation she chose to burn and refuses any transaction that burns another one, or more than that one;
- as a payer, she names the address she pays from and refuses any transaction that places an output at a credential that is neither hers nor one of the registry's scripts, or that sends her change to a different address. A later release also refuses one that leaves her ada or her tokens at a script of the registry in an output no step places *(from the next release)*;
- as a signer, she refuses a transaction that carries a script that is not one of the registry's. A later release also refuses one that runs such a script without carrying it *(from the next release)*;
- as a signer, she gets the hashes of a registry's scripts from the registry's state token alone, without working out any hash herself;
- as a reader, you learn below which other checks are not covered yet, and why.

the rules are checked by `cq-rdf` of [cardano-ledger-rdf](https://github.com/lambdasistemi/cardano-ledger-rdf), built from the release whose rule library the wallet `cwt` links (`nix shell github:lambdasistemi/cardano-ledger-rdf/v0.7.2.0#cq-rdf`; the commands below also use `jq`). You run `cq-rdf` yourself before signing, or let `cwt` run the same rules from a package (below; the walk through that, step by step, is [Sign a ckeri transaction with cwt alone](signer-journey.md)). `ckeri wallet sign --rules` runs a package the same way; without `--rules` it applies no rule and signs what it is given. `ckeri registry overlay` is not in the releases up to 0.9.0; this page describes `ckeri` built from the main branch.

## The signing flow

```mermaid
flowchart TB
    bundle["unsigned bundle"] --> body["transaction graph<br/>cq-rdf body"]
    chain["registry on chain"] --> overlay["your overlay<br/>ckeri registry overlay"]
    choice["attestation you chose"] --> overlay
    body --> check["rule check<br/>cq-rdf shacl"]
    overlay --> check
    rules["your rule files"] --> check
    check -->|no violation| sign["ckeri wallet sign"]
    check -->|a violation, or any error| stop["do not sign"]
```

The bundle comes from whoever built it and carries the transactions; its `effects` lines are what the writer claims and are not checked. The graph is built from the transaction bytes. The overlay and the rule files come from you, never from whoever built the bundle.

## Write your overlay

The overlay names a registry's scripts by their hashes and, when you are about to burn, the attestation you chose:

```bash
ckeri registry overlay --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --burn-attestation "$TOKEN_NAME" --overlay-out signer.overlay.ttl
```

The command takes no signer, submits nothing and writes one file. It reads the registry from the chain by its state token (`--registry` with the registry's address also works). `$TOKEN_NAME` is the 64 hexadecimal digits of the attestation's name, as the `attestation` line of [`ckeri attestation read`](attestation-journey.md) prints it. Take it from your own read, not from the message that asks you to sign.

Name the file `*.ttl`: `cq-rdf` chooses how to read it from the extension. The command refuses a state token the chain does not resolve, a registry of an earlier generation and an existing output file, with exit status 10 and nothing written; a line it cannot read ends with status 2.

The overlay names every script the deployment published, each read from the registry's record, and keeps the model's two lists apart (`CardanoKeri.Signer.Scripts`): the scripts that may run (policies), read by the rule on carried scripts, and the credentials that may receive an output (addresses), the only ones the payment rule reads. The names: the application, the state program and the checkpoint validator, the freshness attestation policy derived for the registry, and the booking attestation, hash proof, chunk certificate, fact, change and claim policies, those the record holds. One name is not in the record: the commitment script, which is the same in every registry of a release and is derived from it. *(from the next release)* A script the deployment published and the overlay left out would be refused as foreign when a transaction carries it, so a test fails when one is missing. A later release's rule on the scripts that run reads the first list too. *(from the next release)*

The file holds these entities. The names are stable: rule files find the hashes by them.

| name | what it is | may run | may receive an output |
|---|---|---|---|
| `ckeri.application` | the application script of the registry | yes | yes |
| `ckeri.state-program` | the script that holds the registry's state | yes | yes |
| `ckeri.checkpoint` | the checkpoint validator | yes | yes |
| `ckeri.freshness-attestation-policy` | the policy that mints and burns attestations | yes | yes |
| `ckeri.booking-attestation-policy` | the policy of the booking attestation the application is applied to | yes | no |
| `ckeri.hash-proof-policy` | the hash proof policy, which a registration's first transaction mints and runs | yes | no |
| `ckeri.chunk-certificate-policy` | the chunk certificate policy, when the registry has one | yes | no |
| `ckeri.fact-policy`, `ckeri.change-policy` | the fact and change policies of an attested registry, when it has them | yes | no |
| `ckeri.claim-policy` | the policy that attests a suspension claim, when the registry has one | yes | no |
| `ckeri.enforcement-observer`, `ckeri.entitlement-observer` | the two scripts the conviction of a checkpoint makes run by withdrawing 0 lovelace from their reward accounts | in a conviction | no |
| `ckeri.bounty-commitment` | the script that guards the commitment a convictor opens before a conviction, and whose tokens a conviction and a sweep burn | yes, and it may guard an output that is spent | no *(from the next release)* |
| `ckeri.registry` | the registry's state token: its policy and name | | |
| the state token's name in hexadecimal | a second entity of the state token, so that a rule can compare the name a request's datum holds apart from the policy | | |
| `ckeri.registry-configuration` | the token that the registry's configuration record holds | | |
| `signer.burn-attestation` | the attestation you chose: the policy and the token name; present only with `--burn-attestation` | | |
| `signer.payer` | the payment key of the address you pay from; present only with `--payer` | | |
| the address text of the payer | an entity of the payer's key whose name is the whole address you pay from (for example `addr_test1v…`); present only with `--payer`. The reader of an overlay keeps names and identifiers and drops any other property of an entity, so the address travels as a name | | |

The payment rule needs `ckeri.registry`, the entity of the token's name and `ckeri.registry-configuration` to check the amount of a return's refund. **An overlay written by an older `ckeri` does not hold them: with this rule every return that owes a refund to another than the payer is then reported, until you write the overlay again.**

The rule on what lies outside the outputs needs the two observers to accept a conviction. **An overlay written by an older `ckeri` does not name them: with this rule every conviction is then reported, until you write the overlay again.** No other step needs them.

Both cases are a new rule file beside an old overlay, which refuses too much. A whole package written by an older `ckeri` is the opposite case, and refuses too little: see [An older package keeps the older checks](#an-older-package-keeps-the-older-checks).

Write the overlay with `--burn-attestation` only for the burn you are about to sign. While it names an attestation, the rule refuses every transaction that does not burn it.

The payer is the address you pay from, which is also the address your change returns to:

```bash
ckeri registry overlay ... --payer "$ADDRESS" --overlay-out signer.overlay.ttl
```

The command reads a key address of a test network, as `--wallet-address` does, and refuses an address of the main network with the same words; an address with a stake credential, and a script address, are refused for now. The overlay then holds `signer.payer`, the payment key of that address, and the whole address as the name of a second entity of that key. **Write the overlay with `--payer`: without it the payment rule has no payer and reports every transaction.**

## The burn rule

The file `rules/attestation-burn-only-chosen.shacl.ttl` of the repository reports a violation when the overlay names a chosen attestation and the transaction does not burn exactly that one:

- the chosen attestation is not burnt in a quantity of one, or
- any other asset is burnt.

With no chosen attestation in the overlay it reports nothing. It does not judge what a transaction mints. It states the burn step of the model (`CardanoKeri.Freshness.Action.burn`): the holder removes the one token named, and nothing else changes. The whole file:

```turtle
--8<-- "rules/attestation-burn-only-chosen.shacl.ttl"
```

The rule judges the burn side of the statement the model makes of a burn (`BurnsOnlyChosen`: the whole mint is exactly the chosen burn). A transaction that burns the chosen attestation and also mints another asset passes it; that row is not checked.

## The payment rule

The file `rules/nothing-but-payments.shacl.ttl` reports a violation when an output is placed at a payment credential that is neither the payer's nor the key of one of the credentials the deployment's scripts guard (the application, the state program, the checkpoint validator and the freshness attestation policy), unless the output is a payment of an input the step repays (see "What counts as a payment" below). The other scripts the overlay names (below) are policies that may run and not credentials that may receive an output, so an output at one of them that is not such a payment is reported, a burn included, and when an output at the payer's key is at any address other than the payer's own. The change is judged by the whole address text, as the model's `returnsTo` is (`x.address == payer`): the same key on the other network, with another stake credential, with none when the payer's has one, and with a pointer stake reference are all reported. It reports, and does not pass, an overlay that holds no payer, no address of the payer, or lacks any one of the four scripts of the release (the others the overlay names are named only when the registry has them), and it reports a return that owes another than the payer when the overlay does not name the registry's state token and configuration token. It also reports a treasury donation that is not what the step owes (see "What a step gives the treasury" below). It states `NothingButPaymentsOf`, and of `NothingButPayments` the change, the returns and the donation, of the model. The whole file:

```turtle
--8<-- "rules/nothing-but-payments.shacl.ttl"
```

## The rule on carried scripts

The file `rules/no-foreign-script-carried.shacl.ttl` reports a violation when the transaction carries a script, in its witness set or as a reference script on an output, that is not one of the scripts the deployment published (the overlay names them all). It is a signing policy beside the model's `OnlyDeploymentScripts`, which is about the policies a transaction mints, the scripts it runs and the script credentials it spends: this rule reads none of the three. The next one does. *(from the next release)* The whole file:

```turtle
--8<-- "rules/no-foreign-script-carried.shacl.ttl"
```

## The rule on the scripts that run

*(from the next release)*

A transaction can run a script without carrying it: the script sits on an output that the transaction spends or only reads. Such a script can, for example, burn tokens you hold beside the step you agreed to, and the chain accepts it with your signature.

The file `rules/only-the-deployments-scripts.shacl.ttl` reports a violation when

- the transaction mints or burns a token under a policy that is not one of the registry's;
- the transaction spends an output guarded by a script that is not one of the registry's. Four scripts of a registry guard outputs: the application, the state program, the checkpoint validator and the commitment script. Outputs at a payment key are not judged here;
- nobody can tell what guards an output it spends, because the bundle does not carry the transaction that made it.

It enforces the model's `OnlyDeploymentScripts` (`lean/CardanoKeri/Signer/Statements.lean`). The other ways to run a script, a withdrawal, a certificate, a vote and a proposal, are judged by the next rule.

An overlay written by `ckeri` 0.15.0 or earlier does not name the commitment script. With such an overlay this rule refuses every conviction and sweep; write the overlay or the package again.

```turtle
--8<-- "rules/only-the-deployments-scripts.shacl.ttl"
```

## The rule on the registry's tokens

*(from the next release)*

Money at a script of the registry leaves it by the script's rules, not by your signature. Every output a step of `ckeri` places there holds a token of the registry, which says what the output is: a request, a state, a configuration record or a checkpoint. An output there without one is no part of a step, and what you put in it does not come back when you ask for it.

The file `rules/only-registry-tokens-at-the-registry.shacl.ttl` reports a violation when an output at the application, the state program, the checkpoint validator or the attestation policy

- holds no token of the registry;
- holds a token that is not of the registry, beside the registry's own or alone.

It also reports a fold whose new state of the registry does not hold exactly the ada of the state it follows. The chain accepts more: what is added would stay in the registry.

It enforces a part of the model's `NothingButPayments` and `CheckpointNothingButPayments` (`lean/CardanoKeri/Signer/Statements.lean`): what a step places holds exactly the tokens of the step, and a fold gives the state the ada it had. Which of the registry's tokens an output holds, its datum, and the ada of the other outputs are not read here; the validators fix the ada of a request and of a checkpoint.

```turtle
--8<-- "rules/only-registry-tokens-at-the-registry.shacl.ttl"
```

## The rule on what lies outside the outputs

When you sign a ckeri transaction, it may not contain staking certificates, governance proposals, votes or reward withdrawals, except those that the step itself needs. If part of the collateral comes back, it must come back to whoever paid it.

A transaction can take money from you through these fields although every output is right, and the chain accepts it with your signature alone. A proposal and some kinds of certificate take a deposit, which somebody else can collect later. No step of ckeri needs any certificate, so the kinds that take none are refused too. The collateral is taken when a script fails, and the transaction says where the rest of it goes.

What a step needs is a list:

| step | certificates, proposals, votes | withdrawals |
|---|---|---|
| the conviction of a checkpoint | none | two, of 0 lovelace, from the accounts of the enforcement observer and the entitlement observer |
| every other step, the transactions of a deployment included | none | none |

**Before a conviction, two things must hold on the network you use, and neither the rule nor the package can see them:**

- the reward accounts of both observers are registered. The deployment of a registry does not do it, and no command of `ckeri` does today. Anyone may do it, once for each account on a network, in a transaction of its own that carries a certificate and pays a deposit for each. The deposits do not come back: the observers accept only their own registration, so nobody can close the accounts. It is no step of the list, so this rule refuses that transaction;
- the balance of both accounts is zero. The conviction withdraws 0 lovelace, and the chain refuses a withdrawal of another amount than the whole balance.

"Whoever paid it" is the owner of the output each collateral input spends, compared by its whole address. The wallet reads it from a version 2 bundle, which carries the transactions that made those outputs. When the bundle does not carry one, nobody can say who paid it, and every return is refused, one at your own address too: whoever built the bundle chose what it carries. A return in a transaction that puts up no collateral is refused as well: nobody paid it. Every bundle `ckeri` writes for a step of a registry carries them. Collateral of two different owners is refused when any of it comes back.

The rule does not limit the fee, nor how much of the collateral is lost when a script fails: a transaction whose collateral has no return passes it. That money goes to the chain, not to another person, and you are warned of it ("The two warnings"). The whole file, `rules/nothing-outside-the-outputs.shacl.ttl`:

```turtle
--8<-- "rules/nothing-outside-the-outputs.shacl.ttl"
```

The rule states `NothingBesideTheStep` and `CollateralReturnsToItsOwner` of the model (`lean/CardanoKeri/Signer/OutsideOutputs.lean`).

## The rule on the refund address of a booking

*(from the next release)*

A booking of a registration takes your money into a request: the deposit, the registration cost and the tip. The request names a refund address. What comes back goes there: the money of the request, if it is never folded, and later the money of the checkpoint. The chain accepts another address than yours, if the checkpoint can record it, because whoever books may give the refund away.

The file `rules/a-booking-refunds-the-signer.shacl.ttl` reports a violation when a request in the transaction names another refund address than your own, and says which one: the payment key or script, and the staking key, the staking script or none. The whole address counts: your key with somebody else's staking key is not your address, and neither is your key alone when your address has a staking key. Your own address is the one your overlay names, read from an input or an output of the transaction.

It also reports what it cannot check: a request whose refund address it cannot read, an output at the application that gives only the hash of its datum, and a request in a transaction where it sees nothing at your own address. In those cases it refuses and says what is missing. It does not say whose the refund is, because it does not know: it may be yours.

**To give the refund away on purpose, sign without the package.** The rule has no exception for it.

It enforces the model's `BookingsRefundSigner` (`lean/CardanoKeri/Signer/Acceptance.lean`). It does not read whose identifier the booking is for: a booking you pay for somebody else passes when it refunds you. The booking of a termination names no refund address, and the rule asks nothing of it.

```turtle
--8<-- "rules/a-booking-refunds-the-signer.shacl.ttl"
```

## The two warnings

What can take your money to somebody else is refused. What can only waste it is warned of, and you can still sign:

| you are warned when | who gets the money |
|---|---|
| the fee is above 10 ADA | the network |
| more than 15 ADA of collateral is lost if a script fails | the network |

The wallet prints a warning after everything else it shows of the bundle, just before it asks for your passphrase. It names the amount. The check still ends with status 0.

The chain sets no highest fee: whoever builds a transaction can write any fee your money covers, and that is why you are warned. What a step has to pay does have a limit. With the parameters read on preprod on 24 November 2026 it is 8.942675 ADA, for the largest transaction with the most script work, and the most collateral it has to put at risk is 13.414013 ADA. So at those parameters a step that asks for no more than it has to is not warned of, and a warning means that whoever built it asks for more. The two amounts do not follow the parameters: a network with dearer ones can warn of a step that asks for no more than it has to.

A transaction that declares its total collateral can lose that total. When it declares none, the rule counts what is put up less what comes back. When it declares none and the bundle does not carry the transactions that made the collateral, you get a third warning, that the amount is not known, however small it is.

The whole file, `rules/fee-and-collateral-warnings.shacl.ttl`:

```turtle
--8<-- "rules/fee-and-collateral-warnings.shacl.ttl"
```

Which part of the rules refuses and which only warns is named in the model (`level` in `lean/CardanoKeri/Signer/RuleLevels.lean`). The wallet has no setting that changes it.

## Run the check

A burn you decided on is one transaction. The rule judges one transaction at a time and does not add two up: if you hold two attestations of the same name, two transactions that each burn one of them both pass. So the check below refuses a bundle that does not hold exactly one transaction, before it looks at it.

Copy the rule files you want into a folder of your own, here `my-rules`, **but not `nothing-outside-the-outputs.shacl.ttl`**: `cq-rdf body` reads the transaction alone, which does not say who paid the collateral, so that rule refuses every transaction here whose collateral comes back, an honest burn included. In a later release, leave out `only-the-deployments-scripts.shacl.ttl` too: the transaction alone does not say what guards an output it spends. *(from the next release)* This check therefore does not look for certificates, proposals, votes, withdrawals or a collateral return to somebody else. A later release's rule also looks for a foreign script that runs without being carried. *(from the next release)* Only the wallet can run what is left out, on the bundle ("Let the wallet run the rules"): run it there before you sign. Save these lines as `check.sh` and run `bash check.sh`:

```bash
count=$(jq '.transactions | length' burn.bundle) || exit 1
if [ "$count" != 1 ]; then
  echo "the bundle holds $count transactions, not one: do not sign" >&2
  exit 1
fi
jq '.transactions[0].envelope' burn.bundle > tx.json || exit 1
cq-rdf body --in tx.json > graph.ttl || exit 1
cq-rdf overlay --in signer.overlay.ttl >> graph.ttl || exit 1
cq-rdf shacl --shapes my-rules < graph.ttl || exit 1
```

Sign only when the script ends with no error, and sign the very `burn.bundle` it read. A violation makes `cq-rdf shacl` exit 1 and print a report with `sh:conforms false` and the rule's message.

!!! warning "See the rule refuse once"
    `cq-rdf shacl` reads the files named `*.shacl.ttl` of the folder you give it and refuses a folder that holds none (exit 2, `no *.shacl.ttl file`). Before you rely on a pass, see the rule refuse once: write a second overlay with `--burn-attestation` set to a name you do not hold, run the check with it, and expect a violation.

## Let the wallet run the rules

`cwt` runs the same rules itself, on every transaction of a bundle, from a rule set package: `cwt sign` signs nothing and reads no key (exit 25) when a transaction breaks a rule. The package is one folder; `ckeri` writes it from the registry. It names no payer, so it is the same for every signer who signs for that registry: the address you pay from comes from your own overlay, which `cwt` writes from your key and adds to the package's overlay when you sign. **Use the right package for each step:**

| step you are about to sign | package | rules in it | who it is the same for |
|---|---|---|---|
| a burn of an attestation you chose | written with `--burn-attestation` | the burn rule, the payment rule, the rule on carried scripts, the rule on the scripts that run *(from the next release)*, the rule on the registry's tokens *(from the next release)*, the rule on the refund address of a booking *(from the next release)*, the rule on what lies outside the outputs, the two warnings | everyone who burns that attestation of that registry (a package per attestation burned) |
| any other step | written without `--burn-attestation` | the payment rule, the rule on carried scripts, the rule on the scripts that run *(from the next release)*, the rule on the registry's tokens *(from the next release)*, the rule on the refund address of a booking *(from the next release)*, the rule on what lies outside the outputs, the two warnings | everyone who signs for that registry (one package per registry) |

The burn package carries the attestation you chose, because the burn rule needs it and `cwt local-overlay` writes your payer only. That makes it a package per attestation burned, not one per registry. The package for a burn reports every transaction that does not burn the chosen attestation, so a bundle for any other step is always refused by it.

```bash
# your own overlay, from your key: the payer, as `signer.payer`, and its address
cwt local-overlay --signing-key-vault alice.age --network-magic 42 > me.overlay.ttl

# for a burn
ckeri registry rules-package --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" \
  --burn-attestation "$TOKEN_NAME" --package-out burn-package
# a burn is exactly one transaction
[ "$(jq '.transactions | length' burn.bundle)" = 1 ] || { echo "not one transaction: do not sign" >&2; exit 1; }
cwt sign burn.bundle --rules burn-package --rules-identity "$IDENTITY" --local-overlay me.overlay.ttl --signing-key-vault alice.age

# for every other step
ckeri registry rules-package --koios-url "$KOIOS_URL" --network-time "$NETWORK_TIME" --network-magic 42 \
  --blueprint "$BLUEPRINT" --state-token "$STATE_TOKEN" --package-out step-package
cwt sign step.bundle --rules step-package --rules-identity "$IDENTITY" --local-overlay me.overlay.ttl --signing-key-vault alice.age
```

`cwt` here is the standalone wallet tool of [cardano-wallet-tools](https://github.com/lambdasistemi/cardano-wallet-tools), release 0.14.0 or later (`cwt sign` reads a local overlay from 0.8.0, `cwt bundle check` from 0.10.0, the datum of a spent output from 0.12.0, and 0.13.1 links cardano-ledger-rdf 0.7.2.0, which gives a reference input its output: the amount of a return's refund is read from it); `ckeri wallet` is the wallet of cardano-wallet-tools 0.15.0 and takes the same commands and flags. `cwt sign` adds your overlay to the package's before the rules run, and only adds: it refuses an overlay that says something about a term the package defines (`local overlay refused`), and an overlay that declares a payment key other than the key that signs. The package does not change: its identity is the same with or without your overlay.

A burn is one transaction, and `cwt` judges each transaction of a bundle on its own: two transactions that each burn the chosen token both pass the burn rule. The `jq` line above refuses a bundle that holds another number, as the script under "Run the check" does for the other path.

**Check with `cwt bundle check --local-overlay`, then sign.** With your overlay, `cwt bundle check` runs the rules and opens no key (exit 22 when a rule reports); `cwt sign` runs the same rules again, shows the view, and signs nothing (exit 25) when a rule reports, all before it opens your key. Without `--local-overlay`, `cwt bundle check` has no payer: it reports the payer as missing and the change output of a bundle, an honest one included, as placed at a credential that is neither the payer nor a script of the deployment. Release 0.10.0 of `cwt` is the first in which `cwt bundle check` takes your overlay; the walk through is on [Sign a ckeri transaction with cwt alone](signer-journey.md).

### What the rules are shown

| path | the graph the rules read |
|---|---|
| `cq-rdf body` over one transaction | the transaction, its outputs, its mint and its witness scripts; each input only as a reference: no spent output |
| `cwt` with a version 1 bundle | the same |
| `cwt` with a version 2 bundle | the same, and the outputs of the transactions that produced what the signing transaction spends or references (address, value, datum, reference script), each with the identity of its producing transaction and not typed as a transaction |

The shipped rules start from the signing transaction itself, so they judge it alone on every path. The rule on what lies outside the outputs reads the address of the output a collateral input spends, and the script of a spent checkpoint. The rule on the scripts that run reads what guards each spent output. *(from the next release)* The rule on the refund address of a booking looks for your own address among the spent outputs too, not only among the new ones. *(from the next release)* The warning on the collateral reads the lovelace of the outputs the collateral spends when the transaction declares no total; when the bundle does not carry them, it says that the amount is not known. Of the others, only the payment rule reads anything of a spent or referenced output: the script credential of the output a repayment names, to tell which action repays it; the datum and lovelace of a spent request or checkpoint, for the refund address it names, the amount owed and whether the refund is paid; and the datum and tokens of the configuration record a return reads by reference, for the minimum tip ("What counts as a payment"). That needs the third path, the version 2 bundle. On the first two paths no output is spent in the graph. The rule on the scripts that run then refuses every transaction, the rule on what lies outside the outputs every collateral return, and the payment rule cannot tell a return or a conviction: it reports a repayment output at a third party's address as an output that repays no input, and it does not report one at the payer's own address or at a credential of the deployment; it checks no amount and requires no refund, so a return whose only refund went to the payer's own address passes it there. *(from the next release)* For the rest the payment rule reads the outputs the transaction creates, and the rule on carried scripts the scripts of its witness set and the reference scripts on its outputs, the burn rule its mint.

The command reads the registry as `registry overlay` does, takes no signer and no payer, submits nothing and refuses a folder that already exists, with nothing written; it refuses `--payer`, since the payer is not in the package. Two runs over one registry (and one attestation) write the same bytes, whoever runs them and on whichever test network. `--rules` names the folder of the rule files to copy and defaults to the `rules` folder the installed `ckeri` ships (`CKERI_RULES` also names it).

The folder holds:

| path | what it is |
|---|---|
| `rule-set.json` | the manifest the wallet reads |
| `rules/` | the rule files of this page, copied |
| `overlay/ckeri.overlay.ttl` | the overlay of this registry, which the wallet adds to the graph of every transaction; it names no payer |
| `examples/` | for each rule, a transaction that satisfies it and transactions that break it, each the satisfying one plus one alteration, and the transaction they spend an output of; in a burn package every example burns the chosen attestation (except the one that burns another), because the burn rule judges every transaction of the package; `examples/README.md` names the origin and the alteration of each |
| `examples/payer.local-overlay.ttl` | the payer of the examples: the test signing key of 32 bytes of 0x5a that the end-to-end journeys use, in the layout `cwt local-overlay` writes, which writes this very file for that key. It is not your overlay and is never added to one: a check joins it to the package's overlay to judge the examples, as `cwt sign` joins yours |

The identity `cwt` prints (`rule set: ckeri-signer-rules 1 sha256:…`) is a digest of every file of the folder. Pin it with `--rules-identity` once you have read the package, so that a changed folder is refused. The wallet does not run the examples. `cq-rdf rules check` does, but it judges them under the package's overlay alone, which names no payer, so the examples' payer is added first: append `examples/payer.local-overlay.ttl` to a copy of `overlay/ckeri.overlay.ttl` and check the copy. The repository does this on every change for its own packages (`rules-packages/burn-step` and `rules-packages/other-steps`, written for a made-up deployment), in `scripts/check-rules-packages.sh`, which also refuses a payer in a package's overlay. The examples are built from the overlay, so a package whose examples were written for another deployment is refused by that check.

### An older package keeps the older checks

A package holds the rules as they were on the day it was written. A newer `ckeri` or a newer wallet changes nothing in a package you already have, and neither tells you that it is old. A package written by `ckeri` 0.14.1 or earlier has no rule on what lies outside the outputs and gives neither warning: it passes a transaction with a staking certificate, or with a collateral return to somebody else.

**Write the package again with this `ckeri`, for every registry you sign for, or the new checks are not there.** For a burn, write the burn package again too.

To see which package you have, list its rules. One written by release 0.15.0 has these:

```console
$ ls step-package/rules
fee-and-collateral-warnings.shacl.ttl
no-foreign-script-carried.shacl.ttl
nothing-but-payments.shacl.ttl
nothing-outside-the-outputs.shacl.ttl
```

A package without `nothing-outside-the-outputs.shacl.ttl` is an older one. The name and the version on the first line of `cwt bundle check` (`rule set: ckeri-signer-rules 1 sha256:…`) are the same for both; the identity after them is not. If somebody gave you the identity you pin, a package written again has another one: get the new identity from them.

#### In a later release

*(from the next release)*

A package written by `ckeri` 0.15.0 or earlier has fewer rules than one written by a later release. Write the package again with that release, for every registry you sign for, and the burn package too. A package written by it has these:

```console
$ ls step-package/rules
a-booking-refunds-the-signer.shacl.ttl
fee-and-collateral-warnings.shacl.ttl
no-foreign-script-carried.shacl.ttl
nothing-but-payments.shacl.ttl
nothing-outside-the-outputs.shacl.ttl
only-registry-tokens-at-the-registry.shacl.ttl
only-the-deployments-scripts.shacl.ttl
```

A package without `a-booking-refunds-the-signer.shacl.ttl` was written by 0.15.0 or earlier.

## What counts as a payment

Two steps are recognised as paying a payee: the return of a registration (the action `ReturnRegistration` on an input at the application script) and the conviction of a checkpoint (the action `Convict` on an input at the checkpoint script). Such a step writes an output at that payee's address. Every other output at a credential that is neither the payer's nor the deployment's is reported: the rule recognises no other step as paying a payee. The payment rule lets such an output through when it is exactly what the signer's statements call a payment of the input the step repays (`CardanoKeri.Signer.paymentNaming`, `paidToAddressNaming`): the output holds lovelace only, carries the inline repayment datum naming that input, and, for the payment to a convictor, is paid to the key the conviction names. In release 0.15.0 it must also sit at an address with no staking part. A later release wants instead exactly the address it is owed to, staking part included. *(from the next release)* The datum is the one the validators check and the builders write: `Constr 3 [Constr 0 [transaction id, output index]]`, nothing more. The rule reads it from the transaction's graph.

The input repaid is read from the typed redeemers of the graph: it is the spent input whose spend redeemer is the repaying action of the script the input is at (constructor 1 of the spend action: a return on an input at the application script, a conviction on an input at the checkpoint script). A constructor number does not name the action alone, so a redeemer of constructor 1 on an input at another script is not the action. The script is read from the address of the spent output, which the graph holds when the transaction comes with the transactions that produced its inputs (a bundle of version 2 carries them); without them no return or conviction is recognised: a repayment output at a third party's address is reported, and one at the payer's own address or at a credential of the deployment is not. A reference input, a collateral input, an input the transaction does not spend, or a spent input with another action is not repaid. The action of a conviction is `Convict`: constructor 1 with exactly two fields, the key (bytes) and the index of the payout (an integer); any other shape does not repay the checkpoint input. The address owed to a convictor is the key the conviction's action names, on the output the action gives the index of, and it is judged before any exemption: that output is reported unless it is at a payment key credential of those bytes, so the payer's own address, a script of the deployment and a script credential of the same 28 bytes as the key do not discharge it. That output must also be exactly the repayment: the repayment datum naming the checkpoint input this conviction spends (no other field, and not the input of another step the transaction repays), no token, no stake credential or pointer, whoever is paid there; the payer's exemption never applies to it, so a convictor who is the payer is held to the same. An index that names no output is reported (the payment is owed and missing). The rule reads no string length: a key of another length than 28 bytes has the shape and is the credential of no output, so the payment owed to it is reported.

The address owed for a return is the refund address in the datum of the request it spends. A bundle of version 2 carries the transaction that produced each input, and the graph gives the datum of that spent output, so the rule reads the refund address from it: the repayment of a return is reported unless it is at the key or the script that address names, and an output that repays a request whose datum cannot be read is reported too; when no output carries the datum naming that request, nothing is reported for it. The one address besides it that may carry the datum is the payer's own: the change of the payer may carry the datum of the refund and is not counted as the refund. With the transactions that produced the inputs, the refund itself is required: a return whose refund address is not the payer's is reported unless an output at that address carries exactly the repayment datum naming that request, with no token. Release 0.15.0 also wants no staking part on that output. A later release wants the whole refund address instead. *(from the next release)* The payer's change that carries the datum counts for nothing toward it, so a return whose only refund goes to the payer's own address is reported. Without those transactions the refund is not required and that return passes. Two returns to one refund address are judged one request at a time: an output that names only the first leaves the second reported. In release 0.15.0 this check asks nothing of a return when its refund address has the payer's payment key. A later release asks nothing only when it is the payer's whole address, or the payer's key without a staking part. *(from the next release)* The money stays with the signer. The application still asks for the whole refund there, and the chain refuses the transaction without it: a transaction that passes this rule is not for that reason one the chain accepts.

*(from the next release)* **A refund address is read whole.** It has a payment part (a key or a script) and it may have a staking part, which says who takes the staking rewards. The rule compares both, as the validators do. A refund owed to an address with a staking key or a staking script passes only at that address: the same key alone, or with another staking part, is refused. The payer's key with somebody else's staking part counts as somebody else's address: the refund is required there, and exactly what is owed. A refund address with a pointer in place of the staking part cannot be read, and the return is refused. The datum of a request does not name a network, so the rule cannot compare it, and neither do the validators.

A package written by `ckeri` 0.15.0 or earlier refuses every refund to an address with a staking part. It refuses an honest return there; it lets no payment through. To sign such a return, write the package again with a later release. *(from the next release)*

The amount of that refund is checked too. It is exactly the request's lovelace less the registry's minimum tip (`minimum_tip` of the registry's configuration record): the outputs at the refund address that carry exactly the repayment datum naming the request are added up, and a total above or below is reported. The validators require at least that amount; the signer's statement, and so this rule, requires exactly it. A return reads the configuration record by a reference input, and the graph of a version 2 bundle gives that output (cardano-ledger-rdf 0.7.2.0). The record taken is the registry's own: the output at the application script with no stake part that holds one token, the registry's configuration token, and nothing else but lovelace; the overlay names that token. The tip is never guessed. A return that owes another than the payer is reported, as one whose amount cannot be checked, when the overlay does not name the configuration token, when the request names another registry than the overlay's, and when no resolved reference input is that record. A return whose refund address is the payer's own, above, passes even then.

The address owed for the checkpoint refund of a conviction is `refund_to`, the address the checkpoint committed, which the rule reads from the datum of the spent checkpoint. An output other than the convictor's that carries the repayment datum naming the checkpoint input is reported unless its address has exactly those bytes. The payer's own outputs are not judged here, so a refund moved to the payer is reported as missing. For a claimed checkpoint the claimant is allowed too, and its outputs naming the checkpoint must add up to exactly the claim's stake, unless the claimant is the committed address or the payer: their outputs are not added up against the stake. A refund is required when the graph shows that something is owed: the lovelace of the checkpoint input, less what the convicted checkpoint's output keeps, less the convictor's payment, less the claim's stake. An output that repays a checkpoint whose datum the rule cannot read is reported; when no output other than the convictor's carries the datum naming the checkpoint, nothing is reported about its refund.

What the rule does not check, for a conviction:

- the amount of the checkpoint refund: the validators require at least what is due;
- whether a claimant is paid at all, and the stake of a claimant who is the committed address or the payer;
- whether the convictor's payment, which the validators require exactly, and the amount the convicted checkpoint's output keeps are the ones owed. The presence of the refund takes both as they are, so a convictor paid too much hides a missing refund: with 50 ada owed to the convictor and 6 ada of refund, a transaction that pays the convictor 56 ada and no refund is not reported. The validators refuse it.

An output at any other address is reported, each kind with its own message:

| the output | the rule says |
|---|---|
| carries no datum | it repays no input, as it carries no datum |
| carries a datum hash only, another constructor, or the repayment datum with another number of fields | it carries a datum that is not the repayment datum |
| carries the repayment datum naming an input the transaction does not spend, or one it spends and the step does not repay | it pays a repayment datum that names an input the step does not repay |
| carries the repayment datum of the input a conviction repays, at the output the conviction's action names, at another key than the one it names | it pays a repayment to an address the step does not owe it |
| is the output a conviction's action names, and is not exactly the repayment naming the input that conviction spends (another field, another input) | the payment to the convictor is not the repayment its conviction owes |
| is named by a conviction's action as an index that no output has | the payment to the convictor is missing |
| carries the repayment datum of a return at an address other than the refund address of the request | an output pays a return to an address the request does not name |
| carries the repayment datum of a return whose request datum the graph does not give, or whose refund address has a pointer or a malformed staking part | an output repays a request whose refund address cannot be read |
| is a return (spent request resolved) whose refund address is not the payer's, and no output at that address carries exactly the repayment datum naming the request (the only refund is at the payer; the datum is another; or it carries a token or, in release 0.15.0, a staking part; a later release also reports the same key with another staking part *(from the next release)*) | a return is not paid at the refund address its request names (the report is for the transaction, as the missing payment has no output) |
| carries a token, or is at an address with a pointer or a staking part (a later release passes a staking part that belongs to the whole address a return or a conviction's refund is owed to *(from the next release)*) | a payment carries a token or a stake reference |
| is at the payer's key with another staking part than the payer's own (a later release passes it when it is exactly what the step owes at that address *(from the next release)*) | an output at the payer's payment key is at an address other than the payer's own address |
| are the outputs of a return at its refund address and they add up to more or less than the request's lovelace less the minimum tip | a return does not pay its refund address exactly what it owes |
| are those of a return whose configuration record cannot be taken (the three cases above) | the amount of a return's refund cannot be checked, with the case |
| pays a checkpoint refund to another address than the committed one | the checkpoint refund of a conviction is not at the refund address the checkpoint committed |
| is owed as a checkpoint refund and missing | the checkpoint refund of a conviction is missing (the report is for the transaction) |
| names the claimed checkpoint at the claimant's address (a claimant who is neither the committed address nor the payer), in another total than the claim's stake | the outputs naming the checkpoint at the claimant's address do not pay the claim's stake |
| repays a checkpoint whose datum the graph does not give as a checkpoint record | an output repays a checkpoint whose refund address cannot be read |

The two returns to the refund address pass as the builders make them: the refund is one output with the repayment datum naming the spent request, of exactly the amount the configuration record's tip leaves. Three steps do not yet pass as built, each for a reason outside this rule:

- the conviction is reported for its commitment deposit refund to the committer, a bare output at a key that is not the payer, because a conviction with two signers is outside the rule (the checkpoint repayments of the same transaction pass);
- the sweep is reported for the change of the end-to-end harness funding wallet, at a key that is not the recipient, who signs and is the payer of the sweep; the body is kept as captured and awaits a capture of a sweep the recipient pays for. It was also captured without its producers, the transactions that made what it spends, the collateral among them, so the rule on what lies outside the outputs refuses its collateral return. `ckeri` builds no sweep.
- the opening of a commitment is reported for the output at the commitment script, where the rule lets nothing go. The model accepts an opening the signer pays for only when the commitment names the signer's own key (`accepted_opening_names_its_payer`). No rule reads that key: both packages refuse every opening, whatever key it names, so no opening they accept breaks the statement.

The transactions of the first two are in `rules/fixtures/signer`, each with a file that names the outputs it is reported for. The returns and the checkpoint refund, and a control for most rows above, are examples of the rule set package (`ckeri registry rules-package`): a return to another address, an output with no datum, another datum, a datum naming an input the transaction does not spend or does not repay, a token, a stake credential, a return whose only refund is at the payer's own address, two returns to one refund address of which only the first is paid, a refund short by one lovelace, a return that reads only another registry's record (with the refund that record's tip would leave, and with the right refund), a checkpoint refund at another address and a missing one, and for a conviction an extra field, a token, an index past the outputs and a key of another length. The satisfying examples beside them are the return with the payer's change carrying the datum next to the refund, the return of a request whose refund address is the payer's own, the return of two requests to one refund address, each paid by an output naming it, the return that reads this registry's record beside another registry's, and the conviction that refunds the checkpoint at the committed address. These cases are checked only by the repository (`scripts/check-signer-rules.sh`), not as package examples: a return whose request datum the graph does not give or is not a registration, a request whose refund address is at a script or has a stake part, the payer's change carrying the datum of the refund at a stranger's key, the payer's address with a pointer stake reference, and the same returns with no input resolved.

*(from the next release)* A later release differs from that paragraph in four places. An opening of a commitment is in `rules/fixtures/commitment-for-another`. The package has an example with a staking part that is not owed where release 0.15.0 has one with a stake credential. A request whose refund address has a stake part is no longer among the cases only the repository checks. And `scripts/check-refund-address-rule.sh` checks how the rule reads a staking part, over returns and convictions with every combination of a key or a script and a staking key, a staking script, none or a pointer.

## What a step gives the treasury

The fold of a registration gives the treasury the registry's registration cost, and the fold of a termination gives it what the request holds above the minimum tip. No other step owes anything. The validators ask for at least that amount, so a transaction whose builder raised the donation settles, and the difference comes out of your funds. The payment rule asks for exactly it (`CardanoKeri.Signer.DonationIs`).

| you are asked to sign | the donation it may carry |
|---|---|
| a fold of registrations | `registration_cost` for each request folded |
| a fold of terminations | for each request, its lovelace less `minimum_tip` |
| a fold of both | the sum of the two |
| any other step: a booking, a return, a top-up, an advance of a checkpoint with no open claim, a conviction, a freeze, a claim, an attestation, a registry deploy | none |

Both parameters are read from the registry's configuration record, which the fold reads by a reference input, found by the configuration token the overlay names.

| the transaction | the rule says |
|---|---|
| donates another amount than its folds owe, or nothing | the treasury donation is not what the step owes, with the lovelace found and owed |
| donates, and folds nothing | the treasury donation is not what the step owes: the lovelace found, and that the step owes nothing |
| donates and folds, and the overlay does not name the configuration token, or the record is not among the resolved reference inputs | what the step owes the treasury cannot be checked, with the lovelace found and the case, and no amount owed |
| donates and folds, and a folded request is not one of the overlay's registry, or a request whose lovelace is not given is terminated | the same |
| donates, and spends with an action an output that the bundle does not give | the same |

A configuration record is read whole, and a request field by field: one with a field more, or a field less, is not read. Inside a request's addresses and initial datum, from which no amount comes, the rule reads nothing. Each fold is priced at the record of its own registry, so when one request of a transaction is of another registry than your overlay's, no amount owed is said for any of it.

A transaction that donates nothing is not reported for what the rule cannot read. Without the spent outputs, or without the configuration record, nothing is said about a missing donation: it takes nothing from you beyond what the step shows, and the chain refuses a fold that does not pay what it owes.

One donation is not judged: a suspension's refutation, which spends a claimed checkpoint with an advance, or with the refutation of an earlier event (an action only the validators of releases 0.10.0 to 0.15.0 have; contracts that carry [#997](https://github.com/lambdasistemi/cardano-keri/issues/997) do not). It donates an amount that is compiled into the validator and written in no datum. The validator asks for exactly that amount, so a raised one does not settle; the rule says nothing about the donation of such a transaction. The rule recognises it by the action and its fields and by the claimed record and its fields. It does not read the elements of the signature list, the key lists or the witness list, nor inside a threshold: a spend malformed only there is not reported. That costs you nothing, because such a spend cannot settle: the validator decodes the redeemer and the claimed record whole before it looks at the donation. Any other checkpoint spend is judged as a step that owes nothing.

## Checks that wait for the graph

The shipped rules read only some of the fields inside `ckeri`'s datums and redeemers, those "What counts as a payment" names. What they leave unchecked:

| transaction | what you cannot yet check with a rule |
|---|---|
| registry deploy | the registration cost, minimum tip, processing time and booking width; the checkpoint credential and fault bound |
| register | the deposit you chose, the identifier, the registry and the refund address. A later release checks the refund address: it must be yours ("The rule on the refund address of a booking") *(from the next release)* |
| fold, return | that the registry named is the one you meant. Two cases are checked: the payment rule reports a return that owes a refund to someone else than you, and a fold that donates, when the request names another registry than your overlay's |
| advance | which output gets the premium, and whether the freeze bond is funded |
| the amount of a payment | the payment rule reads which input an output repays and, for a return, the refund address and the amount of the refund, for a conviction the convictor's key and the refund address of the checkpoint. Of a conviction's amounts it checks only a claim's stake paid to a claimant: it does not check the amount of the checkpoint refund, that the convictor's payment or what a convicted checkpoint keeps is the one owed (it reads both only to tell whether a refund is owed), or that a claimant is paid at all (see "What counts as a payment"). A conviction with two signers is outside the rule |
| a transaction that spends a claimed or suspended checkpoint, or opens a claim (a claim and a settlement, which `ckeri registry claim` and `ckeri registry settle` build *(from the next release)*, a refutation, which `ckeri registry advance` builds, a lift, which `ckeri registry lift` builds *(from the next release)*, a conviction of a claimed checkpoint) | the signer's statements refuse it whatever its outputs are, as before issue 757; the wallet command does not run them, and no rule of a package refuses every such spend, so the refusal binds a person who checks before signing, and it is a follow-up of issue 754 ([issue 766](https://github.com/lambdasistemi/cardano-keri/issues/766)) |
| the stake reference of an output at a registry script | that output is judged by its payment credential, and the payment rule reads neither a stake credential nor a stake pointer of it |
| the network of an output at a registry script | that output is judged by its payment credential, and the shipped rule does not compare its network, so an output at a script of the registry on the other network passes the payment rule |
| an output at a registry script | that its amount, its index, its datum and which of the registry's tokens it holds are the ones the step writes. Release 0.15.0 ships no rule that checks any of them. A later release checks that it holds a token of the registry and no other, and of the amounts only that the registry's state keeps its ada in a fold *(from the next release)* |
| every transaction | that what it mints under a policy of the registry is what the step mints and, in release 0.15.0, that the policies it mints, the scripts it runs and the script credentials it spends are the deployment's: no rule of that release asks any of them. A later release's rule on the scripts that run checks whose policy it is, not the token or the amount *(from the next release)*. Of the inputs' amounts the payment rule reads only those of a spent request and a spent checkpoint |
| a burn | that nothing is minted beside it under a policy of the registry |
| every transaction | a fee above 10 ADA and more than 15 ADA of collateral at risk are warned of, not refused; below those amounts nothing is said |

A pass says nothing about what a row leaves unchecked.

## Checks left to whoever assembles the transaction

The model says nothing about the following, so no rule can claim to enforce it. (It does say who a collateral return belongs to, and the rule on what lies outside the outputs enforces that. How much collateral is put at risk is only warned of.) They are choices of the program that builds the transaction, and you trust that program for them:

| what | why it matters to you |
|---|---|
| where a reference script is published | the output holds lovelace of the signer |
| where the tokens of a preparatory mint go | the output holds lovelace of the signer |
| where the tip of a returned request goes | whoever builds the return may keep it |

## Where each statement is checked

| statement of this page | the check that establishes it |
|---|---|
| the overlay names the scripts of the registry the chain resolves for the state token, and the chosen attestation | `RegistryOverlayCommandSpec`, and on a devnet the shard `e2e-registry-attestation` for a registry `ckeri registry deploy` created |
| the refusals, with nothing written | `RegistryOverlayCommandSpec` and `RegistryOverlayLineSpec` |
| the rule passes a burn of the chosen attestation and refuses a burn of another one | the check `attestation-burn-rule` on example graphs, and `e2e-registry-attestation` on a burn signed and submitted on a devnet |
| the rule refuses a burn of two attestations, a quantity of two and a mint of the chosen one | the check `attestation-burn-rule` |
| the payer is read from `--payer` and written as `signer.payer` and as its whole address; a script address, an address with a stake credential and an address of the main network are refused | `RegistryOverlayLineSpec` and `RegistryOverlayCommandSpec` |
| the rule set package names no payer (no `signer.payer` entity, none labelled with an address), `rules-package` takes no payer, two runs over one registry write the same bytes on every test network, the examples' overlay adds only and declares the one key every example pays | `RulesPackageSpec` and `RegistryRulesPackageLineSpec`, and the check `rules-package`, which refuses a payer planted in a package's overlay |
| the burn package carries the chosen attestation and is per attestation burned; the other-steps package is one per registry | `RulesPackageSpec`, the examples of each, and the committed packages `rules-packages/burn-step` and `rules-packages/other-steps`, which are the writer's output byte for byte |
| the payment rule and the rule on carried scripts report each altered transaction and report an overlay that lacks one of their inputs; both rules pass the transactions as built, except that the payment rule reports the conviction for its commitment deposit refund and the sweep for the change of the harness wallet, exactly the outputs a file beside each lists, and the two returns to the refund address pass; the payment rule reports a return whose only refund is at the payer's address, a second return left unpaid beside a first that is paid, a payee output with no datum, with a datum hash only, with another constructor, with an extra field, naming an input the transaction does not spend (a transaction id it does not spend, an index it does not spend, a reference input, a spent input the step does not repay), the payment to a convictor made to another key than the one the conviction names, carrying a token, or at a stake credential or a pointer, each by the message of its own kind; with no input resolved it reports the refund as built as an output of no repaid input and passes the return whose only refund is at the payer's address; a refund short or over, an unresolved or foreign configuration record, a checkpoint refund at another address or missing, and a claimant's stake in another total are each reported by their own message | the check `signer-rules` on the transactions of `rules/fixtures/signer`, with controls that remove each input of the overlay in turn, and one that removes a file of a fixture |
| the change at the payer's key is refused on the other network, with a stake credential, and with a pointer stake reference the payer does not have, and passes at the payer's own base address and own pointer address | the check `signer-rules`, on the first fixture with its change address text replaced |
| the rule on the scripts that run passes the transactions of `rules/fixtures/signer-with-producers`, and reports a mint or a burn under a foreign policy, an output spent at a foreign script, and what the graph does not give; it reports a booking that a local network accepted, which burns the payer's own tokens under a script it takes by reference and which the rule on carried scripts passes *(from the next release)* | the check `signer-rules`, which also takes each name out of the overlay and each part out of the rule, and `RulesPackageSpec` on the examples of the packages |
| the rule on the registry's tokens passes the transactions of `rules/fixtures/signer-with-producers`, and reports, at each of the four scripts, an output with ada alone and one with another token; it reports a booking that a local network accepted, with a second output at the application, which the payment rule passes, and a fold that a local network accepted, which leaves more ada in the registry's state *(from the next release)* | the check `signer-rules`, which also takes names out of the overlay and each part out of the rule, and `RulesPackageSpec` on the examples of the packages |
| the rule on the refund address of a booking passes a booking a local network accepted that refunds the signer, and reports the same booking with another key, a script, another staking part or none in the refund address, in the first or the second of two requests, and what the graph does not give; it reports a booking a local network accepted that refunds another key. Each message about another address is compared whole *(from the next release)* | the check `signer-rules` (`scripts/check-booking-refund-rule.sh`), which also takes each part out of the rule, one at a time, and requires another judgment; `RulesPackageSpec` on the examples of the packages |
| both packages, each with all its rules, refuse the opening of a commitment: one a local network accepted that names another key than the signer's, and the same opening naming the signer's own key, at an address with a staking key, and with a datum that is not given; the report comes from the payment rule and is for the commitment alone | the check `signer-rules` |
| the overlay names the commitment script both observers are applied to *(from the next release)* | `RegistryOverlayCommandSpec` |
| the rule on what lies outside the outputs passes the transactions of `rules/fixtures/signer-with-producers`, which carry the outputs they spend (the deployment of a registry, the registration, its fold and its return, the advance, freeze, deposit, top-up and conviction of a checkpoint, the booking and the fold of a termination, the mint and the burn of an attestation), refuses each of them that has a collateral return once what its collateral spends is taken away, and reports a certificate, a proposal, a vote, a withdrawal the step does not need and a collateral return at another address | the check `signer-rules`, which also runs the rule with each of its parts removed, and `RulesPackageSpec` on the examples of the packages |
| a fee and a collateral at the two amounts are not warned of, one lovelace more is, the finding is a warning, and no transaction of those that `ckeri` built is warned of | the check `signer-rules`, and `RulesPackageSpec` on the examples of the packages |
| the overlay names the two observers of the deployment | `RegistryOverlayCommandSpec`, and on a devnet the shard `e2e-registry-attestation` |
| the script of this page | no check of this repository runs it |

The transactions of `rules/fixtures/signer` do not carry the output their collateral spends: they were captured before a rule read it. So the rule on what lies outside the outputs refuses those that have a collateral return, and the check wants exactly that.

These checks run the rule on particular transactions. They do not prove that it judges every transaction as the model's burn step does.

Most of the transactions of `rules/fixtures/signer` come from the end-to-end harness: its registries are assembled by the harness from the same applied scripts, not deployed by `ckeri registry deploy`, and the two overlays beside them are written by hand, apart from the two returns (`request-return` and `registration-return`), whose bodies, overlay and local overlay are written by the library's own builders over a registry the mock chain deployed (`SignerFixtureBodiesSpec`). The conviction was captured from the harness and then completed by script with the typed redeemers and the resolved input of the checkpoint it spends, in the shape the library writes them. The overlay of the registry (`NAME.overlay.ttl`) in the layout of the command's renderer (`renderOverlay`) with the hashes the harness holds for that registry and no payer, as a rule set package carries it, and the signer's own (`NAME.local-overlay.ttl`) in the layout `cwt local-overlay` writes, with the payment key the harness pays from and the address text of the change output of the transaction as built. The check joins the second to the first, as `cwt sign --local-overlay` does. The layout the renderer writes is checked apart, in `RegistryOverlayCommandSpec`; the fixture files are not generated by it. They show that the rules judge those transactions as built and altered; they do not show the command resolving a registry the chain holds, which `RegistryOverlayCommandSpec` checks apart.
