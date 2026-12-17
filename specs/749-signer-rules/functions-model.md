# Functions (issue 749)

- `runRegistryOverlay :: RegistryOverlaySettings -> IO ()` — the packaged
  command.
- `runRegistryOverlayWith :: RegistryResolver -> RegistryOverlaySettings ->
  IO ()` — the command over the resolver it is given, for tests.
- `renderOverlay :: ReleaseIdentity -> ByteString -> Maybe ByteString ->
  Text` — arguments: `identity`, `attestationPolicy`, `burnTokenName`; the
  overlay text, entities in the order of data-model.md.
- `RegistryOverlaySettings`: blueprint, provider, trace request, registry state
  token, optional burn token name, output path.
