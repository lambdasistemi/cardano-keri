import CardanoKeri.CheckpointTraceWire

/-!
# Checkpoint trace driver

A program, imported by nothing. It runs `stepFn` of `CardanoKeri.Checkpoint`
over seeded traces and over a boundary grid and prints one JSON document
that `simulator/checkpoint-simulator-trace-gate.mjs` compares by sha256
with the corpus embedded in `simulator/checkpoint-simulator.html`, then
replays through the page's JavaScript core. Every value is serialized by
Lean `ToJson` instances — never `Repr` parsing — so the shapes the
JavaScript must match are the ones Lean chooses.

Run from `lean/`:

```sh
lake env lean CheckpointTraceDriver.lean
```

Refused steps are emitted as `result: null`, so refusal parity with the
Lean is a gate and not a reading. The seeded traces continue past a refusal
(the state is unchanged); the grid is one step per cell.

`Env` is a record of functions; the driver builds it from finite decision
tables and emits the tables. A `duplicityAt` row selects the concrete
partial/augmented fixture in `DuplicityExamples`; it is not a Boolean
oracle. The separate `duplicity` cases emit complete evidence and verdicts.
`consumableStateB`, the model's own decidable mirror of
`consumableState` (tied to it by `consumableStateB_iff`), is emitted for
the grid states at `bornAt + W − 1 / = / + 1` so the JavaScript consumer
agrees with the model's by hash.

Local states are absent, checkpoint live (poisoned, frozen), checkpoint
convicted and key terminal. There is no owner exit: no close, no parked state
and no revival. Only an associated system completion
makes a convicted identity terminal; no local action performs that transition.
-/

open Lean (ToJson toJson Json FromJson fromJson?)
open CardanoKeri.Checkpoint
open CardanoKeri.Checkpoint.TraceWire

/-- The deployment used everywhere: `D` = 1000, `B` = 5, `P` = 2, `W` = 10. -/
def params : Params := { D := 1000, B := 5, P := 2, W := 10, hD := by decide, hB := by decide }

/-- One step record: the input state, the slot, the action, and the result
(`null` when `stepFn` refuses). -/
def stepJson (p : Params) (env : Env) (now : Slot) (s : State) (a : Action) : Json × State :=
  match stepFn p env a now s with
  | some (f, s') =>
      (Json.mkObj [("now", toJson now), ("input", toJson s), ("action", toJson a),
        ("result", Json.mkObj [("flow", toJson f), ("state", toJson s')])], s')
  | none =>
      (Json.mkObj [("now", toJson now), ("input", toJson s), ("action", toJson a), ("result", Json.null)], s)

/-- Fold a seeded trace: refused steps are recorded and the state kept. -/
def runTrace (p : Params) (env : Env) : State → List (Slot × Action) → List Json
  | _, [] => []
  | s, (t, a) :: rest =>
      let (j, s') := stepJson p env t s a
      j :: runTrace p env s' rest

/-- A commitment naming the key state `(epoch, sn)`, the evidence at it and `payee`:
opened by a transaction whose validity range ends at `openedAt`, eligible from
the next slot, expiring eighteen slots later. -/
def commitmentAt (epoch : Epoch) (sn : Seq) (payee : Addr) (openedAt : Slot) : Commitment :=
  { aid := 0, deployment := 0, keyState := ⟨epoch, sn⟩,
    evidence := (CardanoKeri.CheckpointConviction.Fixtures.comparison 0 epoch sn).rival, payee,
    openedAt, eligibleAfter := openedAt + 1, expiresAt := openedAt + 18, marker := 1 }

structure Seed where
  name : String
  env : EnvTable
  steps : List (Slot × Action)

/-- Alice = 1, Hal = 2, Cora = 3, Mallory = 4, the treasury = 5, the sponsor = 6, a rival = 7. -/
def seeds : List Seed := [
  { name := "happy-path",
    env := { rotationTo := [(0, 0, 1), (1, 1, 2)], depositAuthorized := [], quorum := [], duplicityAt := [] },
    steps := [(0, .register 6 10), (12, .rotate 1 .keep 2), (12, .rotate 1 .keep 2),
              (20, .topUp 5), (20, .topUp 5), (25, .rotate 2 .keep 2), (25, .topUp 1), (25, .topUp 2)] },
  { name := "registration-below-premium",
    env := { rotationTo := [], depositAuthorized := [], quorum := [], duplicityAt := [] },
    steps := [(0, .register 1 1), (0, .register 1 2), (0, .register 1 2)] },
  { name := "freeze-then-unfreeze",
    env := { rotationTo := [(0, 0, 1), (1, 1, 2), (2, 2, 3)], depositAuthorized := [2, 3], quorum := [],
             duplicityAt := [] },
    steps := [(0, .register 1 3), (12, .rotate 1 .keep 2), (12, .freeze 2 2), (20, .rotate 2 .deposit 1),
              (20, .topUp 20), (25, .rotate 3 .deposit 1)] },
  { name := "poison-then-rotate",
    env := { rotationTo := [(0, 0, 1), (1, 1, 2)], depositAuthorized := [], quorum := [0], duplicityAt := [] },
    steps := [(0, .register 1 2), (12, .poison), (12, .poison), (12, .freeze 1 2), (12, .topUp 5),
              (12, .rotate 1 .keep 2), (12, .poison), (12, .topUp 1)] },
  { name := "topped-up-moves-only-on-evidence",
    env := { rotationTo := [(0, 0, 1)], depositAuthorized := [], quorum := [0], duplicityAt := [] },
    steps := [(0, .register 6 4), (3, .topUp 2), (4, .topUp 2), (5, .poison), (6, .topUp 3),
              (12, .rotate 1 .keep 2), (13, .topUp 3)] },
  { name := "convict",
    env := { rotationTo := [(0, 0, 1)], depositAuthorized := [], quorum := [1], duplicityAt := [(1, 1)] },
    steps := [(0, .register 1 12), (12, .rotate 1 .keep 2), (12, .convict 3 (commitmentAt 1 1 4 11)),
              (12, .convict 3 (commitmentAt 1 1 3 12)),
              (12, .convict 3 (commitmentAt 1 1 3 11)), (12, .rotate 1 .deposit 1),
              (12, .topUp 1), (12, .register 1 10), (12, .convict 3 (commitmentAt 1 1 3 11))] },
  -- Opened at slot 12, before the top-up at slot 13: the top-up keeps it.
  { name := "top-up-keeps-commitment",
    env := { rotationTo := [(0, 0, 1)], depositAuthorized := [], quorum := [1], duplicityAt := [(1, 1)] },
    steps := [(0, .register 1 12), (12, .rotate 1 .keep 2), (13, .topUp 2),
              (14, .convict 4 (commitmentAt 1 1 3 12)), (14, .convict 3 (commitmentAt 1 1 3 12))] },
  -- Opened at slot 12 over key state (1, 1), before the rotation at slot 13: the
  -- rotation voids it, and a commitment naming the new key state convicts.
  { name := "rotation-voids-commitment",
    env := { rotationTo := [(0, 0, 1), (1, 1, 2)], depositAuthorized := [], quorum := [],
             duplicityAt := [(1, 1), (2, 2)] },
    steps := [(0, .register 1 12), (12, .rotate 1 .keep 2), (13, .rotate 2 .keep 2),
              (14, .convict 3 (commitmentAt 1 1 3 12)), (14, .convict 3 (commitmentAt 2 2 3 13))] },
  -- Opened at slot 12, before the poison at slot 13: the poison keeps it.
  { name := "convict-poisoned",
    env := { rotationTo := [(0, 0, 1)], depositAuthorized := [], quorum := [1], duplicityAt := [(1, 1)] },
    steps := [(0, .register 1 12), (12, .rotate 1 .keep 2), (13, .poison),
              (14, .convict 3 (commitmentAt 1 1 3 12))] },
  -- Opened at slot 11, before the freeze at slot 12: the freeze keeps it.
  { name := "convict-frozen",
    env := { rotationTo := [(0, 0, 1), (1, 1, 2)], depositAuthorized := [], quorum := [], duplicityAt := [(1, 1)] },
    steps := [(0, .register 1 3), (12, .rotate 1 .keep 2), (12, .freeze 2 2),
              (13, .convict 3 (commitmentAt 1 1 3 11)), (13, .topUp 1)] },
  { name := "relayer-on-public-data",
    env := { rotationTo := [(0, 0, 1)], depositAuthorized := [], quorum := [0, 1], duplicityAt := [] },
    steps := [(0, .register 1 10), (12, .rotate 1 .deposit 2), (12, .rotate 1 .keep 2)] }
]

def traceJson (p : Params) (sd : Seed) : Json :=
  Json.mkObj [("name", toJson sd.name), ("env", toJson sd.env), ("initial", toJson State.keyUnknown),
    ("steps", Json.arr (runTrace p sd.env.toEnv .keyUnknown sd.steps).toArray)]

/-- Index a list from 0. -/
def enumL (l : List α) : List (Nat × α) := (List.range l.length).zip l

/-! ## The boundary grid: every guarded comparison at −1 / = / +1, every action, every state -/

/-- Live states around the guards: `poisoned` and `frozen` both ways;
`pool` at one below, exactly, one above the premium. The base datum is at
epoch 1, sequence 1, born at 10, refund address 1. -/
def gridCheckpointLive (p : Params) (toppedUp : Bool) : List State :=
  let vals := fun (x : Nat) => [x - 1, x, x + 1]
  [false, true].flatMap fun poisoned =>
    [false, true].flatMap fun frozen =>
      (vals p.P).map fun pool =>
        State.checkpointLive ⟨1, 1, poisoned, frozen, 10, 1, pool, toppedUp⟩

/-- The states not yet topped up first, then the same states topped up. -/
def gridStates (p : Params) : List State :=
  [.keyUnknown, .checkpointConvicted ⟨1, 1⟩, .keyTerminal] ++ gridCheckpointLive p false ++ gridCheckpointLive p true

/-- Actions with their sequence at −1 / = / +1 of the datum's (1), both bond
options; registrations and top-ups above the premium (`P` = 2), then at one
below and exactly the premium. -/
def gridActions : List Action :=
  [.register 6 7, .poison, .topUp 5,
   .convict 3 (commitmentAt 1 1 3 15),
   .convict 3 (commitmentAt 1 1 4 15)] ++
  ([0, 1, 2].map fun sn' => Action.freeze sn' 2) ++
  ([0, 1, 2].flatMap fun sn' =>
    [BondOp.keep, .deposit].map fun op => Action.rotate sn' op 2) ++
  [.register 6 1, .register 6 2, .topUp 1, .topUp 2]

/-- Two oracles: everything the grid can ask for, and nothing. -/
def gridEnvs : List (String × EnvTable) :=
  [("full", { rotationTo := [(1, 1, 0), (1, 1, 1), (1, 1, 2)],
              depositAuthorized := [2],
              quorum := [1], duplicityAt := [(1, 1)] }),
   ("none", { rotationTo := [], depositAuthorized := [], quorum := [], duplicityAt := [] })]

/-- The grid at slot 20, as cells referencing the state, action and env
tables by index; a refused cell has `result: null`. -/
def gridJson (p : Params) : Json :=
  let states := gridStates p
  let now : Slot := 20
  let cells : List Json :=
    (enumL states).flatMap fun (si, s) =>
      (enumL gridActions).flatMap fun (ai, a) =>
        (enumL gridEnvs).map fun (ei, (_, t)) =>
          let (j, _) := stepJson p t.toEnv now s a
          Json.mkObj [("s", toJson si), ("a", toJson ai), ("e", toJson ei),
            ("result", (j.getObjVal? "result").toOption.getD Json.null)]
  -- consumability at bornAt + W − 1 / = / + 1 for every grid state
  let cons : List Json :=
    (enumL states).flatMap fun (si, s) =>
      [10 + p.W - 1, 10 + p.W, 10 + p.W + 1].map fun t =>
        Json.mkObj [("s", toJson si), ("now", toJson t), ("consumable", toJson (consumableStateB p t s))]
  Json.mkObj [("now", toJson now), ("states", toJson states), ("actions", toJson gridActions),
    ("envs", toJson (gridEnvs.map (·.2))), ("cells", Json.arr cells.toArray), ("consumable", Json.arr cons.toArray)]

/-! ## Story cells: Lean's verdict on every step of the played scenario files (the retired story numbers have none)

The scenario files are the simulator's; the driver folds each one exactly as
the JavaScript session does (per-step params, seeds, evidence rows, the slot
guard) and asks `stepFn` at every action. A step whose parameters cannot be a
`Params` (a zero bond) or whose slot goes backwards has no cell: the Lean has
nothing to say there, and the simulator's T7 is not shown on it. -/

structure StoryFold where
  params : Params
  env : EnvTable
  state : State
  now : Slot
  cells : List Json

def storyStep (f : StoryFold) (idx : Json) (st : Json) : Except String StoryFold := do
  let slot ← st.getObjValAs? Nat "slot"
  -- this step's parameters: an override applies to this step only
  let stepParams : Option Params := match st.getObjVal? "params" with
    | .ok pj => (paramsOfJson pj).toOption
    | .error _ => some f.params
  let state := match st.getObjVal? "seed" with
    | .ok sj => match (fromJson? sj : Except String State) with | .ok s => s | .error _ => f.state
    | .error _ => f.state
  let mut env := f.env
  match st.getObjVal? "evidence" with
  | .ok ev =>
    match ev.getObjVal? "remove" with
    | .ok (Json.arr rows) => for r in rows do env ← env.applyRow false r
    | _ => pure ()
    match ev.getObjVal? "add" with
    | .ok (Json.arr rows) => for r in rows do env ← env.applyRow true r
    | _ => pure ()
  | .error _ => pure ()
  match st.getObjVal? "action" with
  | .error _ =>
    pure { f with env, state, now := if f.now ≤ slot then slot else f.now }
  | .ok aj =>
    if slot < f.now then pure { f with env, state }   -- slot regression: no cell, nothing moves
    else
      match (fromJson? aj : Except String Action), stepParams with
      | .error _, _ => pure { f with env, state, now := slot }   -- not a Lean Action (unknown redeemer, non-Nat field): no cell
      | .ok _, none => pure { f with env, state, now := slot }   -- no Params: no cell
      | .ok action, some p =>
        let (j, state') := stepJson p env.toEnv slot state action
        let cell := Json.mkObj [("index", idx), ("params", toJson p), ("env", toJson env),
          ("now", toJson slot), ("input", toJson state), ("action", toJson action),
          ("result", (j.getObjVal? "result").toOption.getD Json.null)]
        pure { f with env, state := state', now := slot, cells := f.cells ++ [cell] }

/-- Fold a branch: every step in order, indexed by `idx`. -/
def foldSteps (f : StoryFold) (steps : List Json) (idx : Nat → Json) : Except String StoryFold := do
  let mut f := f
  let mut i := 0
  for st in steps do
    f ← storyStep f (idx i) st
    i := i + 1
  pure f

/-- A scenario is a tree: the trunk (`steps`) and its forks (`forks`, each
departing after trunk step `at`). Every branch is folded from the origin, so a
fork's cells carry the trunk prefix's state; fork cells are indexed
`f<id>.<i>`. -/
def storyJson (sc : Json) : Except String Json := do
  let story ← sc.getObjValAs? Nat "story"
  let p ← paramsOfJson (← sc.getObjVal? "params")
  let steps ← (← sc.getObjVal? "steps").getArr?
  let init : StoryFold := ⟨p, ⟨[], [], [], [], {}, []⟩, .keyUnknown, 0, []⟩
  let trunk ← foldSteps init steps.toList (fun i => toJson i)
  let forks := match sc.getObjVal? "forks" with
    | .ok (Json.arr fs) => fs.toList
    | _ => []
  let mut cells := trunk.cells
  for fk in forks do
    let departsAfter ← fk.getObjValAs? Nat "at"
    let fsteps ← (← fk.getObjVal? "steps").getArr?
    let id := (fk.getObjValAs? String "id").toOption.getD "?"
    let prefixFold ← foldSteps init (steps.toList.take (departsAfter + 1)) (fun i => toJson i)
    let branch ← foldSteps { prefixFold with cells := [] } fsteps.toList (fun i => Json.str s!"f{id}.{i}")
    cells := cells ++ branch.cells
  pure (Json.mkObj [("story", toJson story), ("steps", Json.arr cells.toArray)])

def readScenarios : IO (List Json) := do
  let dir : System.FilePath := "../simulator/checkpoint-simulator-scenarios"
  let entries ← dir.readDir
  let names := (entries.map (·.fileName)).filter (·.endsWith ".json") |>.qsort (· < ·)
  names.toList.mapM fun n => do
    let txt ← IO.FS.readFile (dir / System.FilePath.mk n)
    match Json.parse txt with
    | .ok j => pure j
    | .error e => throw (IO.userError s!"{n}: {e}")

#eval do
  let scs ← readScenarios
  let stories ← scs.mapM fun sc => match storyJson sc with
    | .ok j => pure j
    | .error e => throw (IO.userError s!"story fold failed: {e}")
  IO.println (Json.mkObj [
    ("schema", "cardano-keri.checkpoint-trace"), ("version", (2 : Nat)), ("params", toJson params),
    ("traces", Json.arr (seeds.map (traceJson params)).toArray),
    ("grid", gridJson params),
    ("duplicity", Lean.toJson (CardanoKeri.Duplicity.scenarios.map CardanoKeri.Duplicity.scenarioJson)),
    ("stories", Json.arr stories.toArray)]).compress
