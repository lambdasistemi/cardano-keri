# Tasks: deploy guides with fault bound 0 and an accepted minimum ADA

## Slice: deploy guides and their check

- [x] fault-bound-zero-in-commands: every copyable deploy command in docs/ and skills/ckeri/ uses `--max-equivocators 0`
- [x] accepted-minimum-ada-in-commands: every copyable deploy command uses a `--minimum-ada` and `--minimum-tip` the deploy accepts, seen to deploy once on a local devnet
- [x] why-zero-in-design-and-guides: the design page and the deploy guides say why 0 and what it assumes
- [x] minimum-ada-constraint-in-guides: the deploy guides state the minimum ADA constraint in the words of the refusal
- [x] deploy-commands-check-in-ci: a hosted check runs the built ckeri over the deploy commands, with failing controls
- [x] booking-width-in-journey-commands: the journey pages' deploy commands use a booking width that covers signing outside the run, and say why
