# Data model

- Pin: (place file, repository owner/name, pinned commit). Places: direct root inputs of every tracked `flake.lock`;
  every `source-repository-package` of every tracked `cabal.project*`. In scope when the owner is lambdasistemi or paolino.
- Published release: a tag `vMAJOR.MINOR.PATCH[.N]` whose GitHub release exists; its commit is the tag's peeled commit.
- Version line: `ckeri <cabal version> (commit <40 hex | dirty marker | unknown>)`, then the wallet line.
