import CardanoKeri.ApplicationCustodyHistory
import CardanoKeri.Attestation
import SingularApplicationHeld.HistorySupplyProofs

/-! # Facts minted in one transaction and used in a later one

A policy checks a fact and mints a token named for it. The token can be held, and burned where the
fact is used. A fact presented in a transaction, by a mint or a burn of its token, was checked: by the
policy's run in that transaction, or by its run in an earlier transaction of the ledger's history, one
whose mint fields each hold one net quantity per asset. A token only held presents nothing:
holding shows that the fact was checked at some time before, it does not present it in this transaction.

`checked` is what the policy verifies and `digest` the name it gives a fact; both are parameters. That
no other checked fact has the name of the fact at hand is asked of each use, as a premise. -/

namespace CardanoKeri.MintedFacts
open Singular (TokenId)
open SingularApplicationHeld
open SingularApplicationHeld.Assets (TxView mintQty)
open CardanoKeri.Application.Custody (Transaction)

/-- A fact policy and the name it gives a fact. -/
structure Policy (α : Type) where
  id : Nat
  digest : α → Nat

variable {α : Type}

def Policy.asset (p : Policy α) (f : α) : TokenId := ⟨p.id, p.digest f⟩

/-- A fact is presented in a transaction when its net quantity there is +1 or -1. A token only held, in an input, a
reference input or an output, presents nothing. -/
def Policy.presented (p : Policy α) (tx : TxView) (f : α) : Bool :=
  mintQty tx (p.asset f) == 1 || mintQty tx (p.asset f) == -1

/-- What a fact policy accepts when it runs: each positive entry of its own is one token naming a fact it checked; each
other entry of its own is a burn, which asks for nothing. `checked` is what the program verified, over the fact and its
evidence; the transaction that mints the fact discharges it, and anybody holding the evidence may submit it.
This is what the program at least guarantees of each entry, not all it does. -/
def Policy.accepts (p : Policy α) (checked : α → Bool) (tx : TxView) : Prop :=
  ∀ asset quantity, (asset, quantity) ∈ tx.mint → asset.policy = p.id →
    quantity < 0 ∨ (quantity = 1 ∧ ∃ f, p.asset f = asset ∧ checked f = true)

/-- The worlds a ledger reaches when the fact policy runs, with the transactions that led there. -/
inductive History (p : Policy α) (checked : α → Bool) : List TxView → CandidateWorld → Prop where
  | initial (w : CandidateWorld)
      (none_ : ∀ output ∈ w.unspent, ∀ asset ∈ assetSupport [output], asset.policy ≠ p.id) :
      History p checked [] w
  | step {past : List TxView} {w w' : CandidateWorld} (before : History p checked past w) (tx : Transaction w w')
      (field : Attestation.NetMintField tx.observation.assets)
      (runs : (∃ entry ∈ tx.observation.assets.mint, entry.1.policy = p.id) →
        p.accepts checked tx.observation.assets) :
      History p checked (tx.observation.assets :: past) w'

/-- A fact with a positive net quantity in a transaction was checked: the policy ran there and accepted its token. -/
private theorem positive_was_checked (p : Policy α) (checked : α → Bool) (tx : TxView) (f : α)
    (runs : (∃ entry ∈ tx.mint, entry.1.policy = p.id) → p.accepts checked tx)
    (names : ∀ other, checked other = true → p.digest other = p.digest f → other = f)
    (minted : 0 < mintQty tx (p.asset f)) : checked f = true := by
  obtain ⟨q, inside, positive⟩ := CardanoKeri.Application.exists_pos_of_sum_pos minted
  obtain ⟨entry, kept, same⟩ := List.mem_map.mp inside
  obtain ⟨member, hit⟩ := List.mem_filter.mp kept
  have eq : entry.1 = p.asset f := SingularApplicationHeld.Proofs.token_eq _ _ hit
  have own : entry.1.policy = p.id := by rw [eq]; rfl
  rcases runs ⟨entry, member, own⟩ entry.1 entry.2 member own with burned | ⟨_, other, named, good⟩
  · omega
  · have : other = f := names other good (congrArg TokenId.name (named.trans eq))
    rw [this] at good
    exact good

/-- **A token that lies in an unspent output was minted after its fact was checked.** `Transaction` does not say that
a reference input is an unspent output, so this says nothing of a reference input until that is shown. -/
theorem held_fact_was_minted (p : Policy α) (checked : α → Bool) (f : α)
    (names : ∀ other, checked other = true → p.digest other = p.digest f → other = f) {past : List TxView}
    {w : CandidateWorld}
    (before : History p checked past w) (held : 0 < totalQuantity w.unspent (p.asset f)) :
    checked f = true ∧ ∃ earlier ∈ past, 0 < mintQty earlier (p.asset f) := by
  induction before with
  | initial w none_ =>
    have supported : p.asset f ∈ assetSupport w.unspent := by
      apply Classical.byContradiction
      intro absent
      rw [HistoryProofs.total_absent _ _ absent] at held
      exact Nat.lt_irrefl 0 held
    obtain ⟨x, mem, inside⟩ := List.mem_flatMap.mp supported
    exact absurd rfl (none_ x mem (p.asset f) (by simpa [assetSupport] using inside))
  | @step past w w' before tx _ runs ih =>
    by_cases had : 0 < totalQuantity w.unspent (p.asset f)
    · obtain ⟨good, earlier, mem, positive⟩ := ih had
      exact ⟨good, earlier, List.mem_cons_of_mem _ mem, positive⟩
    · have each := HistoryProofs.conserved_at _ _ _ tx.ledger.assetsConserved (p.asset f)
      have minted : 0 < mintQty tx.observation.assets (p.asset f) := by
        simp only [Int.ofNat_eq_natCast] at each
        omega
      exact ⟨positive_was_checked p checked _ f runs names minted, _, List.mem_cons_self, minted⟩

/-- **A fact presented by a burn was minted by its policy in an earlier transaction of the history, and checked
then.** -/
theorem burned_fact_was_minted_earlier (p : Policy α) (checked : α → Bool) {past : List TxView}
    {w w' : CandidateWorld} (before : History p checked past w) (tx : Transaction w w') (f : α)
    (names : ∀ other, checked other = true → p.digest other = p.digest f → other = f)
    (burned : mintQty tx.observation.assets (p.asset f) < 0) :
    checked f = true ∧ ∃ earlier ∈ past, 0 < mintQty earlier (p.asset f) := by
  refine held_fact_was_minted p checked f names before ?_
  have each := HistoryProofs.conserved_at _ _ _ tx.ledger.assetsConserved (p.asset f)
  simp only [Int.ofNat_eq_natCast] at each
  omega

/-- **A fact presented in a transaction, minted or burned, was checked.** -/
theorem presented_fact_was_checked (p : Policy α) (checked : α → Bool) {past : List TxView}
    {w w' : CandidateWorld} (before : History p checked past w) (tx : Transaction w w') (f : α)
    (runs : (∃ entry ∈ tx.observation.assets.mint, entry.1.policy = p.id) →
      p.accepts checked tx.observation.assets)
    (names : ∀ other, checked other = true → p.digest other = p.digest f → other = f)
    (shown : p.presented tx.observation.assets f = true) : checked f = true := by
  simp only [Policy.presented, Bool.or_eq_true, beq_iff_eq] at shown
  rcases shown with one | minus
  · exact positive_was_checked p checked _ f runs names (by omega)
  · exact (burned_fact_was_minted_earlier p checked before tx f names (by omega)).1

/-- **A fact that is not moved is not presented**, whatever holds its token. -/
theorem unmoved_fact_is_not_presented (p : Policy α) (f : α) (tx : TxView)
    (still : mintQty tx (p.asset f) = 0) : p.presented tx f = false := by
  simp [Policy.presented, still]

/-! ## A ledger where a fact is minted, held and burned -/

namespace Examples

/-- The policy 901, whose name for a fact is the fact's number. -/
def policy : Policy Nat := ⟨901, fun f => f⟩

/-- The one fact the policy accepts. -/
def checked : Nat → Bool := fun f => f == 7

local instance (o : ObservedOutput) (xs : List ObservedOutput) : Decidable (o ∈ xs) :=
  letI : BEq ObservedOutput := instBEqOfDecidableEq
  inferInstance

private def output (tx : Nat) (assets : List (TokenId × Nat)) : ObservedOutput :=
  ⟨⟨tx, 0⟩, 3, 10, .empty, assets, none⟩

private def moving (input result : ObservedOutput) (mint : List (TokenId × Int)) (invoked : List Nat) :
    Application.Observation :=
  { assets := ⟨[input.reference], [⟨result.assets⟩], mint, invoked⟩, inputs := [input], outputs := [result],
    referenceInputs := [], referenceOutputs := [], interval := ⟨2, 3⟩, donation := 0, redeemers := 1, actions := [] }

private def out0 := output 1 []
private def out1 := output 2 [(⟨901, 7⟩, 1)]
private def out2 := output 3 [(⟨901, 7⟩, 1)]
private def out3 := output 4 []

def minting : Application.Observation := moving out0 out1 [(⟨901, 7⟩, 1)] [901]
def holding : Application.Observation := moving out1 out2 [] []
def burning : Application.Observation := moving out2 out3 [(⟨901, 7⟩, -1)] [901]

private def world0 : CandidateWorld := ⟨[], [out0], [], [], []⟩
private def world1 : CandidateWorld := ⟨[], [out1], [out0.reference], [], []⟩
private def world2 : CandidateWorld := ⟨[], [out2], [out0.reference, out1.reference], [], []⟩
private def world3 : CandidateWorld := ⟨[], [out3], [out0.reference, out1.reference, out2.reference], [], []⟩

def mintTx : Transaction world0 world1 := ⟨2, minting, 0, by constructor <;> first | rfl | decide⟩
def holdTx : Transaction world1 world2 := ⟨3, holding, 0, by constructor <;> first | rfl | decide⟩
def burnTx : Transaction world2 world3 := ⟨4, burning, 0, by constructor <;> first | rfl | decide⟩

/-- The policy accepts the minting transaction of the example. -/
private theorem accepts_mint : policy.accepts checked minting.assets := by
  intro asset quantity member _
  simp only [minting, moving, List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at member
  obtain ⟨rfl, rfl⟩ := member
  exact Or.inr ⟨rfl, 7, rfl, rfl⟩

/-- The policy accepts the burning transaction of the example. -/
private theorem accepts_burn : policy.accepts checked burning.assets := by
  intro asset quantity member _
  simp only [burning, moving, List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at member
  obtain ⟨rfl, rfl⟩ := member
  exact Or.inl (by decide)

/-- The history up to the burn: the fact minted, then held by a transaction that runs no policy. -/
theorem the_history_holds_the_fact :
    History policy checked [holding.assets, minting.assets] world2 :=
  .step (.step (.initial world0 (by decide)) mintTx (by unfold Attestation.NetMintField; decide)
    fun _ => accepts_mint) holdTx (by unfold Attestation.NetMintField; decide)
    fun ⟨_, member, _⟩ => by simp [holdTx, holding, moving] at member

/-- The burn reads a fact that was checked and minted in an earlier transaction. -/
theorem the_burned_fact_was_minted :
    checked 7 = true ∧ ∃ earlier ∈ [holding.assets, minting.assets], 0 < mintQty earlier (policy.asset 7) :=
  burned_fact_was_minted_earlier policy checked the_history_holds_the_fact burnTx 7
    (fun other good _ => by simpa [checked] using good) (by decide)

/-- The mint and the burn present the fact; the transaction that only holds its token presents nothing. -/
theorem only_movement_presents :
    policy.presented mintTx.observation.assets 7 = true ∧
    policy.presented holdTx.observation.assets 7 = false ∧
    policy.presented burnTx.observation.assets 7 = true := by
  decide

end Examples

end CardanoKeri.MintedFacts
