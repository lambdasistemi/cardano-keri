# Modules model

| Component | Change | Responsibility after the change |
|---|---|---|
| `deployment-koios` (library) | removed | — |
| `Cardano.KERI.Deployment.Koios.Runtime`, `...Koios.RegistryRuntime` | deleted | Singular's construction and haskell-lockness replace them |
| `...Registry.{Application,Derivation,FoldNamed,Readback,Replay,Window}` | moved to a provider-neutral component, Koios names removed | registry runtime, derivation, readback over a `LedgerProvider` |
| one construction module in `registry-commands` (or `cli`) | new or reduced from `Registry.Provider` | the one place `ckeri` calls Singular's `withLocknessKoiosObserved`; the only Haskell product site naming Koios besides settings |
| `registry-commands` commands (Deploy, Register, Fold, Return, Advance, Attestation, Overlay, Read, Common, Write) | changed | take the constructed provider; no Koios type in their signatures |
| `cli` (`CLI`, `Backend`, `SharedSettings`) | changed | `status` / `checkpoint` read through the constructed provider; settings unchanged unless a flag is removed (then listed as breaking) |
| `deployment-test`, `cli-test`, `e2e` | changed | Koios stand-ins replaced by Singular's `lockness-ledger-provider:test-support` or the development network |
| `scripts/koios-confinement.list` | changed | construction and settings rows only |

Dependency direction: commands → provider-neutral runtime → Singular `LedgerProvider`; only the construction module
depends on `singular-registry:koios-http`. No component depends on `koios-ledger-provider` (removed upstream).
Data rows: `data-model.md`. Signatures: `functions-model.md`.
