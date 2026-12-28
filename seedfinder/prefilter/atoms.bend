import Base
import ../data/world_catalog.bend as WorldCatalog
import ../data/cave_catalog.bend as CaveCatalog
import ../level/summary.bend as LevelSummary
import ../level/prefix.bend as LevelPrefix
import ../level/cave_choose.bend as CaveChoose
import ../level/cave_prefix.bend as CavePrefix
import ../data/builds.bend as Builds

# What a seed's level table says that a prefilter can ask about, as bits: `tasks` the chosen optional tasks (bit i:
# optional task i) with the swapped prefab categories from bit 24, `low` and `high` the set pieces that are there (bit:
# their key, 0-31 and 32-63) and `special` the forest's random set pieces (bit: their code).
type Atoms is Data:
  Atoms{tasks: U32, low: U32, high: U32, special: U32}

def swap_shift() -> Nat:
  24n

def bit(+i: U32) -> U32:
  (1 << U32.to_nat((i .&. 31 : U32)) : U32)

def picks(n: Nat, +lo: U32, +slot: U32, +tasks: U32) -> U32:
  match n:
    case 0n:
      tasks
    case 1n+p:
      picks(p, lo, (slot + 1 : U32), (tasks .|. bit(((lo >> U32.to_nat((slot * 4 : U32))) .&. 15 : U32)) : U32))

def specials(n: Nat, +codes: U32, +k: U32, +seen: U32) -> U32:
  match n:
    case 0n:
      seen
    case 1n+p:
      specials(p, codes, (k + 1 : U32), (seen .|. bit(LevelPrefix.field5(codes, k)) : U32))

def with_key(+a: Atoms, +there: Bool, +key: U32) -> Atoms:
  match a:
    case Atoms{+tasks, +low, +high, +special}:
      +on = Bool.pick(U32, there, bit(key), 0)
      Bool.pick(Atoms, (key < 32 : U32), Atoms{tasks, (low .|. on : U32), high, special}, Atoms{tasks, low, (high .|. on : U32), special})

def forest_keys(entries: List<&2, U32>, +a: Atoms) -> Atoms:
  match entries:
    case Nil{}:
      a
    case Con{+entry, rest}:
      forest_keys(rest, with_key(a, U32.is_ne((entry >> 6n : U32), 0), (entry .&. 63 : U32)))

def cave_keys(entries: List<&2, CaveChoose.Entry>, +a: Atoms) -> Atoms:
  match entries:
    case Nil{}:
      a
    case Con{CaveChoose.Entry{+key, +count, _}, rest}:
      cave_keys(rest, with_key(a, U32.is_ne(count, 0), key))

def cave_picks(picks: List<&2, U32>, +tasks: U32) -> U32:
  match picks:
    case Nil{}:
      tasks
    case Con{+index, rest}:
      cave_picks(rest, (tasks .|. bit(index) : U32))

def forest_atoms(s: LevelSummary.Summary) -> Maybe<&2, Atoms>:
  match s:
    case LevelSummary.Summary{+swaps, +lo, entries, +codes, _, +count, crashed}:
      Bool.pick(Maybe<&2, Atoms>, crashed, None{},
        Some{forest_keys(entries, Atoms{((swaps << swap_shift()) .|. picks(5n, lo, 0, 0) : U32), 0, 0, specials(U32.to_nat(count), codes, 0, 0)})})

def cave_atoms(+build: Builds.Build, +c: CavePrefix.Chosen) -> Maybe<&2, Atoms>:
  match c:
    case CavePrefix.Chosen{+swaps, +picks, CavePrefix.Masks{_, _, _, +crashed}, _}:
      Bool.pick(Maybe<&2, Atoms>, crashed, None{},
        Some{cave_keys(CaveChoose.added_entries(build, c), Atoms{((swaps << swap_shift()) .|. cave_picks(picks, 0) : U32), 0, 0, 0})})

# The atoms of a seed, none for a seed without a level table.
def of_seed(+build: Builds.Build, caves: Bool, +seed: U32) -> Maybe<&2, Atoms>:
  match caves:
    case True{}:
      cave_atoms(build, CavePrefix.chosen(build, seed))
    case False{}:
      forest_atoms(LevelSummary.summary(build, seed))

def words(+a: Atoms) -> List<&2, U32>:
  match a:
    case Atoms{+tasks, +low, +high, +special}:
      [tasks, low, high, special]

def union(+a: Atoms, +b: Atoms) -> Atoms:
  match a b:
    case Atoms{+at, +al, +ah, +as} Atoms{+bt, +bl, +bh, +bs}:
      Atoms{(at .|. bt : U32), (al .|. bl : U32), (ah .|. bh : U32), (as .|. bs : U32)}

def common(+a: Atoms, +b: Atoms) -> Atoms:
  match a b:
    case Atoms{+at, +al, +ah, +as} Atoms{+bt, +bl, +bh, +bs}:
      Atoms{(at .&. bt : U32), (al .&. bl : U32), (ah .&. bh : U32), (as .&. bs : U32)}

def is_same(+a: Atoms, +b: Atoms) -> Bool:
  match a b:
    case Atoms{+at, +al, +ah, +as} Atoms{+bt, +bl, +bh, +bs}:
      U32.is_zero(((at .^. bt) .|. (al .^. bl) .|. (ah .^. bh) .|. (as .^. bs) : U32))

def none() -> Atoms:
  Atoms{0, 0, 0, 0}

def word_bit(+i: U32, +word: U32) -> U32:
  Bool.pick(U32, U32.is_eq((i >> 5n : U32), word), bit(i), 0)

# The atom number `i`: 0-31 the tasks and swaps, 32-95 the set piece keys, 96-127 the random set pieces.
def single(+i: U32) -> Atoms:
  Atoms{word_bit(i, 0), word_bit(i, 1), word_bit(i, 2), word_bit(i, 3)}
