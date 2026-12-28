import CardanoKeri.Signer.Acceptance

/-! # A commitment the signer pays for names the signer

Opening a commitment locks a deposit at the commitment program, and the datum names a key. A reveal pays
the deposit to that key, and so does the reward of the conviction the commitment is for. The validator asks
that the named key signs, not that it pays: a transaction can take the deposit from one signer and name
another. The signer accepts an opening it pays for only when the commitment names its own key
(`CommitmentNamesItsPayer`, a conjunct of `CommitmentOpenSignerAccepts`). "Pays for" is an input under the
signer's payment credential, whatever its stake part and whatever change comes back.

* What it gives: the commitment is there, holds the deposit and names the signer
  (`accepted_opening_names_its_payer`), and an accepted reveal of that same output pays the deposit to the
  signer's key (`reveal_of_a_signed_opening_pays_the_signer`).
* What it costs, against the acceptance without it (`CommitmentOpenPaymentsAccepted`): an opening none of
  the signer's inputs pays for is judged the same (`an_opening_paid_by_others_is_judged_as_before`),
  nothing is gained (`the_payee_requirement_only_refuses`) and exactly the openings the signer pays for
  that name another are lost (`exactly_the_openings_that_name_another_are_lost`).

An opening two signers pay for names one key, so one of the two refuses it. The payout of a reveal is at the
key alone, without a stake part. It does not say that a reveal happens in time: after the expiry whoever
sweeps takes the deposit, whatever key the commitment names. The reward of a conviction is not claimed here.
The observation has no signatures, so nothing says who signs, and a credential is a number, so nothing says
that the signer's is a key and not a script. -/

set_option autoImplicit false

namespace CardanoKeri.Signer
open Singular SingularApplicationHeld CardanoKeri.Application

/-- An opening the validator accepts places one output at the program: it is there, its datum is read, and
it holds the deposit. -/
theorem commitment_of_accepted {t : CommitmentTerms} {seed : OutRef} {o : Observation}
    (accepts : commitmentOpenAccepts t seed o = true) :
    ∃ out facts, out ∈ scriptOutputs o t.policy ∧ t.decode out.datum = some facts ∧
      out.lovelace = t.deposit := by
  unfold commitmentOpenAccepts at accepts
  split at accepts
  · rename_i out placed
    split at accepts
    · rename_i facts reads
      simp only [Bool.and_eq_true, beq_iff_eq] at accepts
      exact ⟨out, facts, by rw [placed]; exact List.mem_singleton.mpr rfl, reads, accepts.2⟩
    · exact absurd accepts (by simp)
  · exact absurd accepts (by simp)

/-- **The commitment of an opening the signer accepts and pays for names the signer's key**, and holds the
deposit. -/
theorem accepted_opening_names_its_payer (t : CommitmentTerms) (d : Scripts) (script : Nat → Bool)
    (payer : Address) (seed : OutRef) (o : Observation)
    (accepts : CommitmentOpenSignerAccepts t d script payer seed o)
    (pays : ∃ x ∈ o.inputs, x.credential = payer.paymentCredential) :
    ∃ out facts, out ∈ scriptOutputs o t.policy ∧ t.decode out.datum = some facts ∧
      facts.payee = payer.paymentCredential ∧ out.lovelace = t.deposit := by
  obtain ⟨out, facts, placed, reads, deposit⟩ := commitment_of_accepted accepts.1.1
  exact ⟨out, facts, placed, reads, accepts.2 pays out placed facts reads, deposit⟩

/-- **A reveal of that same commitment pays the signer**: exactly the deposit, at the signer's key without
a stake part, in the output the reveal names. -/
theorem reveal_of_a_signed_opening_pays_the_signer (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o later : Observation) (index : Nat)
    (accepts : CommitmentOpenSignerAccepts t d script payer seed o)
    (pays : ∃ x ∈ o.inputs, x.credential = payer.paymentCredential)
    (out : ObservedOutput) (facts : CommitmentFacts) (placed : out ∈ scriptOutputs o t.policy)
    (reads : t.decode out.datum = some facts)
    (reveals : commitmentRevealAccepts t out.reference index later = true)
    (same : later.inputs.find? (fun x => x.reference == out.reference) = some out) :
    ∃ payout, later.outputs[index]? = some payout ∧
      placedPayout t payer.paymentCredential payout = true := by
  have own := accepts.2 pays out placed facts reads
  unfold commitmentRevealAccepts at reveals
  rw [same] at reveals
  simp only [reads, Bool.and_eq_true] at reveals
  have paid := reveals.2
  split at paid
  · rename_i payout here
    exact ⟨payout, here, by rw [← own]; exact paid⟩
  · exact absurd paid (by simp)

/-- **An opening the signer pays nothing for is judged as without the requirement**: the key a commitment
names may sign it while others pay. -/
theorem an_opening_paid_by_others_is_judged_as_before (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o : Observation)
    (others : ∀ x ∈ o.inputs, x.credential ≠ payer.paymentCredential) :
    CommitmentOpenSignerAccepts t d script payer seed o ↔
      CommitmentOpenPaymentsAccepted t d script payer seed o :=
  ⟨And.left, fun accepts => ⟨accepts, fun ⟨x, spent, own⟩ => absurd own (others x spent)⟩⟩

/-- **The requirement only refuses**: the signer accepts no opening it did not accept without it. -/
theorem the_payee_requirement_only_refuses (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o : Observation)
    (accepts : CommitmentOpenSignerAccepts t d script payer seed o) :
    CommitmentOpenPaymentsAccepted t d script payer seed o :=
  accepts.1

/-- **Exactly the openings the signer pays for that name another are lost**, in both directions. -/
theorem exactly_the_openings_that_name_another_are_lost (t : CommitmentTerms) (d : Scripts)
    (script : Nat → Bool) (payer : Address) (seed : OutRef) (o : Observation) :
    (CommitmentOpenPaymentsAccepted t d script payer seed o ∧
      ¬ CommitmentOpenSignerAccepts t d script payer seed o) ↔
    (CommitmentOpenPaymentsAccepted t d script payer seed o ∧
      (∃ x ∈ o.inputs, x.credential = payer.paymentCredential) ∧
      ∃ out facts, out ∈ scriptOutputs o t.policy ∧ t.decode out.datum = some facts ∧
        facts.payee ≠ payer.paymentCredential) := by
  constructor
  · rintro ⟨accepts, lost⟩
    refine ⟨accepts, Classical.byContradiction fun none_ => lost ⟨accepts, fun pays => ?_⟩, ?_⟩
    · exact absurd pays none_
    · refine Classical.byContradiction fun none_ => lost ⟨accepts, fun _ out placed facts reads => ?_⟩
      exact Classical.byContradiction fun other => none_ ⟨out, facts, placed, reads, other⟩
  · rintro ⟨accepts, pays, out, facts, placed, reads, other⟩
    exact ⟨accepts, fun signed => other (signed.2 pays out placed facts reads)⟩

end CardanoKeri.Signer
