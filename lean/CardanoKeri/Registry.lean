import SingularRetired.Statements.FoldAccounting
import SingularRetired.Statements.FoldTermination
import CardanoKeri.Attestation
import CardanoKeri.PendingSpend
import CardanoKeri.CheckpointConviction

/-! The registry observes a conviction at the checkpoint spend and retains its
convicted output for booking. Generic booking and fold economics execute the
pinned Singular model. -/
namespace CardanoKeri.Registry
/-- The release fixes the combined checkpoint bonds and the
two minimum ADA amounts. A booking reads its exact tip from the registry configuration. -/
structure Params where
  D : Nat
  Mc : Nat
  Mr : Nat
  hD : 0 < D
  deriving DecidableEq
/-- The economic projection of the checkpoint spend. The ledger identifies
the convicted output by transaction and index. Its datum retains the spent
position. The conviction mint checks the one rival against the preceding commitments. -/
structure Conviction where
  output : Singular.OutRef
  comparison : CheckpointConviction.Comparison
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

structure Env where
  -- The registration booker supplies the inception to the application mint.
  bookingPolicy : Attestation.Policy
  bookingTx : Nat → Option SingularApplicationHeld.Assets.TxView
  -- For the registered identifier, read its conviction transaction and output.
  -- The convictor mints the attestation in that same spend.
  presentedConviction : Nat → Option Conviction
  convictionReads : Attestation.ConvictionReads

/-- The booker's application policy consumes an inception attestation named for
the indexed request, its initial datum and its committed carrier deposit. -/
def Env.inception (env : Env) (app : Nat) (b : Singular.RegistrationBooking) : Bool :=
  match env.bookingTx b.request.reference.tx, b.request.datum with
  | some tx, some datum => env.bookingPolicy.minted tx
      (.book app b.request.reference.index datum b.request.carrierAda)
  | _, _ => false

def Env.attestationMinted (env : Env) (observed : Conviction) : Bool :=
  env.convictionReads.attested observed.output

def Env.conviction (env : Env) (aid : Nat) : Option Conviction :=
  (env.presentedConviction aid).filter env.attestationMinted

def Env.convictedSpend (env : Env) (aid : Nat) : Option Application.ConvictedSpend := do
  let observed ← env.conviction aid
  let tip := observed.comparison.tip
  if tip.aid = aid ∧ CheckpointConviction.accepts tip observed.comparison.rival = true then
    some ⟨observed.output, aid, ⟨tip.epoch, tip.sn⟩⟩
  else none

/-- Given an economic observation, when the checkpoint spend produces a
conviction receipt, then the observed output reference and the accepted tip
determine every field of that receipt. -/
theorem Env.convictedSpend_iff (env : Env) (aid : Nat) (spend : Application.ConvictedSpend) :
    env.convictedSpend aid = some spend ↔
      ∃ observed, env.conviction aid = some observed ∧ observed.comparison.tip.aid = aid ∧
        CheckpointConviction.accepts observed.comparison.tip observed.comparison.rival = true ∧
        spend = ⟨observed.output, aid, ⟨observed.comparison.tip.epoch, observed.comparison.tip.sn⟩⟩ := by
  cases found : env.conviction aid with
  | none => simp [Env.convictedSpend, found]
  | some observed =>
    by_cases accepted : observed.comparison.tip.aid = aid ∧
      CheckpointConviction.accepts observed.comparison.tip observed.comparison.rival = true
    · simp [Env.convictedSpend, found, accepted.1, accepted.2]
      exact eq_comm
    · simp [Env.convictedSpend, found, accepted]
      exact fun named judged _ => accepted ⟨named, judged⟩

inductive CkState where
  | checkpointNotConvicted
  | checkpointConvicted
  deriving DecidableEq, BEq

structure Carrier where
  aid : Nat
  token : Nat
  original : Singular.Holding
  convictedSpend : Option Application.ConvictedSpend
  minAda : Nat
  deriving DecidableEq

def Carrier.st (c : Carrier) : CkState :=
  if c.convictedSpend.isSome then .checkpointConvicted else .checkpointNotConvicted

def Carrier.convicted (c : Carrier) (env : Env) (aid : Nat) : Carrier :=
  {c with convictedSpend := env.convictedSpend aid}

/-- The booker observes one convicted input in the same transaction that creates
the Singular request. The public fold consumes the generic booking. -/
structure TerminationBooking extends Singular.TerminationBooking where
  convictedReference : Singular.OutRef
  position : Checkpoint.KeyState
  deriving Repr, DecidableEq, Lean.ToJson, Lean.FromJson

instance : Coe TerminationBooking Singular.TerminationBooking := ⟨TerminationBooking.toTerminationBooking⟩

def TerminationBooking.spend (b : TerminationBooking) : Application.ConvictedSpend :=
  ⟨b.convictedReference, b.request.key, b.position⟩

structure TerminationPayload where
  spend : Application.ConvictedSpend
  aid : Nat
  token : Nat
  original : Singular.Holding
  booker : Nat
  bookingFee : Nat
  deriving DecidableEq

structure TerminationEntry where
  booking : Singular.TerminationBooking
  payload : TerminationPayload
  deriving DecidableEq

structure Sys where
  gen : Nat
  config : Singular.Config
  trie : Singular.Trie
  carriers : List Carrier
  registrations : List Singular.RegistrationBooking
  terminations : List TerminationEntry
  treasury : Nat
  bindings : List (Nat × Nat)
  nextToken : Nat
  deriving DecidableEq

def Sys.toWorld (s : Sys) : Singular.World :=
  { registry := { config := s.config, trie := s.trie,
                  held := s.carriers.map (·.original) },
    pending := s.registrations,
    terminations := s.terminations.map (·.booking), treasury := s.treasury }

def Sys.init (c : Singular.Config) : Sys :=
  { gen := 0, config := { c with root := Singular.rootOf [] }, trie := [],
    carriers := [], registrations := [], terminations := [], treasury := 0,
    bindings := [], nextToken := 0 }

def carrierAt (s : Sys) (aid : Nat) : Option Carrier :=
  s.carriers.find? (fun c => c.aid == aid)

def pendingAt (s : Sys) (ref : Singular.OutRef) : Option TerminationEntry :=
  s.terminations.find? (fun e => e.booking.request.reference == ref)

def bindingAt (s : Sys) (aid : Nat) : Option Nat :=
  (s.bindings.find? (fun e => e.1 == aid)).map Prod.snd

def minAdaAt (s : Sys) (aid : Nat) : Nat :=
  ((carrierAt s aid).map (·.minAda)).getD 0

-- Bond movement inside a checkpoint conviction remains the Checkpoint
-- abstraction's addressed flow. This Registry flow is not a claim of total
-- application ADA conservation across that internal event.
structure Flow where
  deposited : Nat := 0
  locked : List (Nat × Nat) := []
  bondReturn : Option (Nat × Nat) := none
  premium : Option (Nat × Nat) := none
  intoRequest : Nat := 0
  bookingFee : Nat := 0
  deriving DecidableEq

abbrev Result := Flow × Sys

-- The application carrier holds the minimum ADA `Mc`, the checkpoint's deposit and
-- freeze bond `D`, and above them the initial premium pool the registrant chooses.
-- A carrier short of `Mc + D` is refused.
def registrationShape (p : Params) (cfg : Singular.Config) (b : Singular.RegistrationBooking) : Prop :=
  p.Mc + p.D ≤ b.request.carrierAda ∧ b.request.declaredTip = cfg.minimumTip

instance (p : Params) (cfg : Singular.Config) (b : Singular.RegistrationBooking) :
    Decidable (registrationShape p cfg b) :=
  inferInstanceAs (Decidable (_ ∧ _))

-- A registration is booked only for a key that has its inception evidence: the
-- booking is where the evidence is shown. A fold or a return shows none.
def bookRegistration (p : Params) (env : Env) (s : Sys)
    (b : Singular.RegistrationBooking) : Except String Result := do
  if ¬ registrationShape p s.config b then throw "keri-registration-value-mismatch"
  if !env.inception s.config.applicationPolicy b then throw "keri-inception-refused"
  let world ← Singular.book s.toWorld b
  let after := { s with registrations := b :: s.registrations }
  if after.toWorld ≠ world then throw "keri-registration-reconstruction-mismatch"
  pure ({ deposited := b.request.contents.lovelace }, after)

-- Rename the old tomb stage to checkpoint convicted: it is an extant convicted
-- carrier awaiting booking, not a terminal registry key. This retains the
-- two-stage transport boundary and does not invent atomic CP equivalence.
def convictCkpt (env : Env) (s : Sys) (aid : Nat) : Except String Result := do
  let some c := carrierAt s aid | throw "keri-carrier-missing"
  if c.st == .checkpointConvicted || !(env.convictedSpend aid).isSome then
    throw "keri-conviction-refused"
  let carriers := s.carriers.map (fun old =>
    if old.aid == aid then (old.convicted env aid) else old)
  pure ({}, { s with carriers := carriers })

def bookTermination (p : Params) (s : Sys)
    (aid booker fee : Nat) (b : TerminationBooking) : Except String Result := do
  let some c := carrierAt s aid | throw "keri-carrier-missing"
  if ¬(c.st = .checkpointConvicted ∧ c.convictedSpend = some b.spend) then throw "keri-conviction-required"
  if ¬ (b.request.key = aid ∧ b.request.destination = c.original.output ∧
      b.custodyInputs = [c.original] ∧ c.minAda = p.Mc ∧
      b.request.carrierAda = p.Mr ∧ b.request.declaredTip = s.config.minimumTip ∧
      b.request.contents.lovelace = p.Mr + s.config.minimumTip) then
    throw "keri-termination-binding-mismatch"
  let world ← Singular.bookTermination s.toWorld b
  let e : TerminationEntry := { booking := b, payload := {
    spend := b.spend, aid := aid, token := c.token, original := c.original,
    booker := booker, bookingFee := fee } }
  let after := { s with
    carriers := s.carriers.filter (fun old => old.aid != aid),
    terminations := e :: s.terminations }
  if after.toWorld ≠ world then throw "keri-termination-reconstruction-mismatch"
  pure ({
    premium := some (booker, p.Mc - p.Mr - s.config.minimumTip),
    bookingFee := fee, intoRequest := p.Mr + s.config.minimumTip }, after)

def installMember (p : Params) (before : Sys) (acc : Sys)
    (member : Singular.FoldMember) : Except String Sys := do
  letI : BEq Singular.RegistrationBooking := instBEqOfDecidableEq
  match member with
  | .termination b => do
    let some e := pendingAt before b.request.reference
      | throw "keri-termination-metadata-missing"
    if e.booking ≠ b then throw "keri-termination-metadata-mismatch"
    pure acc
  | .registration b => do
    if b ∉ before.registrations then throw "keri-registration-metadata-missing"
    let c : Carrier := {
      aid := b.request.key, token := acc.nextToken,
      original := { key := b.request.key, kind := .active,
                    output := b.request.destination, datum := b.request.datum },
      convictedSpend := none, minAda := p.Mc }
    pure { acc with
      carriers := c :: acc.carriers,
      bindings := (c.aid, c.token) :: acc.bindings, nextToken := acc.nextToken + 1 }

def foldResult (p : Params) (s : Sys) (tx : Singular.EconomicTransaction)
    (world : Singular.World) : Except String Result := do
  let members := Singular.foldMembers s.toWorld tx
  let acc ← members.foldlM (installMember p s) s
  let after := { acc with
    gen := s.gen + 1,
    config := world.registry.config, trie := world.registry.trie, treasury := world.treasury,
    registrations := s.registrations.filter (fun b =>
      !Singular.inputsContainReference tx.transaction.inputs b.request.reference),
    terminations := s.terminations.filter (fun e =>
      !Singular.inputsContainReference tx.transaction.inputs e.booking.request.reference) }
  if after.toWorld ≠ world then throw "keri-fold-reconstruction-mismatch"
  let locked := members.filterMap (fun m => match m with
    | .registration b => some (b.request.key, b.request.carrierAda - p.Mc)
    | .termination _ => none)
  pure ({ locked := locked }, after)

-- A fold reads no inception evidence. Every registration it folds was booked
-- (`installMember`), and the booking required the evidence.
def fold (p : Params) (s : Sys) (expectedGen expectedPlugin : Nat)
    (u : Singular.EconomicUtxo) (tx : Singular.EconomicTransaction) : Except String Result := do
  if expectedGen != s.gen then throw "keri-generation-mismatch"
  if expectedPlugin != s.config.applicationPolicy then throw "keri-plugin-mismatch"
  let world ← Singular.foldAccepted s.toWorld u tx
  foldResult p s tx world

-- A returned registration leaves the registration pool and nothing else.
def recoverRegistrations (s : Sys) (world : Singular.World) : Except String Sys := do
  let after := { s with registrations := s.registrations.filter (fun b =>
    world.pending.contains b) }
  if after.toWorld ≠ world then throw "keri-recovery-reconstruction-mismatch"
  pure after

/-- A booked registration's processing deadline: its booking transaction's
validity upper bound, which booking requires to equal `submittedAt`, plus the
deployment window `processTime`. A fold must end by it; a return may only
start at it. -/
def deadline (c : Singular.Config) (r : Singular.RegistrationRequest) : Nat :=
  r.submittedAt + c.processTime

/-- A KERI registry has no retraction window: the return opens at the deadline,
so a request that was not folded is never left without a spending path. -/
def Deployment (c : Singular.Config) : Prop := c.retractTime = 0

def returnedRegistration (s : Sys) (member : Singular.OutRef × Singular.RejectReason) :
    Option Singular.RegistrationBooking :=
  s.registrations.find? (fun b => b.request.reference == member.1)

/-- Every member is a booked registration whose deadline the transaction's
whole validity interval has reached. -/
def returnMemberReady (s : Sys) (interval : Singular.Interval)
    (member : Singular.OutRef × Singular.RejectReason) : Bool :=
  match returnedRegistration s member with
  | some b => decide (deadline s.config b.request ≤ interval.lower)
  | none => false

/-- After its deadline anyone may return an unfolded registration, a duplicate
key's included, with no signature. The imported rejection pays each refund
address at least its requests' contents less their declared tips; the KERI
guards add the deadline, registration-only members and a balanced transaction;
the spender may keep the declared tips. A pending termination is never
returned: only its terminating fold consumes it. -/
def returnRequests (s : Sys) (u : Singular.EconomicUtxo) (r : Singular.Rejection) :
    Except String Result := do
  let some interval := r.transaction.transaction.validity
    | throw "keri-return-interval-missing"
  if !r.members.all (fun m => (returnedRegistration s m).isSome) then
    throw "keri-return-registration-only"
  if !r.members.all (returnMemberReady s interval) then
    throw "keri-return-before-deadline"
  if !Singular.balanced u.ledger r.transaction.transaction then
    throw "keri-return-unbalanced"
  let world ← Singular.rejectionAccepted s.toWorld u r
  let after ← recoverRegistrations s world
  pure ({}, after)

inductive Action where
  | bookRegistration (booking : Singular.RegistrationBooking)
  | convictCkpt (aid : Nat)
  | bookTermination (aid booker fee : Nat) (booking : TerminationBooking)
  | fold (expectedGen expectedPlugin : Nat)
      (unspent : Singular.EconomicUtxo) (transaction : Singular.EconomicTransaction)
  | returnRequests (unspent : Singular.EconomicUtxo) (transaction : Singular.Rejection)

def stepFn (p : Params) (env : Env) (action : Action) (s : Sys) : Except String Result :=
  match action with
  | .bookRegistration b => bookRegistration p env s b
  | .convictCkpt aid => convictCkpt env s aid
  | .bookTermination aid booker fee b => bookTermination p s aid booker fee b
  | .fold gen plugin u tx => fold p s gen plugin u tx
  | .returnRequests u tx => returnRequests s u tx

inductive Reach (p : Params) (env : Env) (cfg : Singular.Config) : Sys → Prop where
  | init : Reach p env cfg (Sys.init cfg)
  | next {s s' : Sys} {action : Action} {flow : Flow} :
      Reach p env cfg s → stepFn p env action s = .ok (flow, s') → Reach p env cfg s'

end CardanoKeri.Registry

namespace CardanoKeri.Registry
/-- An actual sequence of the same canonical stepFn, from a supplied snapshot.
This is not generic WorldReachable and it does not erase application history. -/
inductive History (p : Params) (env : Env) : Sys → Sys → Prop where
  | refl (s : Sys) : History p env s s
  | step {start before after : Sys} {action : Action} {flow : Flow} :
      History p env start before → stepFn p env action before = .ok (flow, after) →
      History p env start after
end CardanoKeri.Registry

namespace CardanoKeri.Registry

def ConsumesPending (ref : Singular.OutRef) (action : Action) : Prop :=
  ∃ gen plugin u tx, action = .fold gen plugin u tx ∧
    Singular.inputsContainReference tx.transaction.inputs ref = true

end CardanoKeri.Registry


namespace CardanoKeri.Registry

structure WellFormed (p : Params) (s : Sys) : Prop where
  trieKeys : (s.trie.map Prod.fst).Nodup
  bindingDomain : ∀ aid,
    (∃ token, bindingAt s aid = some token) ↔
      (Singular.trieGet s.trie aid = .known .active ∨
       Singular.trieGet s.trie aid = .known .terminal)
  bindingKeys : (s.bindings.map Prod.fst).Nodup
  bindingAliases : (s.bindings.map Prod.snd).Nodup
  allocated : ∀ aid tok, (aid, tok) ∈ s.bindings → tok < s.nextToken
  carrierKeys : (s.carriers.map (·.aid)).Nodup
  terminationKeys : (s.terminations.map (·.payload.aid)).Nodup
  requestRefs : ((s.registrations.map (·.request.reference)) ++
    s.terminations.map (·.booking.request.reference)).Nodup
  carrierShape : ∀ c ∈ s.carriers,
    c.original.key = c.aid ∧ c.original.kind = .active ∧ c.minAda = p.Mc ∧
    bindingAt s c.aid = some c.token ∧
    Singular.trieGet s.trie c.aid = .known .active ∧
    ∀ e ∈ s.terminations, e.payload.aid ≠ c.aid
  registrationValues : ∀ b ∈ s.registrations, registrationShape p s.config b
  terminationShape : ∀ e ∈ s.terminations,
    e.booking.request.key = e.payload.aid ∧
    e.booking.request.destination = e.payload.original.output ∧
    e.payload.original.key = e.payload.aid ∧ e.payload.original.kind = .active ∧
    e.booking.custodyInputs = [e.payload.original] ∧
    e.booking.request.carrierAda = p.Mr ∧ e.booking.request.declaredTip = s.config.minimumTip ∧
    e.booking.request.contents.lovelace = p.Mr + s.config.minimumTip ∧
    e.booking.request.singularTags = [s.config.singularTag e.payload.aid] ∧
    bindingAt s e.payload.aid = some e.payload.token ∧
    Singular.trieGet s.trie e.payload.aid = .known .active
  worldReachable : Singular.WorldReachable s.toWorld

-- Local KERI observations are erased from the stored generic descriptor.
-- Exact total generic coverage is by the definition of toWorld; uniqueness
-- and intrinsic field agreement are the clauses above, not assumed by a name.

structure FoldReceipt (p : Params) (env : Env) (cfg : Singular.Config) where
  before : Sys
  after : Sys
  unspent : Singular.EconomicUtxo
  transaction : Singular.EconomicTransaction
  flow : Flow
  reachable : Reach p env cfg before
  executed : fold p before before.gen before.config.applicationPolicy
    unspent transaction = .ok (flow, after)

def Completes {p : Params} {env : Env} {cfg : Singular.Config}
    (r : FoldReceipt p env cfg) (ref : Singular.OutRef) (aid token : Nat) : Prop :=
  ∃ e, pendingAt r.before ref = some e ∧ e.payload.aid = aid ∧
    e.payload.token = token ∧
    Singular.inputsContainReference r.transaction.transaction.inputs ref = true

-- Completion uses the checked execution and the exact pending request.
-- It asserts no automatic Checkpoint/Registry key encoding.
end CardanoKeri.Registry

namespace CardanoKeri.Registry
def lookup {α : Type} : List (Nat × α) → Nat → Option α
  | [], _ => none
  | (i, r) :: rs, id => if i = id then some r else lookup rs id

def remove {α : Type} : List (Nat × α) → Nat → List (Nat × α)
  | [], _ => []
  | (i, r) :: rs, id => if i = id then remove rs id else (i, r) :: remove rs id


end CardanoKeri.Registry
