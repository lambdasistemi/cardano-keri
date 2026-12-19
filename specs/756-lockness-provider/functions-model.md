# Functions model

Changed signatures only; names are the commit owner's to settle within this shape (a placement or signature challenge
returns to the ticket owner).

- `RegistryResolver`: from `KoiosAccess -> Blueprint -> Asset -> IO (Either String (ReleaseIdentity, ReferenceRecord))`
  to a function of `(provider :: LedgerProvider NoWitness IO) (blueprint :: Blueprint) (token :: Asset)` with the same result.
- `KoiosReadOpener` / `openRegistryKoiosRead`: replaced by an opener of `(settings :: ProviderSettings)
  (use :: LedgerProvider NoWitness IO -> IO ())` built on Singular's `withLocknessKoiosObserved`.
- `RegistryWriter`: its body receives the provider and the registry runtime, not `KoiosOpened`.
- `koiosAccessOf`, `koiosReadAccessOf`, `koiosDerivationAccess`, `openKoios`, `renderKoiosStartFailure`,
  `koiosRegistryRuntime`: removed; the runtime is built by a function of `(provider :: LedgerProvider NoWitness IO)`.
