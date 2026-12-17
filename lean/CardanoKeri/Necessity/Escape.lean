import CardanoKeri.Necessity.Steps
import CardanoKeri.ConsumerIdentity

/-! **Can an accepted transaction create a second state?**

No theorem here proves that a whole step leads only to states the model reaches, and none
proves that some step leads outside them.

Local refusals:

* an accepted transaction never spends an output at the application address that carries no
  token, so such an output is not a second request;
* a termination is booked only from an output that holds the key's one active token, so a
  forged checkpoint datum without the token starts nothing;
* a configuration record is one that holds the registry's configuration token.

Discrepancies at a rotation: the custody history fixes the successor's token and datum,
neither its address nor its lovelace. The two witnesses below show what the consumer's read
then accepts. -/

namespace CardanoKeri.Necessity

open Singular SingularApplicationHeld
open CardanoKeri.Application CardanoKeri.Application.Custody
open CardanoKeri.Checkpoint CardanoKeri.Checkpoint.Examples
open CardanoKeri.Necessity.History

set_option maxRecDepth 20000
set_option maxHeartbeats 4000000

/-! ## Local refusals -/

private theorem named_is_the_input {o : Observation} {ref : OutRef} {found input : ObservedOutput}
    (named : namedInput o ref = some found) (member : input ∈ o.inputs)
    (same : input.reference = ref) : found = input := by
  unfold namedInput at named
  split at named
  case isFalse => cases named
  case isTrue once =>
    simp only [Bool.and_eq_true, beq_iff_eq] at once
    obtain ⟨only, filtered⟩ := List.length_eq_one_iff.mp once.2
    have inside : ∀ x ∈ o.inputs, x.reference = ref → x = only := by
      intro x there eq
      have : x ∈ o.inputs.filter fun y => decide (y.reference = ref) :=
        List.mem_filter.mpr ⟨there, by simpa using eq⟩
      simpa [filtered] using this
    have foundHere := List.mem_of_find?_eq_some named
    have foundRef : found.reference = ref := by simpa using List.find?_some named
    rw [inside found foundHere foundRef, inside input member same]

private theorem tokenless_shape {asset : TokenId} {rest : List (TokenId × Nat)} {output : ObservedOutput}
    (bare : output.assets = []) : exactAssets output ((asset, 1) :: rest) = false := by
  unfold exactAssets
  rw [List.all_eq_false]
  refine ⟨asset, by simp [bare], ?_⟩
  simp [quantity, bare]
  try omega

/-- **A token-less output at the application address is dead.** No accepted transaction
spends it: it is not a request, a booked termination or a record that a later step reads. -/
theorem tokenless_application_input_refused (i : Interpretation) (env : Application.Env)
    (rp : CardanoKeri.Registry.Params) (cp : CardanoKeri.Checkpoint.Params)
    (release : PublishedRelease) (o : Observation) (input : ObservedOutput)
    (member : input ∈ o.inputs) (guarded : input.credential = release.applicationCredential)
    (bare : input.assets = []) : accepted i env rp cp release o = false := by
  cases ok : accepted i env rp cp release o with
  | false => rfl
  | true =>
    exfalso
    simp only [accepted, Bool.and_eq_true] at ok
    obtain ⟨⟨⟨⟨⟨_, covered⟩, acted⟩, _⟩, _⟩, _⟩ := ok
    have := List.all_eq_true.mp covered input member
    simp only [guarded, bne_self_eq_false, Bool.false_or] at this
    obtain ⟨step, listed, names⟩ := List.any_eq_true.mp this
    have names : step.input? = some input.reference := by simpa using names
    have runs := List.all_eq_true.mp acted step listed
    cases step with
    | createConfiguration => cases names
    | bookRegistration => cases names
    | bookTermination => cases names
    | foldTermination ref registry key =>
      have same : input.reference = ref := (Option.some.inj names).symm
      simp only [Application.action] at runs
      split at runs
      case h_2 => cases runs
      case h_1 found named =>
        rw [named_is_the_input named member same] at runs
        simp [spendTermination, terminationShape, tokenless_shape bare] at runs
    | foldRegistration ref holding =>
      have same : input.reference = ref := (Option.some.inj names).symm
      simp only [Application.action] at runs
      split at runs
      case h_2 => cases runs
      case h_1 found named =>
        rw [named_is_the_input named member same] at runs
        split at runs
        case h_2 => cases runs
        case h_1 data _ =>
          simp only [spendRegistration] at runs
          split at runs
          case h_1 => cases runs
          case h_2 =>
            simp [registrationShape, tokenless_shape bare] at runs
    | returnRegistration ref =>
      have same : input.reference = ref := (Option.some.inj names).symm
      simp only [Application.action] at runs
      split at runs
      case h_2 => cases runs
      case h_1 found named =>
        rw [named_is_the_input named member same] at runs
        split at runs
        case h_2 => cases runs
        case h_1 data _ =>
          simp only [spendRegistration] at runs
          split at runs
          case h_1 => cases runs
          case h_2 =>
            simp [registrationShape, tokenless_shape bare] at runs

/-- **A checkpoint datum without the active token starts no termination.** -/
theorem termination_booking_needs_the_token (i : Interpretation)
    (rp : CardanoKeri.Registry.Params) (release : PublishedRelease) (o : Observation)
    (input output : ObservedOutput) (registry : TokenId) (key : Key)
    (booked : Application.bookTermination i rp release o input output registry key = true) :
    exactAssets input [(activeAsset i.hash i.code registry key, 1)] = true := by
  unfold Application.bookTermination at booked
  split at booked
  case h_2 => cases booked
  case h_1 c _ =>
    simp only [Bool.and_eq_true] at booked
    have pending := booked.1.1.1.2
    unfold convictedPending readPendingSpend at pending
    split at pending
    case h_2 => simp at pending
    case h_1 aid position _ =>
      split at pending
      case isFalse => simp at pending
      case isTrue all =>
        simp only [Bool.and_eq_true] at all
        exact all.1.2

/-- A configuration record holds the registry's configuration token, so a forged record
datum without it is never read. -/
theorem configuration_record_holds_its_token (i : Interpretation) (release : PublishedRelease)
    (registry : TokenId) (output : ObservedOutput)
    (shaped : configurationShape i release registry output = true) :
    exactAssets output [(configurationAsset i release registry, 1)] = true := by
  simp only [configurationShape, Bool.and_eq_true] at shaped
  exact shaped.2

/-! ## The consumer's read -/

open CardanoKeri.ConsumerIdentity in
def consumer : ConsumerIdentity.Interpretation :=
  { hash := i.hash, code := i.code, keyOf := i.keyOf,
    decode := fun _ raw => checkpointDatums raw,
    economicsOf := fun _ => ⟨rp, cp⟩ }

def relying : ConsumerIdentity.Context := ⟨0, release, seed, 11, 111⟩
def resolved : ConsumerIdentity.Environment := ⟨0, some release, some 111⟩

/-- The consumer of this deployment accepts an output as the identifier's current holding. -/
def Consumed (now : Slot) (out : ObservedOutput) : Prop :=
  ConsumerIdentity.consumableForReleaseB consumer relying resolved now out = true

/-! ## Discrepancy: the successor leaves the checkpoint script

The rotation puts the successor at the relayer's own key address. The custody history takes
it as the checkpoint. In a following transaction the key holder pays the token back to the
checkpoint address with the datum of the state before the rotation; no script runs when an
output is created, and the consumer accepts it. The history is stated up to the rotation
only. -/

def strayed : ObservedOutput := { advanced with credential := 6 }
def strayObs := observation [carrier, relayerFunds]
  [strayed, cash 103 1 6 1, { cash 103 2 6 10 with assets := [(advanceAsset, 1)] }]
  [(advanceAsset, 1)] (invoked := [54])

def forged : ObservedOutput := ⟨⟨108, 0⟩, 111, 13, .application 777, [(active, 1)], none⟩
def forgeObs := observation [strayed, hunterFunds] [forged, cash 108 1 6 10] []

theorem strayLedger : ValidLedger foldWorld (after foldWorld strayObs) strayObs 0 := by ledger
theorem forgeLedger :
    ValidLedger (after foldWorld strayObs) (after (after foldWorld strayObs) forgeObs) forgeObs 0 := by
  ledger

theorem strayReach : Reach (after foldWorld strayObs) :=
  reachNeutral foldReach strayObs 0 strayLedger (by decide) (by decide) (by decide)

theorem forgeReach : Reach (after (after foldWorld strayObs) forgeObs) :=
  reachNeutral strayReach forgeObs 0 forgeLedger (by decide) (by decide) (by decide)

/-- The custody history accepts a rotation whose successor is at a key address, with the
rotated state recorded. A following transaction reaches a world holding a forged output that
the consumer accepts with the datum of the state before the rotation. -/
theorem checkpoint_token_leaves_the_script :
    (∃ s' : Sys,
      CarrierHistory p Examples.env i active 11
        [(registered, s', strayed), (Sys.init Examples.deployment, registered, carrier)] s'
        (after foldWorld strayObs) strayed ∧
      s'.states 11 = .present rotatedLive) ∧
    strayed.credential ≠ relying.checkpointCredential ∧
    Reach (after (after foldWorld strayObs) forgeObs) ∧
    forged ∈ (after (after foldWorld strayObs) forgeObs).unspent ∧
    Consumed 10 forged ∧
    checkpointDatum i forged = some ⟨11, (State.present live).datumFacts⟩ := by
  refine ⟨⟨rotated, ?_, rfl⟩, by decide, forgeReach, by decide, ?_, rfl⟩
  · refine .spend (registeredPath _ _ (registrationEvent _ _ (by decide) (by decide) (by decide)))
      ⟨103, strayObs, 0, strayLedger⟩ (action := .rotate 1 .keep 6) (now := 3)
      (flow := rotatedFlow) (state := .present rotatedLive) rfl
      ⟨⟨rfl, rfl⟩, ⟨rfl, _, rfl, rfl, rfl⟩, fun _ h => by cases h⟩ ⟨rfl, rfl⟩
      (fun _ _ h => by cases h)
      (Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)) rfl (by decide) rfl
  · unfold Consumed; decide

/-! ## Discrepancy: the successor keeps almost nothing

The same rotation leaves the successor one lovelace and returns the bonds and the pool to the
payer. Every output is the successor, the payer's or the flow's payment, so nothing but the
step's payments leaves; the consumer accepts the successor, which holds less than its state. -/

def hollow : ObservedOutput := { advanced with lovelace := 1 }
def hollowObs := observation [carrier, relayerFunds]
  [hollow, cash 103 1 6 1, { cash 103 2 6 22 with assets := [(advanceAsset, 1)] }]
  [(advanceAsset, 1)] (invoked := [54])

theorem hollowLedger : ValidLedger foldWorld (after foldWorld hollowObs) hollowObs 0 := by ledger

/-- The custody history accepts the successor that holds one lovelace and the consumer accepts
it, although it does not realize the recorded state for the release. -/
theorem checkpoint_value_leaves_the_successor :
    (∃ s' : Sys,
      CarrierHistory p Examples.env i active 11
        [(registered, s', hollow), (Sys.init Examples.deployment, registered, carrier)] s'
        (after foldWorld hollowObs) hollow) ∧
    Reach (after foldWorld hollowObs) ∧
    CheckpointNothingButPayments i active 11 ⟨6, none⟩ carrier rotatedFlow (.present rotatedLive)
      hollowObs ∧
    Consumed 10 hollow ∧
    ¬ ConsumerIdentity.realizesForRelease consumer relying (.present rotatedLive) hollow := by
  refine ⟨⟨rotated, ?_⟩,
    reachNeutral foldReach hollowObs 0 hollowLedger (by decide) (by decide) (by decide),
    by decide, by unfold Consumed; decide, fun holds => ?_⟩
  · exact .spend (registeredPath _ _ (registrationEvent _ _ (by decide) (by decide) (by decide)))
      ⟨103, hollowObs, 0, hollowLedger⟩ (action := .rotate 1 .keep 6) (now := 3)
      (flow := rotatedFlow) (state := .present rotatedLive) rfl
      ⟨⟨rfl, rfl⟩, ⟨rfl, _, rfl, rfl, rfl⟩, fun _ h => by cases h⟩ ⟨rfl, rfl⟩
      (fun _ _ h => by cases h)
      (Step.rotateKeepPaid 3 1 6 (by decide) (by decide) (by decide)) rfl (by decide) rfl
  · exact absurd holds.2.2.2 (by decide)

end CardanoKeri.Necessity
