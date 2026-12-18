# Data (issue 740)

- shared-setting: network magic, network time, Koios URL, Koios token file,
  signing key, signing key vault, vault identity, passphrase descriptor, the
  wallet configuration file. Source order is the library's (flag, `CWT_*`
  variable, wallet configuration file). Owner: cardano-wallet-tools.
- program-setting: blueprint, registry selection, AID, node socket, ckeri's
  own configuration file keys for these. Owner: ckeri.
- retired-name: a variable, flag or configuration key listed under
  retired-settings-refused-by-name. Invariant: present ⇒ refusal naming it and
  its replacement, non-zero exit, no network or signing step taken.
- wallet-identity: the library's release version and source commit, shown in
  the version row.
