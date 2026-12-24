# Wallet commands

Every block is the help page of the command, as the program prints it.
The page lists each option; the environment variables and the
configuration keys are in the table under it.

## Vaults and memory

A program that has taken a vault passphrase writes no core dump
(the file holding its memory that a crash can leave) from then
until it ends. When the system refuses the setting that sees to
it, the program says so in one line on standard error and goes on
without that protection.

The development variable `CWT_PASSPHRASE` is in the process
from its start: for it this holds only from the moment a command
starts to open or make a vault, and a crash before that can leave
it in a core dump.

Memory can still be written to swap, so swap should be encrypted
or off. A key cannot be erased for certain from the memory of
these programs: it is gone when the program has ended.

## `ckeri wallet`

```text
Usage: ckeri wallet [--wallet-config FILE_PATH] COMMAND

Cardano wallet operator: keep a signing key in an age vault, check and sign

Options:
  -h, --help                 Show this help text
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Commands:
  seal           Encrypt a signing key into an age scrypt vault
  sign-tx        Attach a vkey witness to a transaction: CBOR hex on stdin, signed hex on stdout
  bundle         Inspect bundles of unsigned transactions
  create         Make a new signing key in a new age vault and print its address
  address        Print the enterprise address of a signing key on a network
  local-overlay  Write the overlay of a signing key for sign --local-overlay: its payer and address
  sign           Sign the transactions of a bundle offline into detached witness files
  submit         Send a signed bundle and print its receipt; running it again sends only the rest
  send           Pay ada and tokens from the wallet, or write the bundle for a key held elsewhere

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

## `ckeri wallet seal`

```text
Usage: ckeri wallet seal --signing-key FILE --out FILE [--passphrase-fd N] [--work-factor N]

Encrypt a signing key into an age scrypt vault

Options:
  -h, --help                 Show this help text
  --signing-key FILE         Plaintext cardano-cli signing key to seal
  --out FILE                 Vault file to create (example: payment.age)
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --work-factor N            Scrypt work factor, 1 to the cap (default: 18)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key to seal |
| `--out FILE` | - | - | Vault file to create; it must not exist. Example: payment.age. |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| `--work-factor N` | `CWT_WORK_FACTOR` | `work-factor` | Scrypt work factor, 1 to the cap. Default: 18. |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet seal --signing-key payment.skey --out payment.age
```

## `ckeri wallet sign-tx`

```text
Usage: ckeri wallet sign-tx [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] [--expected-key-hash HASH] [--allow-unlisted-key]

Attach a vkey witness to a transaction: CBOR hex on stdin, signed hex on stdout

Options:
  -h, --help                 Show this help text
  --signing-key-vault FILE   Age vault holding the signing key
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --vault-identity LABEL     Identity to sign with, in a vault holding several
  --signing-key FILE         Plaintext cardano-cli signing key (a key not kept in a vault)
  --expected-key-hash HASH   Refuse to sign unless the key opened has this key hash (56 hexadecimal characters) (example: f3af2802b3df828e7b2f2c60d6d63cd0d0697dee1d551c6a7087a826)
  --allow-unlisted-key       Sign with a key that is not a required signer of the transaction, which is refused otherwise, and say so on standard error (default: False)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--signing-key-vault FILE` | `CWT_SIGNING_KEY_VAULT` | `signing-key-vault` | Age vault holding the signing key |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| `--vault-identity LABEL` | `CWT_VAULT_IDENTITY` | `vault-identity` | Identity to sign with, in a vault holding several |
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key (a key not kept in a vault) |
| `--expected-key-hash HASH` | - | - | Refuse to sign unless the key opened has this key hash (56 hexadecimal characters); a flag only, no variable or configuration key sets it. Example: f3af2802b3df828e7b2f2c60d6d63cd0d0697dee1d551c6a7087a826. |
| `--allow-unlisted-key` | - | - | Sign with a key that is not a required signer of the transaction, which is refused otherwise, and say so on standard error; a flag only, no variable or configuration key sets it. Default: False. |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet sign-tx --signing-key-vault payment.age --expected-key-hash f3af2802b3df828e7b2f2c60d6d63cd0d0697dee1d551c6a7087a826 < tx.hex > signed.hex
ckeri wallet sign-tx --signing-key-vault payment.age --allow-unlisted-key < tx.hex > signed.hex
```

`sign-tx` reads only the transaction on standard input, so the one role it can prove for the key is that the key hash is among the body's required signers. A key that is not one is refused with status 21, and nothing is written, unless `--allow-unlisted-key` is given: then it signs and standard error says so. This changes the default: `sign-tx` used to sign any transaction with any key, so a caller that signs a transaction with no required signers adds `--allow-unlisted-key` or lists the key as a required signer. `--expected-key-hash` refuses a key whose hash is another, with or without the flag, and takes 56 hexadecimal characters. Neither flag has a variable or a configuration key.

## `ckeri wallet bundle`

```text
Usage: ckeri wallet bundle COMMAND

Inspect bundles of unsigned transactions

Options:
  -h, --help                 Show this help text
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Commands:
  check  Run the offline checks and the rules of a bundle file: no network, no key

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

## `ckeri wallet bundle check`

```text
Usage: ckeri wallet bundle check FILE [--network-magic N] [--rules DIR] [--rules-identity IDENTITY] [--local-overlay FILE]

Run the offline checks and the rules of a bundle file: no network, no key

Options:
  -h, --help                 Show this help text
  FILE                       Path to a bundle JSON file, version 1 or 2
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --rules DIR                Rule set package every transaction of the bundle must satisfy (a directory)
  --rules-identity IDENTITY  Identity the rule set package must have (sha256: and 64 lowercase hex digits)
  --local-overlay FILE       The signer's own overlay (Turtle) joined to the rule set package's: the payment keys it declares are shown and are checked when signing
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `FILE` | `CWT_BUNDLE` | `bundle` | Path to a bundle JSON file, version 1 or 2 |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--rules DIR` | `CWT_RULES` | `rules` | Rule set package every transaction of the bundle must satisfy (a directory) |
| `--rules-identity IDENTITY` | `CWT_RULES_IDENTITY` | `rules-identity` | Identity the rule set package must have (sha256: and 64 lowercase hex digits); a package that differs is refused |
| `--local-overlay FILE` | `CWT_LOCAL_OVERLAY` | `local-overlay` | The signer's own overlay (Turtle) joined to the rule set package's: the payment keys it declares are shown and are checked when signing |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet bundle check bundle.json
ckeri wallet bundle check bundle.json --rules operator-rules
```

The rule set is a package directory, read as the [rule set package](https://lambdasistemi.github.io/cardano-ledger-rdf/rule-set-package/) specifies. `--rules-identity` pins its identity: a package with another identity is refused, and so is a pin with no package. Standard error says which rules were applied: for the package that was read, one line that ends its identity part with whether the identity was pinned, and the vocabulary after it, or, with no rule set package, one line that says so. `cwt` does not run the examples of a package.

```
rule set: <name> <version> <identity>, identity matched, vocabulary <iri> <vocabulary version>
rule set: <name> <version> <identity>, identity not pinned, vocabulary <iri> <vocabulary version>
no rules applied
```

## `ckeri wallet create`

```text
Usage: ckeri wallet create --out FILE --network-magic N [--passphrase-fd N] [--work-factor N]

Make a new signing key in a new age vault and print its address

Options:
  -h, --help                 Show this help text
  --out FILE                 Vault file to create (example: payment.age)
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --work-factor N            Scrypt work factor, 1 to the cap (default: 18)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--out FILE` | - | - | Vault file to create; it must not exist. Example: payment.age. |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| - | `CWT_PASSPHRASE` | - | Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins |
| `--work-factor N` | `CWT_WORK_FACTOR` | `work-factor` | Scrypt work factor, 1 to the cap. Default: 18. |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet create --out alice.age --network-magic 42
```

## `ckeri wallet address`

```text
Usage: ckeri wallet address [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] --network-magic N

Print the enterprise address of a signing key on a network

Options:
  -h, --help                 Show this help text
  --signing-key-vault FILE   Age vault holding the signing key
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --vault-identity LABEL     Identity to sign with, in a vault holding several
  --signing-key FILE         Plaintext cardano-cli signing key (a key not kept in a vault)
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--signing-key-vault FILE` | `CWT_SIGNING_KEY_VAULT` | `signing-key-vault` | Age vault holding the signing key |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| - | `CWT_PASSPHRASE` | - | Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins |
| `--vault-identity LABEL` | `CWT_VAULT_IDENTITY` | `vault-identity` | Identity to sign with, in a vault holding several |
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key (a key not kept in a vault) |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet address --signing-key-vault alice.age --network-magic 42
```

## `ckeri wallet local-overlay`

```text
Usage: ckeri wallet local-overlay [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] --network-magic N

Write the overlay of a signing key for sign --local-overlay: its payer and address

Options:
  -h, --help                 Show this help text
  --signing-key-vault FILE   Age vault holding the signing key
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --vault-identity LABEL     Identity to sign with, in a vault holding several
  --signing-key FILE         Plaintext cardano-cli signing key (a key not kept in a vault)
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--signing-key-vault FILE` | `CWT_SIGNING_KEY_VAULT` | `signing-key-vault` | Age vault holding the signing key |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| - | `CWT_PASSPHRASE` | - | Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins |
| `--vault-identity LABEL` | `CWT_VAULT_IDENTITY` | `vault-identity` | Identity to sign with, in a vault holding several |
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key (a key not kept in a vault) |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

## `ckeri wallet sign`

```text
Usage: ckeri wallet sign FILE [--out DIR] [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] [--network-magic N] [--rules DIR] [--rules-identity IDENTITY] [--local-overlay FILE]

Sign the transactions of a bundle offline into detached witness files

Options:
  -h, --help                 Show this help text
  FILE                       Path to a bundle JSON file, version 1 or 2
  --out DIR                  Directory for the witness files (default: the directory of the bundle) (example: witnesses)
  --signing-key-vault FILE   Age vault holding the signing key
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --vault-identity LABEL     Identity to sign with, in a vault holding several
  --signing-key FILE         Plaintext cardano-cli signing key (a key not kept in a vault)
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --rules DIR                Rule set package every transaction of the bundle must satisfy (a directory)
  --rules-identity IDENTITY  Identity the rule set package must have (sha256: and 64 lowercase hex digits)
  --local-overlay FILE       The signer's own overlay (Turtle) joined to the rule set package's
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `FILE` | `CWT_BUNDLE` | `bundle` | Path to a bundle JSON file, version 1 or 2 |
| `--out DIR` | - | - | Directory for the witness files (default: the directory of the bundle). Example: witnesses. |
| `--signing-key-vault FILE` | `CWT_SIGNING_KEY_VAULT` | `signing-key-vault` | Age vault holding the signing key |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| - | `CWT_PASSPHRASE` | - | Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins |
| `--vault-identity LABEL` | `CWT_VAULT_IDENTITY` | `vault-identity` | Identity to sign with, in a vault holding several |
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key (a key not kept in a vault) |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--rules DIR` | `CWT_RULES` | `rules` | Rule set package every transaction of the bundle must satisfy (a directory) |
| `--rules-identity IDENTITY` | `CWT_RULES_IDENTITY` | `rules-identity` | Identity the rule set package must have (sha256: and 64 lowercase hex digits); a package that differs is refused |
| `--local-overlay FILE` | `CWT_LOCAL_OVERLAY` | `local-overlay` | The signer's own overlay (Turtle) joined to the rule set package's; it only adds names, and every payment key it declares must be the key that signs |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet sign bundle.json --signing-key-vault alice.age --out witnesses
ckeri wallet sign bundle.json --rules operator-rules --rules-identity sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 --signing-key-vault alice.age
```

If another program replaces a witness file while `sign` is rolling back after a failure, the replacement may be removed: the file is checked to be the one this command wrote just before it is removed, and not at the instant of removal.

The rule set package of `--rules` is read as the [rule set package](https://lambdasistemi.github.io/cardano-ledger-rdf/rule-set-package/) specifies, and `--rules-identity` pins its identity before the bundle, the key or the passphrase is read. The lines `sign` shows before it asks for the passphrase begin with the line that names the network and then the line that says which rules were applied, and a bundle refused by the rules is preceded, before the violations, by the line of the package that refused it:

```
rule set: <name> <version> <identity>, identity matched
rule set: <name> <version> <identity>, identity not pinned
no rules applied
```

The first is for a package whose identity was pinned, the second for one that nothing pinned, the third when no rule set package was given.

## `ckeri wallet submit`

```text
Usage: ckeri wallet submit FILE [--witnesses PATH] --koios-url URL [--koios-token-file FILE] [--network-time DIR] --network-magic N [--receipt FILE] [--json] [--confirm-timeout SECONDS]

Send a signed bundle and print its receipt; running it again sends only the rest

Options:
  -h, --help                 Show this help text
  FILE                       Path to a bundle JSON file, version 1 or 2
  --witnesses PATH           A witness file written by sign, or a directory of them, where a file that fits no transaction of the bundle, carries a key none needs, or is for a transaction already on the chain is named on standard error and set aside (default: <transaction identity>.witness in the directory of the bundle, for each of its transactions) (example: witnesses)
  --koios-url URL            Base URL of the Koios API used to read the chain and to submit (example: https://preprod.koios.rest/api/v1)
  --koios-token-file FILE    File holding a Koios bearer token
  --network-time DIR         Directory of pinned network time, for the reads that convert slots and times
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --receipt FILE             Also write the JSON receipt to FILE, created before anything is sent and not to exist already, and when everything was sent and the copy cannot be completed submit ends with status 26: the whole receipt is still on standard output and standard error names the file (example: receipt.json)
  --json                     Print the JSON receipt, as it is printed when standard output is not a terminal, instead of the summary of the run, one fact per line, that a terminal gets by default
  --confirm-timeout SECONDS  How long an accepted transaction may wait to be seen on the chain, in seconds, and the run ends with status 13: the transaction was accepted and not seen on the chain in time, and a failed read of the chain is tried again until --confirm-timeout runs out, and with status 15: the answer to the submission itself failed or was not understood, so run submit on the bundle again (default: 600)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `FILE` | `CWT_BUNDLE` | `bundle` | Path to a bundle JSON file, version 1 or 2 |
| `--witnesses PATH` | - | - | A witness file written by sign, or a directory of them, where a file that fits no transaction of the bundle, carries a key none needs, or is for a transaction already on the chain is named on standard error and set aside (default: <transaction identity>.witness in the directory of the bundle, for each of its transactions); a file given by name must fit; give it once for each. Example: witnesses. |
| `--koios-url URL` | `CWT_KOIOS_URL` | `koios-url` | Base URL of the Koios API used to read the chain and to submit. Example: https://preprod.koios.rest/api/v1. |
| `--koios-token-file FILE` | `CWT_KOIOS_TOKEN_FILE` | `koios-token-file` | File holding a Koios bearer token; its contents are never printed |
| `--network-time DIR` | `CWT_NETWORK_TIME` | `network-time` | Directory of pinned network time, for the reads that convert slots and times; submit does not read it |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--receipt FILE` | - | - | Also write the JSON receipt to FILE, created before anything is sent and not to exist already, and when everything was sent and the copy cannot be completed submit ends with status 26: the whole receipt is still on standard output and standard error names the file. Example: receipt.json. |
| `--json` | - | - | Print the JSON receipt, as it is printed when standard output is not a terminal, instead of the summary of the run, one fact per line, that a terminal gets by default |
| `--confirm-timeout SECONDS` | `CWT_CONFIRM_TIMEOUT` | `confirm-timeout` | How long an accepted transaction may wait to be seen on the chain, in seconds, and the run ends with status 13: the transaction was accepted and not seen on the chain in time, and a failed read of the chain is tried again until --confirm-timeout runs out, and with status 15: the answer to the submission itself failed or was not understood, so run submit on the bundle again. Default: 600. |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet submit bundle.json --witnesses witnesses --koios-url https://preprod.koios.rest/api/v1 --network-magic 1
```

`submit` prints the receipt of the run on standard output. When standard output is a terminal and `--json` is not given it prints a summary, one fact per line: the outcome of the run and its reason when it has one, the hash of the bundle file it sent, and a line for each transaction of the bundle, in its order, with its identity, its outcome and, when confirmed, how (sent or found) and its point. For a run that sent the first transaction and found the second on the chain:

```console
outcome: success
bundle: 5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b
transaction a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1: confirmed (sent) at slot 1234567, confirmations 1
transaction b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2: confirmed (found) at slot 1234569, confirmations 3
```

When standard output is not a terminal, in a pipe or a file, `submit` prints the JSON receipt, one line, which is what a script reads; the same run prints:

```json
{"bundleHash":"5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b5b","outcome":"success","transactions":[{"chainPoint":{"blockHash":"c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3","slot":1234567},"claims":["pays 10 ada to the treasury"],"confirmations":1,"how":"sent","identity":"a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1","outcome":"confirmed"},{"chainPoint":{"blockHash":"d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4","slot":1234569},"claims":["pays 5 ada to the vault"],"confirmations":3,"how":"found","identity":"b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2","outcome":"confirmed"}]}
```

`--json` prints the JSON receipt at a terminal too. `--receipt FILE` writes the JSON receipt to the file in every case, and the statuses are the same whatever is printed; when the copy was asked for and could not be completed (status 26 when everything was sent), `submit` prints the JSON receipt at a terminal too, so that nothing is lost. The summary does not carry what the builder claims each transaction does, nor the answer of the ledger to a refused transaction: the JSON receipt does.

## `ckeri wallet send`

```text
Usage: ckeri wallet send [--to RECIPIENT] [--yes] [--bundle FILE] [--from ADDRESS] [--signing-key-vault FILE [--passphrase-fd N] [--vault-identity LABEL] | --signing-key FILE] --koios-url URL [--koios-token-file FILE] [--network-time DIR] --network-magic N [--confirm-timeout SECONDS]

Pay ada and tokens from the wallet, or write the bundle for a key held elsewhere

Options:
  -h, --help                 Show this help text
  --to RECIPIENT             Who is paid, at least one, once for each: ADDRESS AMOUNT ada (up to six decimals) or lovelace, then any tokens as + QUANTITY POLICY.NAME in hex, and anything send itself refuses ends with status 27: nothing was signed, sent or written, and it pays from plain outputs and outputs holding tokens, leaving alone every output that carries a reference script or a datum (example: 'addr_test1... 5 ada + 3 POLICYHEX.NAMEHEX')
  --yes                      Go on without asking on the terminal (default: False)
  --bundle FILE              Write a bundle for sign and submit to FILE, which must not exist, and open no vault: version 2 carrying the transactions that produced the inputs, or version 1 when they cannot be read
  --from ADDRESS             The address of the wallet that pays, whose key hash is the signer of the bundle
  --signing-key-vault FILE   Age vault holding the signing key
  --passphrase-fd N          Read the passphrase from the inherited descriptor N (default: ask on /dev/tty)
  --vault-identity LABEL     Identity to sign with, in a vault holding several
  --signing-key FILE         Plaintext cardano-cli signing key (a key not kept in a vault)
  --koios-url URL            Base URL of the Koios API used to read the chain and to submit (example: https://preprod.koios.rest/api/v1)
  --koios-token-file FILE    File holding a Koios bearer token
  --network-time DIR         Directory of pinned network time, for the reads that convert slots and times
  --network-magic N          Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network)
  --confirm-timeout SECONDS  How long an accepted transaction may wait to be seen on the chain, in seconds, and the run ends with status 13: the transaction was accepted and not seen on the chain in time, and a failed read of the chain is tried again until --confirm-timeout runs out, and with status 15: the answer to the submission itself failed or was not understood, so check the transaction named in the receipt on the chain before sending the payment again (default: 600)
  --wallet-config FILE_PATH  Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml)

Variables and configuration keys: https://lambdasistemi.github.io/cardano-wallet-tools/wallet/
```

| option | environment variable | configuration key | description |
|---|---|---|---|
| `--to RECIPIENT` | - | - | Who is paid, at least one, once for each: ADDRESS AMOUNT ada (up to six decimals) or lovelace, then any tokens as + QUANTITY POLICY.NAME in hex, and anything send itself refuses ends with status 27: nothing was signed, sent or written, and it pays from plain outputs and outputs holding tokens, leaving alone every output that carries a reference script or a datum. Example: 'addr_test1... 5 ada + 3 POLICYHEX.NAMEHEX'. |
| `--yes` | - | - | Go on without asking on the terminal; without it and with no terminal send refuses. Default: False. |
| `--bundle FILE` | - | - | Write a bundle for sign and submit to FILE, which must not exist, and open no vault: version 2 carrying the transactions that produced the inputs, or version 1 when they cannot be read; it needs --from |
| `--from ADDRESS` | - | - | The address of the wallet that pays, whose key hash is the signer of the bundle |
| `--signing-key-vault FILE` | `CWT_SIGNING_KEY_VAULT` | `signing-key-vault` | Age vault holding the signing key |
| `--passphrase-fd N` | - | - | Read the passphrase from the inherited descriptor N (default: ask on /dev/tty) |
| - | `CWT_PASSPHRASE` | - | Vault passphrase for a development network only; refused on mainnet, preprod and preview and when empty; --passphrase-fd wins |
| `--vault-identity LABEL` | `CWT_VAULT_IDENTITY` | `vault-identity` | Identity to sign with, in a vault holding several |
| `--signing-key FILE` | `CWT_SIGNING_KEY` | `signing-key` | Plaintext cardano-cli signing key (a key not kept in a vault) |
| `--koios-url URL` | `CWT_KOIOS_URL` | `koios-url` | Base URL of the Koios API used to read the chain and to submit. Example: https://preprod.koios.rest/api/v1. |
| `--koios-token-file FILE` | `CWT_KOIOS_TOKEN_FILE` | `koios-token-file` | File holding a Koios bearer token; its contents are never printed |
| `--network-time DIR` | `CWT_NETWORK_TIME` | `network-time` | Directory of pinned network time, for the reads that convert slots and times; submit does not read it |
| `--network-magic N` | `CWT_NETWORK_MAGIC` | `network-magic` | Network magic of the network (764824073 mainnet, 1 preprod, 2 preview, 42 a development network) |
| `--confirm-timeout SECONDS` | `CWT_CONFIRM_TIMEOUT` | `confirm-timeout` | How long an accepted transaction may wait to be seen on the chain, in seconds, and the run ends with status 13: the transaction was accepted and not seen on the chain in time, and a failed read of the chain is tried again until --confirm-timeout runs out, and with status 15: the answer to the submission itself failed or was not understood, so check the transaction named in the receipt on the chain before sending the payment again. Default: 600. |
| `--wallet-config FILE_PATH` | `CWT_CONFIG_FILE` | - | Wallet configuration file (default: $XDG_CONFIG_HOME/cwt/config.yaml) |

Example:

```sh
ckeri wallet send --to 'addr_test1... 5 ada' --signing-key-vault payment.age --koios-url https://preprod.koios.rest/api/v1 --network-magic 1
```

A payment the wallet cannot cover is refused with status 27, and standard error says where the wallet's ada is: the ada and the number of outputs in each group, one line for each group that has an output, then what `send` can spend. `send` spends plain outputs and outputs holding tokens, and leaves alone every output that carries a reference script or a datum, at any amount. For an address that holds 527.9 ada, of which 61.4 ada is in outputs `send` can spend:

```
cwt: the wallet cannot cover the payment: short by 999939.952119 ada (1.352119 ada of it is the minimum ada of the outputs and the fee)
cwt: the wallet holds 527.900000 ada in 12 outputs:
cwt:   plain outputs: 59.100000 ada in 3 outputs
cwt:   outputs holding tokens: 2.300000 ada in 2 outputs
cwt:   outputs carrying a reference script: 460.800000 ada in 4 outputs
cwt:   outputs carrying a datum and no reference script: 5.700000 ada in 3 outputs
cwt: send can spend 61.400000 ada, in the plain outputs and the outputs holding tokens; it leaves alone the outputs carrying a reference script or a datum
```

The balance a provider shows for the address includes the outputs `send` leaves alone, so it is more than `send` can spend.

## Exit statuses

| status | meaning |
|---|---|
| 0 | the command did what it was asked |
| 1 | the command line could not be read: opt-env-conf's own message on standard error, nothing done |
| 20 | seal refused: no vault was created |
| 21 | sign-tx refused: no signed transaction was written |
| 22 | bundle check refused: the file could not be read, the rule set package was refused or has another identity than the one pinned, or a check or a rule failed; one line per failure on standard error |
| 23 | create refused: no vault was made |
| 24 | address refused: no address was printed |
| 28 | local-overlay refused: no overlay was written |
| 25 | sign refused: no witness file was written, or the witness files that standard error names were written and could not be removed |
| 27 | send refused: nothing was signed, sent or written; standard error says why |
| 10 | submit refused before anything was sent: the bundle, a witness, the network or the plan is at fault |
| 11 | submit stopped: the ledger refused a transaction, which the receipt names |
| 12 | submit could not read the provider, or its network is not known: nothing was sent after the failure |
| 13 | send or submit stopped: a transaction was accepted and not seen on the chain in time; a failed read of the chain is tried again until --confirm-timeout runs out; it is not sent again in the run |
| 15 | send or submit stopped partway: the answer to the submission itself failed or was not understood, so the outcome of the transaction is not known; for submit, run it on the bundle again; for send to the chain, check the transaction named in the receipt on the chain before sending the payment again |
| 26 | submit sent everything and the copy of the receipt in the file of --receipt was not completed: standard output holds the whole receipt |

