# Wallet commands

Every block is the help page of the command, as the program prints it.

## `ckeri wallet`

```text
Usage: ckeri wallet [--wallet-config FILE_PATH] COMMAND

Cardano wallet operator: keep a signing key in an age vault, check and sign

Available settings:
  Show this help text
  switch: -h|--help

  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)
  option: --wallet-config FILE_PATH
  env: CWT_CONFIG_FILE FILE_PATH

Available commands:
  seal      Encrypt a signing key into an age scrypt vault
  sign-tx   Attach a vkey witness to a transaction: CBOR hex on stdin, signed hex on stdout
  bundle    Inspect bundles of unsigned transactions
  create    Make a new signing key in a new age vault and print its address
  address   Print the enterprise address of a signing key on a network
  sign      Sign the transactions of a bundle offline into detached witness files
  submit    Send a signed bundle and print its receipt; running it again sends only the rest
  send      Pay ada and tokens from the wallet, or write the bundle for a key held elsewhere

```

## `ckeri wallet seal`

```text
Usage: ckeri wallet seal --signing-key FILE --out FILE [--passphrase-fd N] [--work-factor N]

Encrypt a signing key into an age scrypt vault

Available settings:
  Show this help text
  switch: -h|--help

  Plaintext cardano-cli signing key to seal
  option: --signing-key FILE
  env: CWT_SIGNING_KEY FILE
  config:
    signing-key: # or null
      <string>

  Vault file to create; it must not exist
  option: --out FILE
  example: payment.age

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Scrypt work factor, 1 to the cap
  option: --work-factor N
  env: CWT_WORK_FACTOR N
  config:
    work-factor: # or null
      <integer>
  default: 18

```

Example:

```sh
ckeri wallet seal --signing-key payment.skey --out payment.age
```

## `ckeri wallet sign-tx`

```text
Usage: ckeri wallet sign-tx [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE]

Attach a vkey witness to a transaction: CBOR hex on stdin, signed hex on stdout

Available settings:
  Show this help text
  switch: -h|--help

  Age vault holding the signing key
  option: --signing-key-vault FILE
  env: CWT_SIGNING_KEY_VAULT FILE
  config:
    signing-key-vault: # or null
      <string>

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Identity to sign with, in a vault holding several
  option: --vault-identity LABEL
  env: CWT_VAULT_IDENTITY LABEL
  config:
    vault-identity: # or null
      <string>

  Plaintext cardano-cli signing key (a key not kept in a vault)
  option: --signing-key FILE
  env: CWT_SIGNING_KEY FILE
  config:
    signing-key: # or null
      <string>

```

Example:

```sh
ckeri wallet sign-tx --signing-key-vault payment.age < tx.hex > signed.hex
```

## `ckeri wallet bundle`

```text
Usage: ckeri wallet bundle COMMAND

Inspect bundles of unsigned transactions

Available settings:
  Show this help text
  switch: -h|--help

Available commands:
  check   Run the offline checks of a bundle v1 file: no network, no key

```

## `ckeri wallet bundle check`

```text
Usage: ckeri wallet bundle check FILE

Run the offline checks of a bundle v1 file: no network, no key

Available settings:
  Show this help text
  switch: -h|--help

  Path to a bundle v1 JSON file
  argument: FILE
  env: CWT_BUNDLE FILE
  config:
    bundle: # or null
      <string>

```

Example:

```sh
ckeri wallet bundle check bundle.json
```

## `ckeri wallet create`

```text
Usage: ckeri wallet create --out FILE --network-magic N [--passphrase-fd N] [--work-factor N]

Make a new signing key in a new age vault and print its address

Available settings:
  Show this help text
  switch: -h|--help

  Vault file to create; it must not exist
  option: --out FILE
  example: payment.age

  Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  option: --network-magic N
  env: CWT_NETWORK_MAGIC N
  config:
    network-magic: # or null
      <integer>

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins
  env: CWT_PASSPHRASE PASSPHRASE

  Scrypt work factor, 1 to the cap
  option: --work-factor N
  env: CWT_WORK_FACTOR N
  config:
    work-factor: # or null
      <integer>
  default: 18

```

Example:

```sh
ckeri wallet create --out alice.age --network-magic 42
```

## `ckeri wallet address`

```text
Usage: ckeri wallet address [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] --network-magic N

Print the enterprise address of a signing key on a network

Available settings:
  Show this help text
  switch: -h|--help

  Age vault holding the signing key
  option: --signing-key-vault FILE
  env: CWT_SIGNING_KEY_VAULT FILE
  config:
    signing-key-vault: # or null
      <string>

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins
  env: CWT_PASSPHRASE PASSPHRASE

  Identity to sign with, in a vault holding several
  option: --vault-identity LABEL
  env: CWT_VAULT_IDENTITY LABEL
  config:
    vault-identity: # or null
      <string>

  Plaintext cardano-cli signing key (a key not kept in a vault)
  option: --signing-key FILE
  env: CWT_SIGNING_KEY FILE
  config:
    signing-key: # or null
      <string>

  Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  option: --network-magic N
  env: CWT_NETWORK_MAGIC N
  config:
    network-magic: # or null
      <integer>

```

Example:

```sh
ckeri wallet address --signing-key-vault alice.age --network-magic 42
```

## `ckeri wallet sign`

```text
Usage: ckeri wallet sign FILE [--out DIR] [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] [--network-magic N]

Sign the transactions of a bundle offline into detached witness files

Available settings:
  Show this help text
  switch: -h|--help

  Path to a bundle v1 JSON file
  argument: FILE
  env: CWT_BUNDLE FILE
  config:
    bundle: # or null
      <string>

  Directory for the witness files (default: the directory of the bundle)
  option: --out DIR
  example: witnesses

  Age vault holding the signing key
  option: --signing-key-vault FILE
  env: CWT_SIGNING_KEY_VAULT FILE
  config:
    signing-key-vault: # or null
      <string>

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins
  env: CWT_PASSPHRASE PASSPHRASE

  Identity to sign with, in a vault holding several
  option: --vault-identity LABEL
  env: CWT_VAULT_IDENTITY LABEL
  config:
    vault-identity: # or null
      <string>

  Plaintext cardano-cli signing key (a key not kept in a vault)
  option: --signing-key FILE
  env: CWT_SIGNING_KEY FILE
  config:
    signing-key: # or null
      <string>

  Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  option: --network-magic N
  env: CWT_NETWORK_MAGIC N
  config:
    network-magic: # or null
      <integer>

```

Example:

```sh
ckeri wallet sign bundle.json --signing-key-vault alice.age --out witnesses
```

If another program replaces a witness file while `sign` is rolling back after a failure, the replacement may be removed: the file is checked to be the one this command wrote just before it is removed, and not at the instant of removal.

## `ckeri wallet submit`

```text
Usage: ckeri wallet submit FILE [--witnesses PATH] --koios-url URL [--koios-token-file FILE] [--network-time DIR] --network-magic N [--receipt FILE] [--confirm-timeout SECONDS]

Send a signed bundle and print its receipt; running it again sends only the rest

Available settings:
  Show this help text
  switch: -h|--help

  Path to a bundle v1 JSON file
  argument: FILE
  env: CWT_BUNDLE FILE
  config:
    bundle: # or null
      <string>

  A witness file written by sign, or a directory of them; give it once for each
  option: --witnesses PATH
  example: witnesses

  Base URL of the Koios API used to read the chain and to submit
  option: --koios-url URL
  env: CWT_KOIOS_URL URL
  config:
    koios-url: # or null
      <string>
  example: https://preprod.koios.rest/api/v1

  File holding a Koios bearer token; its contents are never printed
  option: --koios-token-file FILE
  env: CWT_KOIOS_TOKEN_FILE FILE
  config:
    koios-token-file: # or null
      <string>

  Directory of pinned network time, for the reads that convert slots and times; submit does not read it
  option: --network-time DIR
  env: CWT_NETWORK_TIME DIR
  config:
    network-time: # or null
      <string>

  Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  option: --network-magic N
  env: CWT_NETWORK_MAGIC N
  config:
    network-magic: # or null
      <integer>

  Also write the JSON receipt to FILE, created before anything is sent; it must not exist. When everything was sent and the copy cannot be completed, submit ends with status 26: the whole receipt is still on standard output and standard error names the file
  option: --receipt FILE
  example: receipt.json

  How long an accepted transaction may wait to be seen on the chain, in seconds
  option: --confirm-timeout SECONDS
  env: CWT_CONFIRM_TIMEOUT SECONDS
  config:
    confirm-timeout: # or null
      <integer>
  default: 600

```

Example:

```sh
ckeri wallet submit bundle.json --witnesses witnesses --koios-url https://preprod.koios.rest/api/v1 --network-magic 1
```

## `ckeri wallet send`

```text
Usage: ckeri wallet send [--to RECIPIENT] [--yes] [--bundle FILE] [--from ADDRESS] [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] --koios-url URL [--koios-token-file FILE] [--network-time DIR] --network-magic N [--confirm-timeout SECONDS]

Pay ada and tokens from the wallet, or write the bundle for a key held elsewhere

Available settings:
  Show this help text
  switch: -h|--help

  Who is paid, at least one, once for each: ADDRESS AMOUNT ada (up to six decimals) or lovelace, then any tokens as + QUANTITY POLICY.NAME in hex. Anything send itself refuses ends with status 27: nothing was signed, sent or written
  option: --to RECIPIENT
  example: 'addr_test1... 5 ada + 3 POLICYHEX.NAMEHEX'

  Go on without asking on the terminal; without it and with no terminal send refuses
  switch: --yes
  default: False

  Write a bundle v1 for sign and submit to FILE, which must not exist, and open no vault; it needs --from
  option: --bundle FILE

  The address of the wallet that pays, whose key hash is the signer of the bundle
  option: --from ADDRESS

  Age vault holding the signing key
  option: --signing-key-vault FILE
  env: CWT_SIGNING_KEY_VAULT FILE
  config:
    signing-key-vault: # or null
      <string>

  Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  option: --passphrase-fd N

  Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins
  env: CWT_PASSPHRASE PASSPHRASE

  Identity to sign with, in a vault holding several
  option: --vault-identity LABEL
  env: CWT_VAULT_IDENTITY LABEL
  config:
    vault-identity: # or null
      <string>

  Plaintext cardano-cli signing key (a key not kept in a vault)
  option: --signing-key FILE
  env: CWT_SIGNING_KEY FILE
  config:
    signing-key: # or null
      <string>

  Base URL of the Koios API used to read the chain and to submit
  option: --koios-url URL
  env: CWT_KOIOS_URL URL
  config:
    koios-url: # or null
      <string>
  example: https://preprod.koios.rest/api/v1

  File holding a Koios bearer token; its contents are never printed
  option: --koios-token-file FILE
  env: CWT_KOIOS_TOKEN_FILE FILE
  config:
    koios-token-file: # or null
      <string>

  Directory of pinned network time, for the reads that convert slots and times; submit does not read it
  option: --network-time DIR
  env: CWT_NETWORK_TIME DIR
  config:
    network-time: # or null
      <string>

  Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  option: --network-magic N
  env: CWT_NETWORK_MAGIC N
  config:
    network-magic: # or null
      <integer>

  How long an accepted transaction may wait to be seen on the chain, in seconds
  option: --confirm-timeout SECONDS
  env: CWT_CONFIRM_TIMEOUT SECONDS
  config:
    confirm-timeout: # or null
      <integer>
  default: 600

```

Example:

```sh
ckeri wallet send --to 'addr_test1... 5 ada' --signing-key-vault payment.age --koios-url https://preprod.koios.rest/api/v1 --network-magic 1
```

## Exit statuses

| status | meaning |
|---|---|
| 0 | the command did what it was asked |
| 1 | the command line could not be read: opt-env-conf's own message on standard error, nothing done |
| 20 | seal refused: no vault was created |
| 21 | sign-tx refused: no signed transaction was written |
| 22 | bundle check refused: the file could not be read, or a check failed; one line per failure on standard error |
| 23 | create refused: no vault was made |
| 24 | address refused: no address was printed |
| 25 | sign refused: no witness file was written, or the witness files that standard error names were written and could not be removed |
| 27 | send refused: nothing was signed, sent or written; standard error says why |
| 10 | submit refused before anything was sent: the bundle, a witness, the network or the plan is at fault |
| 11 | submit stopped: the ledger refused a transaction, which the receipt names |
| 12 | submit could not read the provider, or its network is not known: nothing was sent after the failure |
| 13 | submit stopped: a transaction was accepted and not seen on the chain in time; it is not sent again in the run |
| 15 | submit stopped partway: the outcome of a transaction is not known; run it again to resume |
| 26 | submit sent everything and the copy of the receipt in the file of --receipt was not completed: standard output holds the whole receipt |

