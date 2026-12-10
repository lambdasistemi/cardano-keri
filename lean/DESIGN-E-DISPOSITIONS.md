# Registry creation under Singular design E: contract dispositions

Issue #698. Singular `9607477bd` names a registry's state token from the seed **and the
application** it is opened with, adds a locator token that records the opening, and makes the
application's configuration token part of the genesis. KERI's model follows it. Each reviewed
contract that this changes is listed with what changed; the contracts that state the new
behaviour are in `lean/CardanoKeri/ApplicationCreationGoals.lean` and `ConsumerGoals.lean`
(`different_applications_distinct`).

## Removed

| Contract | Why |
| --- | --- |
| `configuration_refuses_foreign_registry` | A creation no longer names its registry: the registry is derived from the seed and the release's application (`openedRegistry`), so a creation for a registry of another state policy cannot be stated. Its replacements are `creation_registry_is_derived_from_seed`, `creation_refuses_unminted_state`, `creation_refuses_other_opening` and `creation_refuses_foreign_state_policy`. |

## Changed

| Contract | What changed |
| --- | --- |
| `configuration_refuses_retraction` | The creation action carries a seed and no registry. |
| `booking_inversion`, `booking_refuses_application_holding`, `booking_refuses_other_holding` | The committed holding address is a full address (payment and stake credential), as in Singular. A booking requires exactly the checkpoint validator's credential with no stake credential, which is what the Aiken validator already compared. |
| `approval_binds`, `approval_ignores_network` | The registration approval commits the full holding address. The state preimage of a registry carries the application, so the approval binds the application through the registry name. |
| `delivered_credential` | Renamed `delivered_address`: a delivered holding is at the committed full address. |
| `fold_delivers_to_checkpoint_validator` | Names the delivered holding's address as well as its credential. |
| `mint_without_booking_refused` | The creation action carries a seed and no registry. |

## Added to the interpretation

`Interpretation.decodersDisjoint`: a raw application datum never decodes both as a registration
request or live holding and as a configuration record. The application datum is one sum type
on chain, so the statement is a fact of the validators; the model needs it because it keeps the
two decoders apart. It replaces the per-request premise that the fold and return theorems
carried for the new rule that a configuration record is never spent. Singular's model has no
such premise: its record is a datum category of its own (`OutputDatum.configuration`), while
KERI's records and requests are both raw application datums told apart by decoders.
