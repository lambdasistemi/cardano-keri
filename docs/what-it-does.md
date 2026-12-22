# What cardano-keri 0.7.0 does

This page is for anyone who wants to know what the 0.7.0 release can do today, before reading how it works. A KERI controller, or someone who books on the controller's behalf, puts a KERI identifier into a registry on Cardano, keeps its checkpoint current as the keys rotate, and lets a relying party read the current keys. Everything on this page runs on a local test chain. The registration of events over 1,024 bytes has also run on preprod, on the scripts of the previous registry design. This code is not for mainnet.

```mermaid
flowchart TD
    D[Creator deploys a registry] --> B[Controller or benefactor books the inception]
    B -->|a folder folds it before the deadline| C[Checkpoint holds the current keys]
    B -->|never folded: returned later| R[Refund address paid]
    C -->|controller or relayer advances a witnessed rotation| C
    C -->|relying party reads it| K[Current keys of the identifier]
```

## What the commands do

`ckeri` 0.7.0 has two read commands and five registry commands. The registry commands print `ckeri: not for mainnet` on standard error, also when they succeed. Each write can sign in the run with a vault of the wallet library, or stage a bundle that is signed elsewhere with `ckeri wallet sign` and sent with `ckeri wallet submit`.

| Command | Who runs it | What it does |
|---|---|---|
| `ckeri registry deploy` | the registry's creator | Publishes the scripts and creates a registry. The receipt names the registry by its state token. |
| `ckeri registry register` | the controller, or a benefactor who books for the controller | Proves the signed inception and books a request that carries the deposit, the bonds and the initial checkpoint. |
| `ckeri registry fold` | any folder, with its own wallet | Finds the booked requests on the chain and folds the largest batch that fits. A request for an identifier the registry already holds is refused. |
| `ckeri registry return` | anyone, after the request's deadline | Returns a request that was never folded to its refund address. The returner keeps the tip. |
| `ckeri registry advance` | the controller, or anyone relaying the controller's rotation | Moves the checkpoint to the next witnessed rotation of the identifier. |
| `ckeri checkpoint` | a relying party | Reads one identifier's checkpoint in the registry named by its state token, and with `--qualified-export` checks the whole signed history up to it. |
| `ckeri status` | a relying party | Reports an identifier's checkpoint in the registry. |

The worked commands are in [Register, read and rotate one identity](user/registry-journey.md).

## Create a registry

A registry is created by one genesis transaction. It spends a seed output and mints three tokens: the registry's state token, a locator that records the seed and the application, and the application's configuration token, which holds the registry's request parameters. The state token's name is the hash of the seed and the application, so a registry's name commits to the application it serves. The state script is the one parameterless script of the pinned Singular release, and it is the same for every registry. The configuration token can be minted only once for a registry, so a registry is created once.

```mermaid
flowchart LR
    Seed[Seed output] -->|spent by genesis| Genesis[Genesis transaction]
    Genesis -->|state token, empty root| State[State output at the state script]
    Genesis -->|locator: seed and application| Locator[Locator output, never spent]
    Genesis -->|configuration token, minted once| Config[Configuration record]
```

A reader finds the registry by asset: it reads the locator, refuses one that names another application, reads the configuration record created in the same transaction, and then the state. The creator chooses the registry's terms once: the registration cost, the minimum tip, the processing time, the booking width, the minimum ADA of a checkpoint and the fault bound of the witnesses (`--max-equivocators`, used by joint witness confirmation below). The deposit of 50 ADA, the freeze bond of 5 ADA and the premium of 2 ADA are the release's amounts. The script hashes and sizes are on [The identities of this generation](architecture/registry-identities.md).

A registry created before 0.7.0 uses a state script applied to its application, and 0.7.0 does not read it. Such a registry, including the one of the 9 December 2026 demonstration, is read with the demonstration's tagged shell, `github:lambdasistemi/cardano-keri/demo-2026-12-09?dir=offchain#demo`.

## Register an identifier

The booking carries the burden of proof: everything the application validates about a request is validated when the request is booked, whoever books it. The fold reads no KERI evidence and holds nothing of KERI.

```mermaid
sequenceDiagram
    participant B as Controller or benefactor
    participant P as Hash proof policy
    participant A as Application
    participant F as Folder
    participant R as Registry
    B->>P: Premint: prove the inception's own digest
    B->>A: Book: inception, signatures, receipts, deposit, refund address
    A-->>B: Booking refused when the evidence or the amounts fail
    F->>R: Fold before the deadline: insert the identifier, deliver the checkpoint
    R-->>F: Fold refused for an identifier the registry already holds
    B->>A: Return after the deadline when the request was never folded
```

- **The inception is proved.** A premint transaction computes the inception's BLAKE3 digest on chain and mints a proof token that the booking burns. The booking verifies the controller signatures against the event's signing threshold and the witness receipts against the event's witness threshold. An inception must have at least one witness and a witness threshold between one and the number of witnesses.
- **Anyone may book.** A booking checks KERI signatures and no wallet signature, so a benefactor can register an identifier it does not control, from the signed log and receipts the identifier's witnesses publish. The benefactor gains no control: only a rotation signed by the controller's keys advances the checkpoint.
- **One checkpoint per identifier.** An identifier may be booked more than once, but the registry folds it once. A second request for a registered identifier cannot be folded, and is returned to its refund address after its deadline.
- **The deposit has no exit.** The booking pays the deposit, the freeze bond and an initial pool of at least one premium, and names a refund address that is fixed for the life of the checkpoint. Once a request is folded there is no owner exit: a checkpoint stays alive until it is convicted.
- **Configuration traits are bound as signed.** An inception that declares configuration traits, such as `EO` (establishment events only) or `DND` (do not delegate), is accepted. The registry binds the trait list as it is in the signed event and does not interpret it: a trait that restricts later events is not enforced by the registry, and a reader that relies on it reads it from the event bytes.

### Events over 1,024 bytes

The on-chain BLAKE3 hashes one 1,024-byte chunk per computation, and real identifiers cross that size: a group inception with twelve witnesses is 1,050 bytes and the GLEIF Root inception is 1,181 bytes. 0.7.0 registers inceptions and rotations up to 2,048 bytes. Every layer refuses an event above that bound.

```mermaid
sequenceDiagram
    participant B as Booker
    participant C as Chunk certificate policy
    participant P as Hash proof policy
    participant A as Application
    B->>C: One transaction per chunk: compute the chunk value, mint its certificate
    B->>P: Premint: cut the event into chunks, check each value against its certificate, combine them into the digest
    B->>A: Book, burning the proof token
```

A certificate is a token named by the hash of the chunk's index, its bytes and its value. It states a computation and authorises nothing, so anyone may mint one. The premint holds the whole event and cuts it itself, which fixes each chunk's bytes, index and order. The measured costs and the preprod transactions, including the GLEIF Root's registration, are on [Costs of events over 1,024 bytes](architecture/chunk-certificate-costs.md).

## Rotate: joint witness confirmation

A checkpoint advances only with a rotation signed by the keys the previous event committed to. The rotation must also be confirmed by enough witnesses of the roster it leaves: for N distinct witnesses in the previous roster and the fault bound F the registry's creator chose, at least floor((N + F) / 2) + 1 of them must have receipted the rotation, besides the receipt threshold of the new roster. Two rotations that each pass this rule share an honest witness as long as at most F former witnesses ever sign both, so a leaked old key cannot fork the identifier's history on chain. The rule applies when the roster stays the same, changes its threshold or is replaced completely.

The same rule qualifies a history: `ckeri checkpoint --qualified-export` checks every rotation from the inception to the checkpoint. A registry created before this rule (before 0.5.0) does not enforce it, and its recorded checkpoints convey nothing in a new registry. See [Joint witness confirmation](design/joint-witness-confirmation.md).

Whoever submits the advance may be paid the premium from the checkpoint's pool, when the pool covers it. A rotation the pool cannot pay is still a valid rotation.

## The life of a checkpoint

```mermaid
stateDiagram-v2
    [*] --> Requested: booking
    Requested --> Returned: return after the deadline
    Requested --> Live: fold before the deadline
    Live --> Live: advance, top-up
    Live --> Frozen: freeze, pool short
    Frozen --> Live: deposit rotation
    Live --> Pending: conviction
    Frozen --> Pending: conviction
    Pending --> Terminated: termination
    Returned --> [*]
    Terminated --> [*]
```

`ckeri` 0.7.0 builds the booking, the return, the fold and the advance. The checkpoint validator of 0.7.0 also judges these transactions, which run on a local test chain and which no command builds yet:

- **Freeze.** When the pool is below one premium, anyone holding the controller's later witnessed rotation may freeze the checkpoint and take the freeze bond. The keys stay as they were. A rotation that deposits the bond again unfreezes it.
- **Top-up.** Anyone may add at least one premium to the pool, once between two rotations, with no signature.
- **Conviction.** A convictor first opens a commitment naming the identifier, the deployment and the key state, then reveals it inside its window together with a rival rotation. The convictor's payee takes the deposit, and the freeze bond still held and the pool go to the refund address. The checkpoint becomes a pending termination that consumers refuse. In 0.7.0 the validator judges the rival against the spent checkpoint: the same identifier and position, the revealed keys, a quorum under the checkpoint's signing rule, receipts under its witness rule, and a different next commitment. The rule of the model, a rival valid under its own rules against the previous commitments, is in the on-chain library and tested against the model, and no validator calls it yet.
- **Termination.** Anyone books the termination of a convicted checkpoint, and any folder folds it: the registry marks the identifier terminal for good, and the treasury receives the request less the tip.

## How a payment arrives

This section describes the code after issue 757, which is in no release up to 0.12.0. Those releases pay without the datum described here, and their validators accepted a transaction in which one output paid two steps owed to the same address.

The builders, and `ckeri registry return`, pay every amount a step owes (the refund of a returned request, the premium, the freeze bond, the stake, the convictor's share, the hunter's share) as one output per step and payee, at the owed address as it was booked, a stake part included. The output holds only ada and a small inline datum that names the spent input it repays: the transaction id and the output index of the checkpoint or request. When a transaction pays one address for several steps, the address receives one output per step, never one merged output. The freeze bond and the stake that a settlement pays the claimant are one payment of one step, so they arrive as one output. The datum does not restrict who may spend the output: the key of the address spends it as before.

At a wallet's own key address, one with no stake part, such an output is that wallet's money: a later `ckeri registry` command may spend it, to pay what it owes and its fee and as collateral, without the wallet moving it first.

The validators check less than the builders build, and they check a payout and a refund differently:

- A payout to a named payee is one output at the position the transaction names, holding the datum naming the spent checkpoint and not the identifier's registry token. For the convictor's deposit that output holds exactly the deposit in ada and nothing else; for the advance premium and the freeze bond it holds at least the amount owed; at settlement it pays the claimant at least the freeze bond plus the stake.
- A refund (the conviction's refund and stake to the refund address or the claimant, the return of a request) is counted over every output at the owed address whose datum names the spent input: together they must reach the amount owed, so a return owing 17 may be paid 10 and 7. An output naming another input does not count, so one output cannot pay two steps. The validators do not check these outputs for tokens.

The reason is that one output used to be able to pay two steps. A transaction that convicted a checkpoint and returned a request to the same address owed that address 6,000,000 for the conviction and 61,000,000 for the return. Against the earlier validators, one output of 61,000,000 was accepted, because each validator only checked that the address received at least what its own step owed, and the 6,000,000 stayed with whoever built the transaction. Now each step counts only the outputs that name its own input, so the same transaction needs a payment naming each input, and the single output is refused.

Two convictions cannot share a transaction today, whatever they pay: the commitment policy burns exactly one marker per transaction, and two deployments of one blueprint share their observer credentials. A change to either reopens that case, and the rule above already covers it: it is proved in the model and tested in the validators.

The signer's statements read a payment only from an output with no token, no stake part and exactly that datum. For the return of a request owed to an address other than the payer's, they add up such outputs, which must equal what the return owes, so a return split across several of them is read. For a checkpoint spend, outputs at the payer's own address are the payer's change; every other payment of the step must match one such output and nothing may be left over, so a payout to another address split across two outputs is refused. The builders pay at the owed address as it was booked, a stake part included; that is why the statements refuse a payment owed to an address with a stake part, which the validators require in full ([issue 769](https://github.com/lambdasistemi/cardano-keri/issues/769)). The statements also refuse every transaction that spends a suspended checkpoint ([issue 766](https://github.com/lambdasistemi/cardano-keri/issues/766)). Both limits are follow-ups of issue 754. The wallet command does not run the signer's statements; given a rule set package (`--rules`) it applies the package's rules, which check part of what the statements say ([the signer's rules](user/signer-rules.md) list which). The package's payment rule refuses a payment owed to an address with a stake part too. No rule of a package refuses every spend of a suspended checkpoint, so that limit binds only a person who checks the transaction against the statements before signing.

## Limits

- This code is for test networks. It is not for mainnet.
- A registry created before 0.7.0 is not read by 0.7.0, and there is no migration: a new registry means new registrations.
- The conviction of 0.7.0 does not yet follow the model's rule for a rival rotation (above).
- The poison, the owner's own lock on a compromised epoch, is in the model only. No validator of 0.7.0 implements it.
- No command builds the freeze, the top-up, the conviction or the termination, and no hunter service watches identifiers.
- A checkpoint carries no evidence that it is current. After a controller rotates, its old keys stay current on Cardano until someone advances the checkpoint ([issue #725](https://github.com/lambdasistemi/cardano-keri/issues/725), a design in progress).
- A hunter that starts from the chain alone has no address for an identifier's key event log. A board of OOBIs on chain is a design in progress ([issue #722](https://github.com/lambdasistemi/cardano-keri/issues/722)).
- What becomes of a benefactor's funds when the controller forks its own history is an open question ([issue #672](https://github.com/lambdasistemi/cardano-keri/issues/672)).
- Credentials (ACDC, vLEI) are not verified on chain. That is the [roadmap](roadmap.md).
- A rival rotation in a spelling other than canonical JSON is not opened on chain.

## Where to go next

- Run it: [Register, read and rotate one identity](user/registry-journey.md).
- Accept a checkpoint: [Consumer checklist](user/consumer-checklist.md).
- Understand the trust boundary: [Trust model](design/trust-model.md).
- Read the scripts' identities: [The identities of this generation](architecture/registry-identities.md).
- What changed in this release: the [changelog](https://github.com/lambdasistemi/cardano-keri/blob/main/CHANGELOG.md).
