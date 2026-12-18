# Functions (new signatures only)

- `owedInTransaction (i : Interpretation) (release : PublishedRelease) (o : Observation) (flows : List Checkpoint.Flow) (address : Nat) : Nat`
- `ComposedRefundsPaid (i : Interpretation) (release : PublishedRelease) (o : Observation) (flows : List Checkpoint.Flow) : Prop`, with a Bool mirror and its equivalence theorem
- `RefundsComposedInEveryTransaction : Prop`: over every reachable composed transaction the model accepts
- `refunds_composed_refuted : ¬ RefundsComposedInEveryTransaction`

Names may change to fit the model's vocabulary; the change is recorded here
before work continues.
