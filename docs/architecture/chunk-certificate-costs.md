# Costs of events over 1,024 bytes

An event over 1,024 bytes is hashed in chunks bound by certificates
([Registration's premint fact token](observer-architecture.md#events-over-1024-bytes-chunk-certificates)),
and every layer refuses an event above **2,048 bytes**. This page gives what each step costs against the limits in force:
17.5 M memory, 10 G steps and 16,384 bytes per transaction.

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

An event whose anchor is longer than about 1,100 bytes is therefore refused by cost at booking and advance, not by size, before the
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
are those of the transaction; a transaction `ckeri` builds is declared at the units the node evaluated for it plus a tenth, and the
evaluated units are the ones its report names (`…-evaluated-units`).

| Transaction | Bytes | Declared memory | Declared steps | Evaluated memory | Evaluated steps |
|---|---:|---:|---:|---:|---:|
| Certificate, chunk 0 (1,024 bytes) | 9,540 | 11,107,688 | 5,995,472,898 | 10,097,898 | 5,450,429,907 |
| Certificate, chunk 1 (26 bytes) | 8,506 | 752,737 | 412,733,374 | 684,306 | 375,212,158 |
| Premint (two certificates by reference) | 11,781 | 1,753,301 | 702,888,965 | 1,593,910 | 638,989,968 |
| Booking | 4,101 | 10,499,183 | 4,751,867,496 | 9,544,710 | 4,319,879,540 |
| Fold | 1,795 | 2,235,717 | 1,067,146,158 | not reported | not reported |
| Advance, rotation of the group | 6,327 | 11,966,775 | 5,691,017,659 | not reported | not reported |

All are within 16,384 bytes, 17.5 M memory and 10 G steps. The fold and the advance are built by Singular's builders, which report the
units they declare and not the ones the node evaluated, so those cells are empty. The premint's 1,593,910 memory (1,593,448 in an earlier run: the cost moves by a few hundred with the transaction identifiers it reads) is the node's evaluation of the real transaction over the real group inception; the 1,615,917 of the validator
table is one Aiken run of the premint handler on a constant transaction. They are two measurements of the same step, 1.4% apart, not one number. The booking, at 9.5 M of 17.5 M
memory for an inception of 1,050 bytes with an empty anchor, is the transaction that grows with the anchor.

### Transactions per registration

| Event | Transactions |
|---|---:|
| At most 1,024 bytes | 2: the premint, then the booking |
| 1,025 to 2,048 bytes | 4: one certificate per chunk (two), the premint, then the booking |

Above 2,048 bytes every layer refuses before any transaction, with the length error. A certificate stays with the registering wallet
(the controller or a benefactor) after the premint reads it, about 1.5 ada each, recoverable by spending the output. The command mints the
certificates again on every registration of an event over 1,024 bytes: it does not look for certificates an earlier run left, so a
retried registration pays for them again (reusing a held certificate would save that chunk's 5.4 G steps and is not implemented).
