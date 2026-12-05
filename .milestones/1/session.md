# tmux session `cardano-keri-M1` — how to reopen it (state 2026-11-30 22:45 UTC, RUNNING)

Runtime root of the milestone: `/home/paolino/.orch-runtime/cardano-keri/m1` (called `$R` below). Each seat has a
folder there with `brief.md`, `STATUS.md` (journal), `inbox/`, `questions/`, `answers/`, `handoffs/`, `.pane` and
`.launcher` (the exact launch command). Staffing rulings: `$R/rulings/staffing-2026-11-24.md`. Codex seats need the
Codex app-server running (`codex app-server --remote-control --listen unix://`). Every seat is reopened in its own
window with `tmux new-window -d -t cardano-keri-M1: -n <window> -c <cwd> "$(cat $R/<seat>/.launcher)"`, registered
with `worker-protocol/scripts/status-process $R/<seat> --pane <pane>`, then given its resume note with
`tmux-orchestrator/scripts/send-pointer <pane> <note> $R/<seat>/STATUS.md '  START  '`.

## Desk (window 1)
Claude Opus 5.5: `claude --dangerously-skip-permissions --model claude-opus-5-5`, then `/milestone-orchestrator`.
Follow resume/ms.md.

## register-351 — window cardano-keri-ms1-t351-register, cwd /code/cardano-keri
Ticket owner, Codex gpt-6.2-astra medium:
`env TMPDIR=/code/.lanes-tmp/keri-m1/register-351 codex --remote unix:// --dangerously-bypass-approvals-and-sandbox -C /code/cardano-keri -m gpt-6.2-astra -c model_reasoning_effort=medium`.
Preprod rotation journey (#573 line of work). Supervises its own writer and auditor (co-573, ca-573, parked).

## commitment-534 — window cardano-keri-ms1-t534-commitment, cwd /code/cardano-keri
Same launcher with `TMPDIR=/code/.lanes-tmp/keri-m1/commitment-534`. Paused; resume from its
`handoffs/resume-after-617.md` on desk instruction.

## doc-review — window cardano-keri-ms1-doc-review, cwd /code/.lanes-tmp/keri-m1/doc-review
Documentation writer for cardano-keri and Singular, Codex gpt-6.2-astra high:
`env TMPDIR=/code/.lanes-tmp/keri-m1/doc-review codex --remote unix:// --dangerously-bypass-approvals-and-sandbox -C /code/.lanes-tmp/keri-m1/doc-review -m gpt-6.2-astra -c model_reasoning_effort=high`.
Its worktrees are under that folder (docs/review-fixes, docs/remove-narration for each repository).

## doc-gemini — window cardano-keri-ms1-doc-gemini, cwd /code/.lanes-tmp/keri-m1/doc-gemini
Fenced read-only reviewer: `/code/.lanes-tmp/keri-m1/doc-gemini/launch.sh` (bwrap, agy gemini-4-neon-high). Receives
review packets as inbox notes; its TMUX variable is unset by the fence.

## tracker-cleanup — window cardano-keri-ms1-tracker-cleanup, cwd /code/cardano-keri
Interactive seat the operator drives, Codex gpt-6.2-astra high (launcher as register-351 with effort high and
`TMPDIR=/code/.lanes-tmp/keri-m1/tracker-cleanup`). Parked for the operator.

## Not this desk's
The Singular desk: session `singular-M1`, runtime `/home/paolino/.orch-runtime/singular/m1`.
