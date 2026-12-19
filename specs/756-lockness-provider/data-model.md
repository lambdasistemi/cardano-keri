# Data model

| Abstraction | Change | Invariant |
|---|---|---|
| `KoiosAccess`, `KoiosOpened`, `KoiosParts`, `KoiosStartFailure` | removed | — |
| `ProviderSettings` (Singular) | unchanged | the only input of construction: URL, token file, magic, network time directory |
| the opened provider (`LedgerProvider NoWitness IO`) | replaces `KoiosOpened` as what commands receive | every chain read and every submission passes through it |
| construction refusal | `Text` from Singular's construction | rendered without the token file's path and without service text |
| `RegistryRuntime` | built from the provider instead of a Koios client | its settlement and staged-overlay behaviour unchanged |
| receipts / traces | follow Singular's `ServiceEvent` | one entry per provider operation; no service text, no request bytes |
