#!/usr/bin/env node
// Generates onchain/lib/cardano_keri/application/configuration_vectors.ak from
// lean/application-vectors.json (the configuration record and the rows
// `configuration-created`, `configuration-with-retraction`,
// `configuration-foreign-application`, `configuration-staked`,
// `configuration-minted-twice` and `configuration-created-twice` of KERI's
// application on the public Singular registry) and from the `singular_state`
// script of the pinned release.
//
//   node scripts/application-configuration-vectors.mjs            # write the module
//   node scripts/application-configuration-vectors.mjs --check    # exit 1 when the module drifts
//
// Needs `aiken` (the pinned compiler) and the staged Singular package
// (`bash onchain/stage-dependencies.sh`).
//
// The mapping of the Lean values onto Aiken values is written here, once, and
// restated in the header of the generated module:
//   application policy A_keri        -> `configuration.token.policy`
//   Lean abstract state policy       -> replaced by the release's state script hash:
//                                       the script takes no parameter, so the hash is one
//                                       constant of the release; the token names that depend
//                                       on it are recomputed here with BLAKE2b over the Lean
//                                       preimage layout
//   registry name                    -> the hash of `State { seed, application }`, recomputed
//                                       here and compared with the Lean vector's own name
//   foreign registry                 -> the registry the same seed opens with another
//                                       application policy
//   checkpoint credential            -> the script credential of the Lean address
//   row `configuration-with-retraction` -> the configuration parameters with
//                                       retractTime = 1 (checked against the row's note)
//   row `configuration-staked`       -> the record's address with a stake credential
//   row `configuration-minted-twice` -> the configuration token minted twice
//   row `configuration-created-twice` -> two creation actions for one registry
// The BLAKE2b (scripts/application-support.mjs) is independent of the Aiken
// `blake2b_*` builtins, is checked against the known digests of the empty string and
// against the Lean vector's own configuration token name.
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { aiken, blake2b, concat, hex, isHex, root, stateName, stateScriptHash, unhex } from './application-support.mjs';

const inPath = resolve(root, 'lean/application-vectors.json');
const outPath = resolve(root, 'onchain/lib/cardano_keri/application/configuration_vectors.ak');

// --- the Plutus Data layouts of the Singular preimages ----------------------
// `ApplicationConfiguration { registry }` is constructor 2 (tag 0xd87b) of the
// preimage sum; `RegistryIdentity { policy, name }` is constructor 0.
const configurationPreimage = (policy, name) => concat(
  unhex('d87b9fd8799f581c'), policy, unhex('5820'), name, unhex('ffff'));
const configurationName = (policy, name) => blake2b(configurationPreimage(policy, name), 32);

const generate = () => {
  const data = JSON.parse(readFileSync(inPath, 'utf8'));
  const cfg = data.configuration;
  if (!cfg || !isHex(cfg.token.policy, 28) || !isHex(cfg.token.name, 32) || !isHex(cfg.registryName, 32)) throw new Error('configuration record changed shape');
  const rowsById = Object.fromEntries(data.rows.map((r) => [r.id, r]));
  const rowIds = ['configuration-created', 'configuration-with-retraction', 'configuration-foreign-application', 'configuration-staked', 'configuration-minted-twice', 'configuration-created-twice'];
  const verdicts = { 'configuration-created': 'accepted', 'configuration-with-retraction': 'refused', 'configuration-foreign-application': 'refused', 'configuration-staked': 'refused', 'configuration-minted-twice': 'refused', 'configuration-created-twice': 'refused' };
  const applicationAddress = `d8799fd87a9f581c${cfg.token.policy}ffd87a80ff`;
  const staked = { 'configuration-staked': true };
  const creations = { 'configuration-created-twice': 2 };
  const minted = { 'configuration-minted-twice': 2 };
  for (const id of rowIds) {
    const row = rowsById[id];
    if (!row || row.kind !== 'configuration' || row.verdict !== verdicts[id]) throw new Error(`row ${id} changed`);
    if (row.outputs.length !== 1 || row.outputs[0].address !== applicationAddress || row.outputs[0].lovelace !== 2) throw new Error(`row ${id}: the record is not 2 lovelace at the application address`);
    if (row.inputs.length !== 0 || row.referenced !== 0 || row.donation !== 0) throw new Error(`row ${id}: unexpected inputs`);
    // The three shapes the rows differ in, each stated by the row itself.
    if ((row.outputs[0].stakeCredential !== undefined) !== (staked[id] === true)) throw new Error(`row ${id}: the stake credential of the record`);
    if (row.creations !== (creations[id] ?? 1)) throw new Error(`row ${id}: the number of creation actions`);
    const configurationMint = row.mint.find((m) => m.policy === cfg.token.policy);
    if (!configurationMint || configurationMint.name !== cfg.token.name || configurationMint.quantity !== (minted[id] ?? 1)) throw new Error(`row ${id}: the configuration mint`);
  }
  if (!/retractTime = 1/.test(rowsById['configuration-with-retraction'].note)) throw new Error('the retraction row no longer sets retractTime = 1');
  const checkpointMatch = /^d8799fd87a9f581c([0-9a-f]{56})ffd87a80ff$/.exec(cfg.checkpointCredential);
  if (!checkpointMatch) throw new Error('the checkpoint credential is not a script address without a stake credential');
  const checkpointHash = checkpointMatch[1];
  if (checkpointHash === cfg.token.policy) throw new Error('the checkpoint credential is the application');
  const p = cfg.parameters;
  for (const f of ['retractTime', 'registrationCost', 'processTime', 'minimumTip', 'bookingWidth']) if (!Number.isSafeInteger(p[f]) || p[f] < 0) throw new Error(`parameter ${f}`);
  if (p.retractTime !== 0) throw new Error('the scenario configuration has a retraction window');

  // The Lean seed: the state name of the vector is the hash of the preimage of the seed and the application.
  const approval = data.approvals[0];
  if (approval.registryName !== cfg.registryName) throw new Error('the approval vector names another registry');
  const seed = approval.input.seed;
  if (!isHex(seed.transactionId, 32) || !Number.isInteger(seed.outputIndex) || seed.outputIndex < 0 || seed.outputIndex > 22) throw new Error('seed');
  const application = unhex(cfg.token.policy);
  if (hex(stateName(seed, application)) !== cfg.registryName) throw new Error('the registry name is not the hash of the state preimage of the seed and the application');

  // The Lean abstract state policy, kept only to check the BLAKE2b layout.
  const abstractPolicy = approval.input.statePolicy;
  if (hex(configurationName(unhex(abstractPolicy), unhex(cfg.registryName))) !== cfg.token.name) throw new Error('the configuration token name of the Lean vector is not reproduced');

  // Two other application policies: the foreign application of the Lean row, and a third.
  const scriptHash = (seedNumber) => Uint8Array.from({ length: 28 }, (_, i) => (seedNumber * 37 + i * 5 + 3) % 256);
  const applications = [application, scriptHash(9), scriptHash(2)];
  const state = stateScriptHash();
  const foreignName = stateName(seed, applications[1]);
  const foreignMint = rowsById['configuration-foreign-application'].mint.find((m) => m.policy === approval.input.statePolicy);
  if (!foreignMint || foreignMint.name !== hex(foreignName)) throw new Error('the state name of the foreign application is not the one of the Lean row');
  // Names the model has no constructor for, as the refusals of the creation: another seed, and the seed alone.
  const otherSeed = { transactionId: seed.transactionId, outputIndex: seed.outputIndex + 1 };
  const otherSeedName = stateName(otherSeed, application);
  const seedOnlyName = blake2b(concat(unhex('d8799fd8799f5820'), unhex(seed.transactionId), Uint8Array.of(seed.outputIndex), unhex('ffff')), 32);

  const name = unhex(cfg.registryName);
  const configurationNames = [configurationName(state, name), configurationName(state, foreignName)];
  const flag = (b) => (b ? 'True' : 'False');
  const out = [];
  out.push(`//// Generated by scripts/application-configuration-vectors.mjs from
//// lean/application-vectors.json and the public \`singular_state\` script. Do not edit.
////
//// The configuration record of a registry of KERI's application: the Lean
//// rows \`configuration-created\`, \`configuration-with-retraction\`,
//// \`configuration-foreign-application\`, \`configuration-staked\`,
//// \`configuration-minted-twice\` and \`configuration-created-twice\`, with the real
//// state script hash.
////
//// The Lean vectors name an abstract state policy; here it is replaced by the
//// hash of the \`singular_state\` script of the pinned release, which takes no
//// parameter, and every token name that depends on it is recomputed over the
//// Lean preimage layout. The state token of a registry is named from the seed
//// and the application. The foreign registry is the registry the same seed
//// opens with another application. The retraction row is the scenario
//// parameters with a retraction time of 1.

use cardano/address.{Credential, Script}
use cardano/transaction.{OutputReference}

/// The hash of the \`singular_state\` script of the release: the parameter of the
/// application. The script takes no parameter, so this is one constant.
pub const state_hash: ByteArray = #"${hex(state)}"

/// A policy that is not the release's state script: the state policy of a
/// registry of another Singular release.
pub const foreign_state_policy: ByteArray = #"${hex(applications[1])}"

/// The application policy of the scenario: the hash of the KERI application.
pub const application_policy: ByteArray = #"${cfg.token.policy}"

/// Another application policy, and the name of the state token the same seed
/// opens with it.
pub const foreign_application_policy: ByteArray = #"${hex(applications[1])}"

pub const foreign_registry_name: ByteArray = #"${hex(foreignName)}"

/// A third application policy.
pub const other_application_policy: ByteArray = #"${hex(applications[2])}"

/// The seed the registry is created from.
pub const seed: OutputReference =
  OutputReference {
    transaction_id: #"${seed.transactionId}",
    output_index: ${seed.outputIndex},
  }

/// Another seed of the same transaction.
pub const other_seed: OutputReference =
  OutputReference {
    transaction_id: #"${otherSeed.transactionId}",
    output_index: ${otherSeed.outputIndex},
  }

/// The name of the registry's state token: the hash of the preimage of the seed
/// and the application.
pub const registry_name: ByteArray = #"${cfg.registryName}"

/// The names a creation refuses: the state token of another seed and the same
/// application, and the name the seed alone gives.
pub const other_seed_registry_name: ByteArray = #"${hex(otherSeedName)}"

pub const seed_only_registry_name: ByteArray = #"${hex(seedOnlyName)}"

/// The name of the configuration token of the registry under \`state_hash\`.
pub const configuration_name: ByteArray = #"${hex(configurationNames[0])}"

/// The name of the configuration token of the foreign registry.
pub const foreign_configuration_name: ByteArray = #"${hex(configurationNames[1])}"

/// The configuration parameters of the scenario registry.
pub const registration_cost: Int = ${p.registrationCost}

pub const minimum_tip: Int = ${p.minimumTip}

pub const process_time: Int = ${p.processTime}

pub const booking_width: Int = ${p.bookingWidth}

/// The lovelace of the record's output in every row.
pub const record_lovelace: Int = ${rowsById['configuration-created'].outputs[0].lovelace}

/// The credential of the checkpoint validator the scenario's configuration
/// record names: the Lean checkpointCredential, a script address without a
/// stake credential, as its payment credential.
pub const checkpoint_credential: Credential = Script(#"${checkpointHash}")
`);
  for (const id of rowIds) {
    const fn = id.replace(/-/g, '_');
    out.push(`/// Row \`${id}\`: ${rowsById[id].note}. Accepted: ${flag(verdicts[id] === 'accepted')}.
pub const ${fn}: Bool = ${flag(verdicts[id] === 'accepted')}
`);
  }
  const text = out.join('\n');
  // `aiken fmt` canonicalises the module, so that the committed module and the format check agree.
  const work = mkdtempSync(join(tmpdir(), 'application-fmt-'));
  try {
    writeFileSync(join(work, 'configuration_vectors.ak'), text);
    aiken(work, 'fmt', 'configuration_vectors.ak');
    return readFileSync(join(work, 'configuration_vectors.ak'), 'utf8');
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
};

const generated = generate();
if (process.argv.includes('--check')) {
  const committed = existsSync(outPath) ? readFileSync(outPath, 'utf8') : '';
  if (committed !== generated) {
    console.error(`${outPath} drifts from lean/application-vectors.json and the public singular_state script`);
    process.exit(1);
  }
  console.log('application configuration vectors: no drift');
} else {
  writeFileSync(outPath, generated);
  console.log(`wrote ${outPath}`);
}
