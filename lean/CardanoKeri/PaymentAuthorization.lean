import CardanoKeri.CheckpointSuspensionDatumProofs
import CardanoKeri.CheckpointDeposit
import CardanoKeri.CheckpointEventHistory
import CardanoKeri.CheckpointLifecycleExamples
import CardanoKeri.DuplicityExamples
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
refuses its datum (https://github.com/lambdasistemi/cardano-keri/issues/1013). -/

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

/-! ## What the proofs use -/

private def below (a b : Duplicity.Fraction) : Prop := a.numerator * b.denominator ≤ b.numerator * a.denominator

private theorem add_below {x x' y y' : Duplicity.Fraction} (hx : below x x') (hy : below y y') :
    below (x.add y) (x'.add y') := by
  unfold below at *
  simp only [Duplicity.Fraction.add, Nat.add_mul]
  refine Nat.add_le_add ?_ ?_
  · have step := Nat.mul_le_mul_right (y.denominator * y'.denominator) hx
    have left : x.numerator * y.denominator * (x'.denominator * y'.denominator) =
        x.numerator * x'.denominator * (y.denominator * y'.denominator) := by ac_rfl
    have right : x'.numerator * y'.denominator * (x.denominator * y.denominator) =
        x'.numerator * x.denominator * (y.denominator * y'.denominator) := by ac_rfl
    rw [left, right]; exact step
  · have step := Nat.mul_le_mul_right (x.denominator * x'.denominator) hy
    have left : y.numerator * x.denominator * (x'.denominator * y'.denominator) =
        y.numerator * y'.denominator * (x.denominator * x'.denominator) := by ac_rfl
    have right : y'.numerator * x'.denominator * (x.denominator * y.denominator) =
        y'.numerator * y.denominator * (x.denominator * x'.denominator) := by ac_rfl
    rw [left, right]; exact step

private theorem atLeastOne_below {a b : Duplicity.Fraction} (h : below a b) (db : 0 < b.denominator)
    (one : a.atLeastOne = true) : b.atLeastOne = true := by
  simp only [Duplicity.Fraction.atLeastOne, Bool.and_eq_true, decide_eq_true_eq, ge_iff_le] at one ⊢
  obtain ⟨da, num⟩ := one
  refine ⟨db, Nat.le_of_mul_le_mul_right ?_ da⟩
  calc b.denominator * a.denominator = a.denominator * b.denominator := Nat.mul_comm ..
    _ ≤ a.numerator * b.denominator := Nat.mul_le_mul_right _ num
    _ ≤ b.numerator * a.denominator := h

/-- A clause of keys, with no group, every weight over a number that is not zero. -/
private def Plain (clause : List Duplicity.Weight) : Prop :=
  ∀ w ∈ clause, ∃ f : Duplicity.Fraction, w = .key f ∧ 0 < f.denominator

private theorem clauseSum_cons (f : Duplicity.Fraction) (rest : List Duplicity.Weight)
    (signed : List Bool) : Duplicity.clauseSum (.key f :: rest) signed =
      (if signed.headD false then f else ⟨0, 1⟩).add (Duplicity.clauseSum rest (signed.drop 1)) := rfl

private theorem clauseSum_positive : ∀ (clause : List Duplicity.Weight), Plain clause →
    ∀ signed, 0 < (Duplicity.clauseSum clause signed).denominator
  | [], _, _ => by simp [Duplicity.clauseSum]
  | w :: rest, plain, signed => by
    obtain ⟨f, rfl, positive⟩ := plain w (List.mem_cons_self ..)
    have ih := clauseSum_positive rest (fun x m => plain x (List.mem_cons_of_mem _ m)) (signed.drop 1)
    rw [clauseSum_cons]
    refine Nat.mul_pos ?_ ih
    split
    · exact positive
    · exact Nat.one_pos

private theorem clauseSum_below (p q : Nat → Bool) (more : ∀ x, p x = true → q x = true) :
    ∀ (clause : List Duplicity.Weight), Plain clause → ∀ keys : List Nat,
      below (Duplicity.clauseSum clause (keys.map p)) (Duplicity.clauseSum clause (keys.map q))
  | [], _, _ => by simp [Duplicity.clauseSum, below]
  | w :: rest, plain, keys => by
    obtain ⟨f, rfl, _⟩ := plain w (List.mem_cons_self ..)
    have ih := clauseSum_below p q more rest (fun x m => plain x (List.mem_cons_of_mem _ m)) (keys.drop 1)
    rw [clauseSum_cons, clauseSum_cons, ← List.map_drop, ← List.map_drop]
    refine add_below ?_ ih
    cases keys with
    | nil => simp [below]
    | cons k ks =>
      simp only [List.map_cons, List.headD_cons]
      by_cases hp : p k = true
      · simp [hp, more k hp, below]
      · simp only [hp, Bool.false_eq_true, if_false]
        split <;> simp [below]

private theorem authorized_more (p q : Nat → Bool) (more : ∀ x, p x = true → q x = true) :
    ∀ (clauses : List (List Duplicity.Weight)), (∀ c ∈ clauses, Plain c) → ∀ keys : List Nat,
      Duplicity.clausesAuthorized clauses (keys.map p) = true →
      Duplicity.clausesAuthorized clauses (keys.map q) = true
  | [], _, keys, ok => by
    simp only [Duplicity.clausesAuthorized, List.isEmpty_map] at ok ⊢; exact ok
  | c :: cs, plain, keys, ok => by
    simp only [Duplicity.clausesAuthorized, Bool.and_eq_true, ← List.map_take, ← List.map_drop] at ok ⊢
    have here := plain c (List.mem_cons_self ..)
    exact ⟨atLeastOne_below (clauseSum_below p q more c here _) (clauseSum_positive c here _) ok.1,
      authorized_more p q more cs (fun x m => plain x (List.mem_cons_of_mem _ m)) _ ok.2⟩

/-- The rules the datum can spell are a number, or weights of keys without groups. -/
private theorem spelled {r : CardanoKeri.CheckpointDatum.Threshold} {t : Duplicity.Threshold}
    (rule : countingRule r = some t) :
    (∃ n, t = .count n) ∨
    (∃ cs, t = .weighted cs ∧ (∀ c ∈ cs, ∀ w ∈ c, ∃ f, w = Duplicity.Weight.key f)) := by
  cases r with
  | unweighted m =>
    simp only [countingRule] at rule
    split at rule
    · exact Or.inl ⟨_, (Option.some.inj rule).symm⟩
    · simp at rule
  | weighted cs =>
    simp only [countingRule] at rule
    split at rule
    · refine Or.inr ⟨_, (Option.some.inj rule).symm, ?_⟩
      intro c member w inside
      obtain ⟨c', _, rfl⟩ := List.mem_map.1 member
      obtain ⟨w', _, rfl⟩ := List.mem_map.1 inside
      exact ⟨_, rfl⟩
    · simp at rule

/-- More signers never unsay a rule the datum spells. -/
private theorem satisfied_more {r : CardanoKeri.CheckpointDatum.Threshold} {t : Duplicity.Threshold}
    (rule : countingRule r = some t) (keys : List Nat) {a b : List Nat} (more : ∀ i ∈ a, i ∈ b)
    (ok : t.satisfied keys a = true) : t.satisfied keys b = true := by
  have each : ∀ x, a.contains x = true → b.contains x = true := by
    intro x h
    rw [List.contains_iff_mem] at h ⊢
    exact more x h
  rcases spelled rule with ⟨n, rfl⟩ | ⟨cs, rfl, keyed⟩
  · simp only [Duplicity.Threshold.satisfied, Bool.and_eq_true, decide_eq_true_eq] at ok ⊢
    refine ⟨ok.1, Nat.le_trans ok.2 ?_⟩
    simp only [← List.countP_eq_length_filter, List.countP_map]
    exact List.countP_mono_left fun x _ => each x
  · simp only [Duplicity.Threshold.satisfied, Duplicity.clausesSatisfied, Bool.and_eq_true] at ok ⊢
    refine ⟨ok.1, ok.2.1, ?_⟩
    have plain : ∀ c ∈ cs, Plain c := by
      intro c member w inside
      obtain ⟨f, rfl⟩ := keyed c member w inside
      have admitted := ok.2.1
      simp only [Duplicity.clausesAdmitted, Bool.and_eq_true, List.all_eq_true] at admitted
      have here := admitted.2 c member
      simp only [Duplicity.clauseAdmitted, Bool.and_eq_true, List.all_eq_true] at here
      have formed := here.1.1.2 _ inside
      exact ⟨f, rfl, by simpa [Duplicity.Weight.wellFormed] using formed⟩
    exact authorized_more _ _ each cs plain keys ok.2.2

private theorem unsigned_clause : ∀ (clause : List Duplicity.Weight),
    (∀ w ∈ clause, ∃ f, w = Duplicity.Weight.key f) → ∀ signed : List Bool, (∀ b ∈ signed, b = false) →
    (Duplicity.clauseSum clause signed).numerator = 0
  | [], _, _, _ => rfl
  | w :: rest, keyed, signed, all => by
    obtain ⟨f, rfl⟩ := keyed w (List.mem_cons_self ..)
    have ih := unsigned_clause rest (fun x m => keyed x (List.mem_cons_of_mem _ m)) (signed.drop 1)
      (fun b m => all b (List.mem_of_mem_drop m))
    have head : signed.headD false = false := by
      cases signed with
      | nil => rfl
      | cons b _ => exact all b (List.mem_cons_self ..)
    rw [clauseSum_cons, head]
    simp only [Bool.false_eq_true, if_false, Duplicity.Fraction.add, ih, Nat.zero_mul, Nat.zero_add]

/-- No rule the datum spells is met by nobody. -/
private theorem nobody {r : CardanoKeri.CheckpointDatum.Threshold} {t : Duplicity.Threshold}
    (rule : countingRule r = some t) (keys : List Nat) : t.satisfied keys [] = false := by
  have unsigned : keys.map ([] : List Nat).contains = keys.map fun _ => false :=
    List.map_congr_left fun _ _ => rfl
  rcases spelled rule with ⟨n, rfl⟩ | ⟨cs, rfl, keyed⟩
  · simp only [Duplicity.Threshold.satisfied, unsigned]
    have empty : (keys.map fun _ => false).filter id = [] := by
      rw [List.filter_eq_nil_iff]
      simp
    rw [empty]
    cases n <;> simp
  · simp only [Duplicity.Threshold.satisfied, Duplicity.clausesSatisfied, unsigned]
    cases cs with
    | nil => rfl
    | cons c rest =>
      have zero := unsigned_clause c (keyed c (List.mem_cons_self ..))
        ((keys.take (Duplicity.clauseWidth c)).map fun _ => false)
        (fun b m => by obtain ⟨_, _, rfl⟩ := List.mem_map.1 m; rfl)
      have short : (Duplicity.clauseSum c
          ((keys.take (Duplicity.clauseWidth c)).map fun _ => false)).atLeastOne = false := by
        simp only [Duplicity.Fraction.atLeastOne, zero, Bool.and_eq_false_iff, decide_eq_false_iff_not]
        omega
      simp only [Duplicity.clausesAuthorized, ← List.map_take, short, Bool.false_and, Bool.and_false]

private theorem written_again {d : Data} (h : d.Bytewise) : ofBytes? (unpack (raw d)) = some d := by
  rw [unpack_raw d h, ofBytes?_cbor]

private theorem mem_verified {verify : Verify} {keys : List (List Nat)} {message : List Nat}
    {signatures : List (Nat × List Nat)} {i : Nat} :
    i ∈ verifiedPositions verify keys message signatures ↔
      ∃ signature, (i, signature) ∈ signatures ∧ ∃ key, keys[i]? = some key ∧
        verify key message signature = true := by
  simp only [verifiedPositions, List.mem_filterMap]
  constructor
  · rintro ⟨⟨j, signature⟩, member, counted⟩
    simp only [CardanoKeri.CheckpointDeposit.counted] at counted
    split at counted
    · next key found =>
      split at counted
      · next verified =>
        obtain rfl := Option.some.inj counted
        exact ⟨signature, member, key, found, verified⟩
      · simp at counted
    · simp at counted
  · rintro ⟨signature, member, key, found, verified⟩
    exact ⟨(i, signature), member, by simp [CardanoKeri.CheckpointDeposit.counted, found, verified]⟩

private theorem released_of_keys {α : Type} {economics : CardanoKeri.ReleaseEconomicsOf} {verify : Verify}
    {text : α → List Nat} {c : Context} {e : Environment} {now : Slot} {o : AH.ObservedOutput}
    {payment : α} {signatures : List (Nat × List Nat)} {k : KeyMaterial} {t : Duplicity.Threshold}
    (keys : keysIn o = some k) (rule : countingRule k.curThreshold = some t) :
    released economics verify text c e now o payment signatures =
      (consumableForReleaseB (reader economics) c e now o &&
        t.satisfied (List.range k.curKeys.length)
          (verifiedPositions verify k.curKeys (text payment) signatures)) := by
  simp [released, signedByKeys, keys, rule]

private theorem stands_at : ∀ {keys : List (List Nat)} {read : List Nat → Option Nat} {listed : List Nat}
    {i : Nat} {key : List Nat}, keys.mapM read = some listed → keys[i]? = some key →
      ∃ identity, read key = some identity ∧ listed[i]? = some identity
  | [], _, _, _, _, _, found => by simp at found
  | k :: ks, read, listed, i, key, all, found => by
    simp only [List.mapM_cons, bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at all
    obtain ⟨first, hfirst, rest, hrest, rfl⟩ := all
    cases i with
    | zero =>
      obtain rfl := Option.some.inj found
      exact ⟨first, hfirst, rfl⟩
    | succ j =>
      have := stands_at (i := j) hrest (by simpa using found)
      simpa using this

private theorem dedup_no_longer : ∀ l : List Nat, l.eraseDups.length ≤ l.length
  | [] => by simp
  | a :: as => by
    have ih := dedup_no_longer (as.filter fun b => !b == a)
    have shorter := List.length_filter_le (fun b => !b == a) as
    rw [List.eraseDups_cons]
    simp only [List.length_cons]
    omega
termination_by l => l.length
decreasing_by
  have := List.length_filter_le (fun b => !b == a) as
  simp only [List.length_cons]
  omega

private theorem listed_once : ∀ {l : List Nat}, Duplicity.distinct l = true → l.Nodup
  | [], _ => List.nodup_nil
  | a :: as, once => by
    simp only [Duplicity.distinct, beq_iff_eq, List.eraseDups_cons, List.length_cons,
      Nat.add_right_cancel_iff] at once
    have first := dedup_no_longer (as.filter fun b => !b == a)
    have second := List.length_filter_le (fun b => !b == a) as
    have kept : (as.filter fun b => !b == a).length = as.length := by omega
    have all := List.length_filter_eq_length_iff.1 kept
    have same : (as.filter fun b => !b == a) = as := List.filter_eq_self.2 all
    rw [same] at once
    refine List.nodup_cons.2 ⟨fun inside => ?_, listed_once (l := as) (by simpa [Duplicity.distinct] using once)⟩
    simpa using all a inside
termination_by l => l.length

private theorem admitted_keys {aid : Nat} {history : EventHistory} (admitted : history.authenticated aid = true) :
    Duplicity.distinct history.writer.event.keys = true := by
  cases history with
  | inception event witnesses =>
    simp only [EventHistory.authenticated, inceptionWrites, Bool.and_eq_true, and_assoc] at admitted
    simp only [EventHistory.writer]
    exact admitted.2.2.2.2.2.2.2.2.2.2.1
  | rotation previous event =>
    simp only [EventHistory.authenticated, Bool.and_eq_true] at admitted
    have signed := admitted.2
    simp only [Duplicity.rotationValid, Duplicity.signingValid, Bool.and_eq_true, and_assoc] at signed
    simp only [EventHistory.writer]
    exact signed.2.2.2.2.2.2.2.2.2.2.2.1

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
  simp only [released, signedByKeys, Bool.and_eq_true, Option.any_eq_true]
  constructor
  · rintro ⟨usable, k, keys, t, rule, signed⟩
    exact ⟨usable, k, t, keys, rule, signed⟩
  · rintro ⟨usable, k, t, keys, rule, signed⟩
    exact ⟨usable, k, keys, t, rule, signed⟩

/-- Signatures that do not reach the current threshold release nothing. -/
theorem below_threshold_releases_nothing (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t)
    (below : t.satisfied (List.range k.curKeys.length)
      (verifiedPositions verify k.curKeys (text payment) signatures) = false) :
    released economics verify text c e now o payment signatures = false := by
  rw [released_of_keys keys rule, below, Bool.and_false]

/-- A position that signs twice counts once: two signature lists that verify at the same positions
release alike. -/
theorem counted_by_position (payment : α) (signatures others : List (Nat × List Nat))
    (same : ∀ k, keysIn o = some k → ∀ i,
      i ∈ verifiedPositions verify k.curKeys (text payment) signatures ↔
        i ∈ verifiedPositions verify k.curKeys (text payment) others) :
    released economics verify text c e now o payment signatures =
      released economics verify text c e now o payment others := by
  unfold released
  cases keys : keysIn o with
  | none => rfl
  | some k =>
    simp only [Option.any_some, signedByKeys]
    cases countingRule k.curThreshold with
    | none => rfl
    | some t =>
      have alike : (List.range k.curKeys.length).map
            (verifiedPositions verify k.curKeys (text payment) signatures).contains =
          (List.range k.curKeys.length).map
            (verifiedPositions verify k.curKeys (text payment) others).contains := by
        refine List.map_congr_left fun i _ => ?_
        rw [Bool.eq_iff_iff, List.contains_iff_mem, List.contains_iff_mem]
        exact same k keys i
      have judged : t.satisfied (List.range k.curKeys.length)
            (verifiedPositions verify k.curKeys (text payment) signatures) =
          t.satisfied (List.range k.curKeys.length)
            (verifiedPositions verify k.curKeys (text payment) others) := by
        unfold Duplicity.Threshold.satisfied
        rw [alike]
      simp only [Option.any_some, judged]

/-- With the keys that the listed texts stand for all distinct, one key signing twice counts once:
when every signature that verifies does so under a text that stands for one key, and no one position
reaches the threshold, nothing is released, however often that key signs and at whatever
positions. -/
theorem one_key_counts_once (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t) (reads : KeyReads) (listed : List Nat)
    (stand : k.curKeys.mapM reads.verificationKey = some listed)
    (listedOnce : Duplicity.distinct listed = true) (signer : Nat)
    (only : ∀ i s, (i, s) ∈ signatures → ∀ key, k.curKeys[i]? = some key →
      verify key (text payment) s = true → reads.verificationKey key = some signer)
    (notAlone : ∀ i, t.satisfied (List.range k.curKeys.length) [i] = false) :
    released economics verify text c e now o payment signatures = false := by
  rw [released_of_keys keys rule, Bool.and_eq_false_iff]
  refine Or.inr (Bool.eq_false_iff.2 fun met => ?_)
  have once := listed_once listedOnce
  have place : ∀ i, i ∈ verifiedPositions verify k.curKeys (text payment) signatures →
      i < listed.length ∧ listed[i]? = some signer := by
    intro i member
    obtain ⟨signature, offered, key, found, verified⟩ := mem_verified.1 member
    obtain ⟨identity, read, at_⟩ := stands_at stand found
    rw [only i signature offered key found verified] at read
    obtain rfl := Option.some.inj read
    exact ⟨(List.getElem?_eq_some_iff.1 at_).1, at_⟩
  have one : ∃ i, ∀ j ∈ verifiedPositions verify k.curKeys (text payment) signatures, j ∈ [i] := by
    cases shown : verifiedPositions verify k.curKeys (text payment) signatures with
    | nil => exact ⟨0, by simp⟩
    | cons i rest =>
      refine ⟨i, fun j member => ?_⟩
      have first := place i (by rw [shown]; exact List.mem_cons_self ..)
      have other := place j (by rw [shown]; exact member)
      have equal : j = i := List.getElem?_inj other.1 once (other.2.trans first.2.symm)
      simp [equal]
  obtain ⟨i, within⟩ := one
  have alone := satisfied_more rule _ within met
  rw [notAlone i] at alone
  exact Bool.false_ne_true alone

/-- The same for a checkpoint whose listed texts stand for the keys of an admitted booking or
rotation: those keys are distinct, so nothing has to be assumed about the list. That this output's
datum carries the keys of that event (`written`) is assumed, not proved. -/
theorem one_key_counts_once_for_admitted_keys (payment : α) (signatures : List (Nat × List Nat))
    (k : KeyMaterial) (t : Duplicity.Threshold) (keys : keysIn o = some k)
    (rule : countingRule k.curThreshold = some t) (reads : KeyReads)
    (aid : Nat) (history : EventHistory) (admitted : history.authenticated aid = true)
    (written : k.curKeys.mapM reads.verificationKey = some history.writer.event.keys)
    (signer : Nat)
    (only : ∀ i s, (i, s) ∈ signatures → ∀ key, k.curKeys[i]? = some key →
      verify key (text payment) s = true → reads.verificationKey key = some signer)
    (notAlone : ∀ i, t.satisfied (List.range k.curKeys.length) [i] = false) :
    released economics verify text c e now o payment signatures = false := by
  exact one_key_counts_once economics verify text c e now o payment signatures k t keys rule reads
    history.writer.event.keys written (admitted_keys admitted) signer only notAlone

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
  have readable := writtenBytewise_holds aid k s d written bytes
  have read : keysIn o = liveKeys d := by
    simp only [keysIn, held, written_again readable, Option.bind_some]
  unfold released
  rw [Bool.and_eq_false_iff]
  cases s with
  | checkpointClaimed l claim =>
    simp only [suspensionDatum, Option.some.injEq] at written
    subst written
    exact Or.inr (by rw [read]; rfl)
  | checkpointSuspended l rotation =>
    simp only [suspensionDatum, Option.some.injEq] at written
    subst written
    exact Or.inr (by rw [read]; rfl)
  | base state =>
    cases state with
    | keyUnknown => simp [suspensionDatum, datum] at written
    | keyTerminal => simp [suspensionDatum, datum] at written
    | checkpointConvicted h =>
      simp only [suspensionDatum, datum, Option.some.injEq] at written
      subst written
      exact Or.inr (by rw [read]; rfl)
    | checkpointLive l =>
      refine Or.inl ?_
      have decodes := decodeData_datum aid k (.checkpointLive l) d written
      have seen : decoded (reader economics).toIdentityInterpretation c o =
          some ⟨aid, (State.checkpointLive l).datumFacts⟩ := by
        have opened : decoded (reader economics).toIdentityInterpretation c o =
            (ofBytes? (unpack (raw d))).bind decodeData := by
          simp only [decoded, held]
          rfl
        rw [opened, written_again readable, Option.bind_some, decodes]
      have spent : consumableStateB (c.economics (reader economics)).checkpoint now
          (State.checkpointLive l).datumFacts = false := by
        rcases unusable l rfl with frozen | poisoned | young
        · simp [State.datumFacts, consumableStateB, frozen]
        · simp [State.datumFacts, consumableStateB, poisoned]
        · have late : ¬ l.bornAt + (c.economics (reader economics)).checkpoint.W ≤ now :=
            Nat.not_le_of_lt young
          simp [State.datumFacts, consumableStateB, late]
      simp [consumableForReleaseB, consumableHoldingB, seen, spent]

/-- After a rotation, signatures of which too few belong to keys still current release nothing,
whatever positions they are offered at. -/
theorem keys_no_longer_current_release_nothing (payment : α)
    (signatures : List (Nat × List Nat)) (k : KeyMaterial) (t : Duplicity.Threshold)
    (keys : keysIn o = some k) (rule : countingRule k.curThreshold = some t)
    (tooFew : t.satisfied (List.range k.curKeys.length)
      (stillSigned verify k signatures (text payment)) = false) :
    released economics verify text c e now o payment signatures = false := by
  rw [released_of_keys keys rule, Bool.and_eq_false_iff]
  refine Or.inr (Bool.eq_false_iff.2 fun met => ?_)
  have within : ∀ i ∈ verifiedPositions verify k.curKeys (text payment) signatures,
      i ∈ stillSigned verify k signatures (text payment) := by
    intro i member
    obtain ⟨signature, offered, key, found, verified⟩ := mem_verified.1 member
    refine List.mem_filter.2 ⟨List.mem_range.2 (List.getElem?_eq_some_iff.1 found).1, ?_⟩
    rw [found, Option.any_some, List.any_eq_true]
    exact ⟨(i, signature), offered, verified⟩
  have more := satisfied_more rule _ within met
  rw [tooFew] at more
  exact Bool.false_ne_true more

/-- A signature over one payment releases no other. -/
theorem signature_releases_no_other_payment (binds : SignatureBinding verify)
    (one : OneTextPerPayment text) (payment other : α) (signatures : List (Nat × List Nat))
    (over : ∀ k, keysIn o = some k → ∀ i s, (i, s) ∈ signatures → ∀ key,
      k.curKeys[i]? = some key → verify key (text payment) s = true)
    (different : other ≠ payment) :
    released economics verify text c e now o other signatures = false := by
  cases keys : keysIn o with
  | none => simp [released, keys]
  | some k =>
    cases rule : countingRule k.curThreshold with
    | none => simp [released, signedByKeys, keys, rule]
    | some t =>
      have nothing : verifiedPositions verify k.curKeys (text other) signatures = [] := by
        refine List.eq_nil_iff_forall_not_mem.2 fun i member => ?_
        obtain ⟨signature, offered, key, found, verified⟩ := mem_verified.1 member
        have first := over k keys i signature offered key found
        exact different (one _ _ (binds key _ _ signature verified first))
      rw [released_of_keys keys rule, nothing, nobody rule, Bool.and_false]

/-- The datum a checkpoint of the freshness model has: suspended, claimed, or neither. -/
def formOf (s : Freshness.State) (l : Live) (claim : Claim) (rotation : Rotation) : SState :=
  if s.suspended then .checkpointSuspended l rotation
  else if s.claim.isSome then .checkpointClaimed l claim
  else .base (.checkpointLive l)

/-- Take an existing checkpoint with one key and a threshold of one, and an output that is otherwise
usable: authentic, under the checkpoint's script with its one token, carrying the datum written from
the model's state, with key bytes that are bytes, and neither frozen, poisoned nor young. Take a
signer who can sign, a transaction that has not expired and a consumer that asks no freshness, and let
the signature offered at position zero be the signer's own over this payment: it verifies for this
payment under the signer's key and under no other. Then this rule is the rule of the freshness model's
spend: the same key, and both refuse a claim, a suspension and another key. -/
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
  have readable := writtenBytewise_holds c.aid k (formOf s l claim rotation) d written bytes
  have keysRead : keysIn o = liveKeys d := by
    simp only [keysIn, held, written_again readable, Option.bind_some]
  have opened : decoded (reader economics).toIdentityInterpretation c o = decodeData d := by
    have unfolded : decoded (reader economics).toIdentityInterpretation c o =
        (ofBytes? (unpack (raw d))).bind decodeData := by
      simp only [decoded, held]
      rfl
    rw [unfolded, written_again readable, Option.bind_some]
  have judged : signedByKeys verify k [(0, signature)] (text payment) =
      decide (unpack ks.key = unpack signer) := by
    have count : countingRule k.curThreshold = some (.count 1) := by rw [one]; rfl
    have positions : verifiedPositions verify k.curKeys (text payment) [(0, signature)] =
        if unpack ks.key = unpack signer then [0] else [] := by
      rw [keyed]
      simp only [verifiedPositions, List.filterMap_cons, List.filterMap_nil,
        CardanoKeri.CheckpointDeposit.counted, List.getElem?_cons_zero, made]
      split <;> rename_i h <;> split at h <;> simp_all
    simp only [signedByKeys, count, Option.any_some, positions]
    simp only [keyed, List.length_singleton]
    split <;> rename_i h <;> simp [h, Duplicity.Threshold.satisfied]
  have sameKey : unpack ks.key = unpack signer ↔ ks.key = signer := by
    constructor
    · intro h
      have := congrArg pack h
      rwa [pack_unpack, pack_unpack] at this
    · rintro rfl; rfl
  have spends : (∃ s', Freshness.step s (.spend consumer party signer upper a) = .ok s') ↔
      s.suspended = false ∧ s.claim = none ∧ ks.key = signer := by
    have here : s.next.checkpointState = some ks := atCheckpoint
    have signs : Freshness.canSign s.next party signer = true := can
    have freshly : Freshness.fresh s.next consumer upper a (fun _ => true) = .ok () := by
      simp [Freshness.fresh, noFreshness, pure, Except.pure]
    cases suspended : s.suspended <;> cases claimed : s.claim <;>
      by_cases key : ks.key = signer <;>
      simp [Freshness.step, suspended, claimed, here, signs, freshly, key,
        current, bind, Except.bind, pure, Except.pure, MonadExceptOf.throw]
  rw [spends]
  unfold released
  rw [keysRead]
  unfold formOf at written
  cases suspended : s.suspended with
  | true =>
    simp only [suspended, if_true, suspensionDatum, Option.some.injEq] at written
    subst written
    simp [liveKeys]
  | false =>
    cases claimed : s.claim with
    | some held_ =>
      simp only [suspended, claimed, Option.isSome_some, Bool.false_eq_true, if_false, if_true,
        suspensionDatum, Option.some.injEq] at written
      subst written
      simp [liveKeys]
    | none =>
      simp only [suspended, claimed, Option.isSome_none, Bool.false_eq_true, if_false, suspensionDatum] at written
      have decodes := decodeData_datum c.aid k (.checkpointLive l) d written
      have keys : liveKeys d = some k := by
        simp only [datum, Option.some.injEq] at written
        subst written
        simp only [liveKeys, keyMaterial?_keyMaterialData]
      have usableNow : consumableForReleaseB (reader economics) c e now o = true := by
        have identity : authenticatedContextB c e = true := by
          obtain ⟨network, release, script⟩ := authentic
          simp [authenticatedContextB, network, release, script]
        have alive : consumableStateB (c.economics (reader economics)).checkpoint now
            (State.checkpointLive l).datumFacts = true := by
          obtain ⟨frozen, poisoned, old⟩ := usable
          simp [State.datumFacts, consumableStateB, frozen, poisoned, old]
        simp [consumableForReleaseB, consumableHoldingB, identity, credential, token, opened, decodes, alive]
      simp only [usableNow, keys, Option.any_some, judged, Bool.true_and, decide_eq_true_eq, sameKey,
        true_and]

end

/-! ## Examples that meet every premise

A signature here is the key followed by the message: it verifies under that key over that message and
no other. A payment is a number and its text is that one number. Alice, Bob, Carol, Dan and Erin hold
the keys 1 to 5, each written in the datum as its one byte. -/

namespace Example

open CardanoKeri.Duplicity (Content signed)

def verify : Verify := fun key message signature => decide (signature = key ++ message)

def text (payment : Nat) : List Nat := [payment]

def sign (key : List Nat) (payment : Nat) : List Nat := key ++ text payment

def material (keys : List (List Nat)) (t : CardanoKeri.CheckpointDatum.Threshold) : KeyMaterial :=
  { curKeys := keys, curThreshold := t, nextKeys := [], nextThreshold := .unweighted 0,
    witnesses := [], toad := 0 }

/-- A checkpoint's output: its datum carries the keys and the live state. -/
def holding (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial) (l : Live) :
    AH.ObservedOutput :=
  { reference := ⟨0, 0⟩, credential := c.checkpointCredential, lovelace := 2000000,
    datum := .application (raw (.constr 1 [liveData c.aid k l])),
    assets := [(representativeAsset (reader economics) c, 1)] }

def environment (c : Context) : Environment :=
  { network := c.network, release := some c.release,
    checkpointCredential := some c.checkpointCredential }

def alone : KeyMaterial := material [[1]] (.unweighted 1)
def halves : KeyMaterial := material [[1], [2], [3]] (.weighted [[(1, 2), (1, 2), (1, 2)]])

/-- Alice and Bob sign payment 7. -/
def aliceAndBob : List (Nat × List Nat) := [(0, sign [1] 7), (1, sign [2] 7)]

/-! ### A booking and the two rotations it allows

The booking installs Alice, Bob and Carol, two of three, and promises Alice, Bob, Dan and Erin, two of
them. Both rotations below keep that promise; the model admits each. -/

def booked (aid : Nat) : EventHistory :=
  .inception (signed ⟨aid, 0, .inception, 0, [1, 2, 3], .count 2, [1, 2, 4, 5], .count 2, [], [], 0,
    [], "booked"⟩ [1, 2, 3] []) []

/-- A rotation after the booking that installs `keys`, two of them, signed by `keys`. -/
def rotatedTo (aid : Nat) (keys : List Nat) : EventHistory :=
  .rotation (booked aid) (signed ⟨aid, 1, .rotation, 0, keys, .count 2, [1, 2, 3], .count 2, [], [], 0,
    [], "rotated"⟩ keys [])

/-- Dan takes Carol's place. -/
def danForCarol (aid : Nat) : EventHistory := rotatedTo aid [1, 2, 4]
/-- Dan and Erin take the places of Bob and Carol: only Alice stays. -/
def onlyAliceStays (aid : Nat) : EventHistory := rotatedTo aid [1, 4, 5]

/-- A rule of the history as the datum holds it; the rules of these examples are all numbers. -/
def counted : CardanoKeri.Duplicity.Threshold → CardanoKeri.CheckpointDatum.Threshold
  | .count n => .unweighted n
  | .weighted _ => .unweighted 0

/-- The key material of the datum after a history: the last event's keys and rule, its promised keys
and their rule, and the witnesses, each key and witness as its one byte. -/
def written (history : EventHistory) : KeyMaterial :=
  let event := history.writer.event
  { curKeys := event.keys.map KeyEncoding.symbolic.key, curThreshold := counted event.threshold,
    nextKeys := event.nextKeys.map KeyEncoding.symbolic.commitment,
    nextThreshold := counted event.nextThreshold,
    witnesses := history.datum.witnesses.map KeyEncoding.symbolic.key, toad := event.witnessThreshold }

/-- What the checkpoint machine reads when it takes `history`'s last event as the next rotation of its
identifier: the attestation for the step from sequence number 0 to 1, and that event. -/
def reading (history : EventHistory) : CardanoKeri.Checkpoint.Env :=
  { CardanoKeri.Checkpoint.Examples.env history.writer.event.aid with
    advanceReads := CardanoKeri.Attestation.Fixtures.advances 0
      (fun epoch sn next => epoch == 0 && sn == 0 && next == 1),
    rotationWriter := fun subject _ _ target =>
      if subject == history.writer.event.aid && target == history.writer.event.sn then
        some history.writer else none }

/-- The checkpoint as booked: the identifier's history is the booking. -/
def bookedSystem (aid : Nat) : CardanoKeri.Checkpoint.Sys :=
  (CardanoKeri.Checkpoint.Sys.init CardanoKeri.Checkpoint.Examples.deployment).set aid
    (.checkpointLive CardanoKeri.Checkpoint.Examples.live) (some (booked aid))

/-- The consumer reads the keys the example output was built with. -/
private theorem holding_keys (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial)
    (l : Live) (bytes : k.Bytewise) : keysIn (holding economics c k l) = some k := by
  have readable : (Data.constr 1 [liveData c.aid k l]).Bytewise :=
    writtenBytewise_holds c.aid k (.base (.checkpointLive l)) _ rfl bytes
  have opened : keysIn (holding economics c k l) =
      (ofBytes? (unpack (raw (.constr 1 [liveData c.aid k l])))).bind liveKeys := rfl
  rw [opened, written_again readable]
  simp [liveKeys, liveData, keyMaterial?_keyMaterialData]

/-- A live, unfrozen, unpoisoned example output past its waiting time is usable. -/
private theorem holding_usable (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial)
    (l : Live) (now : Slot) (bytes : k.Bytewise) (frozen : l.frozen = false) (poisoned : l.poisoned = false)
    (old : l.bornAt + (c.economics (reader economics)).checkpoint.W ≤ now) :
    consumableForReleaseB (reader economics) c (environment c) now (holding economics c k l) = true := by
  have readable : (Data.constr 1 [liveData c.aid k l]).Bytewise :=
    writtenBytewise_holds c.aid k (.base (.checkpointLive l)) _ rfl bytes
  have decodes := decodeData_datum c.aid k (.checkpointLive l) (.constr 1 [liveData c.aid k l]) rfl
  have opened : decoded (reader economics).toIdentityInterpretation c (holding economics c k l) =
      (ofBytes? (unpack (raw (.constr 1 [liveData c.aid k l])))).bind decodeData := rfl
  rw [written_again readable, Option.bind_some, decodes] at opened
  have identity : authenticatedContextB c (environment c) = true := by
    simp [authenticatedContextB, environment]
  have token : AH.quantity (holding economics c k l)
      (representativeAsset (reader economics).toIdentityInterpretation c) = 1 := by
    simp [AH.quantity, holding]
  have alive : consumableStateB (c.economics (reader economics)).checkpoint now
      (State.checkpointLive l).datumFacts = true := by
    simp [State.datumFacts, consumableStateB, frozen, poisoned, old]
  have place : (holding economics c k l).credential = c.checkpointCredential := rfl
  simp [consumableForReleaseB, consumableHoldingB, identity, place, token, opened, alive]

/-- The consumer reads the state the example output was built with. -/
private theorem holding_decoded (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial)
    (l : Live) (bytes : k.Bytewise) :
    decoded (reader economics).toIdentityInterpretation c (holding economics c k l) =
      some ⟨c.aid, (State.checkpointLive l).datumFacts⟩ := by
  have readable : (Data.constr 1 [liveData c.aid k l]).Bytewise :=
    writtenBytewise_holds c.aid k (.base (.checkpointLive l)) _ rfl bytes
  have opened : decoded (reader economics).toIdentityInterpretation c (holding economics c k l) =
      (ofBytes? (unpack (raw (.constr 1 [liveData c.aid k l])))).bind decodeData := rfl
  rw [opened, written_again readable, Option.bind_some]
  exact decodeData_datum c.aid k (.checkpointLive l) (.constr 1 [liveData c.aid k l]) rfl

/-- A frozen example output is not usable. -/
private theorem holding_frozen (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (k : KeyMaterial)
    (l : Live) (now : Slot) (bytes : k.Bytewise) (frozen : l.frozen = true) :
    consumableForReleaseB (reader economics) c (environment c) now (holding economics c k l) = false := by
  have seen := holding_decoded economics c k l bytes
  simp [consumableForReleaseB, consumableHoldingB, seen, State.datumFacts, consumableStateB, frozen]

private theorem alone_bytes : alone.Bytewise := by
  unfold alone material KeyMaterial.Bytewise Bytes; decide

private theorem flat_bytes (ns : List Nat) (small : ∀ x ∈ ns, x < 256) :
    Bytes (ns.map List.singleton).flatten := by
  intro x member
  obtain ⟨l, inside, here⟩ := List.mem_flatten.1 member
  obtain ⟨n, listed, rfl⟩ := List.mem_map.1 inside
  obtain rfl := List.mem_singleton.1 here
  exact small _ listed

private theorem booked_bytes (aid : Nat) : (written (booked aid)).Bytewise :=
  ⟨flat_bytes [1, 2, 3] (by decide), flat_bytes [1, 2, 4, 5] (by decide), flat_bytes [] (by decide)⟩

private theorem rotated_bytes (aid : Nat) (keys : List Nat) (small : ∀ x ∈ keys, x < 256) :
    (written (rotatedTo aid keys)).Bytewise :=
  ⟨flat_bytes keys small, flat_bytes [1, 2, 3] (by decide), flat_bytes [] (by decide)⟩

theorem verify_binds : SignatureBinding verify := by
  intro key m m' signature first second
  simp only [verify, decide_eq_true_eq] at first second
  exact List.append_cancel_left (first.symm.trans second)

theorem text_names_the_payment : OneTextPerPayment text := by
  intro a b same
  simpa [text] using same

/-- A fixture signature of an event verifies for that event: the signers are the signing keys. -/
private theorem all_sign (event : Content) (keys : List Nat) :
    CardanoKeri.Duplicity.verifiedSigners event (CardanoKeri.Duplicity.sign event keys) = keys.eraseDups := by
  have kept : (CardanoKeri.Duplicity.sign event keys).filter
        (fun s => s.verified && decide (s.event = event)) = CardanoKeri.Duplicity.sign event keys := by
    refine List.filter_eq_self.2 fun s member => ?_
    obtain ⟨_, _, rfl⟩ := List.mem_map.1 member
    simp
  have signers : (CardanoKeri.Duplicity.sign event keys).map (·.signer) = keys := by
    simp only [CardanoKeri.Duplicity.sign, List.map_map, Function.comp_def, List.map_id']
  rw [CardanoKeri.Duplicity.verifiedSigners, kept, signers]

/-- The booking is admitted. Each of the two rotations is admitted, the checkpoint machine reading its
event makes the booked history into that rotation's history, and its step gives the state both
successors carry: the next epoch and the next sequence number. -/
theorem rotations_are_admitted (aid : Nat) :
    (booked aid).authenticated aid = true ∧
    ∀ history ∈ [danForCarol aid, onlyAliceStays aid],
      history.authenticated aid = true ∧
      (bookedSystem aid).rotationHistory (reading history) aid 1 = some history ∧
      (Checkpoint.stepFn CardanoKeri.Checkpoint.Examples.p (reading history)
        (.rotate 1 .keep 7) 3 (.checkpointLive CardanoKeri.Checkpoint.Examples.live)).map Prod.snd =
        some (.checkpointLive CardanoKeri.Checkpoint.Examples.rotatedLive) := by
  have start : (booked aid).authenticated aid = true := by
    simp [booked, EventHistory.authenticated, inceptionWrites, signed, all_sign]
    repeat' apply And.intro
    all_goals rfl
  have minted : (CardanoKeri.Attestation.Fixtures.advances 0
      (fun epoch sn next => epoch == 0 && sn == 0 && next == 1)).attested .advance 0 0 1 = true := by
    decide
  have step : ∀ keys, CardanoKeri.Duplicity.rotationValid (booked aid).predecessor
        (rotatedTo aid keys).writer = true →
      (rotatedTo aid keys).authenticated aid = true ∧
      (bookedSystem aid).rotationHistory (reading (rotatedTo aid keys)) aid 1 = some (rotatedTo aid keys) ∧
      (Checkpoint.stepFn CardanoKeri.Checkpoint.Examples.p (reading (rotatedTo aid keys))
        (.rotate 1 .keep 7) 3 (.checkpointLive CardanoKeri.Checkpoint.Examples.live)).map Prod.snd =
        some (.checkpointLive CardanoKeri.Checkpoint.Examples.rotatedLive) := by
    intro keys valid
    have named : (rotatedTo aid keys).writer.event.aid = aid := rfl
    have number : (rotatedTo aid keys).writer.event.sn = 1 := rfl
    refine ⟨?_, ?_, ?_⟩
    · have accepted : (rotatedTo aid keys).authenticated aid =
          ((booked aid).authenticated aid && CardanoKeri.Duplicity.rotationValid (booked aid).predecessor
            (rotatedTo aid keys).writer) := rfl
      rw [accepted, start, valid]
      rfl
    · have spent : (booked aid).epoch = CardanoKeri.Checkpoint.Examples.live.epoch ∧
          (booked aid).writer.event.sn = CardanoKeri.Checkpoint.Examples.live.sn := ⟨rfl, rfl⟩
      have judged : CardanoKeri.Checkpoint.WitnessProfile.abandoned.rotation (booked aid).datum.commitments
          (rotatedTo aid keys).writer = true := valid
      have stored : (bookedSystem aid).writers aid = some (booked aid) := by
        simp [bookedSystem, CardanoKeri.Checkpoint.Sys.set]
      have current : (bookedSystem aid).states aid = .checkpointLive CardanoKeri.Checkpoint.Examples.live := by
        simp [bookedSystem, CardanoKeri.Checkpoint.Sys.set]
      have opened : (reading (rotatedTo aid keys)).rotationWriter aid
          CardanoKeri.Checkpoint.Examples.live.epoch CardanoKeri.Checkpoint.Examples.live.sn 1 =
          some (rotatedTo aid keys).writer := by
        simp [reading, named, number]
      have profile : (bookedSystem aid).witnessProfile = .abandoned := rfl
      simp only [CardanoKeri.Checkpoint.Sys.rotationHistory, stored, current, opened, profile, judged,
        spent.1, spent.2, number]
      rfl
    · have read : (reading (rotatedTo aid keys)).rotationTo CardanoKeri.Checkpoint.Examples.live.epoch
          CardanoKeri.Checkpoint.Examples.live.sn 1 = true := minted
      have kept : (reading (rotatedTo aid keys)).bondOpOk
          (CardanoKeri.Checkpoint.Examples.live.epoch + 1) .keep = true := rfl
      simp [Checkpoint.stepFn, read, kept]
      simp [CardanoKeri.Checkpoint.Examples.p, CardanoKeri.Checkpoint.Examples.live,
        CardanoKeri.Checkpoint.Examples.rotatedLive]
  have valid : ∀ keys, keys = [1, 2, 4] ∨ keys = [1, 4, 5] →
      CardanoKeri.Duplicity.rotationValid (booked aid).predecessor (rotatedTo aid keys).writer = true := by
    intro keys which
    rcases which with rfl | rfl <;>
    · simp [rotatedTo, booked, EventHistory.writer, EventHistory.predecessor,
        CardanoKeri.Duplicity.rotationValid, CardanoKeri.Duplicity.signingValid,
        CardanoKeri.Duplicity.receiptsValid, signed, all_sign]
      repeat' apply And.intro
      all_goals rfl
  refine ⟨start, fun history member => ?_⟩
  rcases List.mem_cons.1 member with rfl | member
  · exact step _ (valid _ (Or.inl rfl))
  · obtain rfl := List.mem_singleton.1 member
    exact step _ (valid _ (Or.inr rfl))

section
variable (economics : CardanoKeri.ReleaseEconomicsOf) (c : Context) (now : Slot)
  (old : CardanoKeri.Checkpoint.Examples.live.bornAt + (c.economics (reader economics)).checkpoint.W ≤ now)
include old

local notation "bookedOutput" =>
  holding economics c (written (booked c.aid)) CardanoKeri.Checkpoint.Examples.live

local notation "outputAfter" history =>
  holding economics c (written history) CardanoKeri.Checkpoint.Examples.rotatedLive

/-- One key. -/
theorem one_key_releases :
    released economics verify text c (environment c) now
      (holding economics c alone CardanoKeri.Checkpoint.Examples.live) 7 [(0, sign [1] 7)] = true := by
  have keys := holding_keys economics c alone
      Checkpoint.Examples.live alone_bytes
  have usable := holding_usable economics c alone
      Checkpoint.Examples.live now alone_bytes rfl rfl old
  have seen := holding_decoded economics c alone
      Checkpoint.Examples.live alone_bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- Two of three. -/
theorem two_of_three_releases :
    released economics verify text c (environment c) now bookedOutput 7 aliceAndBob = true := by
  have keys := holding_keys economics c (written (booked c.aid))
      Checkpoint.Examples.live (booked_bytes c.aid)
  have usable := holding_usable economics c (written (booked c.aid))
      Checkpoint.Examples.live now (booked_bytes c.aid) rfl rfl old
  have seen := holding_decoded economics c (written (booked c.aid))
      Checkpoint.Examples.live (booked_bytes c.aid)
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- Weights: two halves, of Alice and Carol. -/
theorem weights_release :
    released economics verify text c (environment c) now
      (holding economics c halves CardanoKeri.Checkpoint.Examples.live) 7
      [(0, sign [1] 7), (2, sign [3] 7)] = true := by
  have bytes : halves.Bytewise := by unfold halves material KeyMaterial.Bytewise Bytes; decide
  have keys := holding_keys economics c halves
      Checkpoint.Examples.live bytes
  have usable := holding_usable economics c halves
      Checkpoint.Examples.live now bytes rfl rfl old
  have seen := holding_decoded economics c halves
      Checkpoint.Examples.live bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- A signature made before a rotation still releases when enough of its keys stayed. Alice and Bob
signed while Carol held the third key; Dan holds it after the rotation. The signatures are the same;
only the position a signature is offered at may have to be given anew, because positions are those of
the current list. -/
theorem prepared_signature_still_releases :
    released economics verify text c (environment c) now bookedOutput 7 aliceAndBob = true ∧
    released economics verify text c (environment c) now (outputAfter (danForCarol c.aid)) 7
      aliceAndBob = true := by
  refine ⟨two_of_three_releases economics c now old, ?_⟩
  have bytes : (written (danForCarol c.aid)).Bytewise := rotated_bytes c.aid _ (by decide)
  have keys := holding_keys economics c (written (danForCarol c.aid))
      Checkpoint.Examples.rotatedLive bytes
  have usable := holding_usable economics c (written (danForCarol c.aid))
      Checkpoint.Examples.rotatedLive now bytes rfl rfl old
  have seen := holding_decoded economics c (written (danForCarol c.aid))
      Checkpoint.Examples.rotatedLive bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- The same signatures release nothing after the rotation that leaves only Alice. -/
theorem prepared_signature_releases_nothing_when_one_key_stays :
    released economics verify text c (environment c) now (outputAfter (onlyAliceStays c.aid)) 7
      aliceAndBob = false := by
  have bytes : (written (onlyAliceStays c.aid)).Bytewise := rotated_bytes c.aid _ (by decide)
  have keys := holding_keys economics c (written (onlyAliceStays c.aid))
      Checkpoint.Examples.rotatedLive bytes
  have usable := holding_usable economics c (written (onlyAliceStays c.aid))
      Checkpoint.Examples.rotatedLive now bytes rfl rfl old
  have seen := holding_decoded economics c (written (onlyAliceStays c.aid))
      Checkpoint.Examples.rotatedLive bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- Why the keys have to be distinct: with Alice's key listed twice and a threshold of two, her one
signature at both positions releases. No validator writes such a checkpoint: a repeated key is
refused when the datum is written. -/
theorem a_key_listed_twice_counts_twice :
    released economics verify text c (environment c) now
      (holding economics c (material [[1], [1]] (.unweighted 2)) CardanoKeri.Checkpoint.Examples.live) 7
      [(0, sign [1] 7), (1, sign [1] 7)] = true := by
  have bytes : (material [[1], [1]] (.unweighted 2)).Bytewise := by
    unfold material KeyMaterial.Bytewise Bytes; decide
  have keys := holding_keys economics c (material [[1], [1]] (.unweighted 2))
      Checkpoint.Examples.live bytes
  have usable := holding_usable economics c (material [[1], [1]] (.unweighted 2))
      Checkpoint.Examples.live now bytes rfl rfl old
  have seen := holding_decoded economics c (material [[1], [1]] (.unweighted 2))
      Checkpoint.Examples.live bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- One key, and no signature: nothing is released. -/
theorem no_signature_releases_nothing :
    released economics verify text c (environment c) now
      (holding economics c alone CardanoKeri.Checkpoint.Examples.live) 7 [] = false := by
  have keys := holding_keys economics c alone
      Checkpoint.Examples.live alone_bytes
  have usable := holding_usable economics c alone
      Checkpoint.Examples.live now alone_bytes rfl rfl old
  have seen := holding_decoded economics c alone
      Checkpoint.Examples.live alone_bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- The current rule decides, not the promised one: two of three now, one promised, and Alice alone. -/
theorem the_promised_rule_releases_nothing_now :
    released economics verify text c (environment c) now
      (holding economics c
        { material [[1], [2], [3]] (.unweighted 2) with nextKeys := [[4]], nextThreshold := .unweighted 1 }
        CardanoKeri.Checkpoint.Examples.live) 7 [(0, sign [1] 7)] = false := by
  have bytes : ({ material [[1], [2], [3]] (.unweighted 2) with
      nextKeys := [[4]], nextThreshold := .unweighted 1 } : KeyMaterial).Bytewise := by
    unfold material KeyMaterial.Bytewise Bytes; decide
  have keys := holding_keys economics c _ Checkpoint.Examples.live bytes
  have usable := holding_usable economics c _ Checkpoint.Examples.live now bytes rfl rfl old
  have seen := holding_decoded economics c _ Checkpoint.Examples.live bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- One position that signs twice counts once: Alice twice is not two of the booking's three. -/
theorem one_position_twice_releases_nothing :
    released economics verify text c (environment c) now bookedOutput 7
      [(0, sign [1] 7), (0, sign [1] 7)] = false := by
  have keys := holding_keys economics c (written (booked c.aid))
      Checkpoint.Examples.live (booked_bytes c.aid)
  have usable := holding_usable economics c (written (booked c.aid))
      Checkpoint.Examples.live now (booked_bytes c.aid) rfl rfl old
  have seen := holding_decoded economics c (written (booked c.aid))
      Checkpoint.Examples.live (booked_bytes c.aid)
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

/-- A frozen checkpoint releases nothing, whoever signed. -/
theorem a_frozen_checkpoint_releases_nothing :
    released economics verify text c (environment c) now
      (holding economics c alone { CardanoKeri.Checkpoint.Examples.live with frozen := true }) 7
      [(0, sign [1] 7)] = false := by
  simp only [released, signedByKeys, holding_keys economics c alone
      { CardanoKeri.Checkpoint.Examples.live with frozen := true } alone_bytes,
    holding_frozen economics c alone { CardanoKeri.Checkpoint.Examples.live with frozen := true } now
      alone_bytes rfl, Option.any_some, Bool.false_and] <;> rfl

/-- Payment 7 signed does not release payment 8. -/
theorem a_signature_over_seven_releases_no_eight :
    released economics verify text c (environment c) now
      (holding economics c alone CardanoKeri.Checkpoint.Examples.live) 8 [(0, sign [1] 7)] = false := by
  have keys := holding_keys economics c alone
      Checkpoint.Examples.live alone_bytes
  have usable := holding_usable economics c alone
      Checkpoint.Examples.live now alone_bytes rfl rfl old
  have seen := holding_decoded economics c alone
      Checkpoint.Examples.live alone_bytes
  simp only [released, signedByKeys, keys, usable, seen, Option.any_some, Bool.true_and]
  rfl

end

end Example

end CardanoKeri.PaymentAuthorization
