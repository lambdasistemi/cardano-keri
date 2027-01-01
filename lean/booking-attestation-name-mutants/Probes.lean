import CardanoKeri.BookingAttestationName

/-! Probes of the booking-attestation-name mutants. The runner appends this file, without its imports, to the module,
mutated or not; on its own it is the unmutated baseline.
A premise is read off the declared type at a concrete instance and computed, so it answers although the proof no
longer stands; the proofs handed to it are erased. -/

namespace CardanoKeri.BookingAttestationName.Probes
open Singular (TokenId)
open SingularApplicationHeld.Assets (TxView mintQty)
open CardanoKeri.CheckpointDatum
open CardanoKeri.ConsumerIdentity.Bytes (pack)
open CardanoKeri.ConsumerIdentity.Bytes.Vectors (toHex)

/-- The first premise of a declaration's type, computed: `h` is the declaration applied to a concrete instance and
is only read for its type. -/
def premise {P : Prop} [Decidable P] {Q : P → Prop} (_h : ∀ given : P, Q given) : Bool := decide P

/-- What a declaration applied to a concrete instance states, computed. -/
def asked {P : Prop} [Decidable P] (_h : P) : Bool := decide P

/-- The vector claim with a datum that holds a "byte" of 256. -/
def unreal : BookingClaim := { vectorClaim with datum := .list [.bytes [256], .int 0] }

theorem vectorWhole : vectorClaim.datum.Bytewise := by
  simp [vectorClaim, Data.Bytewise, itemsBytewise, CardanoKeri.ConsumerIdentity.Bytes.Bytes]

instance : Decidable vectorClaim.datum.Bytewise := .isTrue vectorWhole

instance : Decidable unreal.datum.Bytewise := .isFalse (by
  simp [unreal, Data.Bytewise, itemsBytewise, CardanoKeri.ConsumerIdentity.Bytes.Bytes])

instance (d : Data) : Decidable (d ≠ d) := .isFalse fun differ => differ rfl

theorem listed {tx : TxView} {asset : TokenId} (one : mintQty tx asset = 1) : asset ∈ tx.mint.map Prod.fst := by
  refine Classical.byContradiction fun absent => ?_
  have none_ : tx.mint.filter (fun entry => entry.1 == asset) = [] :=
    List.filter_eq_nil_iff.mpr fun entry member same =>
      absent (List.mem_map.mpr ⟨entry, member, SingularApplicationHeld.Proofs.token_eq _ _ same⟩)
  simp [mintQty, none_] at one

/-- Deciding what is asked of every asset minted once under a policy: only the listed ones can be. -/
instance {tx : TxView} {id : Nat} {required : TokenId} :
    Decidable (∀ asset : TokenId, asset.policy = id → mintQty tx asset = 1 → asset = required) :=
  decidable_of_iff (∀ asset ∈ tx.mint.map Prod.fst, asset.policy = id → mintQty tx asset = 1 → asset = required)
    ⟨fun all asset own one => all asset (listed one) own one, fun all asset _ => all asset⟩

/-- The one token of the vector claim, minted under policy 1. -/
def ownMint : TxView := ⟨[], [], [(⟨1, pack vectorClaim.preimage⟩, 1)], [1]⟩

def elsewhere : BookingClaim := { vectorClaim with application := 0 }

def blind : List Nat → Nat := fun _ => 0

/-- A hash that tells the vector claim's preimage from every other. -/
def marked : List Nat → Nat := fun bytes => if bytes = vectorClaim.preimage then 0 else 1

def byteCheck : List Nat → Nat := fun bytes => if bytes.all (fun b => decide (b < 256)) then 0 else 1

theorem apart : vectorClaim ≠ elsewhere := fun same => by
  have applications := congrArg BookingClaim.application same
  exact absurd applications (by decide)

theorem told_apart : marked vectorClaim.preimage = marked elsewhere.preimage → vectorClaim.preimage = elsewhere.preimage :=
  fun same => by
    by_cases equal : elsewhere.preimage = vectorClaim.preimage
    · exact equal.symm
    · simp [marked, equal] at same

/-- The vector claim's own token under that hash. -/
def markedMint : TxView := ⟨[], [], [(⟨1, marked vectorClaim.preimage⟩, 1)], [1]⟩

#eval! IO.println s!"PROBE two-applications-two-preimages {vectorClaim.preimage != elsewhere.preimage}"
#eval! IO.println s!"PROBE two-indexes-two-preimages {vectorClaim.preimage != { vectorClaim with output := 4 }.preimage}"
#eval! IO.println
  s!"PROBE two-data-two-preimages {vectorClaim.preimage != { vectorClaim with datum := .int 0 }.preimage}"
#eval! IO.println s!"PROBE two-deposits-two-preimages {vectorClaim.preimage != { vectorClaim with deposit := 0 }.preimage}"
#eval! IO.println s!"PROBE the-contract-vector-bytes {toHex vectorClaim.preimage == contract_vector_bytes}"
#eval! IO.println
  s!"PROBE the-contract-vector-name {toHex (CardanoKeri.ConsumerIdentity.Bytes.blake2b256 vectorClaim.preimage) == contract_vector_name}"
#eval! IO.println
  s!"PROBE the-vector-digest-is-the-hash-of-its-preimage {(contractPolicy 1 pack).digest vectorClaim.claim == pack vectorClaim.preimage}"
#eval! IO.println
  s!"PROBE the-contract-policy-names-the-vector-claim {asked (contractPolicy_names 1 pack vectorClaim)}"
#eval! IO.println
  s!"PROBE nothing-is-asked-of-a-datum-without-real-bytes {asked (contractPolicy_names 1 byteCheck unreal)}"
#eval! IO.println s!"PROBE a-confusing-hash-is-excluded {!(premise (faithful_names (c := vectorClaim)
  (e := elsewhere) (contractPolicy_names 1 blind) (by first | exact vectorWhole | trivial)
  (by first | exact vectorWhole | trivial)))}"
#eval! IO.println s!"PROBE a-datum-without-real-bytes-is-excluded {!(premise (faithful_names (c := unreal)
  (e := vectorClaim) (contractPolicy_names 1 pack)))}"
#eval! IO.println s!"PROBE the-booking-s-own-token-is-excluded {!(premise (another_booking_does_not_serve (tx := markedMint)
  (c := vectorClaim) (e := elsewhere) (contractPolicy_names 1 marked) vectorWhole vectorWhole apart told_apart))}"
#eval! IO.println s!"PROBE the-same-index-is-excluded {!(premise (another_index_does_not_serve (tx := ownMint)
  (contractPolicy_names 1 pack) vectorClaim vectorClaim.output vectorWhole))}"
#eval! IO.println s!"PROBE the-same-datum-is-excluded {!(premise (another_datum_does_not_serve (tx := ownMint)
  (contractPolicy_names 1 pack) vectorClaim vectorClaim.datum vectorWhole vectorWhole))}"
#eval! IO.println s!"PROBE the-same-deposit-is-excluded {!(premise (another_deposit_does_not_serve (tx := ownMint)
  (contractPolicy_names 1 pack) vectorClaim vectorClaim.deposit vectorWhole))}"
#eval! IO.println s!"PROBE the-same-application-is-excluded {!(premise (another_application_does_not_serve
  (tx := ownMint) (contractPolicy_names 1 pack) vectorClaim vectorClaim.application vectorWhole))}"
#eval! IO.println s!"PROBE only-the-named-id-is-served {(contractPolicy 1 pack).minted ownMint vectorClaim.claim &&
  !((contractPolicy 2 pack).minted ownMint vectorClaim.claim)}"

end CardanoKeri.BookingAttestationName.Probes

#print axioms CardanoKeri.BookingAttestationName.preimage_eq_claimBytes
#print axioms CardanoKeri.BookingAttestationName.toData_injective
#print axioms CardanoKeri.BookingAttestationName.preimage_injective
#print axioms CardanoKeri.BookingAttestationName.faithful_names
#print axioms CardanoKeri.BookingAttestationName.another_booking_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.another_index_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.another_datum_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.another_deposit_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.another_application_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.contractPolicy_names
#print axioms CardanoKeri.BookingAttestationName.contractPolicy_asks_for_this_asset
#print axioms CardanoKeri.BookingAttestationName.a_mint_under_another_policy_does_not_serve
#print axioms CardanoKeri.BookingAttestationName.the_vector_booking_passes
#print axioms CardanoKeri.BookingAttestationName.the_vector_booking_with_another_index_is_refused
#print axioms CardanoKeri.BookingAttestationName.two_numbers_read_as_one_datum
#print axioms CardanoKeri.BookingAttestationName.two_claims_of_bare_numbers_have_one_preimage
#print axioms CardanoKeri.BookingAttestationName.two_data_outside_the_byte_range_share_a_number
#print axioms CardanoKeri.BookingAttestationName.without_the_byte_range_no_policy_could_name_bookings
