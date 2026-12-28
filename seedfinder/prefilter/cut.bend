import Base
import ./atoms.bend as Atoms
import ../data/builds.bend as Builds
import ../data/world_catalog.bend as WorldCatalog
import ../data/cave_catalog.bend as CaveCatalog
import ../level/prefix.bend as LevelPrefix
import ../level/cave_prefix.bend as CavePrefix
import ../storygen/catalog.bend as StoryCatalog
import ../data/blob.bend as Blob
import ../filters/config.bend as Config
import ../filters/parse.bend as Parse
import ../filters/rules.bend as Rules

# A candidate prefilter: the seeds with every atom of `need` and none of `ban`.
type Cut is Data:
  Cut{need: Atoms.Atoms, ban: Atoms.Atoms}

def everything() -> Cut:
  Cut{Atoms.none(), Atoms.none()}

def holds(+cut: Cut, +atoms: Atoms.Atoms) -> Bool:
  match cut atoms:
    case Cut{Atoms.Atoms{+nt, +nl, +nh, +ns}, Atoms.Atoms{+bt, +bl, +bh, +bs}} Atoms.Atoms{+t, +l, +h, +s}:
      U32.is_zero((((t .&. nt) .^. nt) .|. (t .&. bt) .|. ((l .&. nl) .^. nl) .|. (l .&. bl) .|. ((h .&. nh) .^. nh) .|. (h .&. bh)
        .|. ((s .&. ns) .^. ns) .|. (s .&. bs) : U32))

def both(+a: Cut, +b: Cut) -> Cut:
  match a b:
    case Cut{+an, +ab} Cut{+bn, +bb}:
      Cut{Atoms.union(an, bn), Atoms.union(ab, bb)}

def is_same(+a: Cut, +b: Cut) -> Bool:
  match a b:
    case Cut{+an, +ab} Cut{+bn, +bb}:
      Atoms.is_same(an, bn) && Atoms.is_same(ab, bb)

def is_everything(+cut: Cut) -> Bool:
  is_same(cut, everything())

def words(+cut: Cut) -> List<&2, U32>:
  match cut:
    case Cut{+need, +ban}:
      List.append(&2, U32, Atoms.words(need), Atoms.words(ban))

def of_words(ws: List<&2, U32>) -> Cut:
  match ws:
    case Con{+nt, Con{+nl, Con{+nh, Con{+ns, Con{+bt, Con{+bl, Con{+bh, Con{+bs, _}}}}}}}}:
      Cut{Atoms.Atoms{nt, nl, nh, ns}, Atoms.Atoms{bt, bl, bh, bs}}
    case _:
      everything()

def optional_count(+build: Builds.Build, +caves: Bool) -> U32:
  Bool.pick(U32, caves, CaveCatalog.optional_count(build), 10)

def optional_task(+build: Builds.Build, +caves: Bool, +index: U32) -> U32:
  Bool.pick(U32, caves, CavePrefix.optional_task(build, index), LevelPrefix.optional_task(build, index))

def task_name(+build: Builds.Build, +caves: Bool, +task: U32) -> String:
  Bool.pick(String, caves, CaveCatalog.task_name(build, task), WorldCatalog.task_name(build, task))

def piece_name(+build: Builds.Build, +caves: Bool, +atom: U32) -> String:
  Bool.pick(String, (atom < 96 : U32), Bool.pick(String, caves, CaveCatalog.key_name(build, (atom - 32 : U32)), WorldCatalog.key_name(build, (atom - 32 : U32))),
    WorldCatalog.special_name(build, (atom - 96 : U32)))

# The atoms `from`, `from` + 1, .. that are in `atoms`.
def members(n: Nat, +from: U32, +atoms: Atoms.Atoms) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +rest = members(p, (from + 1 : U32), atoms)
      Bool.pick(List<&2, U32>, Atoms.is_same(Atoms.common(atoms, Atoms.single(from)), Atoms.none()), rest, from <> rest)

def task_names(+build: Builds.Build, +caves: Bool, indexes: List<&2, U32>) -> List<&2, String>:
  match indexes:
    case Nil{}:
      Nil{}
    case Con{+index, rest}:
      Parse.quoted(task_name(build, caves, optional_task(build, caves, index))) <> task_names(build, caves, rest)

def swap_fields(atoms: List<&2, U32>, +swapped: Bool) -> List<&2, String>:
  match atoms:
    case Nil{}:
      Nil{}
    case Con{+atom, rest}:
      +category = Maybe.default(&2, String, List.get(&2, String, ["grass", "twigs", "berries"], U32.to_nat((atom - 24 : U32))), "")
      +bit = Config.swap_bit(category)
      (Parse.quoted(category) ++ ": " ++ Parse.quoted(Bool.pick(String, swapped, Config.swapped_name(bit), Config.regular_name(bit)))) <> swap_fields(rest, swapped)

def piece_fields(+build: Builds.Build, +caves: Bool, atoms: List<&2, U32>, +bound: String) -> List<&2, String>:
  match atoms:
    case Nil{}:
      Nil{}
    case Con{+atom, rest}:
      (Parse.quoted(piece_name(build, caves, atom)) ++ ": " ++ bound) <> piece_fields(build, caves, rest, bound)

# `open` items `close`, or nothing without items.
def section(+open: String, +items: List<&2, String>, +close: String) -> List<&2, String>:
  Bool.pick(List<&2, String>, List.is_empty(&2, String, items), Nil{}, [open ++ String.join(items, ", ") ++ close])

# The cut as a config's `generation` section.
def generation(+build: Builds.Build, +caves: Bool, +cut: Cut) -> String:
  match cut:
    case Cut{+need, +ban}:
      +tasks = List.append(&2, String, section("\"required\": [", task_names(build, caves, members(24n, 0, need)), "]"),
        section("\"excluded\": [", task_names(build, caves, members(24n, 0, ban)), "]"))
      +swaps = List.append(&2, String, swap_fields(members(3n, 24, need), True{}), swap_fields(members(3n, 24, ban), False{}))
      +pieces = List.append(&2, String, piece_fields(build, caves, members(96n, 32, need), "1"), piece_fields(build, caves, members(96n, 32, ban), "[0, 0]"))
      "{" ++ String.join(List.append(&2, String, section("\"tasks\": {", tasks, "}"),
        List.append(&2, String, section("\"prefab_swaps\": {", swaps, "}"), section("\"setpieces\": [{\"required\": {", pieces, "}}]"))), ", ") ++ "}"

def singles(n: Nat, +atom: U32) -> List<&2, Cut>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Cut{Atoms.single(atom), Atoms.none()} <> Cut{Atoms.none(), Atoms.single(atom)} <> singles(p, (atom + 1 : U32))

# The optional tasks that give `key`, as task bits.
def givers(n: Nat, +build: Builds.Build, +caves: Bool, +key: U32, +index: U32) -> U32:
  match n:
    case 0n:
      0
    case 1n+p:
      +task = optional_task(build, caves, index)
      +keys = Blob.drop(StoryCatalog.task_keys_given(build, Bool.pick(U32, caves, StoryCatalog.caves_task_id(task), task)), 1)
      ((Bool.to_u32(Rules.id_in(keys, key)) << U32.to_nat(index)) .|. givers(p, build, caves, key, (index + 1 : U32)) : U32)

# "No optional task gives this key": the tasks that need the key then hang on other tasks, which moves whole regions
# together. Each such task alone hardly changes the world, so these cuts are candidates of their own.
def keyless(n: Nat, +build: Builds.Build, +caves: Bool, +key: U32) -> List<&2, Cut>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Cut{Atoms.none(), Atoms.Atoms{givers(U32.to_nat(optional_count(build, caves)), build, caves, key, 0), 0, 0, 0}} <> keyless(p, build, caves, (key + 1 : U32))

def is_known(cuts: List<&2, Cut>, +cut: Cut) -> Bool:
  match cuts:
    case Nil{}:
      False{}
    case Con{+other, rest}:
      is_same(other, cut) || is_known(rest, cut)

def distinct(cuts: List<&2, Cut>, +known: List<&2, Cut>) -> List<&2, Cut>:
  match cuts:
    case Nil{}:
      List.reverse(&2, Cut, known)
    case Con{+cut, rest}:
      distinct(rest, Bool.pick(List<&2, Cut>, is_everything(cut) || is_known(known, cut), known, cut <> known))

# The smallest cuts, which the others combine.
def moves(+build: Builds.Build, +caves: Bool) -> List<&2, Cut>:
  distinct(List.append(&2, Cut, singles(128n, 0), keyless(128n, build, caves, 1)), Nil{})
