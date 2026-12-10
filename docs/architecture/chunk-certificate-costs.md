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

Not done: a cheaper anchor scanner, which would lift the limit. Not measured here: the whole booking and advance transactions at the
bound, and the cost of the real events through them, which the connected devnet journey measures.
