import CardanoKeri.OobiBoardSupport
import Lean
import Std.Data.HashMap

/-! The OOBI board corpus driver. It executes the model's `stepFn` and `deployFn` on a grid of
boards, steps and evidence under each deposit, and on every step of every story file, and prints
the results as JSON. Expected outcomes written in a story file are never read here: every cell is
computed. The tables of parameters, evidence and boards are shared by the cells that name them. -/
open Lean CardanoKeri CardanoKeri.OobiBoard

namespace OobiBoardDriver

def jStr (s : String) : Json := Json.str s
def jNat (n : Nat) : Json := toJson n

def datumJson (d : Datum) : Json :=
  Json.mkObj [("writer", jStr d.writer), ("content", jStr d.content)]

def outJson (o : Out) : Json :=
  Json.mkObj [("name", jStr o.name), ("datum", datumJson o.datum), ("tokens", jNat o.tokens),
    ("paid", jNat o.paid), ("atBoard", toJson o.atBoard)]

def entryJson (e : Entry) : Json :=
  Json.mkObj [("ref", jNat e.ref), ("name", jStr e.name), ("datum", datumJson e.datum),
    ("deposit", jNat e.deposit)]

def boardJson (b : Board) : Json :=
  Json.mkObj [("entries", toJson (b.entries.map entryJson)), ("next", jNat b.next)]

def burnJson (b : Burn) : Json :=
  Json.mkObj [("tokenBurned", toJson b.tokenBurned), ("donation", jNat b.donation),
    ("toWriter", jNat b.toWriter), ("destination", jStr b.destination)]

/-- A move of a story or of the grid: a board step, or the deployment of a board with a deposit. -/
inductive Move where
  | board (a : Action)
  | deploy (deposit : Nat)

def moveJson : Move → Json
  | .board (.mint outs) => Json.mkObj [("kind", "mint"), ("outs", toJson (outs.map outJson))]
  | .board (.update r o) => Json.mkObj [("kind", "update"), ("ref", jNat r), ("out", outJson o)]
  | .board (.burn r bu) => Json.mkObj [("kind", "burn"), ("ref", jNat r), ("burn", burnJson bu)]
  | .deploy d => Json.mkObj [("kind", "deploy"), ("deposit", jNat d)]

structure Switches where
  deposit : Nat
  deriving DecidableEq

def switchesJson (s : Switches) : Json := Json.mkObj [("deposit", jNat s.deposit)]

structure Tables where
  signers : List String := []
  deriving DecidableEq

def Tables.evidence (t : Tables) : Evidence := Evidence.ofSigners t.signers
def Tables.append (a b : Tables) : Tables := ⟨a.signers ++ b.signers⟩
def tablesJson (t : Tables) : Json := Json.mkObj [("txSigned", toJson t.signers)]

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

def parseDatum (j : Json) : Except String Datum := do
  pure ⟨← getS j "writer", ← getS j "content"⟩

def parseOut (j : Json) : Except String Out := do
  pure ⟨← getS j "name", ← parseDatum (← j.getObjVal? "datum"), ← getN j "tokens", ← getN j "paid",
    ← getB j "atBoard"⟩

def parseBurn (j : Json) : Except String Burn := do
  pure ⟨← getB j "tokenBurned", ← getN j "donation", ← getN j "toWriter", ← getS j "destination"⟩

def parseMove (j : Json) : Except String Move := do
  match ← getS j "kind" with
  | "mint" => pure (.board (.mint (← (← getL j "outs").mapM parseOut)))
  | "update" => pure (.board (.update (← getN j "ref") (← parseOut (← j.getObjVal? "out"))))
  | "burn" => pure (.board (.burn (← getN j "ref") (← parseBurn (← j.getObjVal? "burn"))))
  | "deploy" => pure (.deploy (← getN j "deposit"))
  | other => throw s!"unknown move kind {other}"

def parseTables (j : Json) : Except String Tables := do
  pure ⟨← (optL j "txSigned").mapM fun x => x.getStr?⟩

def parseSwitches (j : Json) : Except String Switches := do pure ⟨← getN j "deposit"⟩

/-! ### Cells and the shared tables -/

structure Cell where
  label : String
  switches : Switches
  evidence : Tables
  board : Board
  move : Move
  result : Except Refusal Board

/-- A board step under a deposit; a deployment of the deposit of the cell. A step under an odd
deposit is an error of the file: no board exists with one. -/
def runCell (label : String) (s : Switches) (e : Tables) (b : Board) (m : Move) :
    Except String Cell :=
  match m with
  | .deploy d =>
      pure ⟨label, s, e, b, m, (deployFn d).map fun _ => Board.empty⟩
  | .board a =>
      if h : s.deposit % 2 = 0 then
        pure ⟨label, s, e, b, m, stepFn ⟨s.deposit, h⟩ e.evidence b a⟩
      else throw s!"{label}: the deposit {s.deposit} is odd; a board step needs a deployed board"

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
  let fields := [("p", jNat p), ("e", jNat e), ("b", jNat b), ("m", moveJson c.move), ("r", r)]
  (ix, Json.mkObj (if withLabel then ("label", jStr c.label) :: fields else fields))

def Cell.after (c : Cell) : Board :=
  match c.result with
  | .ok b' => b'
  | .error _ => c.board

/-! ### The real targets, writers and URLs of the grid -/

def root : String := "EINmHd5g7iV-UldkkkKyBIH052bIyxZNBn9pq-zNrYoS"
def delegator : String := "EDP1vHcw_wc4M__Fj53-cJaBnZZASd-aMTaSyWEQ-PC2"
def cfIssuer : String := "EGpdFYdBkhbMBqTkUGaYeHmu0cX0EgxohGXwY6uLa2d2"
def cfWallet : String := "EFMPf5HdMA3Wd09_Rq3hNjgRFw1XKhHeuIW6Noqhszd3"
def witnessAid : String := "BBilc4-L3tFUnfM_wJr4S4OJanAv_VmF_dJNN6vkf2Ha"

def rootKey : Key := "c04b24390f39b6ca846a7745d8997e848640abb1105d86340c698469"
def issuerKey : Key := "abe5dff8e38d51688a1c9783fa48da28f4b457d2f080f7f7ebffd68f"
def walletKey : Key := "aa54f2d40b1032b5cc9b9891e1b110489aa490fee444f17a848ce327"
def benefactorKey : Key := "5aeca8699ad8217583f25a0c4c77b5668412ef064f5ce43368058f3a"
def otherKey : Key := "e356472f3c78b4bd1170ccb51984fb7ae2e7e096aa44336ba2ed755a"

def rootUrl : String := "http://65.21.253.212:5623/oobi/" ++ root ++ "/controller"
def rootWitnessUrl : String := "http://102.37.159.99:5623/oobi/" ++ root ++ "/witness"
def cfAgentUrl : String := "https://keria.dev.idw-sandboxes.cf-deployments.org/oobi/" ++ cfIssuer
def witnessUrl : String := "http://witnesses:5642/oobi/" ++ witnessAid ++ "/controller"

def dateA : String := "2026-12-11T10:00:00.000000+00:00"
def dateLater : String := "2026-12-11T10:00:01.000000+00:00"

/-- The content of an OOBI tip: the target, a URL and a date, as one text the board never reads. -/
def oobiContent (target url date : String) : String :=
  (Json.mkObj [("target", jStr target), ("url", jStr url), ("date", jStr date)]).compress

/-- A stand-in for the full hash of a target as a token name (the model leaves the hash opaque). -/
def tokenOf (target : String) : TokenName := "hash-of-" ++ target

def tipOut (s : Switches) (target writer url date : String) : Out :=
  ⟨tokenOf target, ⟨writer, oobiContent target url date⟩, 1, s.deposit, true⟩

def outTables (o : Out) : Tables := { signers := [o.datum.writer] }

def evidenceFor (b : Board) (mode : Nat) (m : Move) : Tables :=
  if mode = 1 then {} else
  if mode = 2 then { signers := [otherKey] } else
  match m with
  | .deploy _ => {}
  | .board (.mint outs) => outs.foldl (fun t o => t.append (outTables o)) {}
  | .board (.update _ o) => outTables o
  | .board (.burn r _) =>
      match b.get r with
      | some e => { signers := [e.datum.writer] }
      | none => {}

def burnOf (s : Switches) (good : Bool := true) : Burn :=
  ⟨good, s.deposit / 2, s.deposit / 2, rootKey⟩

def mintMoves (s : Switches) : List (String × Move) :=
  let own := tipOut s root rootKey rootUrl dateA
  [("a controller posts a tip for its own identifier", .board (.mint [own])),
   ("a benefactor posts a tip for another identifier",
    .board (.mint [tipOut s root benefactorKey rootWitnessUrl dateA])),
   ("three tips in one step", .board (.mint [own, tipOut s cfIssuer rootKey cfAgentUrl dateA,
      tipOut s cfWallet rootKey cfAgentUrl dateA])),
   ("a batch of which one output holds two board tokens", .board (.mint [own,
      { tipOut s cfIssuer rootKey cfAgentUrl dateA with tokens := 2 }])),
   ("an output holding no board token", .board (.mint [{ own with tokens := 0 }])),
   ("a tip whose content is a malformed date",
    .board (.mint [tipOut s root rootKey rootUrl "2026-12-11 10:00:00"])),
   ("a tip whose content is an unknown scheme",
    .board (.mint [tipOut s root rootKey "ftp://example.invalid/oobi" dateA])),
   ("a tip whose content is free text", .board (.mint [{ own with datum := ⟨rootKey, "free text"⟩ }])),
   ("a tip whose token name is not the hash of its target",
    .board (.mint [{ own with name := tokenOf delegator }])),
   ("an output without the deposit", .board (.mint [{ own with paid := 0 }])),
   ("an output paying more than the deposit", .board (.mint [{ own with paid := s.deposit + 2 }])),
   ("an output away from the board address", .board (.mint [{ own with atBoard := false }])),
   ("a mint of nothing", .board (.mint [])),
   ("a witness is listed with an ordinary tip",
    .board (.mint [tipOut s witnessAid benefactorKey witnessUrl dateA])),
   ("the same token name minted again", .board (.mint [own]))]

def updateMoves (s : Switches) (r : Nat) : List (String × Move) :=
  let base := tipOut s root rootKey rootUrl dateA
  let withContent (c : String) : Out := { base with datum := ⟨rootKey, c⟩ }
  let tag := s!" (entry {r})"
  [("the writer updates with a new URL and date" ++ tag,
    .board (.update r (withContent (oobiContent root rootWitnessUrl dateLater)))),
   ("an update with an older date" ++ tag,
    .board (.update r (withContent (oobiContent root rootUrl "2020-01-01T00:00:00.000000+00:00")))),
   ("an update with free text" ++ tag, .board (.update r (withContent "free text"))),
   ("an update that changes the writer key" ++ tag,
    .board (.update r { base with datum := ⟨walletKey, base.datum.content⟩ })),
   ("an update that changes the token name" ++ tag,
    .board (.update r { base with name := tokenOf delegator })),
   ("an update that holds two board tokens" ++ tag, .board (.update r { base with tokens := 2 })),
   ("an update that changes the deposit" ++ tag, .board (.update r { base with paid := s.deposit + 2 })),
   ("an update away from the board address" ++ tag, .board (.update r { base with atBoard := false }))]

def burnMoves (s : Switches) (r : Nat) : List (String × Move) :=
  let tag := s!" (entry {r})"
  [("the writer burns its entry" ++ tag, .board (.burn r (burnOf s))),
   ("a burn that keeps the board token" ++ tag, .board (.burn r (burnOf s false))),
   ("a burn without the treasury donation" ++ tag, .board (.burn r { burnOf s with donation := 0 })),
   ("a burn paying the writer more than half" ++ tag,
    .board (.burn r { burnOf s with toWriter := s.deposit })),
   ("a burn paying the writer less than half" ++ tag, .board (.burn r { burnOf s with toWriter := 0 })),
   ("a burn paying the writer half to another key" ++ tag,
    .board (.burn r { burnOf s with destination := otherKey }))]

def movesFor (s : Switches) : List (String × Move) :=
  mintMoves s ++ updateMoves s 0 ++ updateMoves s 1 ++ [("an update of an entry that is not there",
    .board (.update 9 (tipOut s root rootKey rootUrl dateLater)))] ++
  burnMoves s 0 ++ [("a burn of an entry that is not there", .board (.burn 9 (burnOf s)))]

def runAll (s : Switches) (b : Board) (steps : List Move) : Except String Board :=
  steps.foldlM (fun b m => do
    let c ← runCell "setup" s (evidenceFor b 0 m) b m
    match c.result with
    | .ok b' => pure b'
    | .error why => throw s!"setup step refused: {why.name}") b

def gridBoards (s : Switches) : Except String (List (String × Board)) := do
  let own := tipOut s root rootKey rootUrl dateA
  let b1 ← runAll s Board.empty [.board (.mint [own])]
  let b2 ← runAll s Board.empty [.board (.mint [own, tipOut s root benefactorKey rootWitnessUrl dateA])]
  pure [("an empty board", Board.empty), ("one entry", b1), ("two entries of one token name", b2)]

def gridSwitches : List Switches := [⟨2000000⟩, ⟨4000000⟩]

def modeName (m : Nat) : String :=
  match m with
  | 0 => "every signature present"
  | 1 => "no signature"
  | _ => "another key only"

def relevant (b : Board) : Move → Bool
  | .board (.update r _) => !b.entries.isEmpty || r = 9
  | .board (.burn r _) => !b.entries.isEmpty || r = 9
  | _ => true

def deployDeposits : List Nat := [0, 1, 2, 3, 1000000, 1000001, 2000000, 2000001, 4000000]

def gridCells : Except String (List Cell) := do
  let mut cells : List Cell := []
  for s in gridSwitches do
    let boards ← gridBoards s
    for (bname, b) in boards do
      for (mname, m) in (movesFor s).filter (fun (_, m) => relevant b m) do
        for mode in [0, 1, 2] do
          let label := s!"deposit {s.deposit}; {bname}; {mname}; {modeName mode}"
          let c ← runCell label s (evidenceFor b mode m) b m
          cells := cells ++ [c]
  for d in deployDeposits do
    let c ← runCell s!"a board deployed with the deposit {d}" ⟨d⟩ {} Board.empty (.deploy d)
    cells := cells ++ [c]
  pure cells

/-! ### The stories -/

def storyCells (s : Switches) (start : Tables)
    (steps : List (String × Tables × Move)) (board : Board) :
    Except String (List Cell × Board) := do
  let mut b := board
  let mut cells : List Cell := []
  for (note, extra, m) in steps do
    let c ← runCell note s (start.append extra) b m
    cells := cells ++ [c]
    b := c.after
  pure (cells, b)

def parseSteps (xs : List Json) : Except String (List (String × Tables × Move)) :=
  xs.mapM fun x => do
    let note := (x.getObjValAs? String "note").toOption.getD ""
    let extra ← match x.getObjVal? "evidence" with
      | .ok e => parseTables e
      | .error _ => pure {}
    pure (note, extra, ← parseMove (← x.getObjVal? "move"))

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
    ("version", toJson (3 : Nat)),
    ("switches", toJson ix.switches), ("evidences", toJson ix.evidences),
    ("boards", toJson ix.boards),
    ("grid", toJson gridJson), ("stories", toJson storiesJson)]).compress
