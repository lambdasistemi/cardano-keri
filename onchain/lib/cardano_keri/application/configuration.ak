//// The configuration record of a registry.
////
//// ## Responsibility
//// The decision sites of the Lean model's `configurationShape`,
//// `configurationOf`, `parametersValid` and `createConfiguration`: the record
//// that holds the request parameters and the checkpoint validator's
//// credential of a registry is created once, in the registry's genesis
//// transaction, at the application address, holding exactly its own token,
//// and is read by reference.
////
//// ## Dependencies
//// `application/held` for the records; `singular_state/preimage` for the token
//// names.
////
//// ## Assumptions
//// The first parameter of the application is the hash of the Singular state
//// script of the release: the script takes no parameter, so the hash is one
//// constant. The ledger runs the mint handler of the state script whenever
//// that policy is minted, and that handler is the public genesis rule; it
//// spends an input at most once. A configuration record exists only for a
//// registry whose state token was minted in its creation, and its token name
//// commits the whole registry (policy and name): a booking that reads the
//// record of a registry needs no other check of its state policy.
////
//// ## Invariants
//// The registry of a creation is derived from the seed: its state token is
//// named from the seed and the application's own policy, under the state
//// script of the release. The token of a configuration record is named from
//// the registry it configures and is minted once, into a record without a
//// stake credential, which is never spent. That the whole mint under the
//// application policy is accounted for is decided by `application/mint`.

use aiken/collection/list
use cardano/address.{Credential, Script}
use cardano/assets.{
  AssetName, PolicyId, from_asset, quantity_of, without_lovelace,
}
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Transaction,
}
use cardano_keri/application/held.{
  ApplicationParameters, Configuration, HeldDatum, JointConfiguration,
  held_datum,
}
use singular_state/preimage.{
  RegistryIdentity, configuration_token_name, state_token_name,
}

/// What a configuration record holds: the request parameters of the registry
/// and the credential of the checkpoint validator where its checkpoints live.
pub type Record {
  parameters: ApplicationParameters,
  checkpoint_credential: Credential,
  max_equivocators: Option<Int>,
}

/// Model `parametersValid`: a KERI registry has no retraction window. The Lean
/// fields are naturals, so each integer field of the record is at least zero.
pub fn parameters_valid(parameters: ApplicationParameters) -> Bool {
  and {
    parameters.registration_cost >= 0,
    parameters.minimum_tip >= 0,
    parameters.process_time >= 0,
    parameters.booking_width >= 0,
    parameters.retract_time == 0,
  }
}

fn holds_configuration(
  application_policy: PolicyId,
  name: AssetName,
  output: Output,
) -> Bool {
  and {
    output.address.payment_credential == Script(application_policy),
    output.address.stake_credential == None,
    without_lovelace(output.value) == from_asset(application_policy, name, 1),
  }
}

/// Model `configurationShape`: the record of the configuration of `registry`
/// that `output` is, when it is one: it sits at the application address with no
/// stake credential, carries a configuration record inline, and holds exactly the one token of
/// the configuration of `registry` besides ADA.
pub fn configuration_record(
  application_policy: PolicyId,
  registry: RegistryIdentity,
  output: Output,
) -> Option<Record> {
  if holds_configuration(
    application_policy,
    configuration_token_name(registry),
    output,
  ) {
    when held_datum(output) is {
      Some(Configuration { parameters, checkpoint_credential }) ->
        Some(
          Record { parameters, checkpoint_credential, max_equivocators: None },
        )
      Some(JointConfiguration {
        parameters,
        checkpoint_credential,
        max_equivocators,
      }) ->
        if max_equivocators >= 0 {
          Some(
            Record {
              parameters,
              checkpoint_credential,
              max_equivocators: Some(max_equivocators),
            },
          )
        } else {
          None
        }
      _ -> None
    }
  } else {
    None
  }
}

/// Model `configurationOf`: the record of `registry` among the reference
/// inputs.
pub fn configuration_of(
  application_policy: PolicyId,
  registry: RegistryIdentity,
  reference_inputs: List<Input>,
) -> Option<Record> {
  when
    list.filter_map(
      reference_inputs,
      fn(input) {
        configuration_record(application_policy, registry, input.output)
      },
    )
  is {
    [record, ..] -> Some(record)
    [] -> None
  }
}

/// Genesis minted this unique token into the validated, permanently held
/// record. A protected mint reads only its own registry's token carrier.
pub fn joint_policy(
  application_policy: PolicyId,
  registry: RegistryIdentity,
  refs: List<Input>,
) -> (Credential, Int) {
  let name = configuration_token_name(registry)
  expect Some(input) = list.find(
    refs,
    fn(i) { holds_configuration(application_policy, name, i.output) },
  )
  expect InlineDatum(raw) = input.output.datum
  expect JointConfiguration(_, checkpoint, bound): HeldDatum = raw
  expect bound >= 0
  (checkpoint, bound)
}

/// Model `configurationUnspendable`: whether `held` is a configuration record,
/// plain or joint.
fn is_record(output: Output) -> Bool {
  when held_datum(output) is {
    Some(Configuration { .. }) -> True
    Some(JointConfiguration { .. }) -> True
    _ -> False
  }
}

/// Model `recordsUnspent`: no input of the transaction is a configuration
/// record at the application address. A record is created and read, never
/// spent, whatever the redeemer of the input.
pub fn configuration_unspendable(
  application_policy: PolicyId,
  inputs: List<Input>,
) -> Bool {
  list.all(
    inputs,
    fn(input) {
      !(input.output.address.payment_credential == Script(application_policy) && is_record(
        input.output,
      ))
    },
  )
}

/// Model `openedRegistry`: the registry that spending `seed` creates for an
/// application: the state token of the release's state script, named from the
/// seed and the application's own policy. The creation redeemer does not supply
/// it.
pub fn opened_registry(
  state_hash: PolicyId,
  application_policy: PolicyId,
  seed: OutputReference,
) -> RegistryIdentity {
  RegistryIdentity {
    policy: state_hash,
    name: state_token_name(seed, application_policy),
  }
}

/// Model `createConfiguration`: `output` is the configuration record of the
/// registry the seed opens for this application, created in the genesis
/// transaction of that registry: the seed is spent once, the state script mints
/// the registry's state token once, the configuration token is minted once, and
/// the parameters are valid. That the state script is invoked is the same fact
/// as its token being minted. The transaction carries one creation for the
/// registry because the configuration token is minted once here and the mint
/// accounting of `application/mint` equates the quantity minted with the
/// number of creations.
pub fn create_configuration(
  state_hash: PolicyId,
  application_policy: PolicyId,
  seed: OutputReference,
  output: Output,
  tx: Transaction,
) -> Bool {
  let registry = opened_registry(state_hash, application_policy, seed)
  and {
    when configuration_record(application_policy, registry, output) is {
      Some(record) -> parameters_valid(record.parameters)
      None -> False
    },
    list.count(tx.inputs, fn(input) { input.output_reference == seed }) == 1,
    quantity_of(tx.mint, registry.policy, registry.name) == 1,
    quantity_of(tx.mint, application_policy, configuration_token_name(registry)) == 1,
  }
}
