# Resume the identity core milestone

Read /home/paolino/.orch-runtime/cardano-keri/m1/brief.md, the "Current state" section at the top of ledger.md, the
tail of the runtime's handoffs/decisions-while-away.md and the last sixty lines of its STATUS.md. Do not copy the
private brief into a public artifact.

State at 2026-12-01 04:40 UTC: main d2af9687 (#618 and #616 merged; doc-review parked). Resurrected after the 22:18 UTC host crash; five seats live in
session cardano-keri-M1 (see session.md and the seats table in ledger.md). register-351 waits for the operator's
answer on the preprod cost (plan v5, 489.23 against 485) and the go; commitment-534 is paused; doc-review carries
#618 then #616 (the desk merges them after doc-gemini approves and hosted checks are green); tracker-cleanup is
parked for the operator.

On resume: journal START, arm the harness Monitor over
`while true; do wait-channels /home/paolino/.orch-runtime/cardano-keri/m1 590 || true; done` (re-arm on each expiry),
check `ssh-add -l` (the host's ssh-agent unit failed after the crash on a stale socket), and read each live seat's
journal tail. A seat whose pane is gone is relaunched with the command in its root's `.launcher` file, then given a
resume note through send-pointer, requiring a fresh START.
