import CardanoKeri.CheckpointSuspensionDatumProofs
import CardanoKeri.CheckpointDeposit
import CardanoKeri.CheckpointEventHistory
import CardanoKeri.Freshness.Goals

/-! A payment needs the current keys (#993).

A contract releases a payment when the output it reads is this identifier's checkpoint and may be
used, and the keys in that same output's datum, at the threshold in it, signed the text the contract
writes from the transaction.

The first condition is `consumableForReleaseB`. The keys are read from the datum with the decoder's
own `keyMaterial?`; signatures are counted by position with `verifiedPositions` and judged by
`Threshold.satisfied`, as `CheckpointDeposit.signed` does. The text is a function from the payment to
bytes, and `OneTextPerPayment` says that two different payments do not give one text.

## What is not stated here

* That a payment is made once. The text must name the spent output, and the ledger spends it once;
  the wallet does this.
* How fresh the checkpoint is. That is the freshness attestation.
* That a contract's text is complete: that it names everything the signer means to decide.

An identifier whose thresholds group weights is never paid under this rule: the consumer's decoder
refuses its datum. -/

namespace CardanoKeri.PaymentAuthorization

open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.Suspension
open CardanoKeri.CheckpointDatum
open CardanoKeri.CheckpointSuspensionDatum
open CardanoKeri.CheckpointDeposit (Verify SignatureBinding verifiedPositions)
open CardanoKeri.ConsumerIdentity
open CardanoKeri.ConsumerIdentity.Bytes

/-! ## The rule -/

/-- The concrete identity bytes and datum decoder, with the terms of the release. -/
def reader (economics : CardanoKeri.ReleaseEconomicsOf) : Interpretation :=
  ⟨CardanoKeri.CheckpointDatum.interpretation, economics⟩

/-- The key material of a live checkpoint datum, and of no other datum. -/
def liveKeys : Data → Option KeyMaterial
  | .constr 1 [.constr 0 [_, _, _, _, _, _, _, _, keys]] => keyMaterial? keys
  | _ => none

/-- The key material in the datum of the output the contract reads. -/
def keysIn (o : AH.ObservedOutput) : Option KeyMaterial :=
  match o.datum with
  | .application carried => (ofBytes? (unpack carried)).bind liveKeys
  | _ => none

/-- The datum's threshold as the rule that counts signatures. A negative number is no threshold. -/
def countingRule : CardanoKeri.CheckpointDatum.Threshold → Option Duplicity.Threshold
  | .unweighted m => if 0 ≤ m then some (.count m.toNat) else none
  | .weighted cs =>
    if cs.all (·.all fun w => decide (0 ≤ w.1) && decide (0 ≤ w.2)) then
      some (.weighted (cs.map (·.map fun w => .key ⟨w.1.toNat, w.2.toNat⟩)))
    else none

/-- The current keys, at the current threshold, signed `message`. -/
def signedByKeys (verify : Verify) (k : KeyMaterial) (signatures : List (Nat × List Nat))
    (message : List Nat) : Bool :=
  (countingRule k.curThreshold).any fun t =>
    t.satisfied (List.range k.curKeys.length) (verifiedPositions verify k.curKeys message signatures)

/-- The release of a payment. -/
def released {α : Type} (economics : CardanoKeri.ReleaseEconomicsOf) (verify : Verify)
    (text : α → List Nat) (c : Context) (e : Environment) (now : Slot) (o : AH.ObservedOutput)
    (payment : α) (signatures : List (Nat × List Nat)) : Bool :=
  consumableForReleaseB (reader economics) c e now o &&
  (keysIn o).any fun k => signedByKeys verify k signatures (text payment)

/-- Two different payments do not give one text. A premise on the contract's function. -/
def OneTextPerPayment {α : Type} (text : α → List Nat) : Prop :=
  ∀ a b, text a = text b → a = b

/-- The positions whose current key verifies one of the offered signatures, whatever position that
signature claims. -/
def stillSigned (verify : Verify) (k : KeyMaterial) (signatures : List (Nat × List Nat))
    (message : List Nat) : List Nat :=
  (List.range k.curKeys.length).filter fun j =>
    (k.curKeys[j]?).any fun key => signatures.any fun s => verify key message s.2

/-! ## The statements -/

section
variable {α : Type} (economics : CardanoKeri.ReleaseEconomicsOf) (verify : Verify)
  (text : α → List Nat) (c : Context) (e : Environment) (now : Slot) (o : AH.ObservedOutput)

/-- The payment is released exactly when the output is this identifier's usable checkpoint and the
keys in its datum, at the threshold in it, signed the text of this payment. -/
theorem released_iff (payment : α) (signatures : List (Nat × List Nat)) :
    released economics verify text c e now o payment signatures = true ↔
      consumableForReleaseB (reader economics) c e now o = true ∧
      ∃ k t, keysIn o = some k ∧ countingRule k.curThreshold = some t ∧
        t.satisfied (List.range k.curKeys.length)
          (verifiedPositions verify k.curKeys (text payment) signatures) = true := by
  sorry

/-- Signatures that do not reach the current threshold release nothing. -/
theorem below_threshold_releases_nothing (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t)
    (below : t.satisfied (List.range k.curKeys.length)
      (verifiedPositions verify k.curKeys (text payment) signatures) = false) :
    released economics verify text c e now o payment signatures = false := by
  sorry

/-- A position that signs twice counts once: two signature lists that verify at the same positions
release alike. -/
theorem counted_by_position (payment : α) (signatures others : List (Nat × List Nat))
    (same : ∀ k, keysIn o = some k → ∀ i,
      i ∈ verifiedPositions verify k.curKeys (text payment) signatures ↔
        i ∈ verifiedPositions verify k.curKeys (text payment) others) :
    released economics verify text c e now o payment signatures =
      released economics verify text c e now o payment others := by
  sorry

/-- With the current keys listed distinct, one key signing twice counts once: when every signature
that verifies does so under one key, and no one position reaches the threshold, nothing is released,
however often that key signs and at whatever positions. -/
theorem one_key_counts_once (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t)
    (listedOnce : Duplicity.distinct (k.curKeys.map pack) = true) (signer : List Nat)
    (only : ∀ i s, (i, s) ∈ signatures → ∀ key, k.curKeys[i]? = some key →
      verify key (text payment) s = true → key = signer)
    (notAlone : ∀ i, t.satisfied (List.range k.curKeys.length) [i] = false) :
    released economics verify text c e now o payment signatures = false := by
  sorry

/-- The same for a checkpoint whose current keys are the keys of an admitted booking or rotation:
those are distinct, so nothing has to be assumed about the list. `written` is the reading that ties
the bytes in the datum to the keys of the event. -/
theorem one_key_counts_once_for_admitted_keys (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t) (reads : KeyReads)
    (aid : Nat) (history : EventHistory) (admitted : history.authenticated aid = true)
    (written : k.curKeys.mapM reads.verificationKey = some history.writer.event.keys)
    (signer : List Nat)
    (only : ∀ i s, (i, s) ∈ signatures → ∀ key, k.curKeys[i]? = some key →
      verify key (text payment) s = true → key = signer)
    (notAlone : ∀ i, t.satisfied (List.range k.curKeys.length) [i] = false) :
    released economics verify text c e now o payment signatures = false := by
  sorry

/-- A claimed, suspended, convicted, frozen, poisoned or young checkpoint releases nothing, whatever
the signatures. -/
theorem unusable_checkpoint_releases_nothing (aid : AID) (k : KeyMaterial) (s : SState) (d : Data)
    (written : suspensionDatum aid k s = some d) (bytes : k.Bytewise)
    (held : o.datum = .application (raw d))
    (unusable : ∀ l, s = .base (.checkpointLive l) →
      l.frozen = true ∨ l.poisoned = true ∨
        now < l.bornAt + (c.economics (reader economics)).checkpoint.W)
    (payment : α) (signatures : List (Nat × List Nat)) :
    released economics verify text c e now o payment signatures = false := by
  sorry

/-- After a rotation, signatures of which too few belong to keys still current release nothing,
whatever positions they are offered at. -/
theorem keys_no_longer_current_release_nothing (payment : α)
    (signatures : List (Nat × List Nat)) (k : KeyMaterial) (t : Duplicity.Threshold)
    (keys : keysIn o = some k) (rule : countingRule k.curThreshold = some t)
    (tooFew : t.satisfied (List.range k.curKeys.length)
      (stillSigned verify k signatures (text payment)) = false) :
    released economics verify text c e now o payment signatures = false := by
  sorry

/-- A signature over one payment releases no other. -/
theorem signature_releases_no_other_payment (binds : SignatureBinding verify)
    (one : OneTextPerPayment text) (payment other : α) (signatures : List (Nat × List Nat))
    (over : ∀ k, keysIn o = some k → ∀ i s, (i, s) ∈ signatures → ∀ key,
      k.curKeys[i]? = some key → verify key (text payment) s = true)
    (different : other ≠ payment) :
    released economics verify text c e now o other signatures = false := by
  sorry

/-- The datum a checkpoint of the freshness model has: suspended, claimed, or neither. -/
def formOf (s : Freshness.State) (l : Live) (claim : Claim) (rotation : Rotation) : SState :=
  if s.suspended then .checkpointSuspended l rotation
  else if s.claim.isSome then .checkpointClaimed l claim
  else .base (.checkpointLive l)

/-- For one key with a threshold of one this is the rule of the freshness model's spend: the same
key, refused in the same cases. -/
theorem one_key_is_the_freshness_spend (s : Freshness.State) (ks : Freshness.KeyState)
    (atCheckpoint : s.checkpointState = some ks)
    (k : KeyMaterial) (keyed : k.curKeys = [unpack ks.key]) (one : k.curThreshold = .unweighted 1)
    (bytes : k.Bytewise) (l : Live) (claim : Claim) (rotation : Rotation) (d : Data)
    (written : suspensionDatum c.aid k (formOf s l claim rotation) = some d)
    (held : o.datum = .application (raw d))
    (authentic : authenticatedContext c e) (credential : o.credential = c.checkpointCredential)
    (token : AH.quantity o (representativeAsset (reader economics) c) = 1)
    (usable : l.frozen = false ∧ l.poisoned = false ∧
      l.bornAt + (c.economics (reader economics)).checkpoint.W ≤ now)
    (signer : Freshness.Key) (party : Freshness.Party)
    (can : Freshness.canSign s party signer = true) (payment : α) (signature : List Nat)
    (made : ∀ key, verify key (text payment) signature = true ↔ key = unpack signer)
    (consumer : Freshness.Consumer) (noFreshness : consumer.requirement = none)
    (upper : Freshness.Time) (current : s.now + 1 ≤ upper) (a : Option Freshness.Attestation) :
    released economics verify text c e now o payment [(0, signature)] = true ↔
      ∃ s', Freshness.step s (.spend consumer party signer upper a) = .ok s' := by
  sorry

end

/-! ## Examples that meet every premise

A signature here is the key followed by the message: it verifies under that key over that message and
no other. A payment is a number and its text is that one number. Alice, Bob, Carol and Dan hold the
keys `[1]`, `[2]`, `[3]` and `[4]`. -/

namespace Example

def verify : Verify := fun key message signature => decide (signature = key ++ message)

def text (payment : Nat) : List Nat := [payment]

def sign (key : List Nat) (payment : Nat) : List Nat := key ++ text payment

def material (keys : List (List Nat)) (t : CardanoKeri.CheckpointDatum.Threshold) : KeyMaterial :=
  { curKeys := keys, curThreshold := t, nextKeys := [], nextThreshold := .unweighted 0,
    witnesses := [], toad := 0 }

def live : Live := ⟨0, 0, false, false, 0, 0, 0, false⟩

def holding (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial) :
    AH.ObservedOutput :=
  { reference := ⟨0, 0⟩, credential := c.checkpointCredential, lovelace := 2000000,
    datum := .application (raw (.constr 1 [liveData c.aid k live])),
    assets := [(representativeAsset (reader economics) c, 1)] }

def environment (c : Context) : Environment :=
  { network := c.network, release := some c.release,
    checkpointCredential := some c.checkpointCredential }

def alone : KeyMaterial := material [[1]] (.unweighted 1)
def twoOfThree : KeyMaterial := material [[1], [2], [3]] (.unweighted 2)
def halves : KeyMaterial := material [[1], [2], [3]] (.weighted [[(1, 2), (1, 2), (1, 2)]])
/-- Dan takes Carol's place. -/
def carolReplaced : KeyMaterial := material [[1], [2], [4]] (.unweighted 2)
/-- Dan takes Carol's place and a new key takes Bob's. -/
def bobAndCarolReplaced : KeyMaterial := material [[1], [5], [4]] (.unweighted 2)

/-- Alice and Bob sign payment 7. -/
def aliceAndBob : List (Nat × List Nat) := [(0, sign [1] 7), (1, sign [2] 7)]

theorem verify_binds : SignatureBinding verify := by
  sorry

theorem text_names_the_payment : OneTextPerPayment text := by
  sorry

section
variable (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (now : Slot)
  (old : (c.economics (reader economics)).checkpoint.W ≤ now)
include old

/-- One key. -/
theorem one_key_releases :
    released economics verify text c (environment c) now (holding economics c alone) 7
      [(0, sign [1] 7)] = true := by
  sorry

/-- Two of three. -/
theorem two_of_three_releases :
    released economics verify text c (environment c) now (holding economics c twoOfThree) 7
      aliceAndBob = true := by
  sorry

/-- Weights: two halves, of Alice and Carol. -/
theorem weights_release :
    released economics verify text c (environment c) now (holding economics c halves) 7
      [(0, sign [1] 7), (2, sign [3] 7)] = true := by
  sorry

/-- A signature made before a rotation still releases when its keys stayed: Alice and Bob signed
while Carol held the third key, and Dan holds it now. -/
theorem prepared_signature_still_releases :
    released economics verify text c (environment c) now (holding economics c carolReplaced) 7
      aliceAndBob = true := by
  sorry

/-- Why the keys have to be distinct: with Alice listed twice and a threshold of two, her one
signature at both positions releases. No validator writes such a checkpoint: a repeated key is
refused when the datum is written. -/
theorem a_key_listed_twice_counts_twice :
    released economics verify text c (environment c) now
      (holding economics c (material [[1], [1]] (.unweighted 2))) 7
      [(0, sign [1] 7), (1, sign [1] 7)] = true := by
  sorry

/-- And no longer releases when too few of its keys stayed. -/
theorem prepared_signature_releases_nothing_after_two_changes :
    released economics verify text c (environment c) now
      (holding economics c bobAndCarolReplaced) 7 aliceAndBob = false := by
  sorry

end

end Example

end CardanoKeri.PaymentAuthorization
