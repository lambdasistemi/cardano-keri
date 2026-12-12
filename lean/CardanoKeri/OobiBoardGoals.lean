import CardanoKeri.OobiBoardSupport

/-! Guarantees of the OOBI board (`CardanoKeri.OobiBoard`), one theorem per invariant row of
`specs/722-oobi-board/spec.md`, then the inversions. Each comment is a story: Given, When, Then.
Requirement ids R1 to R6 are those of the specification. Every guarantee is stated for every
parameter record `p` (R6): every even deposit. The ledger of single-guard mutants is
`lean/OOBI-BOARD-MUTANTS.md`. -/
namespace CardanoKeri.OobiBoard

/-! ### The deployment (R6) -/

/-- Given an odd deposit, when a board is deployed with it, then the deployment is refused `the
deposit is odd`, so a burn always splits a deposit into two equal halves (story 14; invariant
"deposit is even"; R6). -/
theorem odd_deposit_deployment_refused (deposit : Nat) (odd : deposit % 2 = 1) :
    deployFn deposit = .error .oddDeposit := by
  unfold deployFn
  rw [dif_neg (by omega)]

/-- Given an even deposit, when a board is deployed with it, then the deployment is accepted and
the parameter record holds exactly that deposit (R6). -/
theorem even_deposit_deployment_accepted (deposit : Nat) (even : deposit % 2 = 0) :
    ∃ p : Params, deployFn deposit = .ok p ∧ p.deposit = deposit := by
  unfold deployFn
  rw [dif_pos even]
  exact ⟨_, rfl, rfl⟩

/-! ### The writer key -/

/-- Given a writer key, when the writer is checked, then there is no refusal exactly when the
transaction carries the signature of that key (R1, R2, R3). -/
theorem writer_is_authenticated_exactly_when_its_key_signs (ev : Evidence) (writer : Key) :
    writerRefusal ev writer = none ↔ ev.txSigned writer = true := by
  unfold writerRefusal
  cases ev.txSigned writer <;> simp

/-- Given a datum that names the writer key `ck`, when the transaction carries the signature of
another key only, then the writer is refused `the writer key did not sign`; when it carries the
signature of `ck`, with or without others, the writer is accepted (R1, R2, R3). -/
theorem only_the_named_writer_key_authenticates :
    writerRefusal (Evidence.ofSigners ["other"]) "ck" = some .writerDidNotSign ∧
    writerRefusal (Evidence.ofSigners ["ck"]) "ck" = none ∧
    writerRefusal (Evidence.ofSigners ["other", "ck"]) "ck" = none := by
  decide

/-! ### The board holds no checkpoint (invariant "no checkpoint read or changed")

The board is a list of entries and the next identity to give. `stepFn` takes the parameters, the
evidence of the transaction, the board and the action, and gives the next board or a refusal: no
checkpoint, no registry state and no introduction appears in its type or in a definition it uses.
A board step therefore cannot read or change a checkpoint, by construction.

The token name and the content of a datum are opaque texts: the board stores them and never
judges them, and whether the content names the identifier whose hash is the token name is not
asked. The deposit is the deployment's one even amount for every entry; that it covers an entry
output's minimum ADA is a condition of the deployment, outside the model. -/

/-! ### Entries kept (R1, R2, R3, R6) -/

/-- Given a reachable board, when an entry is read, then it holds the deposit (invariant "deposit
kept while the entry lives"; R1, R2). -/
theorem reachable_entry_holds_the_deposit (p : Params) (b : Board) (reach : Reach p b)
    (e : Entry) (h : e ∈ b.entries) : e.deposit = p.deposit := by
  exact (reach_good p b reach).1 e h

/-- Given a reachable board, when its entries are listed, then no identity appears twice and
every identity is below the next one to give: two entries are never confused, whatever their token
names and contents. -/
theorem reachable_entries_have_distinct_identities (p : Params) (b : Board)
    (reach : Reach p b) :
    (b.entries.map (·.ref)).Nodup ∧ ∀ e ∈ b.entries, e.ref < b.next := by
  exact ⟨(reach_good p b reach).2.1, (reach_good p b reach).2.2⟩

/-- Given an accepted step, when the writers it names are read, then the transaction carries each
one's signature: every minted output's writer key, the stored writer key of an updated entry, and
the stored writer key of a burned entry, whose writer half is paid to that key (invariant "entry
written by its writer"; R1, R2, R3). -/
theorem accepted_step_names_an_authenticated_writer (p : Params) (ev : Evidence)
    (b b' : Board) (a : Action) (h : stepFn p ev b a = .ok b') :
    match a with
    | .mint outs => ∀ o ∈ outs, ev.txSigned o.datum.writer = true
    | .update r _ => ∃ e, b.get r = some e ∧ ev.txSigned e.datum.writer = true
    | .burn r bu =>
      ∃ e, b.get r = some e ∧ ev.txSigned e.datum.writer = true
        ∧ bu.destination = e.datum.writer := by
  cases a with
  | mint outs =>
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev b b' outs).1 h
    intro o ho
    exact ((outRefusal_none_iff p ev o).1 (hall o ho)).2.2.2
  | update r o =>
    obtain ⟨e, hg, hu, _⟩ := (update_ok_iff p ev b b' r o).1 h
    exact ⟨e, hg, ((updateRefusal_none_iff ev e o).1 hu).2.2.2.2.2⟩
  | burn r bu =>
    obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
    obtain ⟨_, a2, _, _, a5⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact ⟨e, hg, a2, a5⟩

/-! ### Minting (R1) -/

/-- Given outputs, when they are minted, then the step is accepted exactly when there is at least
one and every output passes its checks, and the board gains them (R1). -/
theorem mint_accepted_exactly_when_every_output_is_valid (p : Params) (ev : Evidence)
    (b b' : Board) (outs : List Out) :
    stepFn p ev b (.mint outs) = .ok b' ↔
      outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev o = none) ∧ b' = b.addAll outs := by
  exact mint_ok_iff p ev b b' outs

/-- Given an output, when it is checked, then it has no refusal exactly when it holds one board
token and exactly the deposit, sits at the board address and its writer key signed the
transaction. Its token name and content are not read (R1). -/
theorem output_is_valid_exactly_when_every_check_holds (p : Params) (ev : Evidence) (o : Out) :
    outRefusal p ev o = none ↔
      o.tokens = 1 ∧ o.paid = p.deposit ∧ o.atBoard = true
      ∧ ev.txSigned o.datum.writer = true := by
  exact outRefusal_none_iff p ev o

/-- Given an accepted mint, when the board is read, then it has the entries it had and, after
them, one entry per output under consecutive new identities, and the next identity moves past
them (R1, R4). -/
theorem mint_adds_exactly_its_outputs (b : Board) (outs : List Out) :
    (b.addAll outs).entries = b.entries ++ Board.fresh b.next outs
      ∧ (b.addAll outs).next = b.next + outs.length := by
  exact addAll_entries b outs

/-- Given several outputs of which one is refused, when they are minted in one step, then the step
is refused and the board is the one it was: all or nothing (R1). -/
theorem mint_is_all_or_nothing (p : Params) (ev : Evidence) (b : Board)
    (outs : List Out) (o : Out) (member : o ∈ outs) (why : Refusal)
    (refused : outRefusal p ev o = some why) :
    ∃ why', stepFn p ev b (.mint outs) = .error why' := by
  cases hs : stepFn p ev b (.mint outs) with
  | error why' => exact ⟨why', rfl⟩
  | ok b' =>
    exfalso
    obtain ⟨_, hall, _⟩ := (mint_ok_iff p ev b b' outs).1 hs
    have := hall o member
    rw [refused] at this
    cases this

/-- Given no output, when a mint is made, then it is refused `nothing to mint` (R1, R5). -/
theorem mint_of_nothing_refused (p : Params) (ev : Evidence) (b : Board) :
    stepFn p ev b (.mint []) = .error .emptyMint := by
  simp [stepFn]

/-- Given an output that does not hold exactly one board token, when it is minted, then the step
is refused `the output does not hold exactly one board token` (R1). -/
theorem mint_with_not_exactly_one_token_refused (p : Params) (ev : Evidence) (b : Board)
    (o : Out) (wrong : o.tokens ≠ 1) :
    stepFn p ev b (.mint [o]) = .error .notOneToken := by
  exact mint_single_refused p ev b o _ (outRefusal_of_tokens p ev o wrong)

/-- Given an output with one board token that does not pay the deposit, when it is minted, then
the step is refused `deposit not paid` (story 8, invariant "deposit kept while the entry lives";
R1). -/
theorem mint_without_the_deposit_refused (p : Params) (ev : Evidence) (b : Board) (o : Out)
    (one : o.tokens = 1) (unpaid : o.paid ≠ p.deposit) :
    stepFn p ev b (.mint [o]) = .error .depositNotPaid := by
  exact mint_single_refused p ev b o _ (outRefusal_of_deposit p ev o one unpaid)

/-- Given an output with one board token that pays the deposit but sits elsewhere than at the
board address, when it is minted, then the step is refused `output not at the board address`
(R1). -/
theorem mint_off_the_board_address_refused (p : Params) (ev : Evidence) (b : Board) (o : Out)
    (one : o.tokens = 1) (paid : o.paid = p.deposit) (elsewhere : o.atBoard = false) :
    stepFn p ev b (.mint [o]) = .error .notAtBoard := by
  exact mint_single_refused p ev b o _ (outRefusal_of_board p ev o one paid elsewhere)

/-- Given an output with one board token that pays the deposit at the board address, when the
transaction does not carry the signature of the writer key its datum names, then the mint is
refused `the writer key did not sign` (invariant "entry written by its writer"; R1). -/
theorem mint_not_signed_by_the_writer_key_refused (p : Params) (ev : Evidence) (b : Board)
    (o : Out) (one : o.tokens = 1) (paid : o.paid = p.deposit) (atBoard : o.atBoard = true)
    (unsigned : ev.txSigned o.datum.writer = false) :
    stepFn p ev b (.mint [o]) = .error .writerDidNotSign := by
  exact mint_single_refused p ev b o _ (outRefusal_of_writer p ev o one paid atBoard unsigned)

/-- Given a board that holds an entry and a valid output whose token name is that entry's, when
it is minted, then the step is accepted as its own entry: a mint is never refused because an
entry with the same token name exists (invariant "many tips per target"; story 12; R1). -/
theorem existing_token_name_does_not_prevent_a_mint (p : Params) (ev : Evidence) (b : Board)
    (e : Entry) (_live : e ∈ b.entries) (o : Out) (same : o.name = e.name)
    (one : o.tokens = 1) (paid : o.paid = p.deposit) (atBoard : o.atBoard = true)
    (signed : ev.txSigned o.datum.writer = true) :
    stepFn p ev b (.mint [o]) = .ok (b.addAll [o]) := by
  refine (mint_ok_iff p ev b _ [o]).2 ⟨by simp, ?_, rfl⟩
  intro o' ho'
  have : o' = o := by simpa using ho'
  subst this
  exact (outRefusal_none_iff p ev o').2 ⟨one, paid, atBoard, signed⟩

/-- Given a reachable board and two valid outputs under one token name, when they are minted in
one step, then both entries live side by side under two identities, as two units of one asset
whatever their writers and contents (invariant "many tips per target"; story 12; R1, R4). -/
theorem two_tips_for_one_target_live_side_by_side (p : Params) (b : Board)
    (reach : Reach p b) (ev : Evidence) (b' : Board) (o₁ o₂ : Out)
    (same : o₁.name = o₂.name)
    (h : stepFn p ev b (.mint [o₁, o₂]) = .ok b') :
    ∃ e₁ e₂, b'.get b.next = some e₁ ∧ b'.get (b.next + 1) = some e₂
      ∧ e₁.ref ≠ e₂.ref ∧ e₁.name = e₂.name ∧ e₁.datum = o₁.datum ∧ e₂.datum = o₂.datum := by
  obtain ⟨_, _, rfl⟩ := (mint_ok_iff p ev b b' [o₁, o₂]).1 h
  have g' := good_mint p ev b _ [o₁, o₂] (reach_good p b reach) h
  obtain ⟨he, _⟩ := addAll_entries b [o₁, o₂]
  have m1 : (⟨b.next, o₁.name, o₁.datum, o₁.paid⟩ : Entry) ∈ (b.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  have m2 : (⟨b.next + 1, o₂.name, o₂.datum, o₂.paid⟩ : Entry)
      ∈ (b.addAll [o₁, o₂]).entries := by
    rw [he]; simp [Board.fresh]
  exact ⟨_, _, get_of_mem m1 g'.2.1, get_of_mem m2 g'.2.1,
    show b.next ≠ b.next + 1 by omega, same, rfl, rfl⟩

/-! ### The content is not judged (R1, R2) -/

/-- Given two outputs that differ only in the content of the datum (and in nothing the board
reads: token, writer key, value, address), when each is minted, or when each is the recreated
output of an update, then the verdicts and refusal names are the same: only the writer key, the
token, the address and the deposit decide (invariant "tip content not judged"; story 7; R1, R2). -/
theorem outcome_does_not_depend_on_the_content (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o₁ o₂ : Out)
    (same : o₁.name = o₂.name ∧ o₁.tokens = o₂.tokens ∧ o₁.paid = o₂.paid
      ∧ o₁.atBoard = o₂.atBoard ∧ o₁.datum.writer = o₂.datum.writer) :
    refusalOf (stepFn p ev b (.mint [o₁])) = refusalOf (stepFn p ev b (.mint [o₂])) ∧
    refusalOf (stepFn p ev b (.update r o₁)) = refusalOf (stepFn p ev b (.update r o₂)) := by
  obtain ⟨k1, k2, k3, k4, k5⟩ := same
  have hout : outRefusal p ev o₁ = outRefusal p ev o₂ := by
    unfold outRefusal writerRefusal
    rw [k2, k3, k4, k5]
  have hupd : ∀ e, updateRefusal ev e o₁ = updateRefusal ev e o₂ := by
    intro e
    unfold updateRefusal
    rw [k1, k2, k3, k4, k5]
  constructor
  · rw [refusalOf_mint_single, refusalOf_mint_single, hout]
  · rw [refusalOf_update, refusalOf_update]
    cases b.get r with
    | none => rfl
    | some e => exact hupd e

/-! ### Updating (R2, R4) -/

/-- Given an update, when it is checked, then it has no refusal exactly when the recreated output
keeps the entry's token (one unit), writer key and deposit, sits at the board address and the
stored writer key signed the transaction. The new content is not read (R2). -/
theorem update_is_valid_exactly_when_every_check_holds (ev : Evidence) (e : Entry) (o : Out) :
    updateRefusal ev e o = none ↔
      o.name = e.name ∧ o.tokens = 1 ∧ o.datum.writer = e.datum.writer
      ∧ o.paid = e.deposit ∧ o.atBoard = true ∧ ev.txSigned e.datum.writer = true := by
  exact updateRefusal_none_iff ev e o

/-- Given an update, when it is accepted, then it names a live entry, passes every check and
replaces the entry's datum in place (R2). -/
theorem update_accepted_exactly_when_the_entry_is_live_and_every_check_holds
    (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (o : Out) :
    stepFn p ev b (.update r o) = .ok b' ↔
      ∃ e, b.get r = some e ∧ updateRefusal ev e o = none ∧ b' = b.replace r o.datum := by
  exact update_ok_iff p ev b b' r o

/-- Given an identity that is not live, when an update names it, then the step is refused `no such
entry` (R2). -/
theorem update_of_a_missing_entry_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (h : b.get r = none) :
    stepFn p ev b (.update r o) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an entry and a recreated output that keeps its token, writer key and deposit and sits at
the board address, when the stored writer key signs, then the update is accepted whatever the new
content is, and the output's datum becomes the entry (story 4; R2). -/
theorem update_with_any_new_content_replaces (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (name : o.name = e.name) (one : o.tokens = 1) (writer : o.datum.writer = e.datum.writer)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (signed : ev.txSigned e.datum.writer = true) :
    stepFn p ev b (.update r o) = .ok (b.replace r o.datum) := by
  refine (update_ok_iff p ev b _ r o).2 ⟨e, present, ?_, rfl⟩
  exact (updateRefusal_none_iff ev e o).2 ⟨name, one, writer, paid, atBoard, signed⟩

/-- Given an entry and an update that keeps everything fixed, when the transaction does not carry
the signature of the entry's writer key, then the update is refused `the writer key did not sign`:
a key that is not the writer cannot update the entry (story 5; invariant "only the writer updates
and burns"; R2). -/
theorem update_signed_by_another_key_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (name : o.name = e.name) (one : o.tokens = 1) (writer : o.datum.writer = e.datum.writer)
    (paid : o.paid = e.deposit) (atBoard : o.atBoard = true)
    (unsigned : ev.txSigned e.datum.writer = false) :
    stepFn p ev b (.update r o) = .error .writerDidNotSign := by
  have key : updateRefusal ev e o = some .writerDidNotSign := by
    unfold updateRefusal writerRefusal
    rw [if_neg (by simp [name, one]), if_neg (by simp [writer]), if_neg (by simp [paid]),
      if_neg (by simp [atBoard]), if_neg (by simp [unsigned])]
  exact update_refused p ev b r o e _ present key

/-- Given an update that changes the token, the writer key or the deposit, when it is made, then
it is refused `token changed`, `writer changed` or `deposit changed` (story 6; invariant "writer
key and token fixed"; R2). -/
theorem update_cannot_change_token_writer_or_deposit (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (o : Out) (e : Entry) (present : b.get r = some e)
    (changed : (o.name ≠ e.name ∨ o.tokens ≠ 1) ∨ o.datum.writer ≠ e.datum.writer
      ∨ o.paid ≠ e.deposit) :
    stepFn p ev b (.update r o) = .error .tokenChanged
      ∨ stepFn p ev b (.update r o) = .error .writerChanged
      ∨ stepFn p ev b (.update r o) = .error .depositChanged := by
  by_cases ht : o.name ≠ e.name ∨ o.tokens ≠ 1
  · left
    have key : updateRefusal ev e o = some .tokenChanged := by
      unfold updateRefusal
      rw [if_pos ht]
    exact update_refused p ev b r o e _ present key
  · by_cases hw : o.datum.writer ≠ e.datum.writer
    · right; left
      have key : updateRefusal ev e o = some .writerChanged := by
        unfold updateRefusal
        rw [if_neg ht, if_pos hw]
      exact update_refused p ev b r o e _ present key
    · right; right
      have hd : o.paid ≠ e.deposit := by
        rcases changed with h | h | h
        · exact absurd h ht
        · exact absurd h hw
        · exact h
      have key : updateRefusal ev e o = some .depositChanged := by
        unfold updateRefusal
        rw [if_neg ht, if_neg hw, if_pos hd]
      exact update_refused p ev b r o e _ present key

/-- Given an accepted update, when its entry is read, then the entry has the same identity, token
name, writer key and deposit as before (invariants "writer key and token fixed", "deposit kept while
the entry lives"; R2). -/
theorem accepted_update_keeps_what_is_fixed (p : Params) (ev : Evidence) (b b' : Board)
    (r : EntryId) (o : Out) (h : stepFn p ev b (.update r o) = .ok b') :
    ∃ e e', b.get r = some e ∧ b'.get r = some e' ∧ e'.ref = e.ref ∧ e'.name = e.name
      ∧ e'.datum.writer = e.datum.writer ∧ e'.deposit = e.deposit := by
  obtain ⟨e, hg, hu, rfl⟩ := (update_ok_iff p ev b b' r o).1 h
  obtain ⟨_, _, hw, _, _, _⟩ := (updateRefusal_none_iff ev e o).1 hu
  exact ⟨e, { e with datum := o.datum }, hg, get_replace b r o.datum e hg, rfl, rfl, hw, rfl⟩

/-! ### Burning (R3) -/

/-- Given a burn, when it is accepted, then it names a live entry, the board token is burned, the
transaction carries the signature of the entry's writer key, the transaction's treasury donation
is half of the entry's deposit, the writer's half is the other half and is paid to the writer
key, and the entry is gone (R3). -/
theorem burn_accepted_exactly_when_the_writer_key_signs_and_the_split_is_even
    (p : Params) (ev : Evidence) (b b' : Board) (r : EntryId) (bu : Burn) :
    stepFn p ev b (.burn r bu) = .ok b' ↔
      ∃ e, b.get r = some e ∧ bu.tokenBurned = true
        ∧ ev.txSigned e.datum.writer = true
        ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2
        ∧ bu.destination = e.datum.writer ∧ b' = b.remove r := by
  rw [burn_ok_iff]
  constructor
  · rintro ⟨e, hg, hu, hb⟩
    obtain ⟨a1, a2, a3, a4, a5⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact ⟨e, hg, a1, a2, a3, a4, a5, hb⟩
  · rintro ⟨e, hg, a1, a2, a3, a4, a5, hb⟩
    exact ⟨e, hg, (burnRefusal_none_iff ev e bu).2 ⟨a1, a2, a3, a4, a5⟩, hb⟩

/-- Given an accepted burn of an entry, when the payments are read, then the treasury donation and
the payment to the writer key are each half of the entry's deposit (story 9; invariant "burn splits
the deposit"; R3). -/
theorem burn_splits_the_deposit_in_half (p : Params) (ev : Evidence)
    (b b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev b (.burn r bu) = .ok b') :
    ∃ e, b.get r = some e ∧ bu.donation = e.deposit / 2 ∧ bu.toWriter = e.deposit / 2
      ∧ bu.destination = e.datum.writer := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
  obtain ⟨_, _, a3, a4, a5⟩ := (burnRefusal_none_iff ev e bu).1 hu
  exact ⟨e, hg, a3, a4, a5⟩

/-- Given a reachable board and an accepted burn, when the donation and the payment to the writer
key are added, then they are exactly the deposit: nothing is kept back and nothing is created
(invariant "burn splits the deposit"; R3, R6). -/
theorem burn_pays_out_exactly_the_deposit (p : Params) (b : Board) (reach : Reach p b)
    (ev : Evidence) (b' : Board) (r : EntryId) (bu : Burn)
    (h : stepFn p ev b (.burn r bu) = .ok b') :
    bu.donation + bu.toWriter = p.deposit := by
  obtain ⟨e, hg, hu, _⟩ := (burn_ok_iff p ev b b' r bu).1 h
  obtain ⟨_, _, a3, a4, _⟩ := (burnRefusal_none_iff ev e bu).1 hu
  have hm := (get_some hg).1
  have hd := (reach_good p b reach).1 e hm
  have he := p.deposit_even
  omega

/-- Given a burn that does not burn the board token, when it is made, then it is refused `the
board token is not burned`: the entry cannot be withdrawn while its token stays (R3). -/
theorem burn_that_keeps_the_token_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (kept : bu.tokenBurned = false) :
    stepFn p ev b (.burn r bu) = .error .tokenKept := by
  have key : burnRefusal ev e bu = some .tokenKept := by
    unfold burnRefusal
    rw [if_pos kept]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn that burns the token and is signed by the entry's writer key, whose treasury
donation is not half of the deposit, when it is made, then it is refused `treasury donation is not
half the deposit`: the treasury half paid as an ordinary output is no donation (story 11; invariant
"burn splits the deposit"; R3). -/
theorem burn_with_the_donation_not_half_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (burned : bu.tokenBurned = true) (signed : ev.txSigned e.datum.writer = true)
    (wrong : bu.donation ≠ e.deposit / 2) :
    stepFn p ev b (.burn r bu) = .error .donationNotHalf := by
  have key : burnRefusal ev e bu = some .donationNotHalf := by
    unfold burnRefusal
    rw [if_neg (by simp [burned]), if_neg (by simp [signed]), if_pos wrong]
  exact burn_refused p ev b r bu e _ present key

/-- Given the same case with the right donation and a payment to the writer key that is not half
of the deposit, when the burn is made, then it is refused `writer is not paid half the deposit`
(story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_paying_the_writer_other_than_half_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (burned : bu.tokenBurned = true)
    (signed : ev.txSigned e.datum.writer = true)
    (donated : bu.donation = e.deposit / 2) (wrong : bu.toWriter ≠ e.deposit / 2) :
    stepFn p ev b (.burn r bu) = .error .writerNotPaidHalf := by
  have key : burnRefusal ev e bu = some .writerNotPaidHalf := by
    unfold burnRefusal
    rw [if_neg (by simp [burned]), if_neg (by simp [signed]), if_neg (by simp [donated]),
      if_pos wrong]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn that burns the token, is signed by the entry's writer key and splits the deposit
in halves, whose writer half is paid to a key other than the writer key, when it is made, then it
is refused `the writer's half is not paid to the writer key`: the writer's half goes to the writer
and to no one else (story 11; invariant "burn splits the deposit"; R3). -/
theorem burn_paying_the_writer_half_elsewhere_refused (p : Params) (ev : Evidence)
    (b : Board) (r : EntryId) (bu : Burn) (e : Entry)
    (present : b.get r = some e) (burned : bu.tokenBurned = true)
    (signed : ev.txSigned e.datum.writer = true)
    (donated : bu.donation = e.deposit / 2) (paid : bu.toWriter = e.deposit / 2)
    (elsewhere : bu.destination ≠ e.datum.writer) :
    stepFn p ev b (.burn r bu) = .error .writerHalfElsewhere := by
  have key : burnRefusal ev e bu = some .writerHalfElsewhere := by
    unfold burnRefusal
    rw [if_neg (by simp [burned]), if_neg (by simp [signed]), if_neg (by simp [donated]),
      if_neg (by simp [paid]), if_pos elsewhere]
  exact burn_refused p ev b r bu e _ present key

/-- Given a burn that burns the token whose writer key did not sign the transaction, when it is
made with any payments, then it is refused `the writer key did not sign`: only the writer burns
(story 10; invariant "only the writer updates and burns"; R3). -/
theorem burn_by_someone_else_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (e : Entry) (present : b.get r = some e)
    (burned : bu.tokenBurned = true) (unsigned : ev.txSigned e.datum.writer = false) :
    stepFn p ev b (.burn r bu) = .error .writerDidNotSign := by
  have key : burnRefusal ev e bu = some .writerDidNotSign := by
    unfold burnRefusal
    rw [if_neg (by simp [burned]), if_pos unsigned]
  exact burn_refused p ev b r bu e _ present key

/-- Given an identity that is not live, when a burn names it, then the step is refused `no such
entry` (R3). -/
theorem burn_of_a_missing_entry_refused (p : Params) (ev : Evidence) (b : Board)
    (r : EntryId) (bu : Burn) (h : b.get r = none) :
    stepFn p ev b (.burn r bu) = .error .noSuchEntry := by
  simp [stepFn, h]

/-- Given an accepted burn, when the board is read, then the entry is gone (story 9; R3). -/
theorem burned_entry_is_gone (p : Params) (ev : Evidence) (b b' : Board)
    (r : EntryId) (bu : Burn) (h : stepFn p ev b (.burn r bu) = .ok b') : b'.get r = none := by
  obtain ⟨e, hg, hu, rfl⟩ := (burn_ok_iff p ev b b' r bu).1 h
  unfold Board.get Board.remove
  apply List.find?_eq_none.2
  intro x hx
  have := (List.mem_filter.1 hx).2
  simpa using this

/-! ### Other entries (R4) -/

/-- Given an accepted step, when an entry the step does not name is read, then it is on the board
after exactly when it was before, identical: a step changes the entries it names and no others
(story 12; invariant "other entries untouched"; R4). -/
theorem other_entries_untouched (p : Params) (ev : Evidence) (b b' : Board)
    (a : Action) (h : stepFn p ev b a = .ok b') (e : Entry) (other : e.ref ∉ touched b a) :
    e ∈ b'.entries ↔ e ∈ b.entries := by
  exact frame p ev b b' a h e other

/-! ### Inversions -/

/-- Every accepted step is a guarded case: a mint of at least one output each of which passes, an
update of a live entry that passes every check, or a burn of a live entry that burns its token, is
signed by the entry's writer key, splits the deposit in halves and pays the writer's half to the
writer key. -/
theorem every_accepted_step_is_a_guarded_case (p : Params) (ev : Evidence)
    (b b' : Board) (a : Action) (h : stepFn p ev b a = .ok b') :
    (∃ outs, a = .mint outs ∧ outs ≠ [] ∧ (∀ o ∈ outs, outRefusal p ev o = none)
        ∧ b' = b.addAll outs) ∨
    (∃ r o e, a = .update r o ∧ b.get r = some e ∧ updateRefusal ev e o = none
        ∧ b' = b.replace r o.datum) ∨
    (∃ r bu e, a = .burn r bu ∧ b.get r = some e ∧ bu.tokenBurned = true
        ∧ ev.txSigned e.datum.writer = true ∧ bu.donation = e.deposit / 2
        ∧ bu.toWriter = e.deposit / 2 ∧ bu.destination = e.datum.writer
        ∧ b' = b.remove r) := by
  cases a with
  | mint outs =>
    obtain ⟨hne, hall, hb⟩ := (mint_ok_iff p ev b b' outs).1 h
    exact Or.inl ⟨outs, rfl, hne, hall, hb⟩
  | update r o =>
    obtain ⟨e, hg, hu, hb⟩ := (update_ok_iff p ev b b' r o).1 h
    exact Or.inr (Or.inl ⟨r, o, e, rfl, hg, hu, hb⟩)
  | burn r bu =>
    obtain ⟨e, hg, hu, hb⟩ := (burn_ok_iff p ev b b' r bu).1 h
    obtain ⟨a1, a2, a3, a4, a5⟩ := (burnRefusal_none_iff ev e bu).1 hu
    exact Or.inr (Or.inr ⟨r, bu, e, rfl, hg, a1, a2, a3, a4, a5, hb⟩)

/-- Every refusal is reached: the refusal of an odd deposit is the deployment's, and each other
named refusal has parameters, evidence, a reachable board and a step refused with exactly that
name. -/
theorem every_refusal_name_is_reachable :
    ∀ why : Refusal, refusalOf (deployFn 1) = some why ∨
      ∃ (p : Params) (ev : Evidence) (b : Board) (a : Action),
        Reach p b ∧ refusalOf (stepFn p ev b a) = some why := by
  open Examples in
  intro why
  cases why
  · exact Or.inl (by decide)
  · exact Or.inr ⟨pOn, ev0, b0, .mint [{ oGood with tokens := 2 }], reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b0, .mint [{ oGood with paid := 1 }], reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b0, .mint [{ oGood with atBoard := false }], reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, evNone, b0, .mint [oGood], reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b0, .mint [], reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b0, .update 0 oGood, reach_b0 _, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .update 0 { oGood with name := "EAAA2" }, reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .update 0 { oGood with datum := { d0 with writer := "other" } },
      reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .update 0 { oGood with paid := 5 }, reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .burn 0 ⟨false, 1000000, 1000000, "ck"⟩, reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .burn 0 ⟨true, 0, 1000000, "ck"⟩, reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .burn 0 ⟨true, 1000000, 0, "ck"⟩, reach_b1, by decide⟩
  · exact Or.inr ⟨pOn, ev0, b1, .burn 0 ⟨true, 1000000, 1000000, "other"⟩, reach_b1, by decide⟩

/-- Refusal names are distinct, so a refusal is told apart by its name (R5). -/
theorem refusal_names_are_distinct (x y : Refusal) (h : x.name = y.name) : x = y := by
  cases x <;> cases y <;> first | rfl | (exfalso; revert h; decide)

/-- An output is refused by the first failing check in the order token, deposit, board address,
writer. -/
theorem output_refusal_follows_guard_order (p : Params) (ev : Evidence) (o : Out) :
    (o.tokens ≠ 1 → outRefusal p ev o = some .notOneToken) ∧
    (o.tokens = 1 → o.paid ≠ p.deposit → outRefusal p ev o = some .depositNotPaid) ∧
    (o.tokens = 1 → o.paid = p.deposit → o.atBoard = false →
      outRefusal p ev o = some .notAtBoard) ∧
    (o.tokens = 1 → o.paid = p.deposit → o.atBoard = true →
      ev.txSigned o.datum.writer = false → outRefusal p ev o = some .writerDidNotSign) := by
  exact ⟨fun w => outRefusal_of_tokens p ev o w, fun one u => outRefusal_of_deposit p ev o one u,
    fun one pd e => outRefusal_of_board p ev o one pd e,
    fun one pd ab u => outRefusal_of_writer p ev o one pd ab u⟩

end CardanoKeri.OobiBoard

#print axioms CardanoKeri.OobiBoard.odd_deposit_deployment_refused
#print axioms CardanoKeri.OobiBoard.reachable_entry_holds_the_deposit
#print axioms CardanoKeri.OobiBoard.every_refusal_name_is_reachable
#print axioms CardanoKeri.OobiBoard.outcome_does_not_depend_on_the_content
