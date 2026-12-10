//// The application validator: the creation of the configuration record of a
//// registry, and the refusal of everything else at this revision.
////
//// Every refusal is one change to a perfect transaction that the same
//// validator accepts, and returns `False` (it does not crash), so a refusal
//// cannot be an artefact of the fixture.
////
//// ## Layers
//// - hand-built transactions: one mutation per guard of the Lean
////   `createConfiguration` (the registry the seed opens with this application,
////   the configuration minted once, the record without a stake credential), of
////   the mint accounting and of the spend refusal `recordsUnspent`;
//// - the generated Lean rows `configuration-created`,
////   `configuration-with-retraction`, `configuration-foreign-application`,
////   `configuration-staked`, `configuration-minted-twice` and
////   `configuration-created-twice`, whose verdicts come from the vectors.
////
//// The names a creation checks are the generated vectors', recomputed by the
//// generator over the Lean preimage layout, never read back from the code under
//// test.

use aiken/builtin
use aiken/collection/list
use cardano/assets.{add, from_lovelace}
use cardano/transaction.{
  InlineDatum, Input, NoDatum, Output, OutputReference, Transaction, placeholder,
}
use cardano_keri/application/action.{
  Action, CreateConfiguration, FoldRegistration, FoldTermination,
  ReturnRegistration, SpendAction,
}
use cardano_keri/application/configuration_vectors as vectors
use cardano_keri/application/held.{
  ApplicationParameters, Configuration, JointConfiguration,
}
use cardano_keri/application/row_vectors as rows
use cardano_keri/testing/keri_application_fixture.{
  Deployment, application_address, creation, foreign_registry, genesis, keri,
  key_address, mint_of, other_application, parameters, record, record_of,
  registry_deployment, seed_input, staked_record, staked_record_by_pointer,
  token, with_record,
}
use keri_application
use singular_state/preimage.{
  RegistryIdentity, configuration_token_name, state_token_name,
}

/// Run the mint handler of the application as `deployment.application`.
fn mint(deployment: Deployment, action: Action, tx: Transaction) -> Bool {
  mint_all(deployment, [action], tx)
}

/// The same, with the whole list of actions of the redeemer.
fn mint_all(
  deployment: Deployment,
  actions: List<Action>,
  tx: Transaction,
) -> Bool {
  keri_application.keri_application.mint(
    vectors.state_hash,
    rows.attestation_hash,
    rows.minimum_deposit,
    rows.initial_floor,
    rows.network_id,
    rows.checkpoint_minimum_ada,
    rows.termination_carrier,
    actions,
    deployment.application,
    tx,
  )
}

/// Any value as Plutus Data.
fn to_data(value: Data) -> Data {
  value
}

/// Run the spend handler of the application over `input`.
fn spend(
  datum: Option<Data>,
  redeemer: SpendAction,
  input: OutputReference,
  tx: Transaction,
) -> Bool {
  keri_application.keri_application.spend(
    vectors.state_hash,
    rows.attestation_hash,
    rows.minimum_deposit,
    rows.initial_floor,
    rows.network_id,
    rows.checkpoint_minimum_ada,
    rows.termination_carrier,
    datum,
    redeemer,
    input,
    tx,
  )
}

// ---- the perfect transactions -------------------------------------------------

/// Lean row `configuration-created`.
test row_configuration_created() {
  mint(keri(), creation(keri(), 0), genesis(keri())) == vectors.configuration_created
}

/// The same scenario for another application is accepted under its own
/// state policy: `state(A)` is computed for each application, not fixed.
test another_application_creates_under_its_own_state_policy() {
  mint(
    other_application(),
    creation(other_application(), 0),
    genesis(other_application()),
  )
}

// ---- I1: created in the registry's genesis -----------------------------------

test refuses_when_the_seed_is_not_spent() {
  let tx = Transaction { ..genesis(keri()), inputs: [] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_when_the_seed_is_spent_twice() {
  let tx = Transaction {
    ..genesis(keri()),
    inputs: [seed_input(keri().seed), seed_input(keri().seed)],
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_when_the_state_token_is_not_minted() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of([(keri().application, keri().configuration_name, 1)]),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_when_the_state_token_is_minted_twice() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 2),
        (keri().application, keri().configuration_name, 1),
      ],
    ),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_registry_not_named_from_the_seed() {
  // A perfect genesis for a registry whose name is not the hash of the seed's
  // preimage: the state token and the configuration token carry that name.
  let deployment = registry_deployment(
    RegistryIdentity {
      ..keri().registry,
      name: vectors.foreign_configuration_name,
    },
  )
  !mint(deployment, creation(deployment, 0), genesis(deployment))
}

test refuses_when_the_configuration_token_is_not_minted() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of([(keri().registry.policy, keri().registry.name, 1)]),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_when_the_configuration_token_is_minted_twice() {
  // The record holds the token once; only the mint says twice.
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 2),
      ],
    ),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_holding_the_configuration_token_twice() {
  // The mint says once; only the record holds the token twice.
  let tx = Transaction {
    ..genesis(keri()),
    outputs: [
      record(
        application_address(keri().application),
        InlineDatum(
          Configuration {
            parameters: parameters(),
            checkpoint_credential: vectors.checkpoint_credential,
          },
        ),
        token(keri().application, keri().configuration_name, 2),
      ),
    ],
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_holding_another_asset() {
  let output = record(
    application_address(keri().application),
    InlineDatum(
      Configuration {
        parameters: parameters(),
        checkpoint_credential: vectors.checkpoint_credential,
      },
    ),
    token(keri().application, keri().configuration_name, 1)
      |> add("other", "token", 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_outside_the_application_address() {
  let output = record(
    key_address(),
    InlineDatum(
      Configuration {
        parameters: parameters(),
        checkpoint_credential: vectors.checkpoint_credential,
      },
    ),
    token(keri().application, keri().configuration_name, 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_at_another_application_address() {
  let output = record(
    application_address(vectors.foreign_application_policy),
    InlineDatum(
      Configuration {
        parameters: parameters(),
        checkpoint_credential: vectors.checkpoint_credential,
      },
    ),
    token(keri().application, keri().configuration_name, 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_without_a_datum() {
  let output = record(
    application_address(keri().application),
    NoDatum,
    token(keri().application, keri().configuration_name, 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_whose_datum_is_not_a_configuration() {
  let output = record(
    application_address(keri().application),
    InlineDatum(42),
    token(keri().application, keri().configuration_name, 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_record_carrying_another_registrys_token() {
  let output = record(
    application_address(keri().application),
    InlineDatum(
      Configuration {
        parameters: parameters(),
        checkpoint_credential: vectors.checkpoint_credential,
      },
    ),
    token(keri().application, vectors.foreign_configuration_name, 1),
  )
  let tx = Transaction { ..genesis(keri()), outputs: [output] }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_when_the_named_output_is_not_the_record() {
  let decoy = record(key_address(), NoDatum, from_lovelace(0))
  let tx = Transaction {
    ..genesis(keri()),
    outputs: [decoy, record_of(keri(), parameters())],
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test accepts_the_record_at_the_index_it_names() {
  let decoy = record(key_address(), NoDatum, from_lovelace(0))
  let tx = Transaction {
    ..genesis(keri()),
    outputs: [decoy, record_of(keri(), parameters())],
  }
  mint(keri(), creation(keri(), 1), tx)
}

test refuses_an_index_past_the_outputs() {
  !mint(keri(), creation(keri(), 1), genesis(keri()))
}

test refuses_a_negative_index() {
  !mint(keri(), creation(keri(), -1), genesis(keri()))
}

// ---- I2: no retraction window -------------------------------------------------

/// Lean row `configuration-with-retraction`: retract time 1.
test row_configuration_with_retraction() {
  let tx = Transaction {
    ..genesis(keri()),
    outputs: [
      record_of(
        keri(),
        ApplicationParameters { ..parameters(), retract_time: 1 },
      ),
    ],
  }
  mint(keri(), creation(keri(), 0), tx) == vectors.configuration_with_retraction
}

test refuses_any_other_retract_time() {
  list.all(
    [-1, 2, 5, 1_000_000],
    fn(retract_time) {
      let tx = Transaction {
        ..genesis(keri()),
        outputs: [
          record_of(
            keri(),
            ApplicationParameters { ..parameters(), retract_time },
          ),
        ],
      }
      !mint(keri(), creation(keri(), 0), tx)
    },
  )
}

// ---- I7: the parameters are naturals ---------------------------------------------

/// A record that differs from the perfect one by the parameters only.
fn with_parameters(parameters: ApplicationParameters) -> Transaction {
  Transaction { ..genesis(keri()), outputs: [record_of(keri(), parameters)] }
}

test refuses_a_negative_registration_cost() {
  let tx = with_parameters(
    ApplicationParameters { ..parameters(), registration_cost: -1 },
  )
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_negative_minimum_tip() {
  let tx = with_parameters(
    ApplicationParameters { ..parameters(), minimum_tip: -1 },
  )
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_negative_process_time() {
  let tx = with_parameters(
    ApplicationParameters { ..parameters(), process_time: -1 },
  )
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_negative_booking_width() {
  let tx = with_parameters(
    ApplicationParameters { ..parameters(), booking_width: -1 },
  )
  !mint(keri(), creation(keri(), 0), tx)
}

/// Zero is a natural: every field at zero (retract time is zero by the Lean rule)
/// is accepted, so the refusals above are about the sign and nothing else.
test accepts_parameters_at_zero() {
  let tx = with_parameters(
    ApplicationParameters {
      registration_cost: 0,
      minimum_tip: 0,
      process_time: 0,
      retract_time: 0,
      booking_width: 0,
    },
  )
  mint(keri(), creation(keri(), 0), tx)
}

// ---- the registry is the one the seed opens with this application -------------

/// Lean row `configuration-foreign-application`: the state token is named from
/// the seed and another application's policy.
test row_configuration_foreign_application() {
  mint(
    foreign_registry(),
    creation(foreign_registry(), 0),
    genesis(foreign_registry()),
  ) == vectors.configuration_foreign_application
}

test refuses_a_name_from_another_seed() {
  let deployment = registry_deployment(
    RegistryIdentity {
      ..keri().registry,
      name: vectors.other_seed_registry_name,
    },
  )
  !mint(deployment, creation(deployment, 0), genesis(deployment))
}

test refuses_the_name_the_seed_alone_gives() {
  let deployment = registry_deployment(
    RegistryIdentity {
      ..keri().registry,
      name: vectors.seed_only_registry_name,
    },
  )
  !mint(deployment, creation(deployment, 0), genesis(deployment))
}

test refuses_an_arbitrary_state_policy() {
  // A perfect genesis for a registry under a policy that is not the release's
  // state script.
  let deployment = registry_deployment(
    RegistryIdentity { ..keri().registry, policy: vectors.foreign_state_policy },
  )
  !mint(deployment, creation(deployment, 0), genesis(deployment))
}

test refuses_the_state_policy_of_another_application() {
  let deployment = registry_deployment(
    RegistryIdentity {
      ..keri().registry,
      policy: vectors.other_application_policy,
    },
  )
  !mint(deployment, creation(deployment, 0), genesis(deployment))
}

/// The action names no registry: with the same transaction, another seed
/// opens another registry and the transaction no longer fits it.
test the_registry_is_derived_from_the_seed_the_action_names() {
  let other = CreateConfiguration { seed: vectors.other_seed, output_index: 0 }
  !mint(keri(), other, genesis(keri()))
}

// ---- the configuration token is minted once ----------------------------------

/// Lean row `configuration-minted-twice`.
test row_configuration_minted_twice() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 2),
      ],
    ),
  }
  mint(keri(), creation(keri(), 0), tx) == vectors.configuration_minted_twice
}

/// Lean row `configuration-created-twice`: two creation actions for the one
/// registry, one token minted for each (the mint accounting counts two
/// creations and one token).
test row_configuration_created_twice() {
  mint_all(keri(), [creation(keri(), 0), creation(keri(), 0)], genesis(keri())) == vectors.configuration_created_twice
}

test refuses_two_creations_with_the_mint_of_two() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 2),
      ],
    ),
  }
  !mint_all(keri(), [creation(keri(), 0), creation(keri(), 0)], tx)
}

/// Two otherwise valid records at distinct output indexes, one creation action
/// for each, the same seed, and a mint of two configuration tokens for the
/// registry: the accounting of the mint is satisfied (two creations, two
/// tokens), so the refusal is the quantity guard of the creation.
test refuses_two_creations_for_one_registry_into_two_records_minting_two() {
  let tx = genesis(keri())
  expect [record] = tx.outputs
  let doubled = Transaction {
    ..tx,
    outputs: [record, record],
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 2),
      ],
    ),
  }
  !mint_all(keri(), [creation(keri(), 0), creation(keri(), 1)], doubled)
}

// ---- the configuration record has no stake credential ------------------------

/// Lean row `configuration-staked`.
test row_configuration_staked() {
  mint(keri(), creation(keri(), 0), with_record(staked_record(keri()))) == vectors.configuration_staked
}

test refuses_a_staked_record_by_pointer() {
  let tx = with_record(staked_record_by_pointer(keri()))
  !mint(keri(), creation(keri(), 0), tx)
}

// ---- I6: nothing else is minted under the application policy ----------------

test refuses_a_second_token_under_the_application_policy() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 1),
        (keri().application, "extra", 1),
      ],
    ),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_burn_under_the_application_policy_beside_the_creation() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, keri().configuration_name, 1),
        (keri().application, "extra", -1),
      ],
    ),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

test refuses_a_creation_of_the_configuration_token_of_another_registry() {
  let tx = Transaction {
    ..genesis(keri()),
    mint: mint_of(
      [
        (keri().registry.policy, keri().registry.name, 1),
        (keri().application, vectors.foreign_configuration_name, 1),
      ],
    ),
  }
  !mint(keri(), creation(keri(), 0), tx)
}

// ---- I5: no input at the application address is spent ------------------------

fn record_reference() -> OutputReference {
  OutputReference { transaction_id: #"aa", output_index: 0 }
}

fn every_redeemer() -> List<SpendAction> {
  [
    FoldRegistration { holding_index: 0 },
    ReturnRegistration,
    FoldTermination { registry: keri().registry, key: #"01" },
  ]
}

fn joint_record() -> Output {
  let plain = record_of(keri(), parameters())
  let joint: Data = JointConfiguration {
    parameters: parameters(),
    checkpoint_credential: vectors.checkpoint_credential,
    max_equivocators: 1,
  }
  Output { ..plain, datum: InlineDatum(joint) }
}

fn plain_datum() -> Data {
  let plain: Data = Configuration {
    parameters: parameters(),
    checkpoint_credential: vectors.checkpoint_credential,
  }
  plain
}

/// A configuration record, plain or joint, is never spent: whatever the
/// redeemer and whatever the datum the ledger hands the handler.
test refuses_to_spend_a_configuration_record_with_every_redeemer() {
  let plain = record_of(keri(), parameters())
  list.all(
    [plain, joint_record()],
    fn(output) {
      let tx = Transaction {
        ..placeholder,
        inputs: [Input { output_reference: record_reference(), output }],
      }
      list.all(
        every_redeemer(),
        fn(redeemer) {
          !spend(None, redeemer, record_reference(), tx) && !spend(
            Some(plain_datum()),
            redeemer,
            record_reference(),
            tx,
          )
        },
      )
    },
  )
}

test refuses_to_spend_an_input_without_a_datum() {
  let spent = Input {
    output_reference: record_reference(),
    output: record(
      application_address(keri().application),
      NoDatum,
      from_lovelace(0),
    ),
  }
  let tx = Transaction { ..placeholder, inputs: [spent] }
  !spend(None, ReturnRegistration, record_reference(), tx)
}

test refuses_to_spend_in_the_transaction_that_creates_a_record() {
  let spent = Input {
    output_reference: record_reference(),
    output: record_of(keri(), parameters()),
  }
  let tx = genesis(keri())
  let tx = Transaction { ..tx, inputs: [spent, ..tx.inputs] }
  !spend(
    Some(
      to_data(
        Configuration {
          parameters: parameters(),
          checkpoint_credential: vectors.checkpoint_credential,
        },
      ),
    ),
    ReturnRegistration,
    record_reference(),
    tx,
  )
}

// ---- the generated constants agree with the public Singular names ------------

test the_registry_name_is_the_public_state_name_of_the_seed_and_the_application() {
  vectors.registry_name == state_token_name(
    vectors.seed,
    vectors.application_policy,
  ) && vectors.foreign_registry_name == state_token_name(
    vectors.seed,
    vectors.foreign_application_policy,
  ) && vectors.other_seed_registry_name == state_token_name(
    vectors.other_seed,
    vectors.application_policy,
  )
}

test the_configuration_name_is_the_public_configuration_name() {
  vectors.configuration_name == configuration_token_name(keri().registry)
}

test the_foreign_configuration_name_is_the_public_configuration_name() {
  vectors.foreign_configuration_name == configuration_token_name(
    foreign_registry().registry,
  )
}

fn joint_genesis(fault_bound: Int) -> Bool {
  let deployment = keri()
  let tx = genesis(deployment)
  expect [output] = tx.outputs
  let terms: Data = parameters()
  let checkpoint: Data = vectors.checkpoint_credential
  let raw = builtin.constr_data(
    2,
    [terms, checkpoint, builtin.i_data(fault_bound)],
  )
  let configured = Output { ..output, datum: InlineDatum(raw) }
  mint(
    deployment,
    creation(deployment, 0),
    Transaction { ..tx, outputs: [configured] },
  )
}

test joint_genesis_records_zero_faults() {
  joint_genesis(0)
}

test joint_genesis_records_one_fault() {
  joint_genesis(1)
}

test joint_genesis_refuses_negative_faults() {
  !joint_genesis(-1)
}
