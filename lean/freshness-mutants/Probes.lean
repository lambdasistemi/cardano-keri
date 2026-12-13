import CardanoKeri.Freshness.Machine

/-!
# Mutation probes for the freshness model

Each probe is a concrete trace and a decidable check of one theorem's
statement on it. On the model every probe is `true`. Each mutant of
`mutants.tsv` is a single change of `Machine.lean`; under it, the probes the
table names turn `false`, which is a concrete counterexample to the theorems
the table names. `run.sh` applies every mutant to a disposable copy, compiles
this file against it and records the result in `results.txt`.
-/

namespace CardanoKeri.Freshness.Probes
open CardanoKeri.Freshness

def roster3 : List Witness := [1, 2, 3]
def lenient : Consumer := ⟨1, none, .latestEvent⟩
def strict : Consumer := ⟨2, some ⟨2, 100⟩, .establishment⟩
def three : Consumer := ⟨3, some ⟨3, 100⟩, .establishment⟩
def young : Consumer := ⟨4, some ⟨2, 3⟩, .establishment⟩
def latest : Consumer := ⟨5, some ⟨2, 100⟩, .latestEvent⟩
def estOnly : Consumer := ⟨6, some ⟨2, 100⟩, .establishment⟩

/-- An unwilling controller with public witnesses 1–3, threshold 2. -/
def base : State := initial 100 ⟨10, 11, roster3, 2⟩ roster3 0 10 5 50 false true
/-- A willing controller with private witnesses. -/
def mine : State := initial 200 ⟨20, 21, roster3, 2⟩ roster3 0 10 5 50 true false
/-- Key 10 next 10: a rotation keeps the key, isolating `ee`. -/
def same : State := initial 300 ⟨10, 10, roster3, 2⟩ roster3 0 10 5 50 true true

def run (s : State) (xs : List Action) : Option State := (replay s xs).toOption
def ok (s : State) (xs : List Action) (a : Action) : Bool :=
  match run s xs with | some t => (step t a).toBool | none => false
def err (s : State) (xs : List Action) (a : Action) (r : Refusal) : Bool :=
  match run s xs with
  | some t => match step t a with | .error e => e == r | .ok _ => false
  | none => false
def after (s : State) (xs : List Action) (f : State → Bool) : Bool :=
  match run s xs with | some t => f t | none => false

def staleFacts : Facts := ⟨0, 100, 0, 10, 11, roster3, 2⟩
/-- Rotate to key 11 (all receipt), leak 10. -/
def rotated : List Action := [.rotate 101 12 roster3 2 roster3, .leak 10]

/-! ## Evidence -/

/-- `held_reply_honest_or_forged`, `forge_*`: an uncompromised witness cannot forge. -/
def pForge : Bool := err base [] (.forge 2 0 staleFacts) .witnessNotCompromised
/-- `held_reply_honest_or_forged`, `lagging_witnesses_*`, `query_ok_iff`: a
witness that did not receipt the rotation reports the stale state. -/
def pQueryLag : Bool :=
  after base [.rotate 101 12 roster3 1 [1], .query .attacker 3]
    (fun t => t.replies.any (fun h => h.reply.facts.ee == 0))
/-- `minted_attestation_witnessed`, `mint_*`: a reply from an unlisted witness is refused. -/
def pMintUnlisted : Bool :=
  err base [.compromise 9, .forge 9 0 staleFacts] (.mint .attacker 50 [⟨9, 0, staleFacts⟩])
    .unlistedWitness
/-- `minted_attestation_witnessed`, `mint_*`: another roster is refused. -/
def pMintRoster : Bool :=
  err base [.compromise 1, .forge 1 0 { staleFacts with b := [88] }]
    (.mint .attacker 50 [⟨1, 0, { staleFacts with b := [88] }⟩]) .notCheckpointState
/-- `minted_attestation_witnessed`, `mint_*`: another threshold is refused. -/
def pMintThreshold : Bool :=
  err base [.compromise 1, .forge 1 0 { staleFacts with bt := 1 }]
    (.mint .attacker 50 [⟨1, 0, { staleFacts with bt := 1 }⟩]) .notCheckpointState
/-- `mint_dates_bounded`, `mint_*`: a reply dated after the upper bound is refused. -/
def pMintFuture : Bool :=
  err base [.compromise 1, .forge 1 90 staleFacts] (.mint .attacker 50 [⟨1, 90, staleFacts⟩])
    .futureDated
/-- `fresh_spend_signer_was_current`, `minted_attestation_witnessed`: one
compromised witness cannot count three times. -/
def pMintDup : Bool :=
  err base (rotated ++ [.compromise 1, .forge 1 0 staleFacts])
    (.mint .attacker 50 [⟨1, 0, staleFacts⟩, ⟨1, 0, staleFacts⟩, ⟨1, 0, staleFacts⟩])
    .duplicateWitness

/-! ## Keys -/

def oneAtt : Attestation := ⟨0, 100, 0, 10, 11, 0, 1⟩
def twoReplies : List Action := [.leak 10, .compromise 1, .compromise 2, .forge 1 0 staleFacts,
  .forge 2 0 staleFacts, .mint .attacker 50 [⟨1, 0, staleFacts⟩, ⟨2, 0, staleFacts⟩]]
def twoAtt : Attestation := ⟨0, 100, 0, 10, 11, 0, 2⟩
/-- `one_attestation_two_maximum_ages`, `fresh_*`: an attestation older than
the maximum age is refused. -/
def pTooOld : Bool := err base (twoReplies ++ [.tick 20]) (.spend young .attacker 10 50 (some twoAtt)) .tooOld
/-- `fresh_acceptance_needs_a_token`, `fresh_*`: an unminted attestation is refused. -/
def pNotMinted : Bool := err base [.leak 10] (.spend strict .attacker 10 50 (some twoAtt)) .notMinted
/-- `leaked_key_spends_without_freshness`: a consumer requiring none accepts. -/
def pLenient : Bool := ok base rotated (.spend lenient .attacker 10 50 none)
/-- `unwilling_controller_never_spends`: an unwilling controller cannot sign. -/
def pUnwillingSign : Bool := err base [] (.spend lenient .controller 10 50 none) .cannotSign
/-- `spend_keeps_tokens`: a spend keeps the presented token. -/
def pSpendKeeps : Bool :=
  after base (twoReplies ++ [.spend strict .attacker 10 50 (some twoAtt)]) (·.tokens.length == 1)
def issue7 : List Action := [.interact 101 [.issue 7] roster3]
def issueFacts : Facts := ⟨1, 101, 0, 10, 11, roster3, 2⟩
def anchorAtt : Attestation := ⟨1, 101, 0, 10, 11, 0, 2⟩
def anchorReplies : List Action := [.compromise 1, .compromise 2, .forge 1 0 issueFacts,
  .forge 2 0 issueFacts, .mint .hunter 50 [⟨1, 0, issueFacts⟩, ⟨2, 0, issueFacts⟩]]
def anchorRepliesH : List Action := [.compromise 1, .compromise 2, .forge 1 0 issueFacts,
  .forge 2 0 issueFacts]
/-- `consume_keeps_tokens`: an anchor read keeps the presented token. -/
def pConsumeKeeps : Bool :=
  after base (issue7 ++ [.compromise 1, .compromise 2, .forge 1 0 issueFacts, .forge 2 0 issueFacts,
      .mint .attacker 50 [⟨1, 0, issueFacts⟩, ⟨2, 0, issueFacts⟩],
      .consume latest .attacker 1 (.valid 7) 50 (some anchorAtt)])
    (·.tokens.length == 1)
/-- `spend_ignores_holder`, `consume_ignores_holder`: the holder is irrelevant. -/
def pHolder : Bool :=
  match run base twoReplies with
  | some t => (step { t with tokens := t.tokens.map fun k => { k with holder := .hunter } }
      (.spend strict .attacker 10 50 (some twoAtt))).toBool
  | none => false
/-- `advance_moves_checkpoint`, `advance_*`: no advance to the current event. -/
def pAdvanceOrder : Bool := err base [] (.advance .hunter 0) .notLaterEstablishment
/-- `mismatched_attestation_refused_*`, `attestation_stops_matching_after_advance`:
same key and next key, different establishment event. -/
def sameFacts : Facts := ⟨0, 300, 0, 10, 10, roster3, 2⟩
def pNamesEe : Bool :=
  err same [.query .controller 1, .query .controller 2,
      .mint .controller 50 [⟨1, 1, sameFacts⟩, ⟨2, 2, sameFacts⟩],
      .rotate 301 10 roster3 2 roster3, .advance .controller 1]
    (.spend strict .controller 10 50 (some ⟨0, 300, 0, 10, 10, 1, 2⟩)) .notCheckpointState

/-! ## Anchors -/

def revoked : List Action := issue7 ++ [.interact 102 [.revoke 7] roster3]
def revokedFacts : Facts := ⟨2, 102, 0, 10, 11, roster3, 2⟩
def revokedAtt : Attestation := ⟨2, 102, 0, 10, 11, 0, 2⟩
def revokedMint : List Action := [.compromise 1, .compromise 2, .forge 1 0 revokedFacts,
  .forge 2 0 revokedFacts, .mint .attacker 50 [⟨1, 0, revokedFacts⟩, ⟨2, 0, revokedFacts⟩]]
/-- `fresh_anchor_reads_the_log_within_age`, `fresh_*`: the latest-event
comparison refuses a prefix. -/
def pLatest : Bool :=
  err base (revoked ++ revokedMint) (.consume latest .attacker 1 (.valid 7) 50 (some revokedAtt))
    .notLatestEvent
/-- `establishment_comparison_misses_a_revocation`: the establishment
comparison accepts that prefix. -/
def pEstMisses : Bool :=
  ok base (revoked ++ revokedMint) (.consume estOnly .attacker 1 (.valid 7) 50 (some revokedAtt))
/-- `fresh_anchor_never_misses_an_old_revocation`, `accepted_anchor_holds_on_a_prefix`:
a revoked credential does not hold. -/
def pRevoked : Bool := err base revoked (.consume lenient .hunter 2 (.valid 7) 50 none) .notAnchored
/-- `accepted_anchor_holds_on_a_prefix`, `consume_*`: an unissued credential does not hold. -/
def pUnissued : Bool := err base [] (.consume lenient .hunter 0 (.valid 8) 50 none) .notAnchored
/-- `stale_checkpoint_starves_a_later_delegation`, `consume_*`. -/
def pStarve : Bool :=
  err base [.rotate 101 12 roster3 2 roster3, .interact 102 [.delegate 9] roster3]
    (.consume lenient .hunter 2 (.delegated 9) 50 none) .signedByLaterKeys

/-! ## Publicity and willingness -/

def privBase : State := initial 400 ⟨40, 41, roster3, 2⟩ roster3 0 10 5 50 false false
/-- `public_witnesses_let_a_hunter_advance`. -/
def pPublicAdvance : Bool := ok base [.rotate 101 12 roster3 2 roster3] (.advance .hunter 1)
/-- `private_witnesses_drag_without_bound`: a served prefix is readable. -/
def pServed : Bool := ok privBase [.interact 401 [.issue 7] roster3, .serve 2]
  (.consume lenient .hunter 1 (.valid 7) 50 none)
/-- `private_witnesses_answer_no_third_party`, `query_*`. -/
def pPrivateQuery : Bool := err privBase [] (.query .hunter 1) .privateWitnesses
/-- `public_witnesses_answer_a_hunter`. -/
def pPublicQuery : Bool := ok base [] (.query .hunter 1)
/-- `unwilling_controller_queries_nothing`, `query_*`, `advance_*`. -/
def pUnwillingQuery : Bool := err base [] (.query .controller 1) .unwillingController
/-- `willing_controller_attests_privately`, `willing_controller_refutes`:
the controller reaches its private witnesses. -/
def pOwnWitnesses : Bool := ok mine [] (.query .controller 1)
/-- `private_witnesses_drag_without_bound`: publicity changes are logged. -/
def pLogged : Bool := after privBase [.setPublic true] (fun t => publicAt t t.now)
/-- `current_roster_has_enough_up_to_date`: receipting witnesses have the log. -/
def pReceive : Bool := after base [.rotate 101 12 roster3 2 roster3] (fun t => seenBy t.seen 1 == 2)
/-- `joint_rotation_lag_bounded`: a late receipt does not count before its instant. -/
def pJointByTime : Bool :=
  after base [.rotate 101 12 roster3 1 [1], .tick 5, .receipt 1 [2]]
    (fun t => !jointBy t.kel t.faultBound 1 2)

/-! ## The suspension -/

def healthy : List Action := [.rotate 101 12 roster3 2 roster3]
def unjoint : List Action := [.rotate 101 12 [4, 5, 6] 2 [4, 5]]
/-- `no_spend_while_claimed`, `spend_*`. -/
def pKeysRetired : Bool := err base (rotated ++ [.suspend .attacker 1]) (.spend lenient .attacker 10 50 none) .keysRetired
/-- `no_spend_while_suspended`, `spend_*`. -/
def pSpendSuspended : Bool :=
  err base (unjoint ++ [.leak 10, .suspend .hunter 1, .tick 10, .settle .hunter])
    (.spend lenient .attacker 10 50 none) .suspendedCheckpoint
/-- `no_anchor_while_suspended`, `consume_*`: the credential is issued before the rotation, so
without the suspension guard the read is accepted; any refusal satisfies the theorem. -/
def pConsumeSuspended : Bool :=
  match run base [.interact 102 [.issue 7] roster3, .rotate 101 12 [4, 5, 6] 2 [4, 5],
      .suspend .hunter 2, .tick 10, .settle .hunter] with
  | some t => !(step t (.consume lenient .hunter 1 (.valid 7) 50 none)).toBool
  | none => false
/-- `no_advance_while_suspended`, `advance_*`. -/
def pAdvanceSuspended : Bool :=
  err base (healthy ++ [.suspend .attacker 1, .tick 10, .settle .hunter]) (.advance .hunter 1)
    .suspendedCheckpoint
/-- `unfollowable_rotation_ends_in_suspension`, `advance_*`. -/
def pAdvanceJoint : Bool := err base unjoint (.advance .hunter 1) .notJointlyConfirmed
/-- `claim_needs_the_committed_rotation`, `suspend_*`: an arbitrary state whose
following rotation is not signed by the committed key. -/
def badRotation : State :=
  { base with kel := base.kel ++ [⟨101, 1, .establishment ⟨77, 12, roster3, 2⟩, [(1, 1), (2, 1)]⟩] }
def pCommitted : Bool := err badRotation [] (.suspend .hunter 1) .notCommittedKeys
/-- `suspension_only_by_settlement`, `settle_*`: no settlement inside the window. -/
def pWindow : Bool := err base (healthy ++ [.suspend .attacker 1]) (.settle .hunter) .windowOpen
/-- `settlement_enabled`, `unfollowable_rotation_is_suspendable`,
`committed_unfollowable_claim_settles`. -/
def pSettle : Bool := ok base (unjoint ++ [.suspend .hunter 1, .tick 10]) (.settle .hunter)
/-- `unfollowable_claim_stands`, `refute_*`. -/
def pRefuteJoint : Bool := err base (unjoint ++ [.suspend .hunter 1]) (.refute .attacker 1) .notJointlyConfirmed
/-- `refuter_saves_a_followable_checkpoint`: refutation after the window. -/
def pLateRefute : Bool := ok base (healthy ++ [.suspend .attacker 1, .tick 10]) (.refute .hunter 1)
/-- `refutation_names_the_claim`, `refute_*`. -/
def pRefuteName : Bool := err base (healthy ++ [.suspend .attacker 1]) (.refute .hunter 2) .notClaimedRotation
/-- `refuted_claimant_loses_its_stake`, `healthy_claim_refuted_and_slashed`. -/
def pSlashTo : Bool :=
  after base (healthy ++ [.suspend .attacker 1, .refute .hunter 1])
    (fun t => t.slashed == [⟨.attacker, .hunter, 5⟩] && t.payouts.isEmpty)
/-- `refuted_suspender_loses_the_bond`: an advance slashes too. -/
def pAdvanceSlash : Bool :=
  after base (healthy ++ [.suspend .attacker 1, .advance .hunter 1])
    (fun t => t.slashed == [⟨.attacker, .hunter, 5⟩])
/-- `claim_ends_past_the_rotation_or_suspended`: a refutation advances. -/
def pRefuteAdvances : Bool :=
  after base (healthy ++ [.suspend .attacker 1, .refute .hunter 1]) (·.checkpoint == 1)
/-- `suspension_lifted_only_by_quorum_receipts`, `lift_*`. -/
def pLiftJoint : Bool :=
  err base (unjoint ++ [.suspend .hunter 1, .tick 10, .settle .hunter]) (.lift .hunter) .notJointlyConfirmed
/-- `lifting_follows_the_rotation`. -/
def pLift : Bool :=
  after base (healthy ++ [.suspend .attacker 1, .tick 10, .settle .hunter, .lift .hunter])
    (fun t => t.checkpoint == 1 && t.reposts == [(.hunter, 50)] && t.bondHeld)
/-- `late_receipts_lift_a_suspension`, `receipt_*`. -/
def pLateReceipts : Bool :=
  ok base (unjoint ++ [.suspend .hunter 1, .tick 10, .settle .hunter, .receipt 1 [1, 2]]) (.lift .hunter)
/-- `settlement_pays_the_freeze_bond`. -/
def pPayout : Bool :=
  after base (unjoint ++ [.suspend .hunter 1, .tick 10, .settle .hunter])
    (fun t => t.payouts == [(.hunter, 55)] && !t.bondHeld && t.stakeHeld == 0)
/-- `stake_held_while_claimed`. -/
def pStake : Bool := after base (healthy ++ [.suspend .attacker 1]) (·.stakeHeld == 5)
/-- `followable_checkpoint_suspended_without_a_refuter`. -/
def pFollowableClaim : Bool := ok base healthy (.suspend .attacker 1)
/-- `willing_controller_refutes`, `controller_refutes_when_the_endpoint_is_down`. -/
def mineFacts : Facts := ⟨0, 200, 0, 20, 21, roster3, 2⟩
def minePublic : State := initial 200 ⟨20, 21, roster3, 2⟩ roster3 0 10 5 50 true true
def pControllerRefutes : Bool :=
  ok minePublic [.rotate 201 22 roster3 2 roster3, .suspend .attacker 1, .setPublic false]
    (.refute .controller 1)

/-- `refuted_claim_never_settles`, `open_claim_names_the_committed_rotation` (R19). -/
def pRefutedNeverSettles : Bool :=
  err base (healthy ++ [.suspend .attacker 1, .refute .hunter 1, .tick 20]) (.settle .hunter) .noClaim

/-- `open_claim_names_the_committed_rotation`, `suspend_*`: a claim names the next rotation only. -/
def pFollowing : Bool :=
  err base [.rotate 101 11 roster3 2 roster3, .rotate 102 12 roster3 2 roster3] (.suspend .hunter 2)
    .notFollowingRotation

/-- `replaced_roster_satisfies_any_minimum`, `lagging_witnesses_satisfy_a_low_minimum`:
the cut witnesses' stale replies let a retired key spend. -/
def pReplacedAccept : Bool :=
  ok base [.rotate 101 12 [4, 5, 6] 2 [4, 5], .leak 10, .query .attacker 1, .query .attacker 2,
      .query .attacker 3, .mint .attacker 50 [⟨1, 2, staleFacts⟩, ⟨2, 3, staleFacts⟩, ⟨3, 4, staleFacts⟩]]
    (.spend three .attacker 10 50 (some ⟨0, 100, 0, 10, 11, 2, 3⟩))
/-- `followable_checkpoint_suspended_without_a_refuter`: a claim on a jointly
confirmed rotation settles when nobody refutes. -/
def pSettleHealthy : Bool := ok base (healthy ++ [.suspend .attacker 1, .tick 10]) (.settle .hunter)
/-- `advanced_claim_never_settles`: after an advance the claim cannot settle. -/
def pAdvancedNeverSettles : Bool :=
  err base (healthy ++ [.suspend .attacker 1, .advance .hunter 1, .tick 20]) (.settle .hunter) .noClaim
/-- `suspend_refusals`: a second claim is refused as `claimOpen`. -/
def pClaimOpen : Bool := err base (healthy ++ [.suspend .attacker 1]) (.suspend .hunter 1) .claimOpen
/-- `acceptedBy_ok_iff`: an interaction below threshold is refused. (The edit inside `acceptedBy`
reaches `interact` unchanged, so this probe does not bind `interact_ok_iff`.) -/
def pUnderInteract : Bool := err base [] (.interact 101 [] [1]) .underReceipted

/-- `mint_refusals`: a mint counts only replies held before it. (This edit does not falsify
`willing_controller_attests_privately`; `query-controller-needs-public` does.) -/
def pMintHeld : Bool :=
  err mine [.query .controller 1] (.mint .controller 50 [⟨1, 1, mineFacts⟩, ⟨2, 2, mineFacts⟩]) .replyNotHeld

/-! ## Total actions and named refusals -/

/-- `tick_ok_iff`, `tick_never_refused`. -/
def pTick : Bool := after base [.tick 0, .tick 3] (·.now == 3)
/-- `setPublic_ok_iff`, `setPublic_never_refused`. -/
def pSetPublic : Bool := after base [.setPublic false, .setPublic false] (!·.witnessesPublic)
/-- `compromise_ok_iff`, `compromise_never_refused`. -/
def pCompromise : Bool := after base [.compromise 1, .compromise 1] (·.compromised == [1, 1])
/-- `rotate_refusals`. -/
def pSaid : Bool := err base [] (.rotate 100 12 roster3 2 roster3) .saidReused
/-- `rotationAcceptedBy_refusals`, `rotate_refusals`. -/
def pUnder : Bool := err base [] (.rotate 101 12 roster3 2 [1]) .underReceipted
/-- `acceptedBy_refusals`. A swap inside `acceptedBy` reaches `interact` unchanged, so this
probe does not bind `interact_refusals`; `pSaidInteract` does. -/
def pUnlisted : Bool := err base [] (.interact 101 [] [9, 1]) .unlistedReceipt
/-- `interact_refusals`: a reused digest is refused before acceptance. -/
def pSaidInteract : Bool := err base [] (.interact 100 [] roster3) .saidReused
/-- `receipt_refusals`. -/
def pDupReceipt : Bool := err base [] (.receipt 0 [1]) .duplicateReceipt
/-- `serve_refusals`. -/
def pServe : Bool := err base [] (.serve 5) .servedBeyondLog
/-- `leak_refusals`. -/
def pLeak : Bool := err base [] (.leak 99) .keyNotInLog
/-- `burn_refusals`. -/
def pBurn : Bool := err base [] (.burn .hunter twoAtt) .noToken
/-- `lift_refusals`. -/
def pNotSuspended : Bool := err base [] (.lift .hunter) .notSuspended
/-- `fresh_refusals`. -/
def pNoAttestation : Bool := err base rotated (.spend strict .attacker 10 50 none) .noAttestation

def all : List (String × Bool) := [
  ("pForge", pForge), ("pQueryLag", pQueryLag), ("pMintUnlisted", pMintUnlisted),
  ("pMintRoster", pMintRoster), ("pMintThreshold", pMintThreshold), ("pMintFuture", pMintFuture),
  ("pMintDup", pMintDup), ("pTooOld", pTooOld), ("pNotMinted", pNotMinted), ("pLenient", pLenient),
  ("pUnwillingSign", pUnwillingSign), ("pSpendKeeps", pSpendKeeps), ("pConsumeKeeps", pConsumeKeeps),
  ("pHolder", pHolder), ("pAdvanceOrder", pAdvanceOrder), ("pNamesEe", pNamesEe),
  ("pLatest", pLatest), ("pEstMisses", pEstMisses), ("pRevoked", pRevoked),
  ("pUnissued", pUnissued), ("pStarve", pStarve), ("pPublicAdvance", pPublicAdvance),
  ("pServed", pServed), ("pPrivateQuery", pPrivateQuery), ("pPublicQuery", pPublicQuery),
  ("pUnwillingQuery", pUnwillingQuery), ("pOwnWitnesses", pOwnWitnesses), ("pLogged", pLogged),
  ("pReceive", pReceive), ("pJointByTime", pJointByTime), ("pKeysRetired", pKeysRetired),
  ("pSpendSuspended", pSpendSuspended), ("pConsumeSuspended", pConsumeSuspended),
  ("pAdvanceSuspended", pAdvanceSuspended), ("pAdvanceJoint", pAdvanceJoint),
  ("pCommitted", pCommitted), ("pWindow", pWindow), ("pSettle", pSettle),
  ("pRefuteJoint", pRefuteJoint), ("pLateRefute", pLateRefute), ("pRefuteName", pRefuteName),
  ("pSlashTo", pSlashTo), ("pAdvanceSlash", pAdvanceSlash), ("pRefuteAdvances", pRefuteAdvances),
  ("pLiftJoint", pLiftJoint), ("pLift", pLift), ("pLateReceipts", pLateReceipts),
  ("pPayout", pPayout), ("pStake", pStake), ("pFollowableClaim", pFollowableClaim),
  ("pControllerRefutes", pControllerRefutes), ("pRefutedNeverSettles", pRefutedNeverSettles), ("pReplacedAccept", pReplacedAccept),
  ("pSettleHealthy", pSettleHealthy), ("pAdvancedNeverSettles", pAdvancedNeverSettles),
  ("pClaimOpen", pClaimOpen), ("pMintHeld", pMintHeld), ("pUnderInteract", pUnderInteract), ("pFollowing", pFollowing), ("pTick", pTick), ("pSetPublic", pSetPublic),
  ("pCompromise", pCompromise), ("pSaid", pSaid), ("pUnder", pUnder), ("pUnlisted", pUnlisted), ("pSaidInteract", pSaidInteract),
  ("pDupReceipt", pDupReceipt), ("pServe", pServe), ("pLeak", pLeak), ("pBurn", pBurn),
  ("pNotSuspended", pNotSuspended), ("pNoAttestation", pNoAttestation)]

#eval all.map fun (n, b) => s!"PROBE {n} {b}"

end CardanoKeri.Freshness.Probes
