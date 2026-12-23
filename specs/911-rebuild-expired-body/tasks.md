# Tasks: a write that signs in the run rebuilds a body whose window closed

## Slice: rebuild during the run

- [ ] rebuild-expired: an expired body not on the chain is rebuilt from the current tip and handed again, at most two times
- [ ] nothing-twice: nothing on the chain is handed again; later bodies build on the rebuilt one
- [ ] said-in-output: each rebuild is named at the terminal and in the receipt
- [ ] staged-unchanged: a staged run keeps today's behaviour
- [ ] docs-follow: the guide and the ckeri skill say an expired body is rebuilt at most twice
