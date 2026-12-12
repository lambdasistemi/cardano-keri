import Lean.Data.Json
import CardanoKeri.Freshness.Scenarios

/-!
# Trace driver for the freshness simulator

Runs `CardanoKeri.Freshness.step` and prints JSON through the derived `ToJson`
instances only. It produces:

* `leanStories`: the stories of `Scenarios.lean`, replayed (registration, every
  trunk step, every fork with the refusal the Lean names);
* `stories`: the story files of `simulator/freshness/scenarios`, folded the same
  way, each fork departing from a trunk prefix;
* `traces`: seeded traces, each a story's trunk followed by seeded steps;
* `grid`: a battery of probe actions from chosen states, every probe from the
  same stored state.

Every cell is `{action, result}`. A refused step is `{"err": <refusal>}`; an
accepted step is `{"ok": <diff>}`, the top-level fields of the post-state that
differ from the input state. Run from `lean/`:
`lake env lean --run ../simulator/freshness/FreshnessTraceDriver.lean`.
-/

namespace FreshnessDriver
open Lean CardanoKeri.Freshness CardanoKeri.Freshness.Scenarios

/-- The fields of `b` whose value differs from `a` (both JSON objects). -/
def diffJson (a b : Json) : Json :=
  match a.getObj?, b.getObj? with
  | .ok oa, .ok ob =>
    Json.mkObj (ob.toList.filter fun (k, v) => (oa.toList.lookup k) != some v)
  | _, _ => b

def cell (s : State) (a : Action) : Json × Option State :=
  match step s a with
  | .error r => (Json.mkObj [("action", toJson a), ("result", Json.mkObj [("err", toJson r)])], none)
  | .ok s' => (Json.mkObj [("action", toJson a),
      ("result", Json.mkObj [("ok", diffJson (toJson s) (toJson s'))])], some s')

structure Registration where
  said : Digest
  inception : KeyState
  receipts : List Witness
  faultBound : Nat
  window : Time
  bond : Nat
  freezeBond : Nat
  willing : Bool
  witnessesPublic : Bool
  deriving ToJson, FromJson

def Registration.ofStory (st : Story) : Registration :=
  ⟨st.said, st.inception, st.receipts, st.faultBound, st.window, st.bond, st.freezeBond,
   st.willing, st.witnessesPublic⟩

def Registration.start (r : Registration) : State :=
  initial r.said r.inception r.receipts r.faultBound r.window r.bond r.freezeBond r.willing
    r.witnessesPublic

def Registration.enrolled (r : Registration) : Bool :=
  CardanoKeri.Freshness.enrolled r.inception r.receipts r.window r.bond r.freezeBond

/-- Fold actions from a state, keeping the state on a refusal; the cells and the final state. -/
def fold (s : State) (as : List Action) : List Json × State :=
  as.foldl (fun (cs, s) a =>
    let (c, s?) := cell s a
    (cs ++ [c], s?.getD s)) ([], s)

def foldStrict (s : State) (as : List Action) : List Json × State × Bool :=
  as.foldl (fun (cs, s, ok) a =>
    let (c, s?) := cell s a
    (cs ++ [c], s?.getD s, ok && s?.isSome)) ([], s, true)

/-! ## Probes -/

def parties : List Party := [.controller, .hunter, .attacker]

def allWitnesses (s : State) : List Witness :=
  (s.kel.flatMap (fun (e : Event) => ((Event.keyState? e).map (fun (k : KeyState) => k.witnesses)).getD [] ++ Event.receiptors e) ++ [99]).eraseDups

def allKeys (s : State) : List Key :=
  (s.kel.flatMap (fun (e : Event) => ((Event.keyState? e).map (fun (k : KeyState) => [k.key, k.next])).getD []) ++ [99]).eraseDups

/-- Every `k`-th element, starting at the `o`-th: a deterministic thinning. -/
def thin {α} (k o : Nat) (xs : List α) : List α :=
  (xs.zipIdx.filter (fun (_, i) => (i + o) % k == 0)).map (·.1)

def probes (s : State) : List Action :=
  let n := s.kel.length
  let ws := allWitnesses s
  let ks := allKeys s
  let idx := List.range (n + 1)
  let cur := (latestEstablishment s.kel).map (·.2)
  let ros := (cur.map (·.witnesses)).getD []
  let nextKey := (cur.map (·.next)).getD 0
  let thr := (cur.map (·.threshold)).getD 1
  let fresh := 1000 + n
  let firstSaid := (s.kel.map (·.said)).headD 0
  let now := s.now
  let heldBy (p : Party) : List Reply := (s.replies.filter (·.holder == p)).map (·.reply)
  let atts : List Attestation := s.tokens.map (·.attestation)
  let fakeAtt : Attestation := ⟨0, 0, 0, 0, 0, 0, 0⟩
  let tick := [Action.tick 0, .tick 1, .tick 4, .tick s.window]
  let rotate := [
    Action.rotate fresh (nextKey + 1) ros thr ros,
    .rotate fresh (nextKey + 1) ros thr (ros.take thr),
    .rotate fresh (nextKey + 1) ros thr [],
    .rotate fresh (nextKey + 1) [90, 91, 92] 2 (ros ++ [90, 91]),
    .rotate fresh (nextKey + 1) [90, 91, 92] 2 [90, 91],
    .rotate fresh (nextKey + 1) ros thr (ros.take 1 ++ ros.take 1),
    .rotate fresh (nextKey + 1) ros thr [77],
    .rotate firstSaid (nextKey + 1) ros thr ros]
  let interact := [
    Action.interact fresh [] ros, .interact fresh [.issue 7] ros, .interact fresh [.revoke 7] ros,
    .interact fresh [.delegate 9] ros, .interact fresh [] [], .interact fresh [] (ros.take 1 ++ ros.take 1),
    .interact fresh [] [77], .interact firstSaid [] ros]
  let receiptWs := [ws.take 1, ws.take 3, ros.take 2, (ws.drop 1).take 1, ws.reverse.take 2, []]
  let receipt := idx.flatMap fun i => receiptWs.map fun w => Action.receipt i w
  let serve := [Action.serve 0, .serve 1, .serve n, .serve (n + 1)]
  let setPub := [Action.setPublic true, .setPublic false]
  let leak := (ks.take 4 ++ [99]).map Action.leak
  let comp := (ws.take 2 ++ [99]).map Action.compromise
  let query := parties.flatMap fun p => (ws.take 4 ++ [99]).map fun w => Action.query p w
  let facts : List Facts := (factsOf s.kel).toList
  let forge := (ws.take 2).flatMap fun w => [0, 5].flatMap fun d => facts.flatMap fun f =>
    [Action.forge w (now + d) f, .forge w (now + d) { f with s := f.s + 1 }]
  let advance := parties.flatMap fun p => idx.map fun i => Action.advance p i
  let suspend := parties.flatMap fun p => idx.map fun i => Action.suspend p i
  let refute := parties.flatMap fun p => idx.map fun i => Action.refute p i
  let settle := parties.map Action.settle
  let lift := parties.map Action.lift
  let mint := parties.flatMap fun p => [now, now + 1, now + 30].flatMap fun u =>
    let h := heldBy p
    [[], h, h.take 1, h.take 2, h ++ h.take 1, h.map fun x => { x with dt := x.dt + 100 }].map fun l =>
      Action.mint p u l
  let burn := parties.flatMap fun p => (atts.take 2 ++ [fakeAtt]).map fun a => Action.burn p a
  let spendAtts : List (Option Attestation) := none :: (atts.take 2).map some
  let spend := thin 5 0 <| [lenient, strict, patient, fourWitnesses, fiveWitnesses].flatMap fun c =>
    parties.flatMap fun p => (ks.take 3).flatMap fun k => [now, now + 1, now + 30].flatMap fun u =>
      spendAtts.map fun a => Action.spend c p k u a
  let consumeAtts : List (Option Attestation) := none :: (atts.take 1).map some
  let consume := thin 5 1 <| [lenient, anchorLatest, anchorEstablishment].flatMap fun c =>
    [Party.controller, .hunter].flatMap fun p => (List.range (min (n + 1) 7)).flatMap fun v =>
      [Query.valid 7, .delegated 9].flatMap fun q => [now + 1, now + 30].flatMap fun u =>
        consumeAtts.map fun a => Action.consume c p v q u a
  tick ++ rotate ++ interact ++ receipt ++ serve ++ setPub ++ leak ++ comp ++ query ++ forge ++
    advance ++ suspend ++ refute ++ settle ++ lift ++ mint ++ burn ++ spend ++ consume

/-! ## Seeded traces -/

def lcg (x : Nat) : Nat := (x * 6364136223846793005 + 1442695040888963407) % 18446744073709551616

def randomSteps (s : State) (seed steps : Nat) : List Action × State :=
  (List.range steps).foldl (fun (acc, s, x) _ =>
    let ps := probes s
    let x := lcg x
    -- a quarter of the draws are restricted to the actions that mutate the log or the claim
    let ps' := if (x / 7) % 4 == 0 then ps.filter fun a => match a with
        | .advance .. | .suspend .. | .refute .. | .settle .. | .lift .. | .receipt .. | .rotate .. | .tick .. => true
        | _ => false else ps
    let a := ps'.getD ((x / 11) % (max 1 ps'.length)) (.tick 1)
    match step s a with
    | .ok s' => (acc ++ [a], s', x)
    | .error _ => (acc ++ [a], s, x)) ([], s, seed) |> fun (acc, s, _) => (acc, s)

/-! ## Output -/

def storyJson (st : Story) : Json :=
  let r := Registration.ofStory st
  let s0 := r.start
  let (trunk, sEnd, _) := foldStrict s0 st.trunk
  let forks := st.forks.map fun (a, ref) =>
    let (c, _) := cell sEnd a
    Json.mkObj [("cell", c), ("expect", toJson ref)]
  Json.mkObj [("name", st.name), ("registration", toJson r), ("registered", r.enrolled),
    ("initial", toJson s0), ("trunk", Json.arr trunk.toArray), ("forks", Json.arr forks.toArray)]

structure StepFile where
  action : Action
  deriving FromJson

structure ForkFile where
  id : String
  after : Nat
  steps : List StepFile
  deriving FromJson

structure StoryFile where
  story : String
  registration : Registration
  steps : List StepFile
  forks : List ForkFile
  deriving FromJson

def folded (f : StoryFile) : Json :=
  let s0 := f.registration.start
  let acts := f.steps.map (·.action)
  let (trunk, _, _) := foldStrict s0 acts
  let forks := f.forks.map fun k =>
    let (_, sAt) := fold s0 (acts.take k.after)
    let (cs, _) := fold sAt (k.steps.map (·.action))
    Json.mkObj [("id", k.id), ("after", k.after), ("cells", Json.arr cs.toArray)]
  Json.mkObj [("story", f.story), ("registration", toJson f.registration),
    ("registered", f.registration.enrolled), ("initial", toJson s0),
    ("trunk", Json.arr trunk.toArray), ("forks", Json.arr forks.toArray)]

def traceJson (st : Story) (seed steps : Nat) : Json :=
  let r := Registration.ofStory st
  let s0 := r.start
  let (_, sPre, _) := foldStrict s0 st.trunk
  let (rand, _) := randomSteps sPre seed steps
  let (cells, _) := fold s0 (st.trunk ++ rand)
  Json.mkObj [("story", st.name), ("seed", seed), ("registration", toJson r),
    ("initial", toJson s0), ("cells", Json.arr cells.toArray)]

/-- States no accepted step reaches, seeded so that the refusals guarding against them are met: a log
with no establishment event, and a rotation signed by keys other than the ones committed as next. -/
def unreachableBases : List (String × State) :=
  let s0 := (Registration.ofStory staleKey).start
  let s1 := (foldStrict s0 [Action.rotate 101 12 roster3 2 roster3]).2.1
  let bad : State := { s1 with kel := s1.kel.set 1 { (s1.kel.getD 1 (s1.kel.headD ⟨0, 0, .interaction [], []⟩)) with
    body := .establishment ⟨99, 12, roster3, 2⟩ } }
  [("(seeded, unreachable) a log with no establishment event", { s0 with kel := [] }),
   ("(seeded, unreachable) a rotation signed by other keys than the committed next", bad)]

def gridJson (stories : List Story) : Json :=
  let bases : List (String × Nat × State × Bool) := stories.flatMap (fun st =>
    let r := Registration.ofStory st
    let s0 := r.start
    let n := st.trunk.length
    let cuts := ([n / 2, n]).eraseDups
    cuts.map fun k => (st.name, k, (foldStrict s0 (st.trunk.take k)).2.1, true)) ++
    unreachableBases.map fun (nm, s) => (nm, 0, s, false)
  let baseJson := bases.map fun (nm, k, s, _) =>
    Json.mkObj [("story", toJson nm), ("after", toJson k), ("state", toJson s)]
  let cells := (bases.zipIdx).flatMap fun ((_, _, s, thinned), i) =>
    ((if thinned then thin 2 0 (probes s) else probes s)).map fun a =>
      let (c, _) := cell s a
      match c with
      | .obj o => Json.mkObj ([("base", toJson i)] ++ o.toList)
      | j => j
  Json.mkObj [("bases", Json.arr baseJson.toArray), ("cells", Json.arr cells.toArray)]

def main : IO Unit := do
  let dir : System.FilePath := "../simulator/freshness/scenarios"
  let files ← if (← dir.pathExists) then dir.readDir else pure #[]
  let names := (files.filter (·.fileName.endsWith ".json")).map (·.fileName) |>.qsort (· < ·)
  let mut stories : Array Json := #[]
  for nm in names do
    let txt ← IO.FS.readFile (dir / nm)
    match Json.parse txt >>= fromJson? (α := StoryFile) with
    | .ok f => stories := stories.push (folded f)
    | .error e => throw (IO.userError s!"{nm}: {e}")
  let lean := Scenarios.all
  let traces := (lean.zipIdx.flatMap fun (st, i) =>
    [traceJson st (i * 2 + 1) 15, traceJson st (i * 2 + 2) 15])
  IO.println (Json.mkObj [
    ("schema", "cardano-keri.freshness-trace"), ("version", 1),
    ("leanStories", Json.arr (lean.map storyJson).toArray),
    ("stories", Json.arr stories),
    ("traces", Json.arr traces.toArray),
    ("grid", gridJson lean)]).compress

end FreshnessDriver

#eval FreshnessDriver.main
