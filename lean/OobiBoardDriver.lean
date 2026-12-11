import CardanoKeri.OobiBoardSupport
import Lean
import Std.Data.HashMap

/-! The OOBI board corpus driver. It executes the model's `worldFn`, `parseDt` and
`instantOf` on a roster of date texts, a grid of worlds, moves and evidence under each value of
the switches, and every step of every story file, and prints the results as JSON. Expected
outcomes written in a story file are never read here: every cell is computed. The tables of
parameters, evidence and worlds are shared by the cells that name them. The prefix function of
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
    ("date", jStr d.date), ("key", match d.key with | none => Json.null | some k => jStr k)]

def outJson (o : Out) : Json :=
  Json.mkObj [("kind", kindJson o.kind), ("name", jStr o.name), ("datum", datumJson o.datum),
    ("paid", jNat o.paid), ("atBoard", toJson o.atBoard)]

def entryJson (e : Entry) : Json :=
  Json.mkObj [("ref", jNat e.ref), ("kind", kindJson e.kind), ("name", jStr e.name),
    ("datum", datumJson e.datum), ("deposit", jNat e.deposit)]

def boardJson (b : Board) : Json :=
  Json.mkObj [("entries", toJson (b.entries.map entryJson)), ("next", jNat b.next)]

def fractionJson (f : Duplicity.Fraction) : Json := toJson [f.numerator, f.denominator]

def weightJson : Duplicity.Weight → Json
  | .key w => Json.mkObj [("key", fractionJson w)]
  | .group w ms => Json.mkObj [("group", fractionJson w), ("members", toJson (ms.map fractionJson))]

def thresholdJson : Duplicity.Threshold → Json
  | .count n => Json.mkObj [("kind", "count"), ("required", jNat n)]
  | .weighted cs => Json.mkObj [("kind", "weighted"),
      ("clauses", toJson (cs.map fun c => toJson (c.map weightJson)))]

def checkpointJson (c : Checkpoint) : Json :=
  Json.mkObj [("keys", toJson c.keys), ("threshold", thresholdJson c.threshold),
    ("live", toJson c.live)]

def viewJson (v : View) : Json :=
  toJson (v.map fun e => Json.mkObj [("aid", jStr e.1), ("checkpoint", checkpointJson e.2)])

def worldJson (w : World) : Json :=
  Json.mkObj [("board", boardJson w.board), ("view", viewJson w.view)]

def burnJson (b : Burn) : Json :=
  Json.mkObj [("tokenBurned", toJson b.tokenBurned), ("donation", jNat b.donation),
    ("toWriter", jNat b.toWriter), ("destination", jStr b.destination)]

def withdrawalJson (w : Withdrawal) : Json :=
  Json.mkObj [("ref", jNat w.ref), ("date", jStr w.date), ("destination", jStr w.destination)]

def moveJson : Move → Json
  | .board (.mint outs) => Json.mkObj [("kind", "mint"), ("outs", toJson (outs.map outJson))]
  | .board (.update r o) => Json.mkObj [("kind", "update"), ("ref", jNat r), ("out", outJson o)]
  | .board (.burn r bu) => Json.mkObj [("kind", "burn"), ("ref", jNat r), ("burn", burnJson bu)]
  | .env (.book a ks t) => Json.mkObj [("kind", "book"), ("aid", jStr a), ("keys", toJson ks),
      ("threshold", thresholdJson t)]
  | .env (.rotate a ks t) => Json.mkObj [("kind", "rotate"), ("aid", jStr a), ("keys", toJson ks),
      ("threshold", thresholdJson t)]
  | .env (.retire a) => Json.mkObj [("kind", "retire"), ("aid", jStr a)]

structure Switches where
  rule : WriterRule
  deposit : Nat
  witnessRecords : Bool
  prefixLength : Nat
  deriving DecidableEq

def Switches.params (s : Switches) (even : s.deposit % 2 = 0) : Params :=
  ⟨s.rule, s.deposit, even, s.witnessRecords, fun a => (a.take s.prefixLength).toString⟩

def ruleName : WriterRule → String
  | .introduction => "introduction"
  | .namedKey => "namedKey"

def switchesJson (s : Switches) : Json :=
  Json.mkObj [("rule", ruleName s.rule), ("deposit", jNat s.deposit),
    ("witnessRecords", toJson s.witnessRecords), ("prefixLength", jNat s.prefixLength)]

structure Tables where
  verified : List (Nat × Datum) := []
  burnVerified : List (Nat × Withdrawal) := []
  signers : List String := []
  witness : List Datum := []
  deriving DecidableEq

def Tables.evidence (t : Tables) : Evidence :=
  Evidence.ofTables t.verified t.burnVerified t.signers t.witness

def Tables.append (a b : Tables) : Tables :=
  ⟨a.verified ++ b.verified, a.burnVerified ++ b.burnVerified, a.signers ++ b.signers,
    a.witness ++ b.witness⟩

def tablesJson (t : Tables) : Json :=
  Json.mkObj [
    ("verifies", toJson (t.verified.map fun p =>
      Json.mkObj [("key", jNat p.1), ("datum", datumJson p.2)])),
    ("burnVerifies", toJson (t.burnVerified.map fun p =>
      Json.mkObj [("key", jNat p.1), ("withdrawal", withdrawalJson p.2)])),
    ("txSigned", toJson t.signers),
    ("witnessSigned", toJson (t.witness.map datumJson))]

def resultJson : Except Refusal World → Json
  | .ok w => Json.mkObj [("ok", worldJson w)]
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
  pure ⟨← getS j "target", ← getS j "oobi", ← getS j "writer", ← getS j "date",
    match j.getObjVal? "key" with
    | .ok (Json.str k) => some k
    | _ => none⟩

def parseOut (j : Json) : Except String Out := do
  pure ⟨← parseKind (← getS j "kind"), ← getS j "name", ← parseDatum (← j.getObjVal? "datum"),
    ← getN j "paid", ← getB j "atBoard"⟩

def parseFraction (j : Json) : Except String Duplicity.Fraction :=
  match j with
  | Json.arr #[a, b] => do
      let n ← a.getNat?
      let d ← b.getNat?
      pure ⟨n, d⟩
  | _ => throw "a fraction is [numerator, denominator]"

def parseWeight (j : Json) : Except String Duplicity.Weight :=
  match j.getObjVal? "key" with
  | .ok f => do pure (.key (← parseFraction f))
  | .error _ => do
      let w ← parseFraction (← j.getObjVal? "group")
      let ms ← (← getL j "members").mapM parseFraction
      pure (.group w ms)

def parseThreshold (j : Json) : Except String Duplicity.Threshold := do
  match ← getS j "kind" with
  | "count" => pure (.count (← getN j "required"))
  | "weighted" =>
      let cs ← (← getL j "clauses").mapM fun c => do
        match c with
        | Json.arr ws => ws.toList.mapM parseWeight
        | _ => throw "a clause is a list of weights"
      pure (.weighted cs)
  | other => throw s!"unknown threshold {other}"

def parseKeys (j : Json) (k : String) : Except String (List Nat) := do
  (← getL j k).mapM fun x => x.getNat?

def parseCheckpoint (j : Json) : Except String Checkpoint := do
  pure ⟨← parseKeys j "keys", ← parseThreshold (← j.getObjVal? "threshold"), ← getB j "live"⟩

def parseView (xs : List Json) : Except String View :=
  xs.mapM fun e => do pure (← getS e "aid", ← parseCheckpoint (← e.getObjVal? "checkpoint"))

def parseBurn (j : Json) : Except String Burn := do
  pure ⟨← getB j "tokenBurned", ← getN j "donation", ← getN j "toWriter", ← getS j "destination"⟩

def parseWithdrawal (j : Json) : Except String Withdrawal := do
  pure ⟨← getN j "ref", ← getS j "date", ← getS j "destination"⟩

def parseMove (j : Json) : Except String Move := do
  match ← getS j "kind" with
  | "mint" => pure (.board (.mint (← (← getL j "outs").mapM parseOut)))
  | "update" => pure (.board (.update (← getN j "ref") (← parseOut (← j.getObjVal? "out"))))
  | "burn" => pure (.board (.burn (← getN j "ref") (← parseBurn (← j.getObjVal? "burn"))))
  | "book" => pure (.env (.book (← getS j "aid") (← parseKeys j "keys")
      (← parseThreshold (← j.getObjVal? "threshold"))))
  | "rotate" => pure (.env (.rotate (← getS j "aid") (← parseKeys j "keys")
      (← parseThreshold (← j.getObjVal? "threshold"))))
  | "retire" => pure (.env (.retire (← getS j "aid")))
  | other => throw s!"unknown move kind {other}"

def parseTables (j : Json) : Except String Tables := do
  let verified ← (optL j "verifies").mapM fun p => do
    pure (← getN p "key", ← parseDatum (← p.getObjVal? "datum"))
  let burnVerified ← (optL j "burnVerifies").mapM fun p => do
    pure (← getN p "key", ← parseWithdrawal (← p.getObjVal? "withdrawal"))
  let signers ← (optL j "txSigned").mapM fun x => x.getStr?
  let witness ← (optL j "witnessSigned").mapM parseDatum
  pure ⟨verified, burnVerified, signers, witness⟩

def parseSwitches (j : Json) : Except String Switches := do
  let rule ← match ← getS j "rule" with
    | "introduction" => pure WriterRule.introduction
    | "namedKey" => pure WriterRule.namedKey
    | other => throw s!"unknown rule {other}"
  pure ⟨rule, ← getN j "deposit", ← getB j "witnessRecords", ← getN j "prefixLength"⟩

/-! ### Cells and the shared tables -/

structure Cell where
  label : String
  switches : Switches
  evidence : Tables
  world : World
  move : Move
  result : Except Refusal World

def runCell (label : String) (s : Switches) (e : Tables) (w : World) (m : Move) : Except String Cell :=
  if h : s.deposit % 2 = 0 then
    pure ⟨label, s, e, w, m, worldFn (s.params h) e.evidence w m⟩
  else throw s!"{label}: the deposit {s.deposit} is odd; the model has no odd deposit"

structure Index where
  switches : Array Json := #[]
  switchKeys : Std.HashMap String Nat := {}
  evidences : Array Json := #[]
  evidenceKeys : Std.HashMap String Nat := {}
  worlds : Array Json := #[]
  worldKeys : Std.HashMap String Nat := {}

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

def Index.world (ix : Index) (w : World) : Index × Nat :=
  let (a, k, i) := intern ix.worlds ix.worldKeys (worldJson w)
  ({ ix with worlds := a, worldKeys := k }, i)

def Index.cell (ix : Index) (c : Cell) (withLabel : Bool) : Index × Json :=
  let (ix, p) := ix.switch c.switches
  let (ix, e) := ix.evidence c.evidence
  let (ix, w) := ix.world c.world
  let (ix, r) := match c.result with
    | .ok w' => let (ix, i) := ix.world w'; (ix, Json.mkObj [("ok", jNat i)])
    | .error why => (ix, Json.mkObj [("error", jStr why.name)])
  let fields := [("p", jNat p), ("e", jNat e), ("w", jNat w), ("m", moveJson c.move), ("r", r)]
  (ix, Json.mkObj (if withLabel then ("label", jStr c.label) :: fields else fields))

def Cell.after (c : Cell) : World :=
  match c.result with
  | .ok w' => w'
  | .error _ => c.world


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

def rootOobi : String := "http://65.21.253.212:5623/oobi/" ++ root ++ "/controller"
def rootWitnessOobi : String := "http://102.37.159.99:5623/oobi/" ++ root ++ "/witness"
def delegatorOobi : String := "http://102.37.159.99:5623/oobi/" ++ delegator ++ "/witness"
def cfAgentOobi : String := "https://keria.dev.idw-sandboxes.cf-deployments.org/oobi/" ++ cfIssuer
def witnessOobi : String := "http://witnesses:5642/oobi/" ++ witnessAid ++ "/controller"

def dateA : String := "2026-12-11T10:00:00.000000+00:00"
def dateLater : String := "2026-12-11T10:00:01.000000+00:00"
def dateSameInstant : String := "2026-12-11T11:00:00.000000+01:00"
def dateOlder : String := "2026-12-10T10:00:00.000000+00:00"

def gridView : View :=
  [(root, ⟨[1], .count 1, true⟩),
   (cfIssuer, ⟨[2, 3], .weighted [[.key ⟨1, 1⟩, .key ⟨1, 2⟩]], true⟩),
   (cfWallet, ⟨[4, 5, 6], .count 2, true⟩),
   (delegator, ⟨[7], .count 1, false⟩)]

def cardanoKey (writer : Aid) : String := "cardano-key-" ++ (writer.take 6).toString

def datumOf (s : Switches) (target writer oobi date : String) : Datum :=
  ⟨target, oobi, writer, date, if s.rule = .namedKey then some (cardanoKey writer) else none⟩

def outOf (s : Switches) (kind : Kind) (target writer oobi date suffix : String) : Out :=
  ⟨kind, (target.take s.prefixLength).toString ++ suffix, datumOf s target writer oobi date,
    s.deposit, true⟩

def addressOut (s : Switches) (target writer oobi date suffix : String) : Out :=
  outOf s .address target writer oobi date suffix

def keysOf (v : View) (a : Aid) : List Nat := ((v.get a).map (·.keys)).getD []

def signedBy (v : View) (writer : Aid) (d : Datum) (all : Bool) : Tables :=
  let ks := keysOf v writer
  let ks := if all then ks else ks.take 1
  { verified := ks.map fun k => (k, d) }

def burnTables (v : View) (e : Entry) (destination : String) (all : Bool) : Tables :=
  let ks := keysOf v e.datum.writer
  let ks := if all then ks else ks.take 1
  { burnVerified := ks.map fun k => (k, e.withdrawal destination),
    signers := if all then e.datum.key.toList else [] }

def outTables (v : View) (o : Out) (all : Bool) : Tables :=
  let t := signedBy v o.datum.writer o.datum all
  { t with signers := if all then o.datum.key.toList else [],
           witness := if all && o.kind = .witnessRecord then [o.datum] else [] }

def evidenceFor (w : World) (mode : Nat) (m : Move) : Tables :=
  if mode = 1 then {} else
  let all := mode = 0
  match m with
  | .board (.mint outs) => outs.foldl (fun t o => t.append (outTables w.view o all)) {}
  | .board (.update _ o) => outTables w.view o all
  | .board (.burn r bu) =>
      match w.board.get r with
      | some e => burnTables w.view e bu.destination all
      | none => {}
  | .env _ => {}

def burnOf (s : Switches) (good : Bool := true) : Burn :=
  ⟨good, s.deposit / 2, s.deposit / 2, "addr_test1qz-writer-destination"⟩

def mintMoves (s : Switches) : List (String × Move) :=
  let own := addressOut s root root rootOobi dateA "-01"
  [("a controller mints its own entry", .board (.mint [own])),
   ("a booked benefactor mints an entry for a target it does not control",
    .board (.mint [addressOut s root cfWallet rootWitnessOobi dateA "-02"])),
   ("three entries for three targets in one step", .board (.mint [own,
      addressOut s cfIssuer cfIssuer cfAgentOobi dateA "-01",
      addressOut s cfWallet cfWallet cfAgentOobi dateA "-01"])),
   ("a batch of which one output has the wrong token prefix", .board (.mint [own,
      { addressOut s cfIssuer cfIssuer cfAgentOobi dateA "-01" with name := "ZZZZZZ-01" }])),
   ("a token name without the target prefix",
    .board (.mint [{ own with name := "ZZZZZZ-01" }])),
   ("a date outside the accepted grammar",
    .board (.mint [addressOut s root root rootOobi "2026-12-11 10:00:00" "-01"])),
   ("an output without the deposit", .board (.mint [{ own with paid := 0 }])),
   ("an output paying more than the deposit", .board (.mint [{ own with paid := s.deposit + 2 }])),
   ("an output away from the board address", .board (.mint [{ own with atBoard := false }])),
   ("a mint of nothing", .board (.mint [])),
   ("a writer that has no checkpoint",
    .board (.mint [addressOut s root witnessAid rootOobi dateA "-03"])),
   ("a writer that is not live",
    .board (.mint [addressOut s delegator delegator delegatorOobi dateA "-01"])),
   ("a witness posts its own address record",
    .board (.mint [outOf s .witnessRecord witnessAid witnessAid witnessOobi dateA "-01"])),
   ("a witness record about another identifier",
    .board (.mint [outOf s .witnessRecord root witnessAid witnessOobi dateA "-04"])),
   ("a datum that names no Cardano key",
    .board (.mint [{ own with datum := { own.datum with key := none } }])),
   ("the same pair and token name minted again", .board (.mint [own]))]

def updateMoves (s : Switches) (r : Nat) : List (String × Move) :=
  let base := addressOut s root root rootOobi dateA "-01"
  let withDate (d : String) (oobi : String := rootOobi) : Out :=
    { base with datum := datumOf s root root oobi d }
  let tag := s!" (entry {r})"
  [("the writer updates with a later date and a new OOBI" ++ tag,
    .board (.update r (withDate dateLater rootWitnessOobi))),
   ("an update with an older date" ++ tag, .board (.update r (withDate dateOlder))),
   ("an update with the same instant at another offset" ++ tag,
    .board (.update r (withDate dateSameInstant))),
   ("an update with the same text" ++ tag, .board (.update r (withDate dateA))),
   ("an update with a malformed date" ++ tag, .board (.update r (withDate "yesterday"))),
   ("an update that changes the target" ++ tag,
    .board (.update r { base with datum := datumOf s delegator root rootOobi dateLater })),
   ("an update that changes the writer" ++ tag,
    .board (.update r { base with datum := datumOf s root cfWallet rootOobi dateLater })),
   ("an update that changes the token name" ++ tag,
    .board (.update r { withDate dateLater with name := "EINmHd-99" })),
   ("an update that changes the deposit" ++ tag,
    .board (.update r { withDate dateLater with paid := s.deposit + 2 })),
   ("an update that changes the kind" ++ tag,
    .board (.update r { withDate dateLater with kind := .witnessRecord })),
   ("an update away from the board address" ++ tag,
    .board (.update r { withDate dateLater with atBoard := false }))]

def burnMoves (s : Switches) (r : Nat) : List (String × Move) :=
  let tag := s!" (entry {r})"
  [("the writer burns its entry" ++ tag, .board (.burn r (burnOf s))),
   ("a burn that keeps the board token" ++ tag, .board (.burn r (burnOf s false))),
   ("a burn without the treasury donation" ++ tag,
    .board (.burn r { burnOf s with donation := 0 })),
   ("a burn paying the writer more than half" ++ tag,
    .board (.burn r { burnOf s with toWriter := s.deposit })),
   ("a burn paying the writer less than half" ++ tag,
    .board (.burn r { burnOf s with toWriter := 0 }))]

def envMoves : List (String × Move) :=
  [("a writer is booked", .env (.book witnessAid [8] (.count 1))),
   ("a writer is booked with a repeated key", .env (.book witnessAid [8, 8] (.count 2))),
   ("a writer is booked without a key", .env (.book witnessAid [] (.count 1))),
   ("a writer is booked with a count above its keys", .env (.book witnessAid [8] (.count 2))),
   ("the root writer rotates its keys", .env (.rotate root [11] (.count 1))),
   ("the root writer rotates to a repeated key", .env (.rotate root [11, 11] (.count 1))),
   ("the root writer is no longer live", .env (.retire root))]

def movesFor (s : Switches) : List (String × Move) :=
  mintMoves s ++ updateMoves s 0 ++ updateMoves s 1 ++ [("an update of an entry that is not there",
    .board (.update 9 (addressOut s root root rootOobi dateLater "-01")))] ++
  burnMoves s 0 ++ [("a burn of an entry that is not there", .board (.burn 9 (burnOf s)))] ++ envMoves

def runAll (s : Switches) (w : World) (steps : List Move) : Except String World :=
  steps.foldlM (fun w m => do
    let c ← runCell "setup" s (evidenceFor w 0 m) w m
    match c.result with
    | .ok w' => pure w'
    | .error why => throw s!"setup step refused: {why.name}") w

def gridWorlds (s : Switches) : Except String (List (String × World)) := do
  let w0 : World := ⟨Board.empty, gridView⟩
  let own := addressOut s root root rootOobi dateA "-01"
  let w1 ← runAll s w0 [.board (.mint [own])]
  let w2 ← runAll s w0 [.board (.mint [own, own])]
  let base := [("an empty board", w0), ("one entry", w1), ("two entries of one pair", w2)]
  if s.witnessRecords then
    let w3 ← runAll s w0 [.board (.mint [outOf s .witnessRecord witnessAid witnessAid witnessOobi dateA "-01"])]
    pure (base ++ [("a witness record", w3)])
  else pure base

def gridSwitches : List Switches :=
  [⟨.introduction, 2000000, false, 6⟩, ⟨.introduction, 2000000, true, 6⟩,
   ⟨.namedKey, 2000000, false, 6⟩, ⟨.namedKey, 2000000, true, 6⟩, ⟨.introduction, 4000000, true, 6⟩]

def modeName (m : Nat) : String :=
  match m with
  | 0 => "every signature present"
  | 1 => "no signature"
  | _ => "the first key only"

def relevant (w : World) : Move → Bool
  | .board (.update r _) => !w.board.entries.isEmpty || r = 9
  | .board (.burn r _) => !w.board.entries.isEmpty || r = 9
  | _ => true

def gridCells : Except String (List Cell) := do
  let mut cells : List Cell := []
  for s in gridSwitches do
    let worlds ← gridWorlds s
    for (wname, w) in worlds do
      for (mname, m) in (movesFor s).filter (fun (_, m) => relevant w m) do
        for mode in [0, 1, 2] do
          let label := s!"{ruleName s.rule}, witness records {if s.witnessRecords then "on" else "off"}, deposit {s.deposit}; {wname}; {mname}; {modeName mode}"
          let c ← runCell label s (evidenceFor w mode m) w m
          cells := cells ++ [c]
  pure cells

/-! ### The stories -/

structure StoryOut where
  json : Json

def storyCells (s : Switches) (start : Tables)
    (steps : List (String × Tables × Move)) (world : World) : Except String (List Cell × World × Tables) := do
  let mut w := world
  let mut acc := start
  let mut cells : List Cell := []
  for (note, extra, m) in steps do
    acc := acc.append extra
    let c ← runCell note s acc w m
    cells := cells ++ [c]
    w := c.after
  pure (cells, w, acc)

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
  let view ← parseView (← getL raw "view")
  let start ← match raw.getObjVal? "evidence" with
    | .ok e => parseTables e
    | .error _ => pure {}
  let steps ← parseSteps (← getL raw "steps")
  let w0 : World := ⟨Board.empty, view⟩
  let (cells, final, _) ← storyCells s start steps w0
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
    let (_, mid, accAt) ← storyCells s start (steps.take at_) w0
    let extra ← match f.getObjVal? "evidence" with
      | .ok e => parseTables e
      | .error _ => pure {}
    let fsteps ← parseSteps (← getL f "steps")
    let (fcells, ffinal, _) ← storyCells s (accAt.append extra) fsteps mid
    let mut fj : List Json := []
    for c in fcells do
      let (ix', j) := ix.cell c false
      ix := ix'
      fj := fj ++ [j]
    let (ix', fi) := ix.world ffinal
    ix := ix'
    forks := forks ++ [Json.mkObj [("id", ← f.getObjVal? "id"), ("at", jNat at_), ("cells", toJson fj), ("final", jNat fi)]]
  let (ixF, fin) := ix.world final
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
    ("version", toJson (1 : Nat)),
    ("dates", toJson (dateTexts.map dateRow)),
    ("switches", toJson ix.switches), ("evidences", toJson ix.evidences),
    ("worlds", toJson ix.worlds),
    ("grid", toJson gridJson), ("stories", toJson storiesJson)]).compress
