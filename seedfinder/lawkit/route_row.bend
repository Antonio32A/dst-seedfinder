import Base
import ../filters/world.bend as FilterWorld
import ../filters/anchor.bend as Anchor
import ../filters/metric.bend as Metric
import ../filters/walk.bend as Walk
import ../filters/relax.bend as Relax
import ../filters/routes.bend as Routes
import ../filters/rules.bend as Rules
import ../filters/checks.bend as Checks

# A world for route laws: a row of 16 land tiles, walked 4 units a tile, with five prefabs on tile centres. Prefab 0
# is on tile 13; prefab 1 on tiles 12, 11, 15 and 6; prefab 2 on tile 9; prefab 3 on tiles 10 and 3; prefab 4 on tile 5.

def on_tiles(tiles: List<&2, U32>, +prefab: U32, +index: U32) -> List<&2, FilterWorld.Inst>:
  match tiles:
    case Nil{}:
      Nil{}
    case Con{+tile, rest}:
      FilterWorld.inst_of(prefab, index, (tile * 400 - 3200 : U32), 4294967096) <> on_tiles(rest, prefab, (index + 1 : U32))

def row() -> List<&2, U32>:
  [393222, 393222, 393222, 393222, 393222, 393222, 393222, 393222]

def world() -> FilterWorld.World:
  FilterWorld.World{1, 16, 1, Nil{}, [on_tiles([13], 0, 0), on_tiles([12, 11, 15, 6], 1, 0), on_tiles([9], 2, 0), on_tiles([10, 3], 3, 0), on_tiles([5], 4, 0)], Nil{}, row(), None{}, None{},
    FilterWorld.land_bits(row(), 0n, 0), None{}}

# A route's length and its instances in order, each as 100 * prefab + index.
type Found is Data:
  Found{length: Metric.Cost, stops: List<&2, U32>}

def marks(points: List<&2, Anchor.Point>) -> List<&2, U32>:
  match points:
    case Nil{}:
      Nil{}
    case Con{Anchor.Point{FilterWorld.Inst{+prefab, +index, _, _, _, _, _}, _}, rest}:
      (prefab * 100 + index : U32) <> marks(rest)

def found(last: Maybe<&2, Routes.Path>) -> Maybe<&2, Found>:
  match last:
    case None{}:
      None{}
    case Some{+p}:
      Some{Found{Routes.path_cost(p), marks(Routes.unwind(p))}}

# The shortest walked route of a rule on the row, as the route check finds it.
def route(+from: List<&2, U32>, +visit: List<&2, Rules.Stop>, +to: Maybe<&2, List<&2, U32>>, +fixed: Bool) -> Maybe<&2, Found>:
  +s = Relax.space(world(), Rules.Metric{True{}, False{}, False{}})
  found(Routes.shortest(s, Relax.points(s, FilterWorld.instances(world(), from)), Checks.stop_points(s, world(), visit), Checks.end_points(s, world(), to), Checks.route_shape(from, visit, to, fixed), None{}))

# A route of that many tiles through those instances.
def walked(+tiles: U32, +stops: List<&2, U32>) -> Maybe<&2, Found>:
  Some{Found{Metric.Walk{Walk.Length{(4 * tiles : U32), 0, 0, 0}}, stops}}
