import CardanoKeri.OobiBoard

/-! The invariant of reachable boards, the order an entry's date may climb in, and the
constants that the statements of `CardanoKeri.OobiBoardGoals` use. -/
namespace CardanoKeri.OobiBoard

/-- What every board a step produces satisfies, under a parameter record: each entry is
found by its target's prefix, has a well-formed date, holds the deposit, is a witness
record only when switched on and then is about its own witness; identities are distinct
and below the next identity to give. -/
def Good (p : Params) (b : Board) : Prop :=
  (∀ e ∈ b.entries,
    hasPrefix e.name (p.prefixOf e.datum.target) = true
    ∧ (parseDt e.datum.date).isSome = true
    ∧ e.deposit = p.deposit
    ∧ (e.kind = .witnessRecord → p.witnessRecords = true ∧ e.datum.target = e.datum.writer))
  ∧ (b.entries.map (·.ref)).Nodup
  ∧ ∀ e ∈ b.entries, e.ref < b.next

/-- A date text that is the same text or denotes a strictly later instant. -/
def Climb (d d' : String) : Prop :=
  d' = d ∨ ∃ c n, instantOf d = some c ∧ instantOf d' = some n ∧ c < n

/-- An identity that is not live and will never be given again. -/
def Gone (r : EntryId) (b : Board) : Prop :=
  r < b.next ∧ r ∉ b.entries.map (·.ref)


/-- A datum of a kind is authenticated for a view when the selected writer rule accepts it
(R1, R2, R3): a witness record about its own witness carries that witness's signature; an
address entry carries, under the introduction rule, a signature of a current key of its
writer's live checkpoint over the datum, and under the named-key rule, the signature of
the Cardano key its datum names on the transaction. -/
def Authenticated (p : Params) (ev : Evidence) (v : View) (kind : Kind) (d : Datum) : Prop :=
  (kind = .witnessRecord ∧ d.target = d.writer ∧ ev.witnessSigned d = true) ∨
  (kind = .address ∧
    ((p.rule = .introduction ∧ ∃ c, v.get d.writer = some c ∧ c.live = true ∧
        ∃ k ∈ c.keys, ev.verifies k d = true) ∨
     (p.rule = .namedKey ∧ ∃ k, d.key = some k ∧ ev.txSigned k = true)))

end CardanoKeri.OobiBoard
