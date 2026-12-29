import CardanoKeri.WitnessPolicy
import CardanoKeri.InceptionPrefixOpening
import CardanoKeri.Registry

/-! Checkpoint lifecycle: alive until convicted, then explicitly convicted.
There is no owner exit: no close, no parking and no revival.

The checkpoint machine the validator implements is the suspension wrapper
`CardanoKeri.Checkpoint.Suspension`, at the end of this file. -/

namespace CardanoKeri.Checkpoint

abbrev Slot := Nat

abbrev Seq := Nat

abbrev Epoch := Nat

abbrev Addr := Nat

abbrev Value := Nat

abbrev AID := Nat

/-- The release fixes the two positive bonds, relay premium and waiting time
of its checkpoint validator. Booking checks the locked bonds and
pool, checkpoint spends account for them, and the consuming party checks age
with the validity time of its consuming transaction. -/
structure Params where

  D : Value

  B : Value

  P : Value

  W : Nat
  hD : 0 < D
  hB : 0 < B
  deriving DecidableEq

inductive BondOp where
  | keep
  | deposit
  deriving DecidableEq, Repr

/-- Evidence at one checkpoint spend. For keep, deposit and freeze, the party
relaying the later rotation supplies its public event, signatures and receipts
to the advance minting policy. For deposit, the controller additionally signs the
spend-bound intent with the successor keys. For poison, the controller presents
the current-key quorum in the modeled poison spend. For conviction, the
convictor presents one rival. The conviction mint checks it against the
previous commitments carried in the spent tip. The separate two-event read serves the KERI conformance question. -/
structure Env where

  advanceReads : Attestation.AdvanceReads

  -- The keys of epoch `e` signed the deposit of the rotation that opens `e`.
  depositAuthorized : Epoch → Bool

  quorum : Epoch → Bool

  -- The conviction mint decodes the spent active datum and the rival in
  -- the same checkpoint transaction. Signature verification is a primitive.
  presentedSpend : Epoch → Seq → Option Registry.Conviction := fun _ _ => none
  convictionReads : Attestation.ConvictionReads
  keyReads : KeyReads := ⟨fun _ => none, fun _ => none⟩

  -- A history reader can independently evaluate the KERI two-event definition.
  convictionContext : Epoch → Seq → Option CardanoKeri.Duplicity.Context

  convictionRival : Epoch → Seq → Option CardanoKeri.Duplicity.SignedEvent

  -- The booking policy reads the identified inception from the event
  -- and datum admitted at booking. The advance policy reads the signed
  -- rotation presented for the spent identifier and the proposed successor.
  inceptionBytes : AID → Nat → Option (List UInt8) := fun _ _ => none
  inceptionOpening : Application.InceptionPrefix.OpeningReads := {}
  rotationWriter : AID → Epoch → Seq → Seq → Option Duplicity.SignedEvent := fun _ _ _ _ => none

def Env.rotationTo (env : Env) := env.advanceReads.attested .advance
def Env.freezeTo (env : Env) := env.advanceReads.attested .freeze

def Env.attestationMinted (env : Env) (observed : Registry.Conviction) : Bool :=
  env.convictionReads.attested observed.output

/-- The convictor mints the attestation in this transaction for this
specific output and claim. A held or previously burned token supplies no mint. -/
def Env.convictionSpend (env : Env) (epoch : Epoch) (sn : Seq) : Option Registry.Conviction :=
  (env.presentedSpend epoch sn).filter env.attestationMinted

/-- An observed conviction spend has a matching mint at use. -/
theorem Env.convictionSpend_attested {env : Env} {epoch sn observation}
    (found : env.convictionSpend epoch sn = some observation) :
    env.presentedSpend epoch sn = some observation ∧ env.attestationMinted observation = true := by
  simpa [convictionSpend, Option.filter_eq_some_iff] using found

/-- The comparison and the indexed output are reads of one conviction transaction. -/
def Env.comparison (env : Env) (epoch : Epoch) (sn : Seq) :=
  (env.convictionSpend epoch sn).map Registry.Conviction.comparison

def Env.initialHistory (env : Env) (aid : AID) (datum : Option Nat) : Option EventHistory :=
  do
    let raw ← datum
    let bytes ← env.inceptionBytes aid raw
    let e ← env.inceptionOpening.decodeEvidence bytes
    let k ← Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid
    if env.inceptionOpening.accepts bytes aid e k then return .inception e.signed e.witnesses
    else none

/-- Given an installed registration writer, opening its booked datum recovers
the bytes, the signed inception and the public prefix check on those bytes. -/
theorem Env.initialHistory_opening {env : Env} {aid datum history}
    (installed : env.initialHistory aid datum = some history) :
    ∃ raw bytes e k, datum = some raw ∧ env.inceptionBytes aid raw = some bytes ∧
      env.inceptionOpening.decodeEvidence bytes = some e ∧
      Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid = some k ∧
      inceptionWrites aid e.signed e.witnesses = true ∧
      env.inceptionOpening.binding bytes aid e k = true ∧ history = .inception e.signed e.witnesses := by
  cases datum with
  | none => simp [Env.initialHistory] at installed
  | some raw =>
    cases hb : env.inceptionBytes aid raw <;> simp [Env.initialHistory, hb] at installed
    rename_i bytes
    cases he : env.inceptionOpening.decodeEvidence bytes <;> simp [he] at installed
    rename_i e
    cases hk : Application.InceptionPrefix.kindOf env.inceptionOpening.prefixCode aid <;>
      simp [hk] at installed
    rename_i k
    have fields := Bool.and_eq_true_iff.mp installed.1
    exact ⟨raw, bytes, e, k, rfl, hb, he, rfl, fields.1, fields.2, installed.2.symm⟩

/-- The checkpoint spend selects its identifier before consulting any evidence.
A rotation relayer or a hunter supplies the witnessed event for that identifier.
A deposit additionally carries its successor-key intent. For a poison spend
the controller supplies that identifier’s current-key threshold authorization. -/
abbrev SystemEnv := AID → Env

def Env.duplicityAt (env : Env) (epoch : Epoch) (sn : Seq) : Bool :=
  match env.convictionContext epoch sn, env.convictionRival epoch sn with
  | some context, some rival => CardanoKeri.Duplicity.duplicityAt epoch sn context rival
  | _, _ => false

/-- The local enforcement decision checks the spent native position. -/
def Env.acceptsRival (env : Env) (epoch : Epoch) (sn : Seq) : Bool :=
  ((env.comparison epoch sn).map (fun c => c.acceptsAt epoch sn)).getD false

/-- The commitment binds the decoded conviction evidence for one rival. The
wire offsets and canonical encoding of the complete evidence digest are
technical representation obligations of the enforcement policy. -/
abbrev Evidence := CheckpointConviction.Rival

def Env.evidenceAt (env : Env) (aid : AID) (epoch : Epoch) (sn : Seq) : Option Evidence := do
  let comparison ← env.comparison epoch sn
  if comparison.rival.event.aid = aid then some comparison.rival else none

def Env.bondOpOk (env : Env) (e : Epoch) : BondOp → Bool
  | .keep => true
  | .deposit => env.depositAuthorized e

inductive Actor where
  | nextKeys
  | currentQuorum
  | proof
  | anyone
  deriving DecidableEq, Repr

abbrev Hash := KeyState

structure Live where

  sn : Seq

  epoch : Epoch

  poisoned : Bool

  frozen : Bool

  bornAt : Slot

  refundTo : Addr

  pool : Value

  -- Set by the one top-up this key state allows; every rotation clears it.
  toppedUp : Bool
  deriving Repr, DecidableEq

def Live.hash (l : Live) : Hash := ⟨l.epoch, l.sn⟩

/-- The marker that names one commitment of the release's commitment program. -/
abbrev Marker := Nat

/-- The deployment a checkpoint belongs to: on chain, the checkpoint program
that holds it. -/
abbrev Deployment := Nat

/-- A bounty commitment of the release's commitment program, as a conviction
reads it. It names the identifier and the key state it accuses (`aid` and
`keyState`), the deployment it belongs to, the evidence the conviction will show,
the payee, the raw upper end of the opening transaction's validity range
(`openedAt`), the first slot it can be revealed in (`eligibleAfter`), the last
(`expiresAt`) and its marker. It names no checkpoint output: a conviction is
accepted at whichever live output carries that identifier and key state. On
chain the evidence and payee are hidden behind a hash until the reveal; the model
states them in the clear. -/
structure Commitment where
  aid : AID
  deployment : Deployment
  keyState : Hash
  evidence : Evidence
  payee : Addr
  openedAt : Slot
  eligibleAfter : Slot
  expiresAt : Slot
  marker : Marker
  deriving Repr, DecidableEq

/-- The commitment program opens a commitment only with an age of one slot and a
lifetime: it is first eligible in the slot after the opening and no later than
it expires. -/
def Commitment.wellFormed (c : Commitment) : Prop :=
  c.eligibleAfter = c.openedAt + 1 ∧ c.eligibleAfter ≤ c.expiresAt

instance (c : Commitment) : Decidable c.wellFormed := by
  unfold Commitment.wellFormed; infer_instance

/-- The commitment `c` entitles `payee` to convict the live output `l` at `now`:
it names `l`'s key state, the evidence the conviction shows there, this payee,
and `now` is inside its window. The identifier and the deployment are checked by
the system, which knows them (`Sys.revealOpen`). -/
def Commitment.entitles (env : Env) (c : Commitment) (l : Live) (payee : Addr) (now : Slot) : Prop :=
  c.keyState = l.hash ∧ env.evidenceAt c.aid l.epoch l.sn = some c.evidence ∧ c.payee = payee ∧
    c.eligibleAfter ≤ now ∧ now ≤ c.expiresAt

instance (env : Env) (c : Commitment) (l : Live) (payee : Addr) (now : Slot) :
    Decidable (c.entitles env l payee now) := by
  unfold Commitment.entitles; infer_instance

inductive Action where

  | register (refund : Addr) (pool0 : Value)

  | rotate (sn' : Seq) (op : BondOp) (payee : Addr)

  | poison

  | freeze (sn' : Seq) (payee : Addr)

  | topUp (x : Value)

  | convict (payee : Addr) (commitment : Commitment)
  deriving Repr

def Action.actor : Action → Actor
  | .register .. => .anyone
  | .rotate .. => .nextKeys
  | .poison => .currentQuorum
  | .freeze .. => .proof
  | .topUp .. => .anyone
  | .convict .. => .proof

def Live.bHeld (p : Params) (l : Live) : Value := if l.frozen then 0 else p.B

def Live.rotated (p : Params) (l : Live) (sn' : Seq) : Live :=
  { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false,
           pool := if p.P ≤ l.pool then l.pool - p.P else l.pool }

inductive State where

  | keyUnknown

  /-- A checkpoint of this machine that no conviction ended. This machine holds no claim: it sees none, and says
  nothing of whether the suspension machine holds one open or settled against these facts. -/
  | checkpointLive (l : Live)

  | checkpointConvicted (h : Hash)

  | keyTerminal
  deriving Repr, DecidableEq

def State.sn? : State → Option Seq
  | .checkpointLive l => some l.sn
  | .checkpointConvicted h => some h.sn
  | .keyUnknown => none
  | .keyTerminal => none

structure Payment where
  addr : Addr
  dreg : Value := 0
  b : Value := 0
  pool : Value := 0
  deriving Repr, DecidableEq

def Params.premium (p : Params) (l : Live) (payee : Addr) : Option Payment :=
  if p.P ≤ l.pool then some { addr := payee, pool := p.P } else none

structure Flow where

  dregIn : Value := 0
  bIn : Value := 0
  poolIn : Value := 0

  refund : Option Payment := none

  hunter : Option Payment := none

  convictor : Option Payment := none
  deriving Repr, DecidableEq

def State.dregHeld (p : Params) : State → Value
  | .checkpointLive _ => p.D
  | _ => 0

def State.bHeld (p : Params) : State → Value
  | .checkpointLive l => l.bHeld p
  | _ => 0

def State.poolHeld : State → Value
  | .checkpointLive l => l.pool
  | _ => 0

def Payment?.dreg : Option Payment → Value
  | some q => q.dreg
  | none => 0

def Payment?.b : Option Payment → Value
  | some q => q.b
  | none => 0

def Payment?.pool : Option Payment → Value
  | some q => q.pool
  | none => 0

def consumableState (p : Params) (now : Slot) : State → Prop
  | .checkpointLive l => l.frozen = false ∧ l.poisoned = false ∧ l.bornAt + p.W ≤ now
  | .checkpointConvicted _ => False
  | .keyUnknown | .keyTerminal => False

def consumableStateB (p : Params) (now : Slot) : State → Bool
  | .checkpointLive l => l.frozen == false && l.poisoned == false && decide (l.bornAt + p.W ≤ now)
  | .checkpointConvicted _ => false
  | .keyUnknown | .keyTerminal => false

inductive Step (p : Params) (env : Env) : Action → Slot → State → Flow → State → Prop

  | register (now : Slot) (refund : Addr) (pool0 : Value) (hpool : p.P ≤ pool0) :
      Step p env (.register refund pool0) now .keyUnknown
        { dregIn := p.D, bIn := p.B, poolIn := pool0 }
        (.checkpointLive ⟨0, 0, false, false, now, refund, pool0, false⟩)

  | rotateKeepPaid {l : Live} (now : Slot) (sn' : Seq) (payee : Addr)
      (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
      (hpay : p.P ≤ l.pool) :
      Step p env (.rotate sn' .keep payee) now (.checkpointLive l)
        { hunter := some { addr := payee, pool := p.P } }
        (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false,
                                  pool := l.pool - p.P })

  | rotateKeepUnpaid {l : Live} (now : Slot) (sn' : Seq) (payee : Addr)
      (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
      (hnopay : l.pool < p.P) :
      Step p env (.rotate sn' .keep payee) now (.checkpointLive l)
        {}
        (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, toppedUp := false })

  | rotateDepositPaid {l : Live} (now : Slot) (sn' : Seq) (payee : Addr)
      (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
      (hauth : env.depositAuthorized (l.epoch + 1) = true)
      (hpay : p.P ≤ l.pool) :
      Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
        { bIn := p.B - l.bHeld p, hunter := some { addr := payee, pool := p.P } }
        (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                                  toppedUp := false, pool := l.pool - p.P })

  | rotateDepositUnpaid {l : Live} (now : Slot) (sn' : Seq) (payee : Addr)
      (hev : env.rotationTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
      (hauth : env.depositAuthorized (l.epoch + 1) = true)
      (hnopay : l.pool < p.P) :
      Step p env (.rotate sn' .deposit payee) now (.checkpointLive l)
        { bIn := p.B - l.bHeld p }
        (.checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                                  toppedUp := false })

  | poison {l : Live} (now : Slot)
      (hq : env.quorum l.epoch = true) (hclean : l.poisoned = false) :
      Step p env .poison now (.checkpointLive l) {} (.checkpointLive { l with poisoned := true })

  | freeze {l : Live} (now : Slot) (sn' : Seq) (payee : Addr)
      (hev : env.freezeTo l.epoch l.sn sn' = true) (hsn : l.sn < sn')
      (hpool : l.pool < p.P) (hb : l.frozen = false) (hclean : l.poisoned = false) :
      Step p env (.freeze sn' payee) now (.checkpointLive l)
        { hunter := some { addr := payee, b := p.B } }
        (.checkpointLive { l with frozen := true })

  | topUp {l : Live} (now : Slot) (x : Value)
      (hfresh : l.toppedUp = false) (hx : p.P ≤ x) :
      Step p env (.topUp x) now (.checkpointLive l) { poolIn := x }
        (.checkpointLive { l with pool := l.pool + x, toppedUp := true })

  | convict {l : Live} (now : Slot) (payee : Addr) (c : Commitment)
      (hdup : env.acceptsRival l.epoch l.sn = true)
      (hent : c.entitles env l payee now) :
      Step p env (.convict payee c) now (.checkpointLive l)
        { refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool },
          convictor := some { addr := payee, dreg := p.D } }
        (.checkpointConvicted l.hash)

def stepFn (p : Params) (env : Env) (a : Action) (now : Slot) (s : State) : Option (Flow × State) :=
  match a, s with
  | .register refund pool0, .keyUnknown =>
      if p.P ≤ pool0 then
        some ({ dregIn := p.D, bIn := p.B, poolIn := pool0 },
              .checkpointLive ⟨0, 0, false, false, now, refund, pool0, false⟩)
      else none
  | .rotate sn' op payee, .checkpointLive l =>
      if env.rotationTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧
         env.bondOpOk (l.epoch + 1) op = true then
        match op with
        | .keep =>
            if p.P ≤ l.pool then
              some ({ hunter := some { addr := payee, pool := p.P } },
                    .checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false,
                                             toppedUp := false, pool := l.pool - p.P })
            else
              some ({}, .checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false,
                                                 toppedUp := false })
        | .deposit =>
            if p.P ≤ l.pool then
              some ({ bIn := p.B - l.bHeld p, hunter := some { addr := payee, pool := p.P } },
                    .checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                                             toppedUp := false, pool := l.pool - p.P })
            else
              some ({ bIn := p.B - l.bHeld p },
                    .checkpointLive { l with sn := sn', epoch := l.epoch + 1, poisoned := false, frozen := false,
                                             toppedUp := false })
      else none
  | .poison, .checkpointLive l =>
      if env.quorum l.epoch = true ∧ l.poisoned = false then
        some ({}, .checkpointLive { l with poisoned := true })
      else none
  | .freeze sn' payee, .checkpointLive l =>
      if env.freezeTo l.epoch l.sn sn' = true ∧ l.sn < sn' ∧ l.pool < p.P ∧ l.frozen = false ∧
         l.poisoned = false then
        some ({ hunter := some { addr := payee, b := p.B } }, .checkpointLive { l with frozen := true })
      else none
  | .topUp x, .checkpointLive l =>
      if l.toppedUp = false ∧ p.P ≤ x then
        some ({ poolIn := x }, .checkpointLive { l with pool := l.pool + x, toppedUp := true })
      else none
  | .convict payee c, .checkpointLive l =>
      if env.acceptsRival l.epoch l.sn = true ∧ c.entitles env l payee now then
        some ({ refund := some { addr := l.refundTo, b := l.bHeld p, pool := l.pool },
                convictor := some { addr := payee, dreg := p.D } },
              .checkpointConvicted l.hash)
      else none
  | _, _ => none

inductive Trace (p : Params) (env : Env) : Slot → State → List (Slot × Action) → State → Prop
  | nil (t : Slot) (s : State) : Trace p env t s [] s
  | cons {t t' : Slot} {s s' s'' : State} {a : Action} {f : Flow} {rest : List (Slot × Action)}
      (hle : t ≤ t') (hs : Step p env a t' s f s') (htail : Trace p env t' s' rest s'') :
      Trace p env t s ((t', a) :: rest) s''

def replay (p : Params) (env : Env) : Slot → State → List (Slot × Action) → Option State
  | _, s, [] => some s
  | t, s, (t', a) :: rest =>
      if t ≤ t' then
        match stepFn p env a t' s with
        | some (_, s') => replay p env t' s' rest
        | none => none
      else none

def Reachable (p : Params) (env : Env) (s : State) : Prop :=
  ∃ t es, Trace p env t .keyUnknown es s

def poisonAfter : Bool → List (Slot × Action) → Bool
  | b, [] => b
  | _, (_, .poison) :: rest => poisonAfter true rest
  | _, (_, .rotate ..) :: rest => poisonAfter false rest
  | _, (_, .register ..) :: rest => poisonAfter false rest
  | b, _ :: rest => poisonAfter b rest

def poisonSinceLastRotation (es : List (Slot × Action)) : Bool :=
  poisonAfter false es

def Action.isRotation : Action → Bool
  | .rotate .. => true
  | .register .. | .poison | .freeze .. | .topUp _ | .convict .. => false

/-- The number of top-ups among the actions. -/
def topUpCount : List (Slot × Action) → Nat
  | [] => 0
  | (_, .topUp _) :: rest => topUpCount rest + 1
  | _ :: rest => topUpCount rest

/-- One for a live checkpoint already topped up since its last rotation, zero otherwise. -/
def State.toppedUpCount : State → Nat
  | .checkpointLive l => l.toppedUp.toNat
  | _ => 0

inductive Leaf where
  | keyUnknown
  | keyActive
  | keyTerminal
  deriving DecidableEq, Repr

def State.leaf : State → Leaf
  | .keyUnknown => .keyUnknown
  | .checkpointLive _ | .checkpointConvicted _ => .keyActive
  | .keyTerminal => .keyTerminal

def State.hasOutput : State → Bool
  | .checkpointLive _ | .checkpointConvicted _ => true
  | .keyUnknown | .keyTerminal => false

def State.representativeHeld (s : State) : Nat := if s.hasOutput then 1 else 0

def Action.touchesLeaf : Action → Bool
  | .register .. => true
  | _ => false

end CardanoKeri.Checkpoint

/-! Registration-origin and pending-request associations for actual fold completion. -/
namespace CardanoKeri.Checkpoint

structure Origin where
  parameters : CardanoKeri.Registry.Params
  environment : CardanoKeri.Registry.Env
  configuration : Singular.Config
  registered : CardanoKeri.Registry.Sys
  token : Nat
  registrationRef : Singular.OutRef
  carrierRef : Singular.OutRef
  inception : EventHistory

structure PendingAssociation where
  origin : Origin
  keyState : Hash
  reference : Singular.OutRef
  entry : CardanoKeri.Registry.TerminationEntry
  booked : CardanoKeri.Registry.Sys

-- These associations are model state, not data chosen at completion. A system
-- is one deployment, named by `deployment`.
structure Sys where
  /- Creation fixes this field. Abandoned fixtures retain their original semantics. -/
  witnessProfile : WitnessProfile := .abandoned
  deployment : Deployment
  leaves : AID → Leaf
  states : AID → State
  origins : AID → Option Origin
  pending : AID → Option PendingAssociation
  -- The open commitments of the release's commitment program, by marker.
  commitments : Marker → Option Commitment
  writerData : AID → Option WriterDatum := fun _ => none
  writers : AID → Option EventHistory
  -- Historical observation of the producing spend while the checkpoint is convicted.
  convictions : AID → Option Registry.Conviction := fun _ => none

def Sys.init (d : Deployment) (profile : WitnessProfile := .abandoned) : Sys :=
  { witnessProfile := profile, deployment := d, leaves := fun _ => .keyUnknown, states := fun _ => .keyUnknown,
    origins := fun _ => none, pending := fun _ => none, commitments := fun _ => none, writers := fun _ => none }

/-- Only a live checkpoint exposes establishment data. The retained writer
history after a spend is separate from the convicted output's datum. -/
def Sys.checkpointLiveWriterDatum (s : Sys) (aid : AID) : Option WriterDatum :=
  match s.states aid with
  | .checkpointLive _ => s.writerData aid
  | _ => none

/-- Registration initializes the live datum. A rotation advances the spent
datum by one writer, irrespective of the length of the ledger history. -/
def updateWriterDatum (old : Option WriterDatum) : Option EventHistory → Option WriterDatum
  | none => old
  | some (.inception event witnesses) => some (.inception event.event witnesses)
  | some (.rotation _ event) => old.map (·.advance event.event)

def Sys.set (s : Sys) (aid : AID) (st : State) (writer : Option EventHistory := none)
    (spend : Option Registry.Conviction := none) : Sys :=
  { s with
    leaves := fun a => if a = aid then st.leaf else s.leaves a,
    states := fun a => if a = aid then st else s.states a,
    convictions := fun a => if a = aid then spend else s.convictions a,
    writerData := fun a => if a = aid then updateWriterDatum (s.writerData a) writer else s.writerData a,
    writers := fun a => if a = aid then writer.orElse (fun _ => s.writers a) else s.writers a }

/-- Only the local transition producing a convicted carrier records a conviction. -/
def State.producingSpend (state : State) (env : Env) : Option Registry.Conviction :=
  match state with
  | .checkpointConvicted key => env.convictionSpend key.epoch key.sn
  | _ => none

def Sys.installOrigin (s : Sys) (aid : AID) (st : State) (origin : Origin) : Sys :=
  { s.set aid st (some origin.inception) with
    origins := fun a => if a = aid then some origin else s.origins a,
    pending := fun a => if a = aid then none else s.pending a }

def Sys.associate (s : Sys) (aid : AID) (association : PendingAssociation) : Sys :=
  { s with pending := fun a => if a = aid then some association else s.pending a }

def Sys.finish (s : Sys) (aid : AID) : Sys :=
  { s.set aid .keyTerminal with pending := fun a => if a = aid then none else s.pending a }

-- A real registration's tagged output supplies the origin. The generic datum
-- observation is opaque; no encoding of Checkpoint fields is asserted here.
def DeliveredOrigin {rp : CardanoKeri.Registry.Params} {re : CardanoKeri.Registry.Env} {cfg : Singular.Config}
    (receipt : CardanoKeri.Registry.FoldReceipt rp re cfg) (b : Singular.RegistrationBooking)
    (aid : AID) (origin : Origin) : Prop :=
  Singular.FoldMember.registration b ∈
    Singular.foldMembers receipt.before.toWorld receipt.transaction ∧
  b.request.key = aid ∧ origin.parameters = rp ∧ origin.environment = re ∧
  origin.configuration = cfg ∧ origin.registered = receipt.after ∧
  origin.registrationRef = b.request.reference ∧
  CardanoKeri.Registry.bindingAt receipt.after aid = some origin.token ∧
  ∃ index output, receipt.transaction.outputs[index]? = some output ∧
    origin.carrierRef = ⟨receipt.transaction.identity, index⟩ ∧
    output.singularTags = [receipt.before.config.singularTag aid] ∧
    output.output.address = some b.request.destination ∧
    output.output.datumValue = b.request.datum ∧
    output.output.lovelace = b.request.carrierAda

/-- At the booking mint the controller commits the refund address, the upper
time bound and the entire carrier value. In the economic model addresses have
a common abstract identity. The carrier pays minimum ADA, both bonds and the
initial pool exactly. The Singular folder copies the admitted holding. -/
def BookedFacts (p : Params) (rp : CardanoKeri.Registry.Params)
    (b : Singular.RegistrationBooking) (now : Slot) (refund : Addr) (pool : Value) : Prop :=
  now = b.request.submittedAt ∧ refund = b.request.refundAddress ∧
  rp.D = p.D + p.B ∧ b.request.carrierAda = rp.Mc + rp.D + pool

instance (p : Params) (rp : CardanoKeri.Registry.Params) (b : Singular.RegistrationBooking)
    (now : Slot) (refund : Addr) (pool : Value) : Decidable (BookedFacts p rp b now refund pool) :=
  inferInstanceAs (Decidable (_ ∧ _ ∧ _ ∧ _))

def Sys.initialHistory (s : Sys) (env : Env) (aid : AID) (datum : Option Nat) : Option EventHistory :=
  (env.initialHistory aid datum).filter (s.witnessProfile.inception aid)

/-- Given an installed inception, the booking datum also passed the ordinary opening. -/
theorem Sys.initialHistory_opened {s : Sys} {env aid datum h}
    (ok : s.initialHistory env aid datum = some h) : env.initialHistory aid datum = some h :=
  (Option.filter_eq_some_iff.mp ok).1

-- Registration is the only event that creates an origin. Existing base-machine
-- local operations preserve the already stored origin/pending map.
def RegistrationEvent (p : Params) (env : SystemEnv) (s s' : Sys) : Prop :=
  ∃ (aid : AID) (now : Slot) (refund : Addr) (pool0 : Value) (f : Flow) (st : State)
    (rp : CardanoKeri.Registry.Params) (re : CardanoKeri.Registry.Env) (cfg : Singular.Config)
    (receipt : CardanoKeri.Registry.FoldReceipt rp re cfg) (b : Singular.RegistrationBooking) (origin : Origin),
    s.leaves aid = .keyUnknown ∧ s.origins aid = none ∧
    Step p (env aid) (.register refund pool0) now (s.states aid) f st ∧
    DeliveredOrigin receipt b aid origin ∧ (BookedFacts p rp b now refund pool0 ∧
      s.initialHistory (env aid) aid b.request.datum = some origin.inception) ∧
    s' = s.installOrigin aid st origin

/-- Given a system registration, when its delivered holding is installed, then
the same booking and receipt identify the stored origin and the new live state.
Its birth time and refund address are the booked ones. Its pool accounts for
all carrier value above minimum ADA and the two checkpoint bonds. -/
theorem registration_installs_booked_facts {p : Params} {env : SystemEnv} {s s' : Sys}
    (event : RegistrationEvent p env s s') :
    ∃ aid origin rp re cfg, ∃ (receipt : CardanoKeri.Registry.FoldReceipt rp re cfg)
      (booking : Singular.RegistrationBooking) (live : Live),
      DeliveredOrigin receipt booking aid origin ∧ s'.origins aid = some origin ∧
      s'.states aid = .checkpointLive live ∧ live.bornAt = booking.request.submittedAt ∧
      live.refundTo = booking.request.refundAddress ∧ rp.D = p.D + p.B ∧
      booking.request.carrierAda = rp.Mc + rp.D + live.pool := by
  obtain ⟨aid, now, refund, pool, flow, st, rp, re, cfg, receipt, booking, origin,
    _, _, step, delivered, facts, rfl⟩ := event
  generalize h : s.states aid = before at step
  cases step
  exact ⟨aid, origin, rp, re, cfg, receipt, booking, ⟨0, 0, false, false, now, refund, pool, false⟩, delivered,
    by simp [Sys.installOrigin], by simp [Sys.installOrigin, Sys.set], facts.1⟩

/-- Given a system registration, when the delivered origin is installed and
its public identifier is basic, its recorded inception has that sole signing
key and numeric signing threshold one. -/
theorem registration_basic_sole_key {p env s s'} (event : RegistrationEvent p env s s') :
    ∃ aid origin, s.origins aid = none ∧ s'.origins aid = some origin ∧
      ∀ transferable, Application.InceptionPrefix.kindOf (env aid).inceptionOpening.prefixCode aid =
        some (.basic transferable) → origin.inception.writer.event.keys = [aid] ∧
          origin.inception.writer.event.threshold = .count 1 := by
  obtain ⟨aid, _, _, _, _, st, _, _, _, _, _, origin, _, fresh, _, _, facts, rfl⟩ := event
  obtain ⟨_, _, e, k, _, _, _, kind, _, bound, history⟩ := Env.initialHistory_opening (Sys.initialHistory_opened facts.2)
  refine ⟨aid, origin, fresh, by simp [Sys.installOrigin], ?_⟩
  intro transferable basic
  rw [basic] at kind
  cases kind
  simp [Application.InceptionPrefix.OpeningReads.binding] at bound
  simpa [history, EventHistory.writer] using bound.1

/-- The commitment an action reveals: a conviction reveals the one it carries. -/
def Action.revealed : Action → Option Commitment
  | .convict _ c => some c
  | _ => none

/-- Burning a commitment's marker: the commitment is gone and entitles nothing more. -/
def Sys.retire (s : Sys) (m : Marker) : Sys :=
  { s with commitments := fun k => if k = m then none else s.commitments k }

/-- The commitment an action reveals, if any, is open in the release's commitment
program under its marker and names this AID and this system's deployment. -/
def Sys.revealOpenB (s : Sys) (aid : AID) (a : Action) : Bool :=
  match a.revealed with
  | none => true
  | some c => decide (s.commitments c.marker = some c ∧ c.aid = aid ∧ c.deployment = s.deployment)

def Sys.revealOpen (s : Sys) (aid : AID) (a : Action) : Prop := s.revealOpenB aid a = true

def Sys.retireRevealed (s : Sys) (a : Action) : Sys :=
  match a.revealed with
  | some c => s.retire c.marker
  | none => s

/-- Burning a revealed marker changes the commitments only: leaves, states,
origins and pending associations are those of the system before. -/
theorem Sys.retireRevealed_frame (s : Sys) (a : Action) :
    (s.retireRevealed a).leaves = s.leaves ∧ (s.retireRevealed a).states = s.states ∧
      (s.retireRevealed a).origins = s.origins ∧ (s.retireRevealed a).pending = s.pending := by
  unfold Sys.retireRevealed; cases a.revealed <;> exact ⟨rfl, rfl, rfl, rfl⟩

@[simp] theorem Sys.retireRevealed_convictions (s : Sys) (a : Action) :
    (s.retireRevealed a).convictions = s.convictions := by
  unfold Sys.retireRevealed
  cases a.revealed <;> rfl

@[simp] theorem Sys.retireRevealed_leaves (s : Sys) (a : Action) :
    (s.retireRevealed a).leaves = s.leaves := (s.retireRevealed_frame a).1
@[simp] theorem Sys.retireRevealed_states (s : Sys) (a : Action) :
    (s.retireRevealed a).states = s.states := (s.retireRevealed_frame a).2.1
@[simp] theorem Sys.retireRevealed_origins (s : Sys) (a : Action) :
    (s.retireRevealed a).origins = s.origins := (s.retireRevealed_frame a).2.2.1
@[simp] theorem Sys.retireRevealed_pending (s : Sys) (a : Action) :
    (s.retireRevealed a).pending = s.pending := (s.retireRevealed_frame a).2.2.2

/-- An advance reads the event for this spent writer. Freeze verifies the
same evidence but retains the old key state. A missing or mismatched event
refuses the local certificate before a new history can be installed. -/
def Sys.rotationHistory (s : Sys) (env : Env) (aid : AID) (sn : Seq) : Option EventHistory :=
  match s.writers aid, s.states aid with
  | some previous, .checkpointLive live =>
    match env.rotationWriter aid live.epoch live.sn sn with
    | some event =>
      if previous.epoch == live.epoch && previous.writer.event.sn == live.sn &&
          event.event.sn == sn && s.witnessProfile.rotation previous.datum.commitments event then
        some (.rotation previous event)
      else none
    | none => none
  | _, _ => none

/-- The conviction mint reads the carried commitments from the actual live
input. It never consults the historical writer log to grade the rival. -/
def Sys.comparisonMatchesWriter (s : Sys) (env : Env) (aid : AID) : Bool :=
  match s.writerData aid, s.states aid with
  | some datum, .checkpointLive live =>
    ((env.comparison live.epoch live.sn).map (fun comparison =>
      env.keyReads.matchesDatum aid live.epoch datum comparison.tip)).getD false
  | _, _ => false

def Sys.localWriter (s : Sys) (env : Env) (aid : AID) : Action → Option (Option EventHistory)
  | .rotate sn _ _ => (s.rotationHistory env aid sn).map some
  | .freeze sn _ => (s.rotationHistory env aid sn).map (fun _ => none)
  | .convict .. => if s.comparisonMatchesWriter env aid then some none else none
  | _ => some none

@[simp] theorem Sys.conviction_keeps_writer (s : Sys) (env : Env) (aid payee : Nat) (c : Commitment) :
    (s.localWriter env aid (.convict payee c)).join = none := by
  simp [Sys.localWriter]; split <;> rfl

-- A local step of one checkpoint. A conviction also reveals its commitment in
-- the same transaction: the commitment must be open, and its marker is burnt.
def LocalEventAt (p : Params) (env : SystemEnv) (s s' : Sys) (aid : AID) (a : Action) (now : Slot) : Prop :=
  ∃ (f : Flow) (st : State),
    (∀ refund pool0, a ≠ .register refund pool0) ∧
    Step p (env aid) a now (s.states aid) f st ∧
    (s.revealOpen aid a ∧ (s.localWriter (env aid) aid a).isSome = true) ∧
    s' = (s.set aid st (s.localWriter (env aid) aid a).join (st.producingSpend (env aid))).retireRevealed a

def LocalEvent (p : Params) (env : SystemEnv) (s s' : Sys) : Prop :=
  ∃ aid a now, LocalEventAt p env s s' aid a now

/-- The identity and key-state evidence required by a local action. A deposit
uses the keys of the new epoch. Freeze, like keep, relays a witnessed rotation. -/
def Action.authorizedFor (a : Action) (env : SystemEnv) (aid : AID) (s : State) : Prop :=
  match a, s with
  | .freeze target _, .checkpointLive l =>
    (env aid).freezeTo l.epoch l.sn target = true
  | .rotate target .keep _, .checkpointLive l =>
    (env aid).rotationTo l.epoch l.sn target = true
  | .rotate target .deposit _, .checkpointLive l =>
    (env aid).rotationTo l.epoch l.sn target = true ∧
    (env aid).depositAuthorized (l.epoch + 1) = true
  | .poison, .checkpointLive l => (env aid).quorum l.epoch = true
  | .rotate .., _ | .freeze .., _ | .poison, _ => False
  | _, _ => True

/-- Given a local system event, when it updates a checkpoint, then the very
action and identifier producing the successor have that identifier's required
rotation, deposit or poison authorization for its prior live state. -/
theorem local_event_uses_own_authorization {p : Params} {env : SystemEnv} {s s' : Sys}
    (event : LocalEvent p env s s') :
    ∃ aid a now flow st, Step p (env aid) a now (s.states aid) flow st ∧
      a.authorizedFor env aid (s.states aid) ∧ s.revealOpen aid a ∧
      s' = (s.set aid st (s.localWriter (env aid) aid a).join (st.producingSpend (env aid))).retireRevealed a := by
  obtain ⟨aid, a, now, flow, st, _, step, opened, installed⟩ := event
  refine ⟨aid, a, now, flow, st, step, ?_, opened.1, installed⟩
  generalize h : s.states aid = before at step ⊢
  cases step <;> simp_all [Action.authorizedFor]

/-- Opening a commitment. The commitment program reads no checkpoint: it can be
opened over any identifier, key state and deployment, whether or not a checkpoint
carries them, and it is opened with an age of one slot and a lifetime. The
opening transaction lands at a slot no later than `openedAt`; the payee signs it
and locks the deposit. -/
def OpenEvent (s s' : Sys) : Prop :=
  ∃ c : Commitment, s.commitments c.marker = none ∧ c.wellFormed ∧
    s' = { s with commitments := fun k => if k = c.marker then some c else s.commitments k }

/-- Revealing a commitment without a conviction, inside its window: the payee
signs and takes the deposit back. -/
def RevealEventAt (s s' : Sys) (c : Commitment) (now : Slot) : Prop :=
  s.commitments c.marker = some c ∧
    c.eligibleAfter ≤ now ∧ now ≤ c.expiresAt ∧ s' = s.retire c.marker

def RevealEvent (s s' : Sys) : Prop :=
  ∃ c now, RevealEventAt s s' c now

/-- Sweeping an expired commitment: strictly after its window, whoever signs takes
the deposit, and no checkpoint is touched. -/
def SweepEventAt (s s' : Sys) (c : Commitment) (now : Slot) : Prop :=
  s.commitments c.marker = some c ∧
    c.expiresAt < now ∧ s' = s.retire c.marker

def SweepEvent (s s' : Sys) : Prop :=
  ∃ c now, SweepEventAt s s' c now

/-- A certificate presents two projections of the earlier spend. Compare their
ledger outpoint and full conviction evidence before associating the histories.
The termination mint itself only spends the named convicted output. -/
def bookingSharesConviction (s : Sys) (aid : AID) (origin : Origin) (ref : Singular.OutRef) : Bool :=
  match s.convictions aid with
  | some observed => decide (observed.output = ref ∧ origin.environment.conviction aid = some observed)
  | none => false

-- The request association is fixed by an actual booking in this origin's
-- extending Registry history, while this checkpoint is already convicted.
def BookingEvent (s s' : Sys) : Prop :=
  ∃ (aid : AID) (h : Hash) (origin : Origin)
    (before booked : CardanoKeri.Registry.Sys)
    (booker fee : Nat) (b : CardanoKeri.Registry.TerminationBooking) (f : CardanoKeri.Registry.Flow)
    (entry : CardanoKeri.Registry.TerminationEntry),
    s.states aid = .checkpointConvicted h ∧ s.origins aid = some origin ∧
    s.pending aid = none ∧
    CardanoKeri.Registry.History origin.parameters origin.environment origin.registered before ∧
    CardanoKeri.Registry.bookTermination origin.parameters before aid booker fee b = .ok (f, booked) ∧
    CardanoKeri.Registry.pendingAt booked b.request.reference = some entry ∧
    entry.booking = b ∧ entry.payload.aid = aid ∧ (entry.payload.token = origin.token ∧
      entry.payload.spend = ⟨b.convictedReference, aid, h⟩ ∧
      bookingSharesConviction s aid origin b.convictedReference = true) ∧
    s' = s.associate aid {
      origin := origin, keyState := h, reference := b.request.reference,
      entry := entry, booked := booked }

-- Completion consumes the stored association; no ref/token/origin is freely
-- selected at completion. The intervening history may include mixed folds,
-- other AIDs and generic recovery, but this exact pending record must remain.
def ReceiptMatches (s : Sys) (aid : AID) (association : PendingAssociation)
    (receipt : CardanoKeri.Registry.FoldReceipt association.origin.parameters
      association.origin.environment association.origin.configuration) : Prop :=
  s.pending aid = some association ∧
  s.origins aid = some association.origin ∧
  s.states aid = .checkpointConvicted association.keyState ∧
  CardanoKeri.Registry.History association.origin.parameters association.origin.environment
    association.booked receipt.before ∧
  receipt.before.config = {
    association.origin.registered.config with root := receipt.before.config.root } ∧
  CardanoKeri.Registry.pendingAt receipt.before association.reference = some association.entry ∧
  CardanoKeri.Registry.Completes receipt association.reference aid association.origin.token

def CompletionEvent (s s' : Sys) : Prop :=
  ∃ (aid : AID) (association : PendingAssociation)
    (receipt : CardanoKeri.Registry.FoldReceipt association.origin.parameters
      association.origin.environment association.origin.configuration),
    ReceiptMatches s aid association receipt ∧ s' = s.finish aid

inductive SysStep (p : Params) (env : SystemEnv) : Sys → Sys → Prop where
  | register {s s' : Sys} : RegistrationEvent p env s s' → SysStep p env s s'
  | local {s s' : Sys} : LocalEvent p env s s' → SysStep p env s s'
  | book {s s' : Sys} : BookingEvent s s' → SysStep p env s s'
  | complete {s s' : Sys} : CompletionEvent s s' → SysStep p env s s'
  | openCommitment {s s' : Sys} : OpenEvent s s' → SysStep p env s s'
  | reveal {s s' : Sys} : RevealEvent s s' → SysStep p env s s'
  | sweep {s s' : Sys} : SweepEvent s s' → SysStep p env s s'

/-- Given any certificate edge, the next state keeps the deployment and its
creation-time witness profile, including when a commitment is revealed. -/
theorem SysStep.registry_preserved {p env s t} (step : SysStep p env s t) :
    t.deployment = s.deployment ∧ t.witnessProfile = s.witnessProfile := by
  cases step with
  | register ev => obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩
  | «local» ev =>
    obtain ⟨_, action, _, _, _, _, _, _, rfl⟩ := ev
    unfold Sys.retireRevealed
    cases action.revealed <;> exact ⟨rfl, rfl⟩
  | book ev => obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩
  | complete ev => obtain ⟨_, _, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩
  | openCommitment ev => obtain ⟨_, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩
  | reveal ev => obtain ⟨_, _, _, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩
  | sweep ev => obtain ⟨_, _, _, _, rfl⟩ := ev; exact ⟨rfl, rfl⟩

inductive SysReach (p : Params) (env : SystemEnv) : Sys → Prop where
  | init (d : Deployment) (profile : WitnessProfile := .abandoned) : SysReach p env (Sys.init d profile)
  | step {s s' : Sys} : SysReach p env s → SysStep p env s s' → SysReach p env s'

end CardanoKeri.Checkpoint

/-! # Checkpoint suspension: the checkpoint machine the validator implements

The machine in the namespace `CardanoKeri.Checkpoint.Suspension` wraps the
machine above, whose definitions it does not change (principle XIV, the
freshness rulings and the conviction ruling). Its guarantees are in
`CardanoKeri.CheckpointSuspensionGoals` and its stories in
`CardanoKeri.CheckpointSuspensionScenarios`.

A duplicity conviction submitted while a claim is open is the ordinary
conviction of the same live checkpoint, and it also returns the claim's stake
to the suspender and ends the claim. A claim cannot shield duplicity.

A refuted claim, by an explicit refutation or by an advance past its rotation,
donates `treasuryAmount` of the stake to the registry's treasury and pays the
refuter the rest, so no value is lost to rounding. The amount is fixed when the
checkpoint is created and is not decided here. Its only hypotheses are
`0 < treasuryAmount` and `treasuryAmount ≤ stake`, so something of every refuted
stake is beyond the claimant's reach.

The registry's treasury is Singular's: `Singular.World.treasury`, which grows
by a transaction's `donation`, the ledger's treasury donation. Singular's model
makes no payment out of it and names no beneficiary, so what refuting one's own
claim costs needs no hypothesis about who the claimant is. Withdrawals by ledger
governance are outside that model. Singular counts the donations of its folds;
a refuting spend is not a fold, and `SFlow.donate` states the same addition for
it.

Declared limit, nothing is built for it: a jointly confirmed rotation whose
receipts only an unwilling controller can obtain cannot be refuted. That
checkpoint cannot advance either, so its suspension is true in effect.

One identifier in one new registry. Wrap the local checkpoint machine so
ordinary spends use its exact guards and payments. Separate constructors
make an open claim, its stake still held, and an already paid suspension
mutually exclusive.
A freeze pays immediately for a witnessed rotation when the pool is low.
Suspension reserves that same B, regardless of pool, until settlement.
The stored Live is the tip before payout. Only the bond view marks B gone.

The suspender supplies a later rotation, its signatures and the opening stake
in the claim transaction. The claim is checked as a deployed script can check
it: the rotation is later than the tip, its keys open the installed next
commitment and it is signed. Nothing checks that no establishment event lies
between the tip and the claimed rotation. While the claim is open, a jointly
confirmed rotation strictly between the tip and the claimed one, opening the
same next commitment and signed, refutes it too. So when next keys are reused,
the earlier receipted rotation refutes a claim on the later one until that
claim settles; after it settles, it does not.
A rotation identity includes its event digest, even at equal sn.
The refuter, advancing party or lifter supplies receipts over those bytes to
the advance mint in their own spend. Its joint policy checks both rosters
using the registry's creation fault bound. These reads assume authentic
transaction decoding and collision-free names. No cooperation from the
claimant is needed. A settler reads the claim from the spent output.

As in Checkpoint, a slot abstracts ledger time. Only ordered accepted spends
change the history. Availability of a receipt is distinct from submission.
No claim about inclusion, network access, economic deterrence, serialization,
terminal key in a registry, consumer token selection or deployed scripts is made.
One Freshness advance may correspond to several local rotations. Its first
rotation must clear the claim. See docs/design/checkpoint-freshness.md.
-/
namespace CardanoKeri.Checkpoint.Suspension
open Checkpoint

structure SParams where
  base : Params
  window : Nat
  stake : Value
  -- What a refuted stake donates to the treasury; the refuter gets the rest.
  treasuryAmount : Value
  hwindow : 0 < window
  htreasury : 0 < treasuryAmount
  hcovered : treasuryAmount ≤ stake

structure Rotation where
  sn : Seq
  digest : Nat
  deriving Repr, DecidableEq

structure Claim where
  suspender : Addr
  rotation : Rotation
  openedAt : Slot
  stake : Value
  deriving Repr, DecidableEq

inductive SState where
  | base (state : State)
  | checkpointClaimed (live : Live) (claim : Claim)
  | checkpointSuspended (live : Live) (rotation : Rotation)
  deriving Repr, DecidableEq

inductive SAction where
  | base (action : Action)
  | suspend (rotation : Rotation) (suspender : Addr)
  | refute (rotation : Rotation) (payee : Addr)
  | settle
  | lift (rotation : Rotation) (payee : Addr)
  | refuteEarlier (rotation : Rotation) (payee : Addr)
  deriving Repr

structure SFlow where
  base : Flow := {}
  stakeIn : Value := 0
  stakeOut : Option (Addr × Value) := none
  -- The spend's ledger treasury donation (`Singular.Tx.donation`).
  donation : Value := 0
  deriving Repr, DecidableEq

/-- The registry's treasury after a spend with this flow. -/
def SFlow.donate (f : SFlow) (w : Singular.World) : Singular.World :=
  { w with treasury := w.treasury + f.donation }

/-- Static reads describe potential transactions. A confirmation row names
the exact event in the advance or freeze evidence and the first slot with
joint receipts. This is a fixed history, like the single KEL in Freshness. -/
structure SEnv where
  env : Env
  -- Whether the rotation is the first establishment event after the position,
  -- as the log has it. No guard reads it: a script sees no log. Witnesses use it
  -- to say what the log is.
  follows : Epoch → Seq → Rotation → Bool
  opensNext : Epoch → Seq → Rotation → Bool
  signed : Rotation → Bool
  confirmation : Epoch → Seq → Seq → Option (Nat × Slot)

def SEnv.available (e : SEnv) (t : Slot) (epoch : Epoch) (sn target : Seq) : Bool :=
  (e.confirmation epoch sn target).any fun row => decide (row.2 ≤ t)

/-- Advance and freeze still require the original attestation in the spend.
Time can enable a read but cannot supply a missing mint. -/
def SEnv.snapshot (e : SEnv) (t : Slot) : Env :=
  let spend := fun kind epoch sn target =>
      if e.available t epoch sn target then e.env.advanceReads.spend kind epoch sn target
      else none
  { e.env with advanceReads := { e.env.advanceReads with spend } }

def SEnv.names (e : SEnv) (l : Live) (r : Rotation) : Bool :=
  (e.confirmation l.epoch l.sn r.sn).any fun row => row.1 == r.digest

def SEnv.jointBy (e : SEnv) (t : Slot) (l : Live) (r : Rotation) : Bool :=
  e.names l r && (e.snapshot t).rotationTo l.epoch l.sn r.sn

def SEnv.committedRotation (e : SEnv) (l : Live) (r : Rotation) : Bool :=
  decide (l.sn < r.sn) && e.opensNext l.epoch l.sn r && e.signed r

def SState.withoutClaim : SState → State
  | .base s => s
  | .checkpointClaimed l _ | .checkpointSuspended l _ => .checkpointLive l

def SState.stakeHeld : SState → Value
  | .checkpointClaimed _ c => c.stake
  | _ => 0

def SState.bHeld (p : SParams) : SState → Value
  | .checkpointSuspended .. => 0
  | s => s.withoutClaim.bHeld p.base

def SState.held (p : SParams) (s : SState) : Value :=
  s.withoutClaim.dregHeld p.base + s.bHeld p + s.withoutClaim.poolHeld + s.stakeHeld

def SFlow.funded (f : SFlow) : Value :=
  f.base.dregIn + f.base.bIn + f.base.poolIn + f.stakeIn

def paymentValue (q : Option Payment) : Value :=
  Payment?.dreg q + Payment?.b q + Payment?.pool q

def SFlow.paid (f : SFlow) : Value :=
  paymentValue f.base.refund + paymentValue f.base.hunter + paymentValue f.base.convictor +
    ((f.stakeOut.map Prod.snd).getD 0) + f.donation

def paymentTo (who : Addr) : Option Payment → Value
  | some q => if q.addr = who then paymentValue (some q) else 0
  | none => 0

/-- Everything this flow pays to one address. A donation has no address. -/
def SFlow.receivedBy (f : SFlow) (who : Addr) : Value :=
  paymentTo who f.base.refund + paymentTo who f.base.hunter + paymentTo who f.base.convictor +
    ((f.stakeOut.map fun (to, v) => if to = who then v else 0).getD 0)

def consumableKeys (p : SParams) (t : Slot) : SState → Bool
  | .base s => consumableStateB p.base t s
  | _ => false

def consumableAnchors (p : SParams) (t : Slot) : SState → Bool
  | .checkpointSuspended .. => false
  | s => consumableStateB p.base t s.withoutClaim

/-- What every refutation does: the ordinary advance to `target`, and the split
of the recorded stake, the treasury amount donated and the rest to the payee. -/
def refutation (p : SParams) (e : SEnv) (t : Slot) (l : Live) (c : Claim)
    (target : Seq) (op : BondOp) (payee : Addr) : Option (SFlow × SState) := do
  let (f, s) ← Checkpoint.stepFn p.base (e.snapshot t) (.rotate target op payee) t (.checkpointLive l)
  return (⟨f, 0, some (payee, c.stake - p.treasuryAmount), p.treasuryAmount⟩, .base s)

/-- The first rotation of an advance must itself refute the claim (R12).
An explicit refutation uses keep, so it needs no deposit intent. -/
def advance (p : SParams) (e : SEnv) (t : Slot) (l : Live) (c : Claim)
    (target : Seq) (op : BondOp) (payee : Addr) : Option (SFlow × SState) := do
  guard (target == c.rotation.sn && e.names l c.rotation)
  refutation p e t l c target op payee

/-- A rotation strictly earlier than the claimed one, jointly confirmed, signed
and opening the committed next keys, refutes the claim. That it is later than
the tip is the guard of the ordinary advance. A rotation at the claimed
sequence number is a sibling of the claimed event, not an earlier one: two
siblings are a duplicity question for the conviction path. It uses keep, so it
needs no deposit intent. -/
def refuteEarlier (p : SParams) (e : SEnv) (t : Slot) (l : Live) (c : Claim)
    (r : Rotation) (payee : Addr) : Option (SFlow × SState) := do
  guard (decide (r.sn < c.rotation.sn) && e.opensNext l.epoch l.sn r && e.signed r && e.names l r)
  refutation p e t l c r.sn .keep payee

/-- Top-up and poison change neither the tip nor the claim. -/
def maintain (p : SParams) (e : SEnv) (t : Slot) (l : Live) (a : Action)
    (wrap : Live → SState) : Option (SFlow × SState) := do
  let (f, .checkpointLive next) ← Checkpoint.stepFn p.base (e.snapshot t) a t (.checkpointLive l) | none
  return ({ base := f }, wrap next)

def stepFn (p : SParams) (e : SEnv) (a : SAction) (t : Slot) (s : SState) :
    Option (SFlow × SState) :=
  match a, s with
  | .base act, .base st =>
      (Checkpoint.stepFn p.base (e.snapshot t) act t st).map fun (f, next) =>
        ({ base := f }, .base next)
  | .suspend r who, .base (.checkpointLive l) =>
      if !l.frozen && e.committedRotation l r then
        some ({ stakeIn := p.stake }, .checkpointClaimed l ⟨who, r, t, p.stake⟩)
      else none
  | .base (.rotate target op who), .checkpointClaimed l c => advance p e t l c target op who
  | .refute r who, .checkpointClaimed l c =>
      if r = c.rotation then advance p e t l c r.sn .keep who else none
  | .refuteEarlier r who, .checkpointClaimed l c => refuteEarlier p e t l c r who
  | .settle, .checkpointClaimed l c =>
      if c.openedAt + p.window ≤ t then
        some ({ base := { hunter := some { addr := c.suspender, b := p.base.B } },
                stakeOut := some (c.suspender, c.stake) }, .checkpointSuspended l c.rotation)
      else none
  | .lift r who, .checkpointSuspended l settled => do
      guard (r == settled && e.names l r)
      let (f, .checkpointLive next) ← Checkpoint.stepFn p.base (e.snapshot t)
        (.rotate r.sn .keep who) t (.checkpointLive l) | none
      return ({ base := { f with bIn := p.base.B } }, .base (.checkpointLive next))
  | .base (.topUp x), .checkpointClaimed l c => maintain p e t l (.topUp x) (.checkpointClaimed · c)
  | .base .poison, .checkpointClaimed l c => maintain p e t l .poison (.checkpointClaimed · c)
  | .base (.topUp x), .checkpointSuspended l r => maintain p e t l (.topUp x) (.checkpointSuspended · r)
  | .base .poison, .checkpointSuspended l r => maintain p e t l .poison (.checkpointSuspended · r)
  | .base (.convict who commitment), .checkpointSuspended l _ =>
      -- The ordinary refund reads zero B once settlement has paid it out.
      (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t
        (.checkpointLive { l with frozen := true })).map fun (f, next) => ({ base := f }, .base next)
  | .base (.convict who commitment), .checkpointClaimed l c =>
      -- The claim ends with its stake back; the conviction is the ordinary one.
      (Checkpoint.stepFn p.base (e.snapshot t) (.convict who commitment) t (.checkpointLive l)).map
        fun (f, next) => ({ base := f, stakeOut := some (c.suspender, c.stake) }, .base next)
  | _, _ => none

abbrev History := List (Slot × SAction)

def replay (p : SParams) (e : SEnv) : Slot → SState → History → Option SState
  | _, s, [] => some s
  | t, s, (u, a) :: rest => do
      guard (t ≤ u)
      let (_, next) ← stepFn p e a u s
      replay p e u next rest

def Reachable (p : SParams) (e : SEnv) (s : SState) : Prop :=
  ∃ h, replay p e 0 (.base .keyUnknown) h = some s

end CardanoKeri.Checkpoint.Suspension
