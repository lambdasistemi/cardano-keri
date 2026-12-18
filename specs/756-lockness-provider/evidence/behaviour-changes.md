# Public behaviour that changes with the switch to Singular's provider

Every ckeri command now reads and submits through the ledger provider
Singular 3.0.0 builds from the provider settings (`--koios-url`, `--network-magic`,
`--koios-token-file`, `--network-time`). The flag names are unchanged.

| what a user sees | before | after |
|---|---|---|
| a provider that cannot be built: token file unreadable, network not pinned, time directory unreadable | ckeri's own refusals (`koios-token-file-unreadable`, `koios-network-not-pinned`, `koios-time-unreadable`), naming the file | `provider-not-built: <Singular's reason>`; the token file path is shown as "(not shown)" |
| the provider answers a read with a refusal or an error status | ckeri quoted the service's text | the text is withheld by Singular (`<not published>`); ckeri reports the provider as unavailable and the exit class is the node-unavailable one it was |
| the provider answers a page as partial | ckeri refused the answer as incomplete by name | the check lives in the provider; ckeri sees a failed read |
| a request-limit sentence in the unavailable refusal | present | removed |
| a state-token history walk | the service's block stream | the provider's token path; a history the provider cannot serve is the refusal `HistoryIncomplete` with the provider's own cause |
| a read the provider reports as unavailable | no such class | treated as node-unavailable, exit class unchanged |
| exit codes, receipts, flag names | — | unchanged |
| a network whose time is not pinned and for which no directory of the time is given | refused by name before any request | the provider is built; the first read that needs the time is refused with Singular's network-time refusal, after the reads that do not need it (the outputs at an address) have been made; nothing is submitted. The same service answers the pinned network (preprod) with the observation |
| a tip the service answers with a partial marker (status 206, or a range that starts after the first row) | refused as a partial answer, exit 12, nothing handed over | the tip, which is one whole row, is read: the window is made of it and the deployment goes on; a tip not given (status 503, 400) is still refused, exit 12, nothing handed over |
| the link of a checkpoint to its booking transaction (`checkpoint`, `status`, and the readback of an advance) | read by the old transaction reads, `links: complete` | refused by name, `links: not linked` with the failed link and the provider's reason, until the provider can read a transaction by its id (Singular 3.1.0); never read from another source |
