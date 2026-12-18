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
