import Base
import ../filters/world.bend as FilterWorld
import ../filters/walk.bend as Walk
import ../filters/metric.bend as Metric
import ../filters/anchor.bend as Anchor
import ../filters/walking.bend as Walking
import ../filters/straight.bend as Straight
import ../filters/rules.bend as Rules
import ../filters/evaluate.bend as Evaluate
import ../f64/repr.bend as F64Repr

# The floor of a walk job (Evaluate.floor_of on Walking.floored) holds on every world the job holds on.

# A 4 x 3 world, land (6) but for the water (1):
#   y0  L W L L
#   y1  L W W L
#   y2  L L L L
# Prefab 0 in the water of (1, 1), nearest to (0, 1); prefab 1 on (3, 0); prefab 2 a link from (0, 0) to (2, 0).
def world_with(+a: FilterWorld.Inst, +b: FilterWorld.Inst, +entry: FilterWorld.Inst, +exit: FilterWorld.Inst) -> FilterWorld.World:
  +tiles = {[65542, 393222, 65542, 393217, 393222, 393222] : List<&2, U32>}
  FilterWorld.World{1, 4, 3, Nil{}, [[a], [b], [entry, exit]], [FilterWorld.Link{entry, exit}], tiles, None{}, None{}, FilterWorld.land_bits(tiles, 0n, 0), None{}}

def world() -> FilterWorld.World:
  world_with(FilterWorld.inst_of(0, 0, (0 - 430 : U32), (0 - 190 : U32)), FilterWorld.inst_of(1, 0, 450, (0 - 560 : U32)), FilterWorld.inst_of(2, 0, (0 - 790 : U32), (0 - 610 : U32)), FilterWorld.inst_of(2, 1, 120, (0 - 700 : U32)))

def floor_world() -> FilterWorld.World:
  world_with(FilterWorld.inst_of(0, 0, (0 - 430 : U32), (0 - 190 : U32)), FilterWorld.inst_of(1, 0, 400, (0 - 600 : U32)), FilterWorld.inst_of(2, 0, (0 - 800 : U32), (0 - 600 : U32)), FilterWorld.inst_of(2, 1, 0, (0 - 600 : U32)))

def landless() -> FilterWorld.World:
  FilterWorld.World{1, 2, 1, Nil{}, [[FilterWorld.inst_of(0, 0, 130, 70)]], Nil{}, [65537], None{}, None{}, FilterWorld.land_bits([65537], 0n, 0), None{}}

def reading_all() -> Rules.Needs:
  Rules.Needs{[0, 1, 2], True{}, False{}, True{}, False{}, False{}, False{}}

# On the floored world every instance on land, link ends too, is at the centre of its tile; the one in the water stays.
law floored_world_at_tile_centres:
  {(Walking.floored(world(), reading_all()), Walking.floored(landless(), reading_all())) == (floor_world(), landless()) : FilterWorld.World & FilterWorld.World}

def floored_world_at_tile_centres():
  {==}

def seeds(points: List<&2, Anchor.Point>) -> List<&2, Walking.WSeed>:
  match points:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      Walking.WSeed{p, Walk.zero()} <> seeds(rest)

def leg_cost(leg: Metric.Leg) -> Metric.Cost:
  match leg:
    case Metric.Leg{+cost, _}:
      cost

# Whether a floor distance is at most a walk length plus the unit Evaluate.floor_of loosens bounds by.
def is_floor(floor: Metric.Cost, walk: Metric.Cost) -> Bool:
  match floor walk:
    case Metric.Straight{+d} Metric.Walk{+l}:
      Walk.within_min(Walk.plus(l, Walk.Length{1, 0, 0, 0}), Walk.bound_of(d))
    case _ _:
      False{}

def are_floors(walks: List<&2, Metric.Relaxed>, targets: List<&2, FilterWorld.Inst>, +from: FilterWorld.Inst, +ends: Straight.Ends) -> Bool:
  match walks targets:
    case Con{Metric.Relaxed{+cost, _}, rest} Con{+to, ts}:
      is_floor(leg_cost(Straight.leg(ends, from, to)), cost) && are_floors(rest, ts, from, ends)
    case Nil{} Nil{}:
      True{}
    case _ _:
      False{}

# No walk from prefab 0, with the link, is shorter than the distance on the floored world.
law walks_no_shorter_than_floor:
  {are_floors(Walking.relax(Walking.walker(world(), True{}), seeds(Walking.anchored(world(), FilterWorld.instances(world(), [0]))), Walking.anchored(world(), FilterWorld.instances(world(), [1, 2])), False{}, None{}),
    FilterWorld.instances(floor_world(), [1, 2]), FilterWorld.inst_of(0, 0, (0 - 430 : U32), (0 - 190 : U32)), Straight.ends_of(Walking.world_links(floor_world()))) == True{} : Bool}

def walks_no_shorter_than_floor():
  {==}

def metric(+walk: Bool) -> Rules.Metric:
  Rules.Metric{walk, True{}, False{}}

def units(+n: U32) -> F64Repr.F64:
  F64Repr.from_u32(n)

def counted(+max: Maybe<&2, U32>, +within: U32, +walk: Bool) -> Evaluate.Job:
  Evaluate.JCount{1, Rules.Count{[0], Some{2}, max, Some{Rules.Near{[1], units(within), metric(walk)}}}}

def spaced(+min: Maybe<&2, F64Repr.F64>, +max: Maybe<&2, F64Repr.F64>, +walk: Bool) -> Evaluate.Job:
  Evaluate.JDistance{2, Rules.Distance{[0], [0], min, max, metric(walk)}}

def routed(+max: U32, +fixed: Bool, +walk: Bool) -> Evaluate.Job:
  Evaluate.JRoute{3, Rules.Route{[0], [Rules.Among{[1]}, Rules.Among{[0]}], Some{[0]}, units(max), fixed, metric(walk)}}

# The floor of a walk job drops the bounds a longer walk may meet (a count's max, a distance's min) and loosens the
# others; a straight job has none.
law floor_jobs_loosen_walk_jobs:
  {[Evaluate.floor_of(counted(Some{3}, 20, True{})), Evaluate.floor_of(spaced(Some{units(5)}, Some{units(20)}, True{})), Evaluate.floor_of(spaced(Some{units(5)}, None{}, True{})),
    Evaluate.floor_of(routed(20, True{}, True{})), Evaluate.floor_of(routed(20, False{}, True{})), Evaluate.floor_of(counted(Some{3}, 20, False{})),
    Evaluate.floor_of(spaced(Some{units(5)}, Some{units(20)}, False{})), Evaluate.floor_of(routed(20, True{}, False{}))]
    == [Some{counted(None{}, 21, False{})}, Some{spaced(None{}, Some{units(21)}, False{})}, Some{spaced(None{}, None{}, False{})},
      Some{routed(21, True{}, False{})}, Some{routed(21, False{}, False{})}, None{}, None{}, None{}] : List<&2, Maybe<&2, Evaluate.Job>>}

def floor_jobs_loosen_walk_jobs():
  {==}
