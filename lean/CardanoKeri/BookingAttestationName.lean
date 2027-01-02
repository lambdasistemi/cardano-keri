import CardanoKeri.Attestation
import CardanoKeri.CheckpointDatumGoals
import CardanoKeri.ConsumerBytesVectors

/-! # The name of a booking attestation

A booking is served by a token the attestation policy minted, named by the hash of the claim: a tag, the
application, the output index, the initial datum and the deposit. The token of another index, datum, deposit or
application does not serve. The hash is a parameter: two claims have two names when it does not confuse their
preimages.

What is not covered:
- The model holds the datum as a number, the contract as data. The guarantee is for numbers `raw d` of data with
  real bytes. Outside that the name need not agree with the contract's, and two different claims can have one name.
- The refusals are about a mint that holds, under the policy, no booking's token at quantity one other than the
  named one's (an empty mint included). A mint with several other names is not covered.
- The output index and the deposit are natural numbers; the contract's are integers. Negative values are outside
  the statements.
- That `cbor` is the chain's serialisation is shown by the contract's vectors for their data; it is not proved. -/

namespace CardanoKeri.BookingAttestationName
open Singular
open SingularApplicationHeld.Assets
open CardanoKeri.CheckpointDatum
open CardanoKeri.ConsumerIdentity.Bytes (pack unpack ofBytes constr bstr utf8 blake2b256)
open CardanoKeri.ConsumerIdentity.Bytes.Vectors (toHex ofHex)
open CardanoKeri.Attestation

/-! ## The preimage -/

/-- The contract's tag of a booking claim. -/
def claimTag : String := "cardano-keri/book-registration/v1"

/-- The bytes the contract hashes, over a datum already serialised. -/
def claimBytes (application output : Nat) (datum : List Nat) (deposit : Nat) : List Nat :=
  constr 0 [bstr (utf8 claimTag), bstr (unpack application), cbor (.int output), datum, cbor (.int deposit)]

/-- What a booking claim says, the datum as data. -/
structure BookingClaim where
  application : Nat
  output : Nat
  datum : Data
  deposit : Nat

/-- The claim as Plutus Data: constructor 0 with the tag and the four values. -/
def BookingClaim.toData (c : BookingClaim) : Data :=
  .constr 0 [.bytes (utf8 claimTag), .bytes (unpack c.application), .int c.output, c.datum, .int c.deposit]

/-- The bytes that are hashed: the serialisation of that Data. -/
def BookingClaim.preimage (c : BookingClaim) : List Nat := cbor c.toData

/-- The model's claim for it, the datum carried as its number. -/
def BookingClaim.claim (c : BookingClaim) : Claim := .book c.application c.output (raw c.datum) c.deposit

/-- Both ways of writing the bytes agree. -/
theorem preimage_eq_claimBytes (c : BookingClaim) :
    c.preimage = claimBytes c.application c.output (cbor c.datum) c.deposit := by
  simp [BookingClaim.preimage, BookingClaim.toData, claimBytes, cbor, cborItems, constr, constrTag, wrapList, CardanoKeri.ConsumerIdentity.Bytes.head, CardanoKeri.ConsumerIdentity.Bytes.be]

/-- Two claims with the same Data are the same claim. -/
theorem toData_injective {c e : BookingClaim} (h : c.toData = e.toData) : c = e := by
  obtain ⟨application, output, datum, deposit⟩ := c
  obtain ⟨application', output', datum', deposit'⟩ := e
  simp only [BookingClaim.toData, Data.constr.injEq, List.cons.injEq, Data.bytes.injEq, Data.int.injEq, and_true,
    true_and] at h
  obtain ⟨applications, outputs, data, deposits⟩ := h
  have outputs : output = output' := by exact_mod_cast outputs
  have deposits : deposit = deposit' := by exact_mod_cast deposits
  have applications := CardanoKeri.ConsumerIdentity.Bytes.unpack_injective applications
  subst applications outputs data deposits
  rfl

/-- Two claims with the same bytes are the same claim. -/
theorem preimage_injective {c e : BookingClaim} (h : c.preimage = e.preimage) : c = e := by
  have first := ofBytes?_cbor c.toData
  have second := ofBytes?_cbor e.toData
  rw [show cbor c.toData = cbor e.toData from h, second] at first
  exact toData_injective (Option.some.inj first).symm

/-! ## Naming bookings as the contract does -/

/-- A policy names bookings as the contract does: for every claim with a datum of bytes, its digest is the hash of the preimage. -/
def NamesBookings (hash : List Nat → Nat) (policy : Policy) : Prop :=
  ∀ c : BookingClaim, c.datum.Bytewise → policy.digest c.claim = hash c.preimage

/-- Such a policy gives two bookings the same name only if they are the same claim, when the hash does not confuse their two preimages. -/
theorem faithful_names {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {c e : BookingClaim} (whole : c.datum.Bytewise) (whole' : e.datum.Bytewise)
    (separates : hash c.preimage = hash e.preimage → c.preimage = e.preimage) :
    FaithfulNames policy c.claim e.claim := by
  intro same
  rw [names c whole, names e whole'] at same
  rw [preimage_injective (separates same)]

/-! ## The refusals -/

/-- A mint in which the only token of this policy at quantity one, if any, is the named other booking's does not
serve this booking. A mint with several other names is not covered. -/
theorem another_booking_does_not_serve {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {tx : TxView} {c e : BookingClaim} (whole : c.datum.Bytewise) (whole' : e.datum.Bytewise) (different : c ≠ e)
    (separates : hash c.preimage = hash e.preimage → c.preimage = e.preimage)
    (onlyOther : ∀ asset, asset.policy = policy.id → mintQty tx asset = 1 → asset = policy.asset e.claim) :
    policy.minted tx c.claim = false := by
  refine another_claim_does_not_serve (faithful_names names whole whole' separates) (fun same => different ?_) onlyOther
  simp only [BookingClaim.claim, Claim.book.injEq] at same
  obtain ⟨applications, outputs, numbers, deposits⟩ := same
  have bytes := congrArg unpack numbers
  rw [unpack_raw _ whole, unpack_raw _ whole'] at bytes
  have read := congrArg ofBytes? bytes
  rw [ofBytes?_cbor, ofBytes?_cbor] at read
  obtain ⟨application, output, datum, deposit⟩ := c
  obtain ⟨application', output', datum', deposit'⟩ := e
  simp only [Option.some.injEq] at applications outputs deposits read
  subst applications outputs deposits read
  rfl

/-- A token minted for another output index does not serve. -/
theorem another_index_does_not_serve {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {tx : TxView} (c : BookingClaim) (output : Nat) (whole : c.datum.Bytewise) (different : output ≠ c.output)
    (separates : hash c.preimage = hash { c with output }.preimage → c.preimage = { c with output }.preimage)
    (onlyOther : ∀ asset, asset.policy = policy.id → mintQty tx asset = 1 →
      asset = policy.asset { c with output }.claim) :
    policy.minted tx c.claim = false := by
  exact another_booking_does_not_serve names (e := { c with output }) whole whole
    (fun same => different (congrArg BookingClaim.output same).symm) separates onlyOther

/-- A token minted for another initial datum does not serve. -/
theorem another_datum_does_not_serve {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {tx : TxView} (c : BookingClaim) (datum : Data) (whole : c.datum.Bytewise) (whole' : datum.Bytewise)
    (different : datum ≠ c.datum)
    (separates : hash c.preimage = hash { c with datum }.preimage → c.preimage = { c with datum }.preimage)
    (onlyOther : ∀ asset, asset.policy = policy.id → mintQty tx asset = 1 →
      asset = policy.asset { c with datum }.claim) :
    policy.minted tx c.claim = false := by
  exact another_booking_does_not_serve names (e := { c with datum }) whole whole'
    (fun same => different (congrArg BookingClaim.datum same).symm) separates onlyOther

/-- A token minted for another deposit does not serve. -/
theorem another_deposit_does_not_serve {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {tx : TxView} (c : BookingClaim) (deposit : Nat) (whole : c.datum.Bytewise) (different : deposit ≠ c.deposit)
    (separates : hash c.preimage = hash { c with deposit }.preimage → c.preimage = { c with deposit }.preimage)
    (onlyOther : ∀ asset, asset.policy = policy.id → mintQty tx asset = 1 →
      asset = policy.asset { c with deposit }.claim) :
    policy.minted tx c.claim = false := by
  exact another_booking_does_not_serve names (e := { c with deposit }) whole whole
    (fun same => different (congrArg BookingClaim.deposit same).symm) separates onlyOther

/-- A token minted for another application does not serve. -/
theorem another_application_does_not_serve {hash : List Nat → Nat} {policy : Policy} (names : NamesBookings hash policy)
    {tx : TxView} (c : BookingClaim) (application : Nat) (whole : c.datum.Bytewise)
    (different : application ≠ c.application)
    (separates : hash c.preimage = hash { c with application }.preimage → c.preimage = { c with application }.preimage)
    (onlyOther : ∀ asset, asset.policy = policy.id → mintQty tx asset = 1 →
      asset = policy.asset { c with application }.claim) :
    policy.minted tx c.claim = false := by
  exact another_booking_does_not_serve names (e := { c with application }) whole whole
    (fun same => different (congrArg BookingClaim.application same).symm) separates onlyOther

/-! ## What the contract accepts is accepted -/

/-- The contract's naming as a model policy, the hash a parameter. -/
def contractPolicy (id : Nat) (hash : List Nat → Nat) : Policy :=
  ⟨id, fun
    | .book application output datum deposit => hash (claimBytes application output (unpack datum) deposit)
    | .spend .. => 0⟩

/-- A policy that names bookings as the contract does exists. -/
theorem contractPolicy_names (id : Nat) (hash : List Nat → Nat) : NamesBookings hash (contractPolicy id hash) := by
  intro c whole
  simp only [contractPolicy, BookingClaim.claim, unpack_raw _ whole, preimage_eq_claimBytes]

/-- The asset a booking asks for is the policy id given to the model, with the hash of the preimage. -/
theorem contractPolicy_asks_for_this_asset (id : Nat) (hash : List Nat → Nat) (c : BookingClaim)
    (whole : c.datum.Bytewise) : (contractPolicy id hash).asset c.claim = ⟨id, hash c.preimage⟩ := by
  rw [Policy.asset, contractPolicy_names id hash c whole]
  rfl

/-- A transaction that mints nothing under the given policy id serves no booking, whatever the names it mints. -/
theorem a_mint_under_another_policy_does_not_serve (id : Nat) (hash : List Nat → Nat) (tx : TxView)
    (claim : Claim) (elsewhere : ∀ entry ∈ tx.mint, entry.1.policy ≠ id) :
    (contractPolicy id hash).minted tx claim = false := by
  have none_ : tx.mint.filter (fun entry => entry.1 == (contractPolicy id hash).asset claim) = [] := by
    refine List.filter_eq_nil_iff.mpr fun entry member same => elsewhere entry member ?_
    rw [SingularApplicationHeld.Proofs.token_eq _ _ same]
    rfl
  simp [Policy.minted, mintQty, none_]

/-- Claim 0 of `attestation_vectors.ak`. -/
def vectorClaim : BookingClaim :=
  ⟨ofBytes (List.replicate 28 0xc0), 3, .constr 1 [.bytes [0x69, 0x6e, 0x69, 0x74, 0x69, 0x61, 0x6c], .int 7],
    1009000000⟩

/-- A transaction that mints one token of a claim. -/
def vectorMint (policy : Policy) (c : BookingClaim) : TxView := ⟨[], [], [(policy.asset c.claim, 1)], [policy.id]⟩

/-- The bytes of claim 0, as the contract's vector gives them. -/
def contract_vector_bytes : String :=
  "d8799f582163617264616e6f2d6b6572692f626f6f6b2d726567697374726174696f6e2f7631581cc0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c003d87a9f47696e697469616c07ff1a3c241e40ff"

#guard toHex vectorClaim.preimage == contract_vector_bytes

/-- The name of claim 0, as the contract's vector gives it. -/
def contract_vector_name : String :=
  "4364c47043472214a864ab1e196061b4b0c00066407ec312ca2b94381e9ea934"

#guard toHex (blake2b256 vectorClaim.preimage) == contract_vector_name

/-- The booking of the contract's vector is served by the token minted for it. -/
theorem the_vector_booking_passes (id : Nat) (hash : List Nat → Nat) :
    (contractPolicy id hash).minted (vectorMint (contractPolicy id hash) vectorClaim) vectorClaim.claim = true := by
  simp [Policy.minted, vectorMint, mintQty, List.filter]

/-- The datum of the contract's vector holds bytes below 256. -/
private theorem vectorClaim_bytewise : vectorClaim.datum.Bytewise := by
  simp [vectorClaim, Data.Bytewise, itemsBytewise, CardanoKeri.ConsumerIdentity.Bytes.Bytes]

/-- A claim's preimage, carried as a number, reads back as the same bytes. -/
private theorem written_bytes_read_back (c : BookingClaim) (datum : c.datum.Bytewise) :
    unpack (pack c.preimage) = c.preimage := by
  refine CardanoKeri.ConsumerIdentity.Bytes.unpack_pack _ (cbor_bytes _ ?_)
  have tag : CardanoKeri.ConsumerIdentity.Bytes.Bytes (utf8 claimTag) := by
    intro b member
    obtain ⟨byte, _, rfl⟩ := List.mem_map.mp member
    exact byte.toNat_lt
  simp only [BookingClaim.toData, Data.Bytewise, itemsBytewise, and_true, true_and]
  exact ⟨tag, unpack_bytes _, datum⟩

/-- The refusals' premises are met by a hash that keeps the bytes. -/
theorem the_vector_booking_with_another_index_is_refused (id : Nat) :
    (contractPolicy id pack).minted (vectorMint (contractPolicy id pack) { vectorClaim with output := 4 })
      vectorClaim.claim = false := by
  refine another_index_does_not_serve (contractPolicy_names id pack) vectorClaim 4 vectorClaim_bytewise (by decide) ?_ ?_
  · intro same
    have both := congrArg unpack same
    rwa [written_bytes_read_back _ vectorClaim_bytewise,
      written_bytes_read_back { vectorClaim with output := 4 } vectorClaim_bytewise] at both
  · intro asset _ one
    refine Classical.byContradiction fun other => ?_
    have none_ : (vectorMint (contractPolicy id pack) { vectorClaim with output := 4 }).mint.filter
        (fun entry => entry.1 == asset) = [] := by
      refine List.filter_eq_nil_iff.mpr fun entry member same => other ?_
      simp only [vectorMint, List.mem_singleton] at member
      rw [← SingularApplicationHeld.Proofs.token_eq _ _ same, member]
    simp [mintQty, none_] at one

/-! ## The limit: a number is not the datum it reads as -/

/-- The plain and the long spelling of zero are two numbers that read as one datum. -/
theorem two_numbers_read_as_one_datum :
    ofBytes? (unpack 1) = some (.int 0) ∧ ofBytes? (unpack 281) = some (.int 0) := by
  rw [show (1 : Nat) = pack [0x00] from rfl, show (281 : Nat) = pack [0x18, 0x00] from rfl,
    CardanoKeri.ConsumerIdentity.Bytes.unpack_pack _ (by simp [CardanoKeri.ConsumerIdentity.Bytes.Bytes]),
    CardanoKeri.ConsumerIdentity.Bytes.unpack_pack _ (by simp [CardanoKeri.ConsumerIdentity.Bytes.Bytes])]
  exact ⟨rfl, rfl⟩

/-- Over numbers that are no serialised datum, two different claims have the same bytes. -/
theorem two_claims_of_bare_numbers_have_one_preimage :
    claimBytes 5 3 (unpack 26) 64 = claimBytes 5 3 (unpack 0) 6208 := by
  rw [show (26 : Nat) = pack [0x19] from rfl, show (0 : Nat) = pack [] from rfl,
    CardanoKeri.ConsumerIdentity.Bytes.unpack_pack _ (by simp [CardanoKeri.ConsumerIdentity.Bytes.Bytes]),
    CardanoKeri.ConsumerIdentity.Bytes.unpack_pack _ (by simp [CardanoKeri.ConsumerIdentity.Bytes.Bytes])]
  have short : cbor (.int (64 : Nat)) = [0x18, 0x40] := by simp [cbor, intBytes, CardanoKeri.ConsumerIdentity.Bytes.int, CardanoKeri.ConsumerIdentity.Bytes.head, CardanoKeri.ConsumerIdentity.Bytes.be]
  have long : cbor (.int (6208 : Nat)) = [0x19, 0x18, 0x40] := by simp [cbor, intBytes, CardanoKeri.ConsumerIdentity.Bytes.int, CardanoKeri.ConsumerIdentity.Bytes.head, CardanoKeri.ConsumerIdentity.Bytes.be]
  simp only [claimBytes, short, long, constr]
  simp [List.append_assoc]

/-! ## Why `NamesBookings` asks for bytes below 256 -/

/-- Two data holding a value of 256 or more, and not, share one number. -/
theorem two_data_outside_the_byte_range_share_a_number :
    raw (.list [.bytes [256], .int 0]) = raw (.list [.bytes [0], .int 1]) := by
  simp [raw, cbor, cborItems, intBytes, CardanoKeri.ConsumerIdentity.Bytes.int, bstr, CardanoKeri.ConsumerIdentity.Bytes.head, CardanoKeri.ConsumerIdentity.Bytes.int, wrapList, pack]

/-- Without the byte condition there is a hash for which no policy names all bookings. -/
theorem without_the_byte_range_no_policy_could_name_bookings :
    ∃ hash : List Nat → Nat, ¬ ∃ policy : Policy, ∀ c : BookingClaim, policy.digest c.claim = hash c.preimage := by
  let first : BookingClaim := ⟨0, 0, .list [.bytes [256], .int 0], 0⟩
  let second : BookingClaim := ⟨0, 0, .list [.bytes [0], .int 1], 0⟩
  refine ⟨fun bytes => if bytes = first.preimage then 1 else 0, fun ⟨policy, names⟩ => ?_⟩
  have same : first.claim = second.claim := by
    simp only [BookingClaim.claim, first, second, two_data_outside_the_byte_range_share_a_number]
  have apart : second.preimage ≠ first.preimage := by
    intro equal
    have data := congrArg BookingClaim.datum (preimage_injective equal)
    simp [first, second] at data
  have one := names first
  have two := names second
  rw [same] at one
  rw [one] at two
  simp [apart] at two

end CardanoKeri.BookingAttestationName
