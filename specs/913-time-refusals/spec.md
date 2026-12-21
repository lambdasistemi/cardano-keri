# Time refusals say how long is left and when, in UTC

Issue: https://github.com/lambdasistemi/cardano-keri/issues/913

## Story

As a person whose registry command is refused because it is too early or the clocks disagree, I want the refusal to tell me how long to wait and at what time, so that I do not have to subtract two thirteen-digit numbers.

## Facts the slice builds on

- The registry refusals that name an instant print it in POSIX milliseconds (`renderRefusal`, offchain/registry-commands/Cardano/KERI/Deployment/Registry/Command/Common.hs): `deadline-not-reached` (deadline, the instant the chain's tip slot starts, the machine's clock), `time-evidence-conflicts` (the same three), `no-interval-yet` (the machine's clock), `no-return-slot-yet` (the tip slot's start). `booking-width-below-slot-length` prints two durations in milliseconds. The values come from `Refusal` (offchain/registry-builders/Cardano/KERI/Deployment/Registry/Chain.hs).
- Only the chain decides that a deadline is reached: a return is built once the tip's slot starts at or after the deadline (`returnWindow`); the clock alone cannot (`time-evidence-conflicts`). skills/ckeri/references/demo-452.md already tells the advisor to compute the wait from the chain's number.
- A refused write prints its receipt: a summary at a terminal, JSON otherwise (`refusedWithPlanned`, `failWithFields`, offchain/registry-commands/Cardano/KERI/Deployment/Registry/Write.hs). The reason is text; fields sit beside it.

## Requirements

- **wait-in-words**: `deadline-not-reached` says how long is left, measured on the chain (the deadline minus the instant the tip's slot starts), rounded up to whole seconds and written in minutes and seconds (`2 min 24 s`, `45 s`), and the deadline as a UTC time (ISO 8601, `Z`). It still says the command can be run again then.
- **instants-in-utc**: every other refusal that names an instant (`time-evidence-conflicts`, `no-interval-yet`, `no-return-slot-yet`) names it as a UTC time, and `time-evidence-conflicts` says by how much the two readings disagree in seconds or minutes; durations (`booking-width-below-slot-length`) are written in seconds or minutes, not bare milliseconds. Refusal names (the text before the colon) do not change.
- **milliseconds-in-receipt**: the receipt of each of these refusals carries the millisecond values as fields (deadline, tip slot start, machine clock, widths, as the refusal has them), in the JSON output and under the same names at every output; nothing the text used to carry is lost.
- **docs-follow**: docs/user/registry-journey.md and skills/ckeri (journey-return.md, refusals-and-exit-codes.md, demo-452.md) quote the new refusal and drop the subtraction the advisor was told to do. The dated record docs/demos/registration-rehearsal.md stays as recorded.

## Model position

Below the model: wording and receipt fields of refusals. Which refusal is raised, when, and with what effect on the chain are unchanged.

## Out of scope

- Singular's refusals in slots (`validity upper bound … at or before the tip slot …`): Singular's text (principle XIII).
- Changing when a return is accepted, or the clock rules.
