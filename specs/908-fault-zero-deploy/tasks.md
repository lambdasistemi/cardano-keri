# Tasks: deploy guides with fault bound 0 and an accepted minimum ADA

## Slice: deploy guides and their check

- [ ] fault-bound-zero-in-commands: every copyable deploy command in docs/ and skills/ckeri/ uses `--max-equivocators 0`
- [ ] accepted-minimum-ada-in-commands: every copyable deploy command uses a `--minimum-ada` and `--minimum-tip` the deploy accepts, seen to deploy once on a local devnet
- [ ] why-zero-in-design-and-guides: the design page and the deploy guides say why 0 and what it assumes
- [ ] minimum-ada-constraint-in-guides: the deploy guides state the minimum ADA constraint in the words of the refusal
- [ ] deploy-commands-check-in-ci: a hosted check runs the built ckeri over the deploy commands, with failing controls
