# The deploy writes its files only when asked

Issue: https://github.com/lambdasistemi/cardano-keri/issues/916

## Story

As a deployer, I want to run `ckeri registry deploy` a second time in the same folder (another registry, a rehearsal) without being refused for two files nothing reads, and still keep everything the deploy knew.

## Facts the slice builds on

- Today `registry deploy` writes `release-identity.json` and `reference-outputs.json` into the working directory by default (`--release-identity-out` and `--reference-record-out` default to those names), and refuses a second deploy in the same folder before anything is built: `file-exists: release-identity.json is already there; it is not overwritten`.
- No ckeri command reads either file; the registry is named by its state token.
- The receipt names the two file paths, the registry, the state token, the steps and their transactions; it does not hold the files' content.

## Requirements

- **files-on-request**: with neither `--release-identity-out` nor `--reference-record-out`, the deploy writes no file and a second deploy in the same folder is not refused for them. Each option, when given, writes its file exactly as today, with today's refusals for that path (an existing file is not overwritten; an unwritable place is refused before anything is sent).
- **receipt-carries-content**: when a file is not asked for, the JSON receipt carries its content under `releaseIdentity` (the release identity, as the file would hold it) and `referenceOutputs` (the reference record, as the file would hold it); when a file is asked for, the receipt names its path under that same key (a string where the content is an object). The two keys replace the receipt's former `referenceRecord`, which named the reference record's path only. A staged deploy (a wallet address with a bundle) submits nothing, so its receipt carries neither key. The terminal summary stays as it is: the content lives in the JSON receipt, not on screen.
- **help-and-docs-follow**: the deploy's help says the options are optional and what is written without them; the registry journey guide and the ckeri skill stop saying the deploy leaves two files in the folder.

## Model position

Below the model: what the deploy writes on the operator's disk and prints; every transaction, the registry and the chain are unchanged. No validator, Lean definition or vector is touched.

## Out of scope

- The terminal summary's rendering (issue 914).
- A reader for the files: none is added.
