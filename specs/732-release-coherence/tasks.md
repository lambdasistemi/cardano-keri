# Tasks

## version-names-build-commit
- [ ] version-line-reads-commit-slot: `versionRows` prints `ckeri <version> (commit <c>)` from Singular's slot, wallet line unchanged
- [ ] stamp-every-shipped-ckeri: package, release artifacts and demo shell carry the stamped executable
- [ ] version-commit-test-on-built-exe: hosted test on the built executable, seen red
- [ ] release-smoke-asserts-commit: release smoke test asserts the commit
- [ ] version-docs: `docs/user/releases.md`, skills/ckeri where it quotes `--version`

## version-tags-only
- [ ] tag-sites-version-only: every tag the release scripts and workflows create is `vMAJOR.MINOR.PATCH`; `dev-linux` no longer created
- [ ] tag-shape-check: hosted check with a recorded red control

## release-pinned-upstreams
- [ ] release-lookup-generalised: one implementation of "commit is a published release", over every discovered pin
- [ ] release-pin-check-hosted: hosted step, red control on a planted non-release pin
- [ ] pending-pins-per-ruling: unreleased pins treated as the desk rules
- [ ] haskell-mts-to-release: moved to v1.0.0 if green, else pending
