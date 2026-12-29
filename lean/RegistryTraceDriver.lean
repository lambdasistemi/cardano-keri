import CardanoKeri.RegistryTraceWire

/-! Version 3 corpus producer. Every result executes the actual adapter and
pinned imported economic judgments. Traces retain complete states, actions,
addressed flows, observations and exact refusal strings. -/
open Lean CardanoKeri.Registry CardanoKeri.Registry.Scenarios CardanoKeri.Registry.TraceWire

namespace RegistryTrace

def evidence : EnvTable := {
  bookings := CardanoKeri.Attestation.Fixtures.bookingTransactions [⟨100, 0, 711, 14⟩, ⟨101, 0, 712, 14⟩, ⟨102, 0, 713, 14⟩, ⟨103, 0, 714, 14⟩, ⟨105, 0, 715, 14⟩, ⟨300, 0, 711, 14⟩]
  convictionTransactions := ([11, 12, 13] : List Nat).map (fun aid =>
    ⟨⟨105 + (aid - 11), 0⟩, CardanoKeri.Attestation.Fixtures.convictionSpend ⟨103 + (aid - 11), 0⟩⟩)
  convictions := [11, 12, 13].map (fun aid => CardanoKeri.Registry.Scenarios.convictionFixture aid 1 1) }

structure Run where
  state : Sys := Sys.init cfg
  cells : List Json := []

abbrev Driver := StateT Run (Except String)

def act (label : String) (action : Action) (required := true) : Driver Unit := do
  let before ← get
  let result := stepFn p evidence.toEnv action before.state
  if required then
    if let .error why := result then throw s!"{label}: {why}"
  let after := match result with | .ok (_, s) => s | .error _ => before.state
  set ({ state := after, cells := before.cells ++ [cell label p evidence before.state action] } : Run)

def book (aid ref : Nat) : Driver Unit := do
  act s!"book-{aid}" (.bookRegistration (registration (← get).state aid ref))

def process (refs : List Nat) (time := 2) : Driver Unit := do
  let s := (← get).state
  let (u, tx) ← liftM (foldTransaction s (refs.map (fun ref => ⟨ref, 0⟩)) time 1 1)
  act "fold" (.fold s.gen s.config.applicationPolicy u tx)

def terminate (aid ref : Nat) : Driver Unit := do
  let b ← liftM (termination (← get).state aid ref)
  act s!"book-termination-{aid}" (.bookTermination aid 7 1 b)

def localJourney : Driver Unit := do
  book 11 100
  process [100]
  let liveBooking ← liftM (termination (← get).state 11 199)
  act "live-termination-booking-refused" (.bookTermination 11 7 1 liveBooking) false
  let live := (← get).state
  let noDuplicity := { evidence with convictions := [] }
  modify fun r => { r with cells := r.cells ++ [cell "missing-duplicity" p noDuplicity live (.convictCkpt 11)] }
  act "convict" (.convictCkpt 11)
  act "repeat-conviction-refused" (.convictCkpt 11) false
  terminate 11 200
  process [200] 20
  act "key-terminal-registration-booking" (.bookRegistration (registration (← get).state 11 300))
  let s := (← get).state
  -- Assemble a proposed new registration while retaining the real retired
  -- prestate for execution. The actual fold must refuse the existing key.
  let (u, tx) ← liftM (foldTransaction { s with trie := [] } [⟨300, 0⟩] 2 1 1)
  act "key-terminal-fold-refused" (.fold s.gen s.config.applicationPolicy u tx) false

def mixedJourney : Driver Unit := do
  book 11 100
  book 12 101
  process [100, 101]
  act "convict-11" (.convictCkpt 11)
  act "convict-12" (.convictCkpt 12)
  terminate 11 200
  terminate 12 201
  book 13 102
  let s := (← get).state
  let (u, tx) ← liftM (foldTransaction s [⟨102, 0⟩, ⟨200, 0⟩] 2 1 1)
  act "stale-generation" (.fold (s.gen - 1) s.config.applicationPolicy u tx) false
  act "wrong-plugin" (.fold s.gen 999 u tx) false
  act "wrong-donation" (.fold s.gen s.config.applicationPolicy u
    { tx with transaction.donation := tx.transaction.donation + 1 }) false
  act "mixed-fold" (.fold s.gen s.config.applicationPolicy u tx)
  book 14 103
  let recovery := (← get).state
  let (ru, rt) ← liftM (returnTransaction recovery [⟨103, 0⟩] 6)
  act "return-before-deadline" (.returnRequests ru
    { rt with transaction.transaction.validity := some ⟨5, 6⟩ }) false
  act "return-registration" (.returnRequests ru rt)
  process [201] 20

def returnJourney : Driver Unit := do
  book 15 105
  let s := (← get).state
  let (u, r) ← liftM (returnTransaction s [⟨105, 0⟩] 11)
  act "return-straddling-deadline" (.returnRequests u
    { r with transaction.transaction.validity := some ⟨5, 7⟩ }) false
  act "expired-registration-returned" (.returnRequests u r)

/-- The processing window, both edges: a fold may end at the deadline, a
return may start at it, neither crosses it. -/
def windowJourney : Driver Unit := do
  book 11 100
  book 12 101
  process [100] 5
  let s := (← get).state
  let (fu, ft) ← liftM (foldTransaction s [⟨101, 0⟩] 6 1 1)
  act "fold-after-deadline" (.fold s.gen s.config.applicationPolicy fu ft) false
  let (ru, rt) ← liftM (returnTransaction s [⟨101, 0⟩] 5)
  act "return-in-window" (.returnRequests ru rt) false
  let (ru, rt) ← liftM (returnTransaction s [⟨101, 0⟩] 6)
  act "return-at-deadline" (.returnRequests ru rt)

def seededJourney (seed : Nat) : Driver Unit := do
  book 11 100
  book 12 101
  process [100, 101]
  let mut random := seed
  for index in List.range 100 do
    random := (random * 1664525 + 1013904223) % 4294967296
    let aid := 11 + random % 3
    let action := match (random / 3) % 2 with
      | 0 => Action.convictCkpt aid
      | _ => Action.convictCkpt (aid + 10)
    act s!"seed-{seed}-step-{index}" action false

def run (name : String) (driver : Driver Unit) : Except String Json := do
  let (_, result) ← driver.run {}
  pure (Json.mkObj [("name", toJson name), ("cells", toJson result.cells)])

def grid : Except String (List Json) := do
  let (_, live) ← (do book 11 100; process [100] : Driver Unit).run {}
  let (_, pending) ← (act "convict" (.convictCkpt 11)).run live
  let actions : List Action := [.convictCkpt 11, .convictCkpt 12]
  pure ([Sys.init cfg, live.state, pending.state].flatMap fun s =>
    [evidence, {}].flatMap fun e => actions.map fun action => cell "local-boundary" p e s action)

end RegistryTrace

def main : IO Unit := do
  let generated := do
    let traces ← [ ("live-until-convicted", RegistryTrace.localJourney),
      ("mixed-custody-and-recovery", RegistryTrace.mixedJourney),
      ("expired-registration", RegistryTrace.returnJourney),
      ("registration-window", RegistryTrace.windowJourney),
      ("seed-437", RegistryTrace.seededJourney 437),
      ("seed-9001", RegistryTrace.seededJourney 9001) ].mapM fun (name, driver) => RegistryTrace.run name driver
    let grid ← RegistryTrace.grid
    pure (Json.mkObj [("schema", toJson "cardano-keri.registry.trace"), ("version", toJson (3 : Nat)),
      ("traces", toJson traces), ("grid", toJson grid)])
  match generated with
  | .error why => throw (IO.userError why)
  | .ok json => IO.println json.compress
