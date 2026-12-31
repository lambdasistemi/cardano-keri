# Costs of events over 1,024 bytes

An event over 1,024 bytes is hashed in chunks bound by certificates
([Events over 1,024 bytes](../what-it-does.md#events-over-1024-bytes)),
and every layer refuses an event above **2,048 bytes**. This page gives what each step costs against the limits in force:
16.5 M memory, 10 G steps and 16,384 bytes per transaction, on mainnet and, since epoch 333 (22 December 2026), on preprod, which allowed 17.5 M before.

```mermaid
sequenceDiagram
    participant B as Booker
    participant C as Chunk certificate policy
    participant P as Hash proof policy
    participant A as Application
    participant F as Folder
    B->>C: Chunk 0: compute its value, mint its certificate
    B->>C: Chunk 1: compute its value, mint its certificate
    B->>P: Premint: cut the event, check each value against its certificate, mint the proof token
    B->>A: Booking: verify signatures and receipts, burn the proof token
    F->>A: Fold: deliver the checkpoint
```

The rows below follow this order: a certificate per chunk, the premint that reads the certificates by reference, the booking and the fold. The preprod runs used the scripts of the registry design before 0.7.0; the chunk certificate and premint steps are the same in 0.7.0.

## Measured on the validators

Each row is one honest run of the real handler or function on a constant transaction. They are printed by the
Aiken tests whose names begin `measure_multi_chunk` and `measure_hash_proof`:

```bash
bash onchain/stage-dependencies.sh
cd onchain
aiken check --plain-numbers -m measure_multi_chunk
aiken check --plain-numbers -m measure_hash_proof
```

| Step | Memory | Steps | Share of the limits |
|---|---:|---:|---:|
| Certificate mint, full 1,024-byte chunk | 10,090,557 | 5,447,321,808 | 57.7% / 54.5% |
| Certificate mint, 26-byte last chunk of the group inception | 673,965 | 371,624,059 | 3.9% / 3.7% |
| Premint, 1,050-byte group inception, two certificates in reference inputs | 1,615,917 | 644,748,029 | 9.2% / 6.4% |
| Premint, 2,048-byte inception, two certificates in reference inputs | 1,602,915 | 643,185,807 | 9.2% / 6.4% |
| Premint of one chunk (393, 966, 1,024 bytes; unchanged path) | 5.23 M, 10.89 M, 10.88 M | 2.62 B, 5.67 B, 5.67 B | up to 62.2% / 56.7% |
| of the premint: one certificate name, a BLAKE2b-256 over 1,064 bytes | 14,180 | 6,511,495 | 0.1% |
| of the premint: the proof token name over the 2,048-byte event | 4,963 | 3,803,785 | 0.0% |
| of the premint: the root of two chunk values | 631,556 | 355,530,727 | 3.6% / 3.6% |
| Booking's event binding, signed 533-byte inception | 1,573,043 | 547,501,372 | 9.0% / 5.5% |
| Booking's event binding, a 2,048-byte event whose anchor is stretched to fill it | 23,014,127 | 6,079,405,626 | **131.5%** / 60.8% |
| Advance's event binding, signed rotation | 1,756,588 | 582,312,053 | 10.0% / 5.8% |
| Advance's event binding, a 2,048-byte event whose anchor is stretched to fill it | 23,126,922 | 6,095,962,361 | **132.1%** / 61.0% |

Program sizes: the registration proof policy is 10,051 bytes and the chunk-certificate policy 8,048; every signed publication of a
deployment is within 16,384 bytes.

## What the binding cost limits

The cost of the event binding at booking and at advance grows with the length of the **anchor**, which is read byte by byte, at about
14,150 memory per byte; the bytes before it (keys, witnesses, thresholds) are compared in one pass. Booking's binding of an honest
event stretched through its anchor:

| Size | 1,024 | 1,280 | 1,536 | 1,792 | 2,048 |
|---|---:|---:|---:|---:|---:|
| Memory | 8.52 M | 12.15 M | 15.77 M | 19.39 M | 23.01 M |

An event whose anchor is longer than about 1,030 bytes is therefore refused by cost at booking and advance, not by size, before the
rest of the transaction is counted. This is a measured limit of this implementation, not a rule of the model. The real events this
bound is for, the 1,050-byte group inception and the 1,181-byte GLEIF Root inception, have an empty anchor.

Not done: a cheaper anchor scanner, which would lift the limit. The whole transactions of the real group inception are measured in the connected journey below; a booking or an advance of an event stretched to
the bound through its anchor is not run whole.

## Whole transactions of the connected journey

The rows above are the validators alone. The whole transactions are measured on a local devnet by a journey that registers the
2-of-3 group of twelve witnesses (a 1,050-byte inception) with the installed `ckeri`: every transaction is staged, inspected and signed
offline, and the group's events are made from seeds the example holds (member signatures, witness receipts). The registration is four
transactions, then a fold and an advance after the group rotates. The command that prints them (the example is one of the
`registry register and fold` journeys):

```bash
cd offchain
nix run --no-write-lock-file .#e2e-registry-register-fold -- --match "#706 ckeri registry register of an event over 1,024 bytes"
```

Each line it prints starts `measure:`. The sizes are of the unsigned bodies (one signature adds about 100 bytes). The declared units
are those of the transaction; a transaction `ckeri` builds is declared at the units the node evaluated for it plus a tenth, less where the whole tenth would cross the limits, and the
evaluated units are the ones its report names (`…-evaluated-units`).

| Transaction | Bytes | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---:|---:|---:|---:|---:|
| Certificate, chunk 0 (1,024 bytes) | 9,540 | 11,107,688 | 5,995,472,898 | 10,097,898 | 5,450,429,907 |
| Certificate, chunk 1 (26 bytes) | 8,506 | 752,737 | 412,733,374 | 684,306 | 375,212,158 |
| Premint (two certificates by reference) | 11,781 | 1,753,301 | 702,888,965 | 1,593,910 | 638,989,968 |
| Booking | 4,101 | 10,499,183 | 4,751,867,496 | 9,544,710 | 4,319,879,540 |
| Fold | 1,795 | 2,235,717 | 1,067,146,158 | not reported | not reported |
| Advance, rotation of the group | 6,327 | 11,966,775 | 5,691,017,659 | not reported | not reported |

All are within 16,384 bytes, 16.5 M memory and 10 G steps. The fold and the advance are built by Singular's builders, which report the
units they declare and not the ones the node evaluated, so those cells are empty. The premint's 1,593,910 memory (1,593,448 in an earlier run: the cost moves by a few hundred with the transaction identifiers it reads) is the node's evaluation of the real transaction over the real group inception; the 1,615,917 of the validator
table is one Aiken run of the premint handler on a constant transaction. They are two measurements of the same step, 1.4% apart, not one number. The booking, at 9.5 M of 16.5 M
memory for an inception of 1,050 bytes with an empty anchor, is the transaction that grows with the anchor.

### Transactions per registration

| Event | Transactions |
|---|---:|
| At most 1,024 bytes | 2: the premint, then the booking |
| 1,025 to 2,048 bytes | 4: one certificate per chunk (two), the premint, then the booking |

Above 2,048 bytes every layer refuses before any transaction, with the length error. A certificate stays with the registering wallet
(the controller or a benefactor) after the premint reads it, 1,142,150 lovelace each on preprod ([measured below](#preprod)), recoverable by spending the output. A registration signed
with a key file, run again after a stop, uses the certificates an earlier run left at the paying address and mints only the missing
ones. A registration signed from a vault or by an external signer mints the certificates again each time, and pays for them again.

## Preprod

The same registrations were run on the public preprod network with the `ckeri` built from this branch. Every transaction below is on the
chain; the receipts of the runs are in the [preprod record](chunk-certificate-preprod-record.md). Where each column comes from:

- **Bytes** and **Fee**: the node's own record of the transaction, read from Koios (the fees equal the ones the receipts print).
- **Declared**: the execution units written into the transaction, summed over its scripts, read from the submitted transaction (the one whose id is in the first column).
- **Evaluated**: the units the node evaluated, as the command's receipt prints them; `ckeri` declared each transaction of these runs at its evaluated units plus a tenth. Singular's builders
  report the declared units only, so a deployment, a fold and an advance have none, and a publication of a script runs no script.

Limits in force when these ran: 17.5 M memory, 10 G steps, 16,384 bytes. Preprod allows 16.5 M memory since epoch 333.

### Registering a 1,050-byte group inception: four transactions

The 2-of-3 group with twelve witnesses (`EEvsJKeTNRPtxJWVVBTlPEtXhx5Q4Lw84a93Kub-A1P7`), registered, folded, rotated and advanced.

| Transaction | Id | Bytes | Fee (lovelace) | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---|---:|---:|---:|---:|---:|---:|
| Certificate, chunk 0 (1,024 bytes) | `c4875c3f6d4550183c5ddba51da946c7edeb049cdd6303642ce1e58b5eef0d11` | 9,641 | 1,652,773 | 11,107,688 | 5,995,472,898 | 10,097,898 | 5,450,429,907 |
| Certificate, chunk 1 (26 bytes) | `c5b118c1282f5d16878628200249bea83c61abe6db96043ebe9855c718413964` | 8,607 | 607,281 | 752,737 | 412,733,374 | 684,306 | 375,212,158 |
| Premint (two certificates by reference) | `769c159a8c702391e1392f9a0a111366f06041bd0a01dafc7e9e0281916f81ac` | 11,882 | 830,890 | 1,764,108 | 706,128,870 | 1,603,734 | 641,935,336 |
| Booking | `7eaeb3d9b608b1e345dac0fd6373dc6a49f205f27c9a4d7ec3de0e5cda7d2d73` | 4,133 | 1,883,824 | 10,488,191 | 4,691,208,349 | 9,534,717 | 4,264,734,861 |
| Fold | `1b4e57615048ceffa848942612ed8af5ce4b24069a91168f0e8e35853e75b1a8` | 1,904 | 737,959 | 2,253,039 | 1,076,779,437 | not reported | not reported |
| Advance, rotation of the group | `98ef0cfaa3fe7543d0fa87171c9f2c5bb8b6bd074845cabfbfc3c9929643b38b` | 6,422 | 2,131,352 | 11,888,288 | 5,666,627,066 | not reported | not reported |

The four transactions of the registration cost 4,974,768 lovelace in fees. Each certificate output is held at the registering wallet's address (1,142,150 lovelace each, by the receipts).

### Registering the 1,050-byte event that was refused before: four transactions

`EBT_97p1V4wph6vAWfZHW9Vny3UmSEVvR72EJjixs4Q5`, booked by a wallet other than the controller's (a benefactor) and folded by the controller's wallet.

| Transaction | Id | Bytes | Fee (lovelace) | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---|---:|---:|---:|---:|---:|---:|
| Certificate, chunk 0 (1,024 bytes) | `708fb7421fe0587c30fb9bf849558fda53928fbbc309db6662eab6e20ec3f14d` | 9,641 | 1,652,773 | 11,107,688 | 5,995,472,898 | 10,097,898 | 5,450,429,907 |
| Certificate, chunk 1 (26 bytes) | `42673a78aa494e3e05ca5d9980ae185ccf4d26d1515676a21ded67b2f7aa7c97` | 8,607 | 607,281 | 752,737 | 412,733,374 | 684,306 | 375,212,158 |
| Premint (two certificates by reference) | `6c09919275213b1da5c1e30096401acb84eec563d3c0cf3affab86aed1e1d7b5` | 11,882 | 833,288 | 1,795,117 | 714,560,725 | 1,631,924 | 649,600,659 |
| Booking (by a wallet other than the controller's) | `5744db6310098f465565f5f859915f95ee5fdb2a9d1f7dac45cfebfc764b21da` | 4,133 | 1,894,531 | 10,624,859 | 4,730,340,994 | 9,658,961 | 4,300,309,993 |
| Fold | `9268d9d46cdee7fccea9e7372b39a2329058f2621dcd850fd63d0f7582dd4991` | 1,978 | 746,394 | 2,324,763 | 1,091,217,619 | not reported | not reported |

The four transactions of the registration cost 4,987,873 lovelace in fees.

### Registering the GLEIF Root's 1,181-byte inception: four transactions

`EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2`, booked and folded by one wallet, on a registry deployed with the scripts that read the configuration list (`"c":["EO"]`) as signed.
Seven weighted keys, five witnesses with a threshold of four, and five receipts.

| Transaction | Id | Bytes | Fee (lovelace) | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---|---:|---:|---:|---:|---:|---:|
| Certificate, chunk 0 (1,024 bytes) | `9d32f5ad5577c0723f68178ae0f9f50c7f33ffa743558f36ce427b1ab8f58c9c` | 9,641 | 1,652,773 | 11,107,688 | 5,995,472,898 | 10,097,898 | 5,450,429,907 |
| Certificate, chunk 1 (157 bytes) | `d534581f1cc0531990349b99187abb878d1327872ee7b78e64d1070727f50a4d` | 8,744 | 746,641 | 2,133,395 | 1,157,089,626 | 1,939,450 | 1,051,899,660 |
| Premint (two certificates by reference) | `284a046df99bd42c979ff540b72fd6521c55aaf6bd1b2a33a4ac71bccce50c59` | 12,017 | 839,359 | 1,797,239 | 714,685,514 | 1,633,853 | 649,714,103 |
| Booking | `238c35b76886bd857d1c5316179a72864f29a054399521c37aaf72b2d776b7b1` | 4,030 | 2,345,266 | 16,536,921 | 6,300,196,154 | 15,033,563 | 5,727,451,048 |
| Fold | `a3ce7bd1cb6f2712251256b41937e9be20bd99c3757b78b6fc15fba5b70ce09d` | 2,076 | 755,171 | 2,246,165 | 1,216,051,007 | not reported | not reported |

The four transactions of the registration cost 5,584,039 lovelace in fees. The booking is the largest: 16.5 M of the 17.5 M memory a transaction could then declare (94.5%), because the event has seven weighted keys and five receipts to verify.
The checkpoint was read back from the chain: see the [preprod record](chunk-certificate-preprod-record.md#4-the-gleif-root-inception).

### Deploying the registry that holds the Root

Ten transactions, 6,418,199 lovelace in fees, with the scripts as they are after the configuration traits are read as signed.

| Transaction | Id | Bytes | Fee (lovelace) | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---|---:|---:|---:|---:|---:|---:|
| Publish the state template | `f2e77a13785571b30794cde59d3bc178392fe3f5ebf8e4da63b415b87de61d79` | 8,247 | 518,249 | none | none | no script runs | no script runs |
| Publish the booking attestation | `228bfb33c50314289c302b01882a059b4b0c33d6b8403042d0d0777ddcc7363f` | 16,372 | 875,749 | none | none | no script runs | no script runs |
| Publish the application | `f48d855700f487b4dcbc78d3703070d5f00043b625fd05a25fd51bb0649b6baa` | 11,877 | 677,969 | none | none | no script runs | no script runs |
| Publish the state script | `2bdfac5f2326db875cea1e0bcceac50564956a39b87549fc3c070ac58e94feac` | 8,038 | 509,053 | none | none | no script runs | no script runs |
| Publish the hash proof | `6516825166f7a02fc43ca07dd7ca024054f10f97fb4f8a07857bf3ef6843223f` | 10,337 | 610,209 | none | none | no script runs | no script runs |
| Publish the chunk certificate policy | `a9ece2e8e00782d0758d850bb7ae08990d0755f19c5ad5efd9b46bb3aac4d39a` | 8,300 | 520,581 | none | none | no script runs | no script runs |
| Publish the fact policy | `f6b6fa1414f694db3398e92f28c1915c2d072351ed6f7fbc226cf96d66a6d71c` | 11,713 | 670,753 | none | none | no script runs | no script runs |
| Publish the change policy | `c8b72193a06a9c9c5a8fec451c06a754f79237f9deb6e821be1a5b7787ab55be` | 15,876 | 853,925 | none | none | no script runs | no script runs |
| Publish the checkpoint validator | `068973e692f9b725edeb9b7b9628f7ff75cdc2d507e3adc19dcb74e58e5c68e3` | 10,705 | 626,401 | none | none | no script runs | no script runs |
| Create the registry | `7effd7a59da617820c8614cdbe37da8c2c609b7d35bfe3ae57a55200900e4c5e` | 1,124 | 555,310 | 687,223 | 272,608,816 | not reported | not reported |

Reading the configuration list as signed made the booking attestation script 53 bytes longer (16,076 bytes against 16,023), and its publication is now 16,372 bytes, 12 bytes under the limit.
A first form of the change, 167 bytes longer, made that publication 16,486 bytes and the node refused it; it is in the [preprod record](chunk-certificate-preprod-record.md#transactions-that-did-not-give-a-registry).

### Deploying the registry

The registry these runs used was deployed with this branch's scripts, including the chunk-certificate policy: ten transactions, 6,416,838 lovelace in fees.

| Transaction | Id | Bytes | Fee (lovelace) | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---|---:|---:|---:|---:|---:|---:|
| Publish the state template | `d9eb820be5f4ac0c7cf335a65de800585f54e62e47e09b1f42baccb6e9e45092` | 8,281 | 519,877 | none | none | no script runs | no script runs |
| Publish the booking attestation | `b0a996ebc15ee695db42cc8ae1b751bb1ddc3a07a27f67fca0f11499eacf494d` | 16,319 | 873,417 | none | none | no script runs | no script runs |
| Publish the application | `cf1ef78ea190a96f4fa7ee7322d527bc7925984557758e3c869deaed60318874` | 11,877 | 677,969 | none | none | no script runs | no script runs |
| Publish the state script | `c2feea7c9edc1004511229fded83f8eb9ae14f34c30a7f3962bcd4ec3fb166e8` | 8,038 | 509,053 | none | none | no script runs | no script runs |
| Publish the hash proof | `b60550bba67f3ae42bd843f7c3d3d29db65126012648cfa43538adc9e13f3eaf` | 10,334 | 610,209 | none | none | no script runs | no script runs |
| Publish the chunk certificate policy | `e82a57c5e78027c9c9f4bc2159f393e3ac401d23fc50c2e8d7db66c93d963b22` | 8,300 | 520,581 | none | none | no script runs | no script runs |
| Publish the fact policy | `6fa230990c864c57a43482f3b16d316992fdfb18c05d766f1ba8c995717a2d18` | 11,713 | 670,753 | none | none | no script runs | no script runs |
| Publish the change policy | `733212f25cc347db6e0f20edd920993ce3a30bd5416b650861ec6b91c181caec` | 15,876 | 853,925 | none | none | no script runs | no script runs |
| Publish the checkpoint validator | `f398eb0a21ead1a6144a9b8d4e030f5b92da453d2996089c59529e7210385413` | 10,705 | 626,401 | none | none | no script runs | no script runs |
| Create the registry | `e9b15f1c54d814db0fe8bcabaf2a563b325fd1974debe54e9964f0075fbe8251` | 1,124 | 554,653 | 678,914 | 270,134,043 | not reported | not reported |

### Against the limits

| | Largest on preprod | Limit when it ran | Share |
|---|---|---:|---:|
| Transaction size | 16,372 bytes (publishing the booking attestation of the registry that holds the Root) | 16,384 | 99.9% |
| Declared memory | 16,536,921 (booking of the GLEIF Root) | 17,500,000 | 94.5% |
| Declared steps | 6,300,196,154 (booking of the GLEIF Root) | 10,000,000,000 | 63.0% |

The booking of the Root declared 16,536,921 memory, over the 16,500,000 preprod allows since epoch 333. The node evaluated it at 15,033,563, which fits:
`ckeri` now brings the margin down so that a transaction whose evaluated units fit is declared within the limits, and has the node evaluate it at the units it declares before it is sent.

The transaction of a registration that comes closest to the size limit is the premint of the Root's inception, at 12,017 bytes. The publication of the
booking attestation, 16,372 bytes, is a script publication that comes before any registration.

### Transactions per registration

| Event | Transactions measured on preprod |
|---|---:|
| 1,050-byte group inception (two chunks) | 4: two certificates, the premint, the booking |
| 1,050-byte inception booked by a benefactor | 4: the same |
| 1,181-byte GLEIF Root inception (two chunks, seven weighted keys) | 4: the same |
| Then, for each: the fold | 1 |
| Then, for the group: the advance after its rotation | 1 |
