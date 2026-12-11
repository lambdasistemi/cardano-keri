import CardanoKeri.WitnessBoard
import Lean

/-! The witness board corpus driver. It executes the model's `stepFn`, `parseDt` and
`instantOf` on a roster of date texts, a grid of boards, actions and evidence, and every
step of every story file, and prints the results as JSON. Expected outcomes written in a
story file are never read here: every cell is computed. Evidence is a table of verified
pairs of a key and a record, the flags the model takes as given. -/
open Lean CardanoKeri.WitnessBoard

namespace WitnessBoardDriver

def keyed (e : WitnessKey × Record) : Json :=
  Json.mkObj [("key", toJson e.1), ("record", toJson e.2)]

def boardJson (b : List (WitnessKey × Record)) : Json := toJson (b.map keyed)

def actionJson : Action → Json
  | .enter k r => Json.mkObj [("kind", "enter"), ("key", toJson k), ("record", toJson r)]
  | .update k r => Json.mkObj [("kind", "update"), ("key", toJson k), ("record", toJson r)]

def resultJson : Except Refusal Board → Json
  | .ok b => Json.mkObj [("ok", boardJson b)]
  | .error why => Json.mkObj [("error", toJson why.name)]

def parseKeyed (j : Json) : Except String (WitnessKey × Record) := do
  let k ← j.getObjValAs? String "key"
  let r ← j.getObjValAs? Record "record"
  pure (k, r)

def parseAction (j : Json) : Except String Action := do
  let kind ← j.getObjValAs? String "kind"
  let k ← j.getObjValAs? String "key"
  let r ← j.getObjValAs? Record "record"
  match kind with
  | "enter" => pure (.enter k r)
  | "update" => pure (.update k r)
  | other => throw s!"unknown action kind {other}"

def cell (label : String) (table : List (WitnessKey × Record)) (b : Board) (a : Action) : Json :=
  Json.mkObj [("label", toJson label), ("evidence", boardJson table), ("board", boardJson b),
    ("action", actionJson a), ("result", resultJson (stepFn (Evidence.ofTable table) b a))]

def dtJson (d : Dt) : Json :=
  Json.mkObj [("year", toJson d.year), ("month", toJson d.month), ("day", toJson d.day),
    ("hour", toJson d.hour), ("minute", toJson d.minute), ("second", toJson d.second),
    ("micro", toJson d.micro), ("negative", toJson d.negative),
    ("offsetHour", toJson d.offsetHour), ("offsetMinute", toJson d.offsetMinute)]

def dateRow (text : String) : Json :=
  Json.mkObj [("text", toJson text),
    ("parse", match parseDt text with | none => Json.null | some d => dtJson d),
    ("instant", match instantOf text with | none => Json.null | some i => Json.str (toString i))]

def pad (width n : Nat) : String :=
  let s := toString n
  String.ofList (List.replicate (width - s.length) '0') ++ s

def render (y mo d h mi s f : Nat) (sign : String) (oh om : Nat) : String :=
  pad 4 y ++ "-" ++ pad 2 mo ++ "-" ++ pad 2 d ++ "T" ++ pad 2 h ++ ":" ++ pad 2 mi ++ ":" ++
    pad 2 s ++ "." ++ pad 6 f ++ sign ++ pad 2 oh ++ ":" ++ pad 2 om

def baseDate : String := "2026-12-11T10:00:00.000000+00:00"

def dateTexts : List String :=
  let around : List String :=
    [0, 1, 2, 12, 13].map (fun mo => render 2026 mo 11 10 0 0 0 "+" 0 0) ++
    [0, 1, 28, 29, 30, 31, 32].map (fun d => render 2026 12 d 10 0 0 0 "+" 0 0) ++
    [0, 23, 24].map (fun h => render 2026 12 11 h 0 0 0 "+" 0 0) ++
    [0, 59, 60].map (fun mi => render 2026 12 11 10 mi 0 0 "+" 0 0) ++
    [0, 59, 60].map (fun s => render 2026 12 11 10 0 s 0 "+" 0 0) ++
    [0, 1, 999999].map (fun f => render 2026 12 11 10 0 0 f "+" 0 0) ++
    [0, 1, 1900, 2000, 2024, 2025, 2026, 2100, 9999].map (fun y => render y 12 11 10 0 0 0 "+" 0 0) ++
    ["+", "-"].flatMap (fun sg => [(0, 0), (1, 0), (0, 30), (23, 59), (24, 0), (0, 60)].map
      (fun p => render 2026 12 11 10 0 0 0 sg p.1 p.2)) ++
    [0, 1900, 2000, 2024, 2026, 2100].flatMap (fun y => [28, 29, 30].map
      (fun d => render y 2 d 10 0 0 0 "+" 0 0)) ++
    [(2026, 1, 31), (2026, 4, 30), (2026, 4, 31), (2026, 12, 31), (2024, 3, 1), (2023, 12, 31)].map
      (fun p => render p.1 p.2.1 p.2.2 23 59 59 999999 "+" 0 0)
  let clock : List String :=
    ["2026-12-11T10:00:00.000000+00:00", "2026-12-11T11:00:00.000000+01:00",
     "2026-12-11T09:30:00.000000-04:00", "2026-12-11T05:30:00.000000-04:30",
     "1970-01-01T00:00:00.000000+00:00", "0000-01-01T00:00:00.000000+00:00",
     "0000-01-01T00:00:00.000000+01:00", "9999-12-31T23:59:59.999999-23:59",
     "2024-02-20T22:12:54.737917+00:00", "2024-02-20T23:12:54.737917+01:00",
     "2024-02-20T21:13:00.000000-02:00", "2025-10-27T09:46:05.777553+00:00",
     "2025-10-27T08:50:00.000000-02:00", "2022-12-09T17:16:03.116204+00:00",
     "2026-12-11T10:00:00.000001+00:00", "2026-12-11T10:00:00.000000-00:00"]
  let chars := baseDate.toList
  let broken : List String :=
    (List.range 32).map (fun i => String.ofList (chars.set i 'x')) ++
    [String.ofList (chars.take 31), baseDate ++ "0", "", "x", "2026-12-11T10:00:00.000000Z",
     "2026-12-11t10:00:00.000000+00:00", "2026-12-11T10:00:00.00000+00:00",
     "2026-12-11T10:00:00.0000000+00:00", "2026-12-11T10:00:00+00:00",
     "2026-12-11 10:00:00.000000+00:00", "2026-12-11T10:00:00.000000",
     "2026-12-11T10:00:00.000000+0000", "2026-12-11T10:00:00.000000*00:00",
     "2026/12/11T10:00:00.000000+00:00", "2026-12-11T10:00:00.000000+00:00 ",
     "2026-12-11T10:00:00,000000+00:00", "2026-12-11T10:00:00.000000+00:00\n"]
  baseDate :: (around ++ clock ++ broken).eraseDups

def keyA : WitnessKey := "392adf92d453adf19c599f8658d8611634ca690283b828c9e0b1377d2db2f992"
def keyB : WitnessKey := "b9af2d2b759834a1592ebb68934fe20055061b4e737604bbc4b2b6a552b327f0"

def recordOf (k : WitnessKey) (dt : String) : Record :=
  { eid := (witnessId k).getD "", scheme := "http", url := "http://" ++ k.take 6 ++ ".example:5623/", dt := dt,
    signature := "signature " ++ k.take 6 ++ " " ++ dt }

def gridDates : List String :=
  ["2024-02-20T22:12:54.737917+00:00", "2024-02-20T23:12:54.737917+01:00",
   "2025-10-27T09:46:05.777553+00:00", "2024-02-20T21:13:00.000000-02:00",
   "2022-12-09T17:16:03.116204+00:00", "2024-02-20T22:12:54.737917Z",
   "2025-13-27T09:46:05.777553+00:00"]

def gridBoards : List (String × Board) :=
  [("empty board", []),
   ("one entry", [(keyA, recordOf keyA "2024-02-20T22:12:54.737917+00:00")]),
   ("two entries", [(keyB, recordOf keyB "2024-02-20T22:12:54.705478+00:00"),
                    (keyA, recordOf keyA "2024-02-20T22:12:54.737917+00:00")])]

def gridCells : List Json :=
  gridBoards.flatMap fun (bname, b) =>
    [true, false].flatMap fun isEnter =>
    [keyA, keyB].flatMap fun k =>
    gridDates.flatMap fun dt =>
    [true, false].flatMap fun named =>
    let r := { recordOf k dt with eid := (if named then witnessId k else witnessId (if k = keyA then keyB else keyA)).getD "" }
    let a := if isEnter then Action.enter k r else Action.update k r
    let other := if k = keyA then keyB else keyA
    [("signed by the key", [(k, r)]), ("not signed", []), ("signed by another key", [(other, r)])].map
      fun (ename, table) =>
        cell s!"{bname}; {if isEnter then "enter" else "update"} {k.take 4}; {dt}; {if named then "own" else "other"} eid; {ename}"
          table b a

def stepsOf (steps : Array Json) : Except String (List (String × Action × List (WitnessKey × Record))) :=
  steps.toList.mapM fun s => do
    let a ← parseAction (← s.getObjVal? "action")
    let note := (s.getObjValAs? String "note").toOption.getD ""
    let extra ← match s.getObjVal? "evidence" with
      | .ok (Json.arr xs) => xs.toList.mapM parseKeyed
      | _ => pure []
    pure (note, a, extra)

def replay (table : List (WitnessKey × Record)) (start : Board)
    (steps : List (String × Action × List (WitnessKey × Record))) : Board × List Json := Id.run do
  let mut b := start
  let mut cells := []
  for (note, a, extra) in steps do
    let t := table ++ extra
    cells := cells ++ [cell note t b a]
    match stepFn (Evidence.ofTable t) b a with
    | .ok b' => b := b'
    | .error _ => pure ()
  return (b, cells)

def story (raw : Json) : Except String Json := do
  let id ← raw.getObjVal? "id"
  let slug ← raw.getObjVal? "slug"
  let table ← match ← raw.getObjVal? "evidence" with
    | Json.arr xs => xs.toList.mapM parseKeyed
    | _ => throw "evidence is not a list"
  let steps ← match ← raw.getObjVal? "steps" with
    | Json.arr xs => stepsOf xs
    | _ => throw "steps is not a list"
  let (final, cells) := replay table [] steps
  let forks ← match ← raw.getObjVal? "forks" with
    | Json.arr xs => xs.toList.mapM fun fork => do
        let at_ ← fork.getObjValAs? Nat "at"
        if at_ > steps.length then throw "fork exceeds trunk"
        let (start, _) := replay table [] (steps.take at_)
        let forkTable ← match fork.getObjVal? "evidence" with
          | .ok (Json.arr ys) => ys.toList.mapM parseKeyed
          | _ => pure []
        let forkSteps ← match ← fork.getObjVal? "steps" with
          | Json.arr ys => stepsOf ys
          | _ => throw "fork steps is not a list"
        let (forkFinal, forkCells) := replay (table ++ forkTable) start forkSteps
        pure (Json.mkObj [("id", ← fork.getObjVal? "id"), ("at", toJson at_),
          ("cells", toJson forkCells), ("final", boardJson forkFinal)])
    | _ => throw "forks is not a list"
  pure (Json.mkObj [("id", id), ("slug", slug), ("cells", toJson cells),
    ("final", boardJson final), ("forks", toJson forks)])

end WitnessBoardDriver

def main (args : List String) : IO Unit := do
  let directory : System.FilePath := args.headD "../simulator/witness-board-scenarios"
  let entries ← directory.readDir
  let names := (entries.toList.map (fun entry => entry.fileName)).filter (·.endsWith ".json")
  let names := names.mergeSort (· ≤ ·)
  let mut stories := []
  for name in names do
    let text ← IO.FS.readFile (directory / name)
    match (Json.parse text >>= WitnessBoardDriver.story) with
    | .error reason => throw (IO.userError s!"{name}: {reason}")
    | .ok value => stories := stories ++ [value]
  IO.println (Json.mkObj [("schema", toJson "cardano-keri.witness-board.corpus"),
    ("version", toJson (1 : Nat)),
    ("dates", toJson (WitnessBoardDriver.dateTexts.map WitnessBoardDriver.dateRow)),
    ("grid", toJson WitnessBoardDriver.gridCells),
    ("stories", toJson stories)]).compress
