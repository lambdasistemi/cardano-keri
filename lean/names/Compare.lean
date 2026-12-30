import Lean

/-! Whether a new build of the model is the old one under other names (issue 975).

The two compiled environments are loaded in one process, each from its own build, and every
declaration of the modules under `CardanoKeri` is compared: its kind (abbreviation, unsafe, partial
and registration as an instance included); its type, texts and all; the value of a definition; the
constructors of an inductive type in their order, and the fields of a structure in theirs. The proof
of a theorem is not compared: the build checks it. No text of the source is read.

The map of names is first made finite: the lines of the file, and what the compiler derived from
them. It is applied to the old build in one pass, to the project's own declarations only, so two
entries cannot run into each other. Two expressions are equal up to the names of bound variables.
A value of a definition that differs only in the texts it holds, as a derived instance does after a
renaming, is its own class, and each such occurrence must be listed in the allowance.

One number may differ too. The printing function the compiler derives for a structure indents the
value of each field by the length of the field's name plus four, so a renamed field moves that
number. Such an indent is its own class, listed in the allowance occurrence by occurrence, and only
there: every other number that differs makes the value differ, and no line of the allowance can
permit it. A derived printer is recognised by its place in the source, inside the declaration of its
structure; a command that writes a printer by hand and gives it that place is not told apart.

Both builds must load the same modules beside the project's own. The run lists what moved under the
map, for a reader; that list is no check.

Run by `run.sh`. -/

open Lean

namespace Names

/-- One build: the environment, the declarations of the project in it, and how each of them is
registered as an instance. -/
structure Side where
  env : Environment
  decls : Std.HashMap Name ConstantInfo
  instances : Std.HashMap Name (Array String)

def owned (module : Name) : Bool := (`CardanoKeri).isPrefixOf module

def load (searchPath : String) (modulesFile : System.FilePath) : IO Side := do
  let modules := (← IO.FS.lines modulesFile).filter (!·.isEmpty) |>.map String.toName
  -- Set directly: `initSearchPath` also appends the process's own `LEAN_PATH`, and a module that
  -- one build lacks would then be read from another.
  searchPathRef.set (System.SearchPath.parse searchPath ++ [← getLibDir (← findSysroot)])
  let env ← importModules (modules.map fun m => { module := m }) {} (leakEnv := true)
  let mut decls : Std.HashMap Name ConstantInfo := {}
  for (name, info) in env.constants.toList do
    if let some index := env.getModuleIdxFor? name then
      if owned env.header.moduleNames[index.toNat]! then
        decls := decls.insert name info
  let mut instances : Std.HashMap Name (Array String) := {}
  for index in [0:env.header.moduleNames.size] do
    for entry in Meta.instanceExtension.ext.getModuleEntries env index do
      let (scope, registered) := match entry with
        | .global e => ("", e)
        | .scoped ns e => (s!" scoped to {ns}", e)
      if let some name := registered.globalName? then
        if decls.contains name then
          instances := instances.insert name <| (instances.getD name #[]).push
            s!"registered as an instance{scope} at priority {registered.priority}"
  return { env, decls, instances }

def sorted (decls : Std.HashMap Name ConstantInfo) : Array (Name × ConstantInfo) :=
  decls.toArray.qsort fun x y => x.1.toString < y.1.toString

def userName (n : Name) : Name := privateToUserName n

def userNames (s : Side) : Std.HashSet Name :=
  s.decls.fold (fun set n _ => set.insert (userName n)) {}

/-- The name a name moves to: the entry for it, or for the longest prefix of it that has one. -/
partial def moved (entries : Std.HashMap Name Name) (name : Name) : Option Name :=
  match entries[name]? with
  | some new => some new
  | none =>
    match name with
    | .str p s => (moved entries p).map (.str · s)
    | .num p k => (moved entries p).map (.num · k)
    | .anonymous => none

/-- Where in which module the source declares a name, if it does. -/
def place (env : Environment) (name : Name) : Option (Option ModuleIdx × Position × Position) :=
  (declRangeExt.find? (level := .exported) env name <|>
      declRangeExt.find? (level := .server) env name).map fun r =>
    (env.getModuleIdxFor? name, r.range.pos, r.range.endPos)

partial def prefixes : Name → List Name
  | .str p _ => p :: prefixes p
  | .num p _ => p :: prefixes p
  | .anonymous => []

/-- Whether somebody wrote this declaration, as opposed to the compiler deriving it from another: it
has a place in the source that no declaration it is named under has. A constructor and a field of a
structure are parts of their type's declaration. -/
def written (s : Side) (name : Name) : Bool :=
  match place s.env name with
  | none => false
  | some here =>
    !(s.env.find? name matches some (.ctorInfo _)) && !s.env.isProjectionFn name &&
      !(prefixes name).any fun parent => place s.env parent == some here

/-- The map made finite: every declaration of the old build that moves, by its full name, with its
full new name. Refused: a declaration written by hand under a renamed name without a line of its
own, a new name that another old declaration had, two old declarations on one new name. -/
def finite (old : Side) (entries : Std.HashMap Name Name) : Std.HashMap Name Name × Array String :=
  Id.run do
    let oldNames := userNames old
    let mut map : Std.HashMap Name Name := {}
    let mut taken : Std.HashSet Name := {}
    let mut refused := #[]
    for (name, _) in sorted old.decls do
      let user := userName name
      let some new := moved entries user | continue
      if !entries.contains user && written old name then
        refused := refused.push
          s!"refused written by hand under a renamed name, it needs a line of its own: {user}"
      if new != user && oldNames.contains new then
        refused := refused.push s!"refused new name is that of another old declaration: {new}"
      let full := match privatePrefix? name with
        | some pre => pre ++ new
        | none => new
      if taken.contains full then
        refused := refused.push s!"refused two old names on one new name: {full}"
      taken := taken.insert full
      map := map.insert name full
    return (map, refused)

/-- The expression with the project's own declarations under their new names. -/
partial def renameExpr (map : Std.HashMap Name Name) (e : Expr) : Expr :=
  e.replace fun
    | .const n levels => some (.const (map.getD n n) levels)
    | .proj s i body => some (.proj (map.getD s s) i (renameExpr map body))
    | _ => none

/-- Every bound variable gets one name; how it is bound (explicit, implicit, instance) stays. -/
partial def unname (e : Expr) : StateM (Std.HashMap ExprStructEq Expr) Expr := do
  if let some done := (← get)[(⟨e⟩ : ExprStructEq)]? then return done
  let result ← match e with
    | .lam _ t b info => pure (.lam `x (← unname t) (← unname b) info)
    | .forallE _ t b info => pure (.forallE `x (← unname t) (← unname b) info)
    | .letE _ t v b nondep => pure (.letE `x (← unname t) (← unname v) (← unname b) nondep)
    | .app f a => pure (.app (← unname f) (← unname a))
    | .mdata d b => pure (.mdata d (← unname b))
    | .proj s i b => pure (.proj s i (← unname b))
    | other => pure other
  modify (·.insert ⟨e⟩ result)
  return result

/-- The expression as it is compared: universe parameters by position, bound variables unnamed. -/
def canonical (params : List Name) (e : Expr) : Expr :=
  let positional := (List.range params.length).map fun i => Level.param (Name.mkNum `u i)
  (unname (e.instantiateLevelParams params positional)).run' {}

def blank (e : Expr) : Expr :=
  e.replace fun
    | .lit (.strVal _) => some (.lit (.strVal ""))
    | _ => none

def parts : Expr → List Expr
  | .lam _ t b _ => [t, b]
  | .forallE _ t b _ => [t, b]
  | .letE _ t v b _ => [t, v, b]
  | .app f a => [f, a]
  | .mdata _ b => [b]
  | .proj _ _ b => [b]
  | _ => []

/-- A difference of texts: its number among the texts of the expression, from 0, and the two. -/
abbrev Difference := Nat × String × String

structure Seen where
  counts : Std.HashMap ExprStructEq Nat := {}
  differences : Std.HashMap (ExprStructEq × ExprStructEq) (Array Difference) := {}

/-- The number of texts in an expression read as a tree. -/
partial def count (e : Expr) : StateM Seen Nat := do
  if let some n := (← get).counts[(⟨e⟩ : ExprStructEq)]? then return n
  let mut n := if e matches .lit (.strVal _) then 1 else 0
  for part in parts e do n := n + (← count part)
  modify fun seen => { seen with counts := seen.counts.insert ⟨e⟩ n }
  return n

/-- Every occurrence at which two expressions of one shape differ in a text. -/
partial def differences (a b : Expr) : StateM Seen (Array Difference) := do
  if a.equal b then return #[]
  if let some found := (← get).differences[((⟨a⟩, ⟨b⟩) : ExprStructEq × ExprStructEq)]? then
    return found
  let mut found := #[]
  match a, b with
  | .lit (.strVal s), .lit (.strVal t) => found := #[(0, s, t)]
  | _, _ =>
    let mut before := 0
    for (x, y) in (parts a).zip (parts b) do
      found := found ++ (← differences x y).map fun (at_, s, t) => (before + at_, s, t)
      before := before + (← count x)
  modify fun seen => { seen with differences := seen.differences.insert (⟨a⟩, ⟨b⟩) found }
  return found

/-- One indent of a printing function, `Std.Format.nest k body` with `k` written as a numeral: the
number, and what it wraps. -/
def nest? (e : Expr) : Option (Nat × Expr) := do
  guard (e.isAppOfArity ``Std.Format.nest 2)
  let indent := e.appFn!.appArg!
  guard (indent.isAppOfArity ``OfNat.ofNat 3 && indent.appFn!.appFn!.appArg!.isConstOf ``Int)
  let .lit (.natVal k) := indent.appFn!.appArg! | none
  let inst := indent.appArg!
  guard (inst.isAppOfArity ``instOfNat 1 && inst.appArg! == .lit (.natVal k))
  return (k, e.appArg!)

def withIndent (e : Expr) (k : Nat) (body : Expr) : Expr :=
  let indent := e.appFn!.appArg!
  let inst := indent.appArg!
  let lit : Expr := .lit (.natVal k)
  let indent := mkApp2 indent.appFn!.appFn! lit (.app inst.appFn! lit)
  mkApp2 e.appFn!.appFn! indent body

/-- The structure whose derived printing function this is taken to be: `x.repr` of an instance
`x : Repr S` that is `⟨x.repr⟩` and whose place in the source lies inside the declaration of `S`. The
place is how a derived printer is recognised: a `deriving` clause gives its instance such a place,
and an instance written after the structure has none. A command that writes a printer by hand and
gives it the structure's own place is not told apart. -/
def derivedPrinter (s : Side) (name : Name) (info : ConstantInfo) : Option Name := do
  let .str inst "repr" := name | none
  let .forallE _ (.const structName _) (.forallE _ (.const ``Nat _) (.const ``Std.Format _) _) _ :=
    info.type | none
  guard (isStructure s.env structName && s.decls.contains structName)
  let .defnInfo i ← s.decls[inst]? | none
  guard (i.type.isAppOfArity ``Repr 1 && i.type.appArg!.isConstOf structName)
  guard (i.value.isAppOfArity ``Repr.mk 2 && i.value.appArg!.isConstOf name)
  let (module, start, stop) ← place s.env inst
  let (within, first, last) ← place s.env structName
  guard (module == within)
  guard (!start.lt first && !last.lt stop)
  return structName

/-- The field of the structure whose value an indent wraps: `repr (S.field x)`. -/
def wrapped (env : Environment) (structName : Name) (body : Expr) : Option Name := do
  guard (body.isAppOfArity ``repr 3)
  let value := body.appArg!
  let .const projection _ := value.getAppFn | none
  let .str owner field := projection | none
  guard (owner == structName && (getStructureFields env structName).contains (.mkSimple field))
  return projection

/-- The old expression with every indent replaced that moved with the name of the field it wraps,
and those indents, numbered among the indents of the value. `olds` gives the old name of each
declaration that moved. Both numbers are the length of the field's name plus four, or the indent is
left as it is and the values differ. -/
partial def indents (env : Environment) (structName : Name) (olds : Std.HashMap Name Name)
    (a b : Expr) : StateM (Nat × Array Difference) Expr := do
  let go := indents env structName olds
  match nest? a, nest? b with
  | some (j, body), some (k, body') =>
    let number := (← get).1
    modify fun (seen, found) => (seen + 1, found)
    let inner ← go body body'
    let moved := do
      let field ← wrapped env structName body'
      guard (wrapped env structName inner == some field)
      let .str _ new := field | none
      let .str _ old ← olds[field]? | none
      guard (old != new && j == old.length + 4 && k == new.length + 4)
    if j != k && moved.isSome then
      modify fun (seen, found) => (seen, found.push (number, toString j, toString k))
      return withIndent a k inner
    return withIndent a j inner
  | _, _ =>
    match a, b with
    | .app f x, .app f' x' => return .app (← go f f') (← go x x')
    | .lam n t x i, .lam _ t' x' _ => return .lam n (← go t t') (← go x x') i
    | .forallE n t x i, .forallE _ t' x' _ => return .forallE n (← go t t') (← go x x') i
    | .letE n t v x d, .letE _ t' v' x' _ => return .letE n (← go t t') (← go v v') (← go x x') d
    | .mdata d x, .mdata _ x' => return .mdata d (← go x x')
    | .proj t i x, .proj _ _ x' => return .proj t i (← go x x')
    | _, _ => return a

def kind : ConstantInfo → String
  | .defnInfo d =>
    let safety := match d.safety with
      | .safe => ""
      | .unsafe => "unsafe "
      | .partial => "partial "
    safety ++ if d.hints matches .abbrev then "abbreviation" else "definition"
  | .thmInfo _ => "theorem"
  | .opaqueInfo d => if d.isUnsafe then "unsafe opaque" else "opaque"
  | .axiomInfo d => if d.isUnsafe then "unsafe axiom" else "axiom"
  | .inductInfo d => if d.isUnsafe then "unsafe inductive" else "inductive"
  | .ctorInfo d => if d.isUnsafe then "unsafe constructor" else "constructor"
  | .recInfo d => if d.isUnsafe then "unsafe recursor" else "recursor"
  | .quotInfo _ => "quotient"

/-- The kind of a declaration and how it is registered as an instance. -/
def described (s : Side) (name : Name) (info : ConstantInfo) : String :=
  ", ".intercalate (kind info :: ((s.instances.getD name #[]).qsort (· < ·)).toList)

/-- The constructors of an inductive type, in order, and after them the fields of a structure, in
order, each as the full name of its projection. -/
def members (env : Environment) (name : Name) : ConstantInfo → List Name
  | .inductInfo i =>
    i.ctors ++ if isStructure env name then (getStructureFields env name).toList.map (name ++ ·) else []
  | _ => []

structure Totals where
  missing : Nat := 0
  new : Nat := 0
  kind : Nat := 0
  type : Nat := 0
  value : Nat := 0
  constructors : Nat := 0
  textOnly : Nat := 0
  indentOnly : Nat := 0
  allowed : Nat := 0
  reused : Nat := 0

def Totals.bad (t : Totals) : Nat :=
  t.missing + t.new + t.kind + t.type + t.value + t.constructors + t.textOnly + t.indentOnly + t.reused

/-- One line of the map, `old → new`. -/
def readMap (file : System.FilePath) : IO (Array (Name × Name) × Array String) := do
  let mut entries := #[]
  let mut bad := #[]
  for line in (← IO.FS.lines file) do
    let line := line.trimAscii.toString
    if line.isEmpty || line.startsWith "#" then continue
    match (line.splitOn "→").map (·.trimAscii.toString) with
    | [old, new] =>
      if old.isEmpty || new.isEmpty then bad := bad.push s!"refused unreadable line of the map: {line}"
      else entries := entries.push (old.toName, new.toName)
    | _ => bad := bad.push s!"refused unreadable line of the map: {line}"
  return (entries, bad)

/-- One line of the allowance, one occurrence: the old declaration, the number of the occurrence
among the texts of its value, the old text and the new one, by tabs. -/
def readAllowance (file : System.FilePath) :
    IO (Array (String × String × String × String) × Array String) := do
  let mut entries := #[]
  let mut bad := #[]
  for line in (← IO.FS.lines file) do
    if line.isEmpty || line.startsWith "#" then continue
    match line.splitOn "\t" with
    | [decl, number, old, new] => entries := entries.push (decl, number, old, new)
    | _ => bad := bad.push s!"refused unreadable line of the allowance: {line}"
  return (entries, bad)

/-- What the lines of the map may not say. -/
def refusals (old new : Side) (entries : Array (Name × Name)) : Array String := Id.run do
  let oldNames := userNames old
  let newNames := userNames new
  let mut out := #[]
  let mut froms : Std.HashSet Name := {}
  for (a, b) in entries do
    unless oldNames.contains a do out := out.push s!"refused old name not in the old build: {a}"
    unless newNames.contains b do out := out.push s!"refused new name not in the new build: {b}"
    if froms.contains a then out := out.push s!"refused old name mapped twice: {a}"
    froms := froms.insert a
  return out

/-- The modules of one build beside the project's own that the other build does not load. A
renaming changes no import of a foreign module, and their declarations are not compared. -/
def otherImports (side : String) (one other : Side) : Array String :=
  let loaded : Std.HashSet Name :=
    other.env.header.moduleNames.foldl (fun set module => set.insert module) {}
  let alone := one.env.header.moduleNames.filter fun module => !owned module && !loaded.contains module
  (alone.qsort fun x y => x.toString < y.toString).map fun module =>
    s!"refused the two builds load different modules, only the {side} one: {module}"

/-- Every declaration that moves, old and new full name, as given by a line of the map or derived
from one. -/
def moves (map entries : Std.HashMap Name Name) : Array String :=
  (map.toArray.qsort fun x y => x.1.toString < y.1.toString).map fun (old, new) =>
    let source := if entries.contains (userName old) then "given" else "derived"
    s!"moved {old} → {new} ({source})"

def shown (a b : Name) : String := if a == b then s!"{a}" else s!"{a} → {b}"

def compare (old new : Side) (map : Std.HashMap Name Name)
    (allowance : Array (String × String × String × String)) : IO (Totals × Nat) := do
  let mut totals : Totals := {}
  let mut used : Std.HashSet Nat := {}
  let mut reached : Std.HashSet Name := {}
  let mut compared := 0
  let olds : Std.HashMap Name Name :=
    map.fold (fun m a b => if a == b then m else m.insert b a) {}
  for (name, a) in sorted old.decls do
    let target := map.getD name name
    let some b := new.decls[target]? |
      IO.println s!"missing {shown name target}"
      totals := { totals with missing := totals.missing + 1 }
      continue
    reached := reached.insert target
    compared := compared + 1
    if described old name a != described new target b then
      IO.println s!"kind {shown name target} ({described old name a}, now {described new target b})"
      totals := { totals with kind := totals.kind + 1 }
      continue
    unless a.levelParams.length == b.levelParams.length &&
        (canonical a.levelParams (renameExpr map a.type)).equal (canonical b.levelParams b.type) do
      IO.println s!"type {shown name target}"
      totals := { totals with type := totals.type + 1 }
    let mut differs : Array Difference := #[]
    let mut valueDiffers := false
    let mut indented : Array Difference := #[]
    match a, b with
    | .defnInfo x, .defnInfo y =>
      let x := canonical a.levelParams (renameExpr map x.value)
      let y := canonical b.levelParams y.value
      let mut x := x
      if let some structName := derivedPrinter new target b then
        if (derivedPrinter old name a).map (fun n => map.getD n n) == some structName then
          let (renamed, _, found) := (indents new.env structName olds x y).run (0, #[])
          x := renamed
          indented := found
      unless x.equal y do
        if (blank x).equal (blank y) then differs := (differences x y).run' {}
        else valueDiffers := true
    | .opaqueInfo x, .opaqueInfo y =>
      valueDiffers := !(canonical a.levelParams (renameExpr map x.value)).equal
        (canonical b.levelParams y.value)
    | _, _ => pure ()
    if valueDiffers then
      IO.println s!"value {shown name target}"
      totals := { totals with value := totals.value + 1 }
    if (members old.env name a).map (fun n => map.getD n n) != members new.env target b then
      IO.println s!"constructors {shown name target}"
      totals := { totals with constructors := totals.constructors + 1 }
    let found := differs.map (fun d => (false, d)) ++ indented.map (fun d => (true, d))
    for (isIndent, before, s, t) in found do
      let number := before + 1
      let entry := (name.toString, toString number, s, t)
      let written := if isIndent then s!"{s} → {t}" else s!"{s.quote} → {t.quote}"
      let what := if isIndent then "indent" else "text"
      match allowance.findIdx? (· == entry) with
      | some i =>
        -- Two declarations can print the same name, and one line then matches both.
        if used.contains i then
          totals := if isIndent then { totals with indentOnly := totals.indentOnly + 1 }
            else { totals with textOnly := totals.textOnly + 1 }
          IO.println s!"refused allowance used twice: {name} {number} {s} {t}"
          continue
        used := used.insert i
        totals := { totals with allowed := totals.allowed + 1 }
        IO.println s!"allowed {what} {name} #{number}: {written}"
      | none =>
        totals := if isIndent then { totals with indentOnly := totals.indentOnly + 1 }
          else { totals with textOnly := totals.textOnly + 1 }
        IO.println s!"{what} only {name} #{number}: {written}"
  let mappedAway : Std.HashSet Name :=
    map.fold (fun set a b => if a == b then set else set.insert (userName a)) {}
  for (name, _) in sorted new.decls do
    if mappedAway.contains (userName name) then
      IO.println s!"reused {name}"
      totals := { totals with reused := totals.reused + 1 }
    unless reached.contains name do
      IO.println s!"new {name}"
      totals := { totals with new := totals.new + 1 }
  let mut unused := 0
  for h : i in [0:allowance.size] do
    unless used.contains i do
      let (decl, number, s, t) := allowance[i]
      IO.println s!"refused allowance matches nothing: {decl} {number} {s} {t}"
      unused := unused + 1
  IO.println s!"compared {compared} declarations (old {old.decls.size}, new {new.decls.size}): \
    missing={totals.missing} new={totals.new} kind={totals.kind} type={totals.type} \
    value={totals.value} constructors={totals.constructors} text-only={totals.textOnly} \
    indent-only={totals.indentOnly} (allowed {totals.allowed}) reused={totals.reused}"
  return (totals, unused + if compared == 0 then 1 else 0)

end Names

open Names in
def main : List String → IO UInt32
  | [oldPath, newPath, oldModules, newModules, mapFile, allowanceFile] => do
    let (lines, badMap) ← readMap mapFile
    let (allowance, badAllowance) ← readAllowance allowanceFile
    let old ← load oldPath oldModules
    let new ← load newPath newModules
    let entries : Std.HashMap Name Name := lines.foldl (fun m (a, b) => m.insert a b) {}
    let (map, unfit) := finite old entries
    let refused := badMap ++ badAllowance ++ refusals old new lines ++ unfit ++
      otherImports "old" old new ++ otherImports "new" new old
    unless refused.isEmpty do
      refused.toList.eraseDups.forM IO.println
      return 1
    (moves map entries).forM IO.println
    let (totals, other) ← Names.compare old new map allowance
    return if totals.bad + other == 0 then 0 else 1
  | _ => do
    IO.eprintln "usage: Compare.lean OLD-PATH NEW-PATH OLD-MODULES NEW-MODULES MAP ALLOWANCE"
    return 2
