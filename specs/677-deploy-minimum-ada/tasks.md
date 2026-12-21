# Tasks: registry deploy takes the minimum ADA from the release

## Slice: the command and its users

- [x] minimum-ada-from-release: the deploy's terms carry the release's minimum ADA; a line without the flag deploys
- [x] minimum-ada-flag-gone: `--minimum-ada` is no flag of the deploy; usage and help omit it; a line carrying it is refused with exit 2
- [x] deploy-lines-without-flag: every deploy line of the tests, end-to-end programs, scripts, goldens and checks drops the flag

## Slice: the guides

- [ ] guides-without-flag: the copyable deploy commands of docs/ and skills/ckeri/ drop the flag; the skill says the minimum ADA is the release's
