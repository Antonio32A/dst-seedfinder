import Base
import ../filters/rules.bend as Rules
import ../filters/evaluate.bend as Evaluate
import ../filters/world.bend as FilterWorld
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../data/builds.bend as Builds

# Looser versions of a config's world rules. Matches are rare, so `world prefilter` learns from worlds that nearly match:
# at step k of the ladder every rule's bounds are sixteenths(k) / 16 times as loose, about 2^(k/4), so a filter that holds
# at a step holds at every later one, and step 0 is the filter as written.

def ladder() -> List<&2, U32>:
  [16, 19, 23, 27, 32, 38, 45, 54, 64, 76, 91, 108, 128, 152, 181, 215, 256]

def loosest() -> U32:
  16

def sixteenths(+step: U32) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, ladder(), U32.to_nat(step)), 256)

def factor(+scale: U32) -> F64Repr.F64:
  F64Arith.div(F64Repr.from_u32(scale), F64Repr.from_u32(16))

def highest() -> Nat:
  4294967295n

# A count's upper bound; one that starts at 0 loosens too.
def raised(+scale: U32, +max: U32) -> U32:
  +scaled = Nat.sub(Nat.div(Nat.mul(Nat.add(U32.to_nat(max), 1n), U32.to_nat(scale)), 16n), 1n)
  U32.from_nat(Bool.pick(Nat, Nat.is_lt(highest(), scaled), highest(), scaled))

# A count's lower bound, rounded up: at least one stays at least one.
def lowered(+scale: U32, +min: U32) -> U32:
  U32.from_nat(Nat.div(Nat.add(Nat.mul(U32.to_nat(min), 16n), U32.to_nat((scale - 1 : U32))), U32.to_nat(scale)))

# A distance's upper bound; one that starts at 0 loosens too.
def farther(+scale: U32, +max: F64Repr.F64) -> F64Repr.F64:
  F64Arith.sub(F64Arith.mul(F64Arith.add(max, F64Repr.one()), factor(scale)), F64Repr.one())

def nearer(+scale: U32, +min: F64Repr.F64) -> F64Repr.F64:
  F64Arith.div(min, factor(scale))

def raised_bound(+scale: U32, bound: Maybe<&2, U32>) -> Maybe<&2, U32>:
  match bound:
    case Some{+max}:
      Some{raised(scale, max)}
    case None{}:
      None{}

def lowered_bound(+scale: U32, bound: Maybe<&2, U32>) -> Maybe<&2, U32>:
  match bound:
    case Some{+min}:
      Some{lowered(scale, min)}
    case None{}:
      None{}

def farther_bound(+scale: U32, bound: Maybe<&2, F64Repr.F64>) -> Maybe<&2, F64Repr.F64>:
  match bound:
    case Some{+max}:
      Some{farther(scale, max)}
    case None{}:
      None{}

def nearer_bound(+scale: U32, bound: Maybe<&2, F64Repr.F64>) -> Maybe<&2, F64Repr.F64>:
  match bound:
    case Some{+min}:
      Some{nearer(scale, min)}
    case None{}:
      None{}

# A wider `near` only loosens a count without an upper bound.
def loose_count(+scale: U32, +rule: Rules.Count) -> Rules.Count:
  match rule:
    case Rules.Count{+prefabs, +min, None{}, Some{Rules.Near{+near, +within, +metric}}}:
      Rules.Count{prefabs, min, None{}, Some{Rules.Near{near, farther(scale, within), metric}}}
    case Rules.Count{+prefabs, +min, +max, +near}:
      Rules.Count{prefabs, lowered_bound(scale, min), raised_bound(scale, max), near}

def loose_counts(+scale: U32, rules: List<&2, Rules.Count>) -> List<&2, Rules.Count>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{+rule, rest}:
      loose_count(scale, rule) <> loose_counts(scale, rest)

def loose_distances(+scale: U32, rules: List<&2, Rules.Distance>) -> List<&2, Rules.Distance>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{Rules.Distance{+from, +to, +min, +max, +metric}, rest}:
      Rules.Distance{from, to, nearer_bound(scale, min), farther_bound(scale, max), metric} <> loose_distances(scale, rest)

def loose_tiles(+scale: U32, rules: List<&2, Rules.Tiles>) -> List<&2, Rules.Tiles>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{Rules.Tiles{+from, +to, +max}, rest}:
      Rules.Tiles{from, to, raised(scale, max)} <> loose_tiles(scale, rest)

def loose_bridges(+scale: U32, rules: List<&2, Rules.Bridge>) -> List<&2, Rules.Bridge>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{Rules.Bridge{+min, +max}, rest}:
      Rules.Bridge{nearer_bound(scale, min), farther_bound(scale, max)} <> loose_bridges(scale, rest)

def loose_routes(+scale: U32, rules: List<&2, Rules.Route>) -> List<&2, Rules.Route>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{Rules.Route{+from, +visit, +to, +max, +fixed, +metric}, rest}:
      Rules.Route{from, visit, to, farther(scale, max), fixed, metric} <> loose_routes(scale, rest)

def loose_islands(+scale: U32, rules: List<&2, Rules.Island>) -> List<&2, Rules.Island>:
  match rules:
    case Nil{}:
      Nil{}
    case Con{Rules.Island{+at, +min, +max, +links, +caves}, rest}:
      Rules.Island{at, lowered_bound(scale, min), raised_bound(scale, max), links, caves} <> loose_islands(scale, rest)

# A filter's world rules at `scale` / 16 times their bounds. `placed` names stay as written.
def loosened(+scale: U32, +later: Rules.Later) -> Rules.Later:
  match later:
    case Rules.Later{+setpieces, +counts, +distances, +tiles, +bridges, +routes, +islands}:
      Rules.Later{setpieces, loose_counts(scale, counts), loose_distances(scale, distances), loose_tiles(scale, tiles),
        loose_bridges(scale, bridges), loose_routes(scale, routes), loose_islands(scale, islands)}

def all_loosened(+scale: U32, laters: List<&2, Rules.Later>) -> List<&2, Rules.Later>:
  match laters:
    case Nil{}:
      Nil{}
    case Con{+later, rest}:
      loosened(scale, later) <> all_loosened(scale, rest)

# The first step at which a filter holds on a world, between `low` and `high`, where it holds (bisection).
def grade_between(n: Nat, open: Bool, +build: Builds.Build, +world: FilterWorld.World, +later: Rules.Later, +low: U32, +high: U32) -> U32:
  match n open:
    case 1n+p True{}:
      +middle = ((low + high) >> 1n : U32)
      +holds = Evaluate.parallel_holds(build, world, Evaluate.jobs_of(loosened(sixteenths(middle), later)))
      +next_low = Bool.pick(U32, holds, low, (middle + 1 : U32))
      +next_high = Bool.pick(U32, holds, middle, high)
      grade_between(p, (next_low < next_high : U32), build, world, later, next_low, next_high)
    case _ _:
      high

def grade_when(holds: Bool, +build: Builds.Build, +world: FilterWorld.World, +later: Rules.Later, +top: U32) -> U32:
  match holds:
    case True{}:
      grade_between(5n, U32.is_ne(top, 0), build, world, later, 0, top)
    case False{}:
      (top + 1 : U32)

# The first step up to `top` at which each filter holds on a world; one past `top` when it holds at none.
def grades(+build: Builds.Build, +world: FilterWorld.World, +top: U32, laters: List<&2, Rules.Later>) -> List<&2, U32>:
  match laters:
    case Nil{}:
      Nil{}
    case Con{+later, rest}:
      grade_when(Evaluate.parallel_holds(build, world, Evaluate.jobs_of(loosened(sixteenths(top), later))), build, world, later, top) <> grades(build, world, top, rest)
