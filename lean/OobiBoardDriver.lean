import CardanoKeri.OobiBoardSupport
import Lean
import Std.Data.HashMap

/-! The OOBI board corpus driver. It executes the model's `stepFn`, `parseDt` and
`instantOf` on a roster of date texts, a grid of boards, steps and evidence under each value of
the switches, and every step of every story file, and prints the results as JSON. Expected
outcomes written in a story file are never read here: every cell is computed. The tables of
parameters, evidence and boards are shared by the cells that name them. The prefix function of
the model is opaque; this driver gives it the first characters of the target, as a stand-in. -/
open Lean CardanoKeri CardanoKeri.OobiBoard

namespace OobiBoardDriver

def jStr (s : String) : Json := Json.str s
def jNat (n : Nat) : Json := toJson n
def jInt (n : Int) : Json := Json.str (toString n)

def kindJson : Kind → Json
  | .address => "address"
  | .witnessRecord => "witnessRecord"

def datumJson (d : Datum) : Json :=
  Json.mkObj [("target", jStr d.target), ("oobi", jStr d.oobi), ("writer", jStr d.writer),
    ("date", jStr d.date)]

def outJson (o : Out) : Json :=
  Json.mkObj [("kind", kindJson o.kind), ("name", jStr o.name), ("datum", datumJson o.datum),
    ("paid", jNat o.paid), ("atBoard", toJson o.atBoard)]

def entryJson (e : Entry) : Json :=
  Json.mkObj [("ref", jNat e.ref), ("kind", kindJson e.kind), ("name", jStr e.name),
    ("datum", datumJson e.datum), ("deposit", jNat e.deposit)]

def boardJson (b : Board) : Json :=
  Json.mkObj [("entries", toJson (b.entries.map entryJson)), ("next", jNat b.next)]

def burnJson (b : Burn) : Json :=
  Json.mkObj [("tokenBurned", toJson b.tokenBurned), ("donation", jNat b.donation),
    ("toWriter", jNat b.toWriter), ("destination", jStr b.destination)]

def actionJson : Action → Json
  | .mint outs => Json.mkObj [("kind", "mint"), ("outs", toJson (outs.map outJson))]
  | .update r o => Json.mkObj [("kind", "update"), ("ref", jNat r), ("out", outJson o)]
  | .burn r bu => Json.mkObj [("kind", "burn"), ("ref", jNat r), ("burn", burnJson bu)]

structure Switches where
  deposit : Nat
  witnessRecords : Bool
  prefixLength : Nat
  deriving DecidableEq

def Switches.params (s : Switches) (even : s.deposit % 2 = 0) : Params :=
  ⟨s.deposit, even, s.witnessRecords, fun a => (a.take s.prefixLength).toString⟩

def switchesJson (s : Switches) : Json :=
  Json.mkObj [("deposit", jNat s.deposit),
    ("witnessRecords", toJson s.witnessRecords), ("prefixLength", jNat s.prefixLength)]

structure Tables where
  signers : List String := []
  witness : List Datum := []
  deriving DecidableEq

def Tables.evidence (t : Tables) : Evidence :=
  Evidence.ofTables t.signers t.witness

def Tables.append (a b : Tables) : Tables :=
  ⟨a.signers ++ b.signers, a.witness ++ b.witness⟩

def tablesJson (t : Tables) : Json :=
  Json.mkObj [
    ("txSigned", toJson t.signers),
    ("witnessSigned", toJson (t.witness.map datumJson))]

def resultJson : Except Refusal Board → Json
  | .ok b => Json.mkObj [("ok", boardJson b)]
  | .error why => Json.mkObj [("error", jStr why.name)]

/-! ### Decoding the story files -/

def getS (j : Json) (k : String) : Except String String := j.getObjValAs? String k
def getN (j : Json) (k : String) : Except String Nat := j.getObjValAs? Nat k
def getB (j : Json) (k : String) : Except String Bool := j.getObjValAs? Bool k
def getL (j : Json) (k : String) : Except String (List Json) := do
  match ← j.getObjVal? k with
  | Json.arr xs => pure xs.toList
  | _ => throw s!"{k} is not a list"
def optL (j : Json) (k : String) : List Json :=
  match j.getObjVal? k with
  | .ok (Json.arr xs) => xs.toList
  | _ => []

def parseKind (s : String) : Except String Kind :=
  match s with
  | "address" => pure .address
  | "witnessRecord" => pure .witnessRecord
  | other => throw s!"unknown kind {other}"

def parseDatum (j : Json) : Except String Datum := do
  pure ⟨← getS j "target", ← getS j "oobi", ← getS j "writer", ← getS j "date"⟩

def parseOut (j : Json) : Except String Out := do
  pure ⟨← parseKind (← getS j "kind"), ← getS j "name", ← parseDatum (← j.getObjVal? "datum"),
    ← getN j "paid", ← getB j "atBoard"⟩

def parseBurn (j : Json) : Except String Burn := do
  pure ⟨← getB j "tokenBurned", ← getN j "donation", ← getN j "toWriter", ← getS j "destination"⟩

def parseAction (j : Json) : Except String Action := do
  match ← getS j "kind" with
  | "mint" => pure (.mint (← (← getL j "outs").mapM parseOut))
  | "update" => pure (.update (← getN j "ref") (← parseOut (← j.getObjVal? "out")))
  | "burn" => pure (.burn (← getN j "ref") (← parseBurn (← j.getObjVal? "burn")))
  | other => throw s!"unknown move kind {other}"

def parseTables (j : Json) : Except String Tables := do
  let signers ← (optL j "txSigned").mapM fun x => x.getStr?
  let witness ← (optL j "witnessSigned").mapM parseDatum
  pure ⟨signers, witness⟩

def parseSwitches (j : Json) : Except String Switches :=
  do pure ⟨← getN j "deposit", ← getB j "witnessRecords", ← getN j "prefixLength"⟩

/-! ### Cells and the shared tables -/

structure Cell where
  label : String
  switches : Switches
  evidence : Tables
  board : Board
  action : Action
  result : Except Refusal Board

def runCell (label : String) (s : Switches) (e : Tables) (b : Board) (a : Action) :
    Except String Cell :=
  if h : s.deposit % 2 = 0 then
    pure ⟨label, s, e, b, a, stepFn (s.params h) e.evidence b a⟩
  else throw s!"{label}: the deposit {s.deposit} is odd; the model has no odd deposit"

structure Index where
  switches : Array Json := #[]
  switchKeys : Std.HashMap String Nat := {}
  evidences : Array Json := #[]
  evidenceKeys : Std.HashMap String Nat := {}
  boards : Array Json := #[]
  boardKeys : Std.HashMap String Nat := {}

def intern (arr : Array Json) (keys : Std.HashMap String Nat) (j : Json) :
    Array Json × Std.HashMap String Nat × Nat :=
  let k := j.compress
  match keys[k]? with
  | some i => (arr, keys, i)
  | none => (arr.push j, keys.insert k arr.size, arr.size)

def Index.switch (ix : Index) (s : Switches) : Index × Nat :=
  let (a, k, i) := intern ix.switches ix.switchKeys (switchesJson s)
  ({ ix with switches := a, switchKeys := k }, i)

def Index.evidence (ix : Index) (t : Tables) : Index × Nat :=
  let (a, k, i) := intern ix.evidences ix.evidenceKeys (tablesJson t)
  ({ ix with evidences := a, evidenceKeys := k }, i)

def Index.board (ix : Index) (b : Board) : Index × Nat :=
  let (a, k, i) := intern ix.boards ix.boardKeys (boardJson b)
  ({ ix with boards := a, boardKeys := k }, i)

def Index.cell (ix : Index) (c : Cell) (withLabel : Bool) : Index × Json :=
  let (ix, p) := ix.switch c.switches
  let (ix, e) := ix.evidence c.evidence
  let (ix, b) := ix.board c.board
  let (ix, r) := match c.result with
    | .ok b' => let (ix, i) := ix.board b'; (ix, Json.mkObj [("ok", jNat i)])
    | .error why => (ix, Json.mkObj [("error", jStr why.name)])
  let fields := [("p", jNat p), ("e", jNat e), ("b", jNat b), ("m", actionJson c.action), ("r", r)]
  (ix, Json.mkObj (if withLabel then ("label", jStr c.label) :: fields else fields))

def Cell.after (c : Cell) : Board :=
  match c.result with
  | .ok b' => b'
  | .error _ => c.board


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


/-! ### The real targets, writers and OOBIs of the grid -/

def root : Aid := "EINmHd5g7iV-UldkkkKyBIH052bIyxZNBn9pq-zNrYoS"
def delegator : Aid := "EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2"
def cfIssuer : Aid := "EGpdFYdBkhbMBqTkUGaYeHmu0cX0EgxohGXwY6uLa2d2"
def cfWallet : Aid := "EFMPf5HdMA3Wd09_Rq3hNjgRFw1XKhHeuIW6Noqhszd3"
def witnessAid : Aid := "BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha"

def rootKey : Key := "c04b24390f39b6ca846a7745d8997e848640abb1105d86340c698469"
def issuerKey : Key := "abe5dff8e38d51688a1c9783fa48da28f4b457d2f080f7f7ebffd68f"
def walletKey : Key := "aa54f2d40b1032b5cc9b9891e1b110489aa490fee444f17a848ce327"
def benefactorKey : Key := "5aeca8699ad8217583f25a0c4c77b5668412ef064f5ce43368058f3a"
def otherKey : Key := "e356472f3c78b4bd1170ccb51984fb7ae2e7e096aa44336ba2ed755a"

def rootOobi : String := "http://65.21.253.212:5623/oobi/" ++ root ++ "/controller"
def rootWitnessOobi : String := "http://102.37.159.99:5623/oobi/" ++ root ++ "/witness"
def delegatorOobi : String := "http://102.37.159.99:5623/oobi/" ++ delegator ++ "/witness"
def cfAgentOobi : String := "https://keria.dev.idw-sandboxes.cf-deployments.org/oobi/" ++ cfIssuer
def witnessOobi : String := "http://witnesses:5642/oobi/" ++ witnessAid ++ "/controller"

def dateA : String := "2026-12-11T10:00:00.000000+00:00"
def dateLater : String := "2026-12-11T10:00:01.000000+00:00"
def dateSameInstant : String := "2026-12-11T11:00:00.000000+01:00"
def dateOlder : String := "2026-12-10T10:00:00.000000+00:00"

def datumOf (target writer oobi date : String) : Datum :=
  ⟨target, oobi, writer, date⟩

def outOf (s : Switches) (kind : Kind) (target writer oobi date suffix : String) : Out :=
  ⟨kind, (target.take s.prefixLength).toString ++ suffix, datumOf target writer oobi date,
    s.deposit, true⟩

def addressOut (s : Switches) (target writer oobi date suffix : String) : Out :=
  outOf s .address target writer oobi date suffix

def outTables (o : Out) : Tables :=
  match o.kind with
  | .address => { signers := [o.datum.writer] }
  | .witnessRecord => { witness := [o.datum] }

def evidenceFor (b : Board) (mode : Nat) (a : Action) : Tables :=
  if mode = 1 then {} else
  if mode = 2 then { signers := [otherKey] } else
  match a with
  | .mint outs => outs.foldl (fun t o => t.append (outTables o)) {}
  | .update _ o => outTables o
  | .burn r _ =>
      match b.get r with
      | some e => { signers := [e.datum.writer] }
      | none => {}

def burnOf (s : Switches) (good : Bool := true) : Burn :=
  ⟨good, s.deposit / 2, s.deposit / 2, rootKey⟩

def mintMoves (s : Switches) : List (String × Action) :=
  let own := addressOut s root rootKey rootOobi dateA "-01"
  [("a controller mints its own entry", .mint [own]),
   ("a benefactor mints an entry for a target it does not control",
    .mint [addressOut s root benefactorKey rootWitnessOobi dateA "-02"]),
   ("three entries for three targets in one step", .mint [own,
      addressOut s cfIssuer rootKey cfAgentOobi dateA "-01",
      addressOut s cfWallet rootKey cfAgentOobi dateA "-01"]),
   ("a batch of which one output has the wrong token prefix", .mint [own,
      { addressOut s cfIssuer rootKey cfAgentOobi dateA "-01" with name := "ZZZZZZ-01" }]),
   ("a token name without the target prefix", .mint [{ own with name := "ZZZZZZ-01" }]),
   ("a date outside the accepted grammar",
    .mint [addressOut s root rootKey rootOobi "2026-12-11 10:00:00" "-01"]),
   ("an output without the deposit", .mint [{ own with paid := 0 }]),
   ("an output paying more than the deposit", .mint [{ own with paid := s.deposit + 2 }]),
   ("an output away from the board address", .mint [{ own with atBoard := false }]),
   ("a mint of nothing", .mint []),
   ("a witness posts its own address record",
    .mint [outOf s .witnessRecord witnessAid witnessAid witnessOobi dateA "-01"]),
   ("a witness record about another identifier",
    .mint [outOf s .witnessRecord root witnessAid witnessOobi dateA "-04"]),
   ("the same pair and token name minted again", .mint [own])]

def updateMoves (s : Switches) (r : Nat) : List (String × Action) :=
  let base := addressOut s root rootKey rootOobi dateA "-01"
  let withDate (d : String) (oobi : String := rootOobi) : Out :=
    { base with datum := datumOf root rootKey oobi d }
  let tag := s!" (entry {r})"
  [("the writer updates with a later date and a new OOBI" ++ tag,
    .update r (withDate dateLater rootWitnessOobi)),
   ("an update with an older date" ++ tag, .update r (withDate dateOlder)),
   ("an update with the same instant at another offset" ++ tag,
    .update r (withDate dateSameInstant)),
   ("an update with the same text" ++ tag, .update r (withDate dateA)),
   ("an update with a malformed date" ++ tag, .update r (withDate "yesterday")),
   ("an update that changes the target" ++ tag,
    .update r { base with datum := datumOf delegator rootKey rootOobi dateLater }),
   ("an update that changes the writer key" ++ tag,
    .update r { base with datum := datumOf root walletKey rootOobi dateLater }),
   ("an update that changes the token name" ++ tag,
    .update r { withDate dateLater with name := "EINmHd-99" }),
   ("an update that changes the deposit" ++ tag,
    .update r { withDate dateLater with paid := s.deposit + 2 }),
   ("an update that changes the kind" ++ tag,
    .update r { withDate dateLater with kind := .witnessRecord }),
   ("an update away from the board address" ++ tag,
    .update r { withDate dateLater with atBoard := false })]

def burnMoves (s : Switches) (r : Nat) : List (String × Action) :=
  let tag := s!" (entry {r})"
  [("the writer burns its entry" ++ tag, .burn r (burnOf s)),
   ("a burn that keeps the board token" ++ tag, .burn r (burnOf s false)),
   ("a burn without the treasury donation" ++ tag, .burn r { burnOf s with donation := 0 }),
   ("a burn paying the writer more than half" ++ tag,
    .burn r { burnOf s with toWriter := s.deposit }),
   ("a burn paying the writer less than half" ++ tag, .burn r { burnOf s with toWriter := 0 }),
   ("a burn paying the writer half to another key" ++ tag,
    .burn r { burnOf s with destination := otherKey })]

def movesFor (s : Switches) : List (String × Action) :=
  mintMoves s ++ updateMoves s 0 ++ updateMoves s 1 ++ [("an update of an entry that is not there",
    .update 9 (addressOut s root rootKey rootOobi dateLater "-01"))] ++
  burnMoves s 0 ++ [("a burn of an entry that is not there", .burn 9 (burnOf s))]

def runAll (s : Switches) (b : Board) (steps : List Action) : Except String Board :=
  steps.foldlM (fun b a => do
    let c ← runCell "setup" s (evidenceFor b 0 a) b a
    match c.result with
    | .ok b' => pure b'
    | .error why => throw s!"setup step refused: {why.name}") b

def gridBoards (s : Switches) : Except String (List (String × Board)) := do
  let own := addressOut s root rootKey rootOobi dateA "-01"
  let b1 ← runAll s Board.empty [.mint [own]]
  let b2 ← runAll s Board.empty [.mint [own, own]]
  let base := [("an empty board", Board.empty), ("one entry", b1),
    ("two entries of one pair", b2)]
  if s.witnessRecords then
    let b3 ← runAll s Board.empty
      [.mint [outOf s .witnessRecord witnessAid witnessAid witnessOobi dateA "-01"]]
    pure (base ++ [("a witness record", b3)])
  else pure base

def gridSwitches : List Switches :=
  [⟨2000000, false, 6⟩, ⟨2000000, true, 6⟩, ⟨4000000, true, 6⟩]

def modeName (m : Nat) : String :=
  match m with
  | 0 => "every signature present"
  | 1 => "no signature"
  | _ => "another key only"

def relevant (b : Board) : Action → Bool
  | .update r _ => !b.entries.isEmpty || r = 9
  | .burn r _ => !b.entries.isEmpty || r = 9
  | _ => true

def gridCells : Except String (List Cell) := do
  let mut cells : List Cell := []
  for s in gridSwitches do
    let boards ← gridBoards s
    for (bname, b) in boards do
      for (mname, a) in (movesFor s).filter (fun (_, a) => relevant b a) do
        for mode in [0, 1, 2] do
          let label := s!"witness records {if s.witnessRecords then "on" else "off"}, deposit {s.deposit}; {bname}; {mname}; {modeName mode}"
          let c ← runCell label s (evidenceFor b mode a) b a
          cells := cells ++ [c]
  pure cells

/-! ### The stories -/

def storyCells (s : Switches) (start : Tables)
    (steps : List (String × Tables × Action)) (board : Board) :
    Except String (List Cell × Board) := do
  let mut b := board
  let mut cells : List Cell := []
  for (note, extra, a) in steps do
    let c ← runCell note s (start.append extra) b a
    cells := cells ++ [c]
    b := c.after
  pure (cells, b)

def parseSteps (xs : List Json) : Except String (List (String × Tables × Action)) :=
  xs.mapM fun x => do
    let note := (x.getObjValAs? String "note").toOption.getD ""
    let extra ← match x.getObjVal? "evidence" with
      | .ok e => parseTables e
      | .error _ => pure {}
    pure (note, extra, ← parseAction (← x.getObjVal? "move"))

def story (ix0 : Index) (raw : Json) : Except String (Index × Json) := do
  let id ← getN raw "id"
  let slug ← getS raw "slug"
  let title ← getS raw "title"
  let goal ← getS raw "goal"
  let s ← parseSwitches (← raw.getObjVal? "switches")
  let start ← match raw.getObjVal? "evidence" with
    | .ok e => parseTables e
    | .error _ => pure {}
  let steps ← parseSteps (← getL raw "steps")
  let (cells, final) ← storyCells s start steps Board.empty
  let mut ix := ix0
  let mut cellJson : List Json := []
  for c in cells do
    let (ix2, j) := ix.cell c false
    ix := ix2
    cellJson := cellJson ++ [j]
  let mut forks : List Json := []
  for f in ← getL raw "forks" do
    let at_ ← getN f "at"
    if at_ > steps.length then throw s!"story {id}: fork exceeds trunk"
    let (_, mid) ← storyCells s start (steps.take at_) Board.empty
    let extra ← match f.getObjVal? "evidence" with
      | .ok e => parseTables e
      | .error _ => pure {}
    let fsteps ← parseSteps (← getL f "steps")
    let (fcells, ffinal) ← storyCells s (start.append extra) fsteps mid
    let mut fj : List Json := []
    for c in fcells do
      let (ix', j) := ix.cell c false
      ix := ix'
      fj := fj ++ [j]
    let (ix', fi) := ix.board ffinal
    ix := ix'
    forks := forks ++ [Json.mkObj [("id", ← f.getObjVal? "id"), ("at", jNat at_), ("cells", toJson fj), ("final", jNat fi)]]
  let (ixF, fin) := ix.board final
  pure (ixF, Json.mkObj [("id", jNat id), ("slug", jStr slug), ("title", jStr title),
    ("goal", jStr goal), ("cells", toJson cellJson), ("final", jNat fin), ("forks", toJson forks)])

end OobiBoardDriver

open OobiBoardDriver in
def main (args : List String) : IO Unit := do
  let directory : System.FilePath := args.headD "../simulator/oobi-board-scenarios"
  let entries ← directory.readDir
  let names := (entries.toList.map (fun entry => entry.fileName)).filter (·.endsWith ".json")
  let names := names.mergeSort (· ≤ ·)
  let mut ix : Index := {}
  let mut storiesJson : List Json := []
  for name in names do
    let text ← IO.FS.readFile (directory / name)
    match (Json.parse text >>= fun raw => story ix raw) with
    | .error reason => throw (IO.userError s!"{name}: {reason}")
    | .ok (ix', value) =>
        ix := ix'
        storiesJson := storiesJson ++ [value]
  let cells ← match gridCells with
    | .ok cs => pure cs
    | .error reason => throw (IO.userError s!"grid: {reason}")
  let mut gridJson : List Json := []
  for c in cells do
    let (ix', j) := ix.cell c true
    ix := ix'
    gridJson := gridJson ++ [j]
  IO.println (Json.mkObj [("schema", toJson "cardano-keri.oobi-board.corpus"),
    ("version", toJson (2 : Nat)),
    ("dates", toJson (dateTexts.map dateRow)),
    ("switches", toJson ix.switches), ("evidences", toJson ix.evidences),
    ("boards", toJson ix.boards),
    ("grid", toJson gridJson), ("stories", toJson storiesJson)]).compress
