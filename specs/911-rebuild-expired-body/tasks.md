# Tasks: a write that signs in the run rebuilds a body whose window closed

## Slice: rebuild during the run

- [x] rebuild-expired: an expired body not on the chain is rebuilt from the current tip and handed again, at most two times
- [x] nothing-twice: nothing on the chain is handed again; later bodies build on the rebuilt one
- [x] said-in-output: each rebuild is named at the terminal and in the receipt
- [x] staged-unchanged: a staged run keeps today's behaviour
- [x] docs-follow: the guide and the ckeri skill say an expired body is rebuilt at most twice
