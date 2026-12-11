# Witness board stories

Ten stories played on the witness board page (`docs/simulator/board/index.html`). Each is a
trunk of steps and forks that depart from it. Every step is run by the Lean driver
(`lean/WitnessBoardDriver.lean`) and replayed by the page. The board is the machine of
`lean/CardanoKeri/WitnessBoard.lean`; requirement ids R1 to R7 are those of
`specs/720-witness-board/spec.md`.

| story | what is played | the point |
|---|---|---|
| 1. A GLEIF Root witness enters | the observed record of a GLEIF Root witness is entered under its key | R1: signature, identifier and date are all checked at entry |
| 2. The witness updates | the same witness enters a record, then updates with a later date | R3: a later instant replaces the entry |
| 3. An older record is refused | after an update, the first record is offered again | R3: `not newer` |
| 4. One instant, two offsets | the same instant at another offset is refused; a later instant whose text sorts earlier is accepted | R5: dates are compared as instants, not as text |
| 5. A malformed date is refused | a lower-case `t`, a `Z` suffix, five fraction digits, month 13 | R1: `malformed date` |
| 6. Another key's signature | a record signed by another key is offered under this key | R1: `signature does not verify` |
| 7. A record naming another witness | a verified record whose `eid` is another witness's identifier | R1: `names another witness` |
| 8. Entering twice, updating nothing | a witness on the board enters again; an absent witness updates | R2, R4: `already on board`, `not on board` |
| 9. Two schemes at one date | the `http` record and the `tcp` record of one witness carry the same `dt` | open question 1: the second is refused `not newer` |
| 10. A record dated in the future | a record dated far ahead enters; every honest update is refused until a later date is signed | R3 and BADA: the date alone orders records |

## Observed records

The records of stories 1 to 4 and 9 are taken from decoded replies seen on the network: five
GLEIF Root witnesses, six Cardano Foundation sandbox witnesses and six witnesses on the
preprod board. Their `eid`, `scheme`, `url` and `dt` are the observed values; a signature is
an evidence flag (a record verifies against its key or it does not) because the model does
not restate Ed25519.
