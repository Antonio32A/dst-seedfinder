import Base
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp
import ./world.bend as FilterWorld
import ./anchor.bend as Anchor
import ./metric.bend as Metric
import ./relax.bend as Relax
import ./rules.bend as Rules
import ./routes.bend as Routes
import ./tiles.bend as FilterTiles
import ./witness.bend as Witness
import ./walk.bend as Walk
import ./dump.bend as FilterDump
import ./parse.bend as Parse
import ./json.bend as Json
import ./level_checks.bend as LevelChecks
import ../level/summary.bend as LevelSummary
import ../data/builds.bend as Builds

# The checks of the world rules (criteria.py check_count, check_distance, check_tiles, check_route, and the setpieces
# rules' `placed` names): whether a rule holds and its witness fields, as evaluate.py --json prints them after "ok".
type Check is Data:
  Check{ok: Bool, fields: String}

def cost_text(+c: Metric.Cost) -> String:
  match c:
    case Metric.Straight{+d}:
      Witness.double_text(d)
    case Metric.Walk{+l}:
      Witness.length_text(l)
    case Metric.Unreached{}:
      "null"

def at_least(+n: U32, m: Maybe<&2, U32>) -> Bool:
  match m:
    case None{}:
      True{}
    case Some{+low}:
      (n >= low : U32)

def at_most(+n: U32, m: Maybe<&2, U32>) -> Bool:
  match m:
    case None{}:
      True{}
    case Some{+high}:
      (n <= high : U32)

def point_inst(+p: Anchor.Point) -> FilterWorld.Inst:
  match p:
    case Anchor.Point{+inst, _}:
      inst

def point_at(+points: List<&2, Anchor.Point>, +i: U32) -> Anchor.Point:
  Maybe.default(&2, Anchor.Point, List.get(&2, Anchor.Point, points, U32.to_nat(i)), Anchor.Point{Metric.none_inst(), None{}})

def json_list(+items: List<&2, String>) -> String:
  "[" ++ String.join(items, ",") ++ "]"

def hop_items(+build: Builds.Build, hops: List<&2, Metric.Hop>) -> List<&2, String>:
  match hops:
    case Nil{}:
      Nil{}
    case Con{Metric.Hop{+entry, +exit}, rest}:
      ("{\"entry\":" ++ Witness.instance(build, entry) ++ ",\"exit\":" ++ Witness.instance(build, exit) ++ "}") <> hop_items(build, rest)

def hops_json(+build: Builds.Build, hops: List<&2, Metric.Hop>) -> String:
  json_list(hop_items(build, hops))

def hops_field(+build: Builds.Build, +metric: Rules.Metric, hops: List<&2, Metric.Hop>) -> String:
  match metric:
    case Rules.Metric{_, _, +caves}:
      ",\"" ++ Rules.links_key(caves) ++ "\":" ++ hops_json(build, hops)

def counted_items(+build: Builds.Build, targets: List<&2, Anchor.Point>, relaxed: List<&2, Metric.Relaxed>, +anchors: List<&2, Anchor.Point>, +within: F64Repr.F64, +acc: List<&2, String>) -> List<&2, String>:
  match targets relaxed:
    case Con{+t, ts} Con{Metric.Relaxed{+cost, +seed}, rs}:
      +item = "{" ++ Witness.instance_fields(build, point_inst(t)) ++ ",\"near\":" ++ Witness.instance(build, point_inst(point_at(anchors, seed))) ++ ",\"distance\":" ++ cost_text(cost) ++ "}"
      counted_items(build, ts, rs, anchors, within, Bool.pick(List<&2, String>, Metric.is_reached(cost) && Metric.within_max(cost, Some{within}), item <> acc, acc))
    case _ _:
      List.reverse(&2, String, acc)

def length_u32(+items: List<&2, String>) -> U32:
  U32.from_nat(List.length(&2, String, items))

def count_near(+build: Builds.Build, +world: FilterWorld.World, +insts: List<&2, FilterWorld.Inst>, near: Rules.Near, +min: Maybe<&2, U32>, +max: Maybe<&2, U32>) -> Check:
  match near:
    case Rules.Near{+prefabs, +within, +metric}:
      +s = Relax.space(world, metric)
      +anchors = Relax.points(s, FilterWorld.instances(world, prefabs))
      +targets = Relax.points(s, insts)
      +items = counted_items(build, targets, Relax.relax(s, Relax.zero_sources(s, anchors), targets, True{}, None{}), anchors, within, Nil{})
      +n = length_u32(items)
      Check{at_least(n, min) && at_most(n, max), ",\"count\":" ++ U32.show(n) ++ ",\"total\":" ++ U32.show(U32.from_nat(List.length(&2, FilterWorld.Inst, insts)))
        ++ ",\"instances\":" ++ json_list(items)}

def count_with(+build: Builds.Build, near: Maybe<&2, Rules.Near>, +world: FilterWorld.World, +insts: List<&2, FilterWorld.Inst>, +min: Maybe<&2, U32>, +max: Maybe<&2, U32>) -> Check:
  match near:
    case None{}:
      +n = U32.from_nat(List.length(&2, FilterWorld.Inst, insts))
      Check{at_least(n, min) && at_most(n, max), ",\"count\":" ++ U32.show(n)}
    case Some{rule}:
      count_near(build, world, insts, rule, min, max)

# criteria.py check_count.
def count(+build: Builds.Build, +world: FilterWorld.World, rule: Rules.Count) -> Check:
  match rule:
    case Rules.Count{+prefabs, +min, +max, near}:
      count_with(build, near, world, FilterWorld.instances(world, prefabs), min, max)

def distance_leg(+build: Builds.Build, leg: Metric.Leg, +metric: Rules.Metric, +cost: Metric.Cost, +source: Anchor.Point, +goal: Anchor.Point, +min: Maybe<&2, F64Repr.F64>, +max: Maybe<&2, F64Repr.F64>) -> Check:
  match leg:
    case Metric.Leg{_, hops}:
      Check{Metric.within(cost, min, max), ",\"distance\":" ++ cost_text(cost) ++ ",\"from\":" ++ Witness.instance(build, point_inst(source)) ++ ",\"to\":"
        ++ Witness.instance(build, point_inst(goal)) ++ hops_field(build, metric, hops)}

def distance_found(+build: Builds.Build, reached: Bool, +metric: Rules.Metric, +s: Relax.Space, +best: Routes.Best, +sources: List<&2, Anchor.Point>, +targets: List<&2, Anchor.Point>, +min: Maybe<&2, F64Repr.F64>, +max: Maybe<&2, F64Repr.F64>) -> Check:
  match reached best:
    case True{} Routes.Best{+cost, +seed, +target}:
      distance_leg(build, Relax.leg(s, point_at(sources, seed), point_at(targets, target)), metric, cost, point_at(sources, seed), point_at(targets, target), min, max)
    case False{} _:
      Check{Metric.within(Metric.Unreached{}, min, max), ",\"distance\":null"}

def best_cost(+b: Routes.Best) -> Metric.Cost:
  match b:
    case Routes.Best{+cost, _, _}:
      cost

def distance_best(+build: Builds.Build, +metric: Rules.Metric, +s: Relax.Space, +best: Routes.Best, +sources: List<&2, Anchor.Point>, +targets: List<&2, Anchor.Point>, +min: Maybe<&2, F64Repr.F64>, +max: Maybe<&2, F64Repr.F64>) -> Check:
  distance_found(build, Metric.is_reached(best_cost(best)), metric, s, best, sources, targets, min, max)

# criteria.py check_distance.
def distance(+build: Builds.Build, +world: FilterWorld.World, rule: Rules.Distance) -> Check:
  match rule:
    case Rules.Distance{+from, +to, +min, +max, +metric}:
      +s = Relax.space(world, metric)
      +sources = Relax.points(s, FilterWorld.instances(world, from))
      +targets = Relax.points(s, FilterWorld.instances(world, to))
      distance_best(build, metric, s, Routes.argmin(Relax.relax(s, Relax.zero_sources(s, sources), targets, True{}, None{})), sources, targets, min, max)

def world_size(+world: FilterWorld.World) -> U32:
  match world:
    case FilterWorld.World{_, +w, _, _, _, _, _, _, _, _, _}:
      w

def world_height(+world: FilterWorld.World) -> U32:
  match world:
    case FilterWorld.World{_, _, +h, _, _, _, _, _, _, _, _}:
      h

def tiles_found(found: Maybe<&2, FilterTiles.Found>, +world: FilterWorld.World, +max: U32) -> Check:
  match found:
    case None{}:
      Check{False{}, ",\"distance\":null"}
    case Some{FilterTiles.Found{+steps, +origin, +goal}}:
      Check{(steps <= max : U32), ",\"distance\":" ++ U32.show(steps) ++ ",\"from_tile\":" ++ Witness.tile(origin, world_size(world), world_height(world))
        ++ ",\"to_tile\":" ++ Witness.tile(goal, world_size(world), world_height(world))}

# criteria.py check_tiles.
def tiles(+world: FilterWorld.World, rule: Rules.Tiles) -> Check:
  match rule:
    case Rules.Tiles{+from, +to, +max}:
      tiles_found(FilterTiles.nearest(world, from, to), world, max)

def stop_points(+s: Relax.Space, +world: FilterWorld.World, visit: List<&2, Rules.Stop>) -> List<&2, List<&2, Anchor.Point>>:
  match visit:
    case Nil{}:
      Nil{}
    case Con{Rules.Among{+ids}, rest}:
      Relax.points(s, FilterWorld.instances(world, ids)) <> stop_points(s, world, rest)
    case Con{Rules.Back{_}, rest}:
      Nil{} <> stop_points(s, world, rest)

def stop_sets(visit: List<&2, Rules.Stop>) -> List<&2, List<&2, U32>>:
  match visit:
    case Nil{}:
      Nil{}
    case Con{Rules.Among{+ids}, rest}:
      ids <> stop_sets(rest)
    case Con{Rules.Back{_}, rest}:
      Nil{} <> stop_sets(rest)

def shares_prefab(a: List<&2, U32>, +b: List<&2, U32>) -> Bool:
  match a:
    case Nil{}:
      False{}
    case Con{+id, rest}:
      Rules.id_in(b, id) || shares_prefab(rest, b)

def is_within(a: List<&2, U32>, +b: List<&2, U32>) -> Bool:
  match a:
    case Nil{}:
      True{}
    case Con{+id, rest}:
      Rules.id_in(b, id) && is_within(rest, b)

# The mask of the points (numbered from `other`) that must take another instance than point `point`: those that share
# a prefab with it, but for the route's start and end, which may be one instance.
def conflicts_with(sets: List<&2, List<&2, U32>>, +mine: List<&2, U32>, +point: U32, +other: U32, +end: U32) -> U32:
  match sets:
    case Nil{}:
      0
    case Con{+ids, rest}:
      +ends = U32.is_zero((point * other : U32)) && U32.is_eq((point + other : U32), end)
      ((Bool.to_u32(shares_prefab(mine, ids) && Bool.not(U32.is_eq(point, other) || ends)) << U32.to_nat(other)) .|. conflicts_with(rest, mine, point, (other + 1 : U32), end) : U32)

def conflicts(points: List<&2, List<&2, U32>>, +sets: List<&2, List<&2, U32>>, +point: U32, +end: U32) -> List<&2, U32>:
  match points:
    case Nil{}:
      Nil{}
    case Con{+mine, rest}:
      conflicts_with(sets, mine, point, 0, end) <> conflicts(rest, sets, (point + 1 : U32), end)

# The mask of the stops before stop `stop` (numbered from `other`) with exactly its prefabs.
def twins_of(sets: List<&2, List<&2, U32>>, +mine: List<&2, U32>, +stop: U32, +other: U32) -> U32:
  match sets:
    case Nil{}:
      0
    case Con{+ids, rest}:
      +twin = (other < stop : U32) && Bool.not(List.is_empty(&2, U32, mine)) && is_within(mine, ids) && is_within(ids, mine)
      ((Bool.to_u32(twin) << U32.to_nat(other)) .|. twins_of(rest, mine, stop, (other + 1 : U32)) : U32)

def twins(stops: List<&2, List<&2, U32>>, +sets: List<&2, List<&2, U32>>, +stop: U32) -> List<&2, U32>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+mine, rest}:
      twins_of(sets, mine, stop, 0) <> twins(rest, sets, (stop + 1 : U32))

def route_return(found: List<&2, Rules.Return>) -> Maybe<&2, Routes.Return>:
  match found:
    case Nil{}:
      None{}
    case Con{Rules.Return{+stop, +target}, _}:
      Some{Routes.Return{stop, target}}

# Which points of a route must take different instances, which stops are interchangeable, and its back_to stop.
def route_shape(+from: List<&2, U32>, +visit: List<&2, Rules.Stop>, +to: Maybe<&2, List<&2, U32>>, +fixed: Bool) -> Routes.Shape:
  +stops = stop_sets(visit)
  +count = U32.from_nat(List.length(&2, List<&2, U32>, stops))
  +points = {from <> List.append(&2, List<&2, U32>, stops, [Maybe.default(&2, List<&2, U32>, to, Nil{})]) : List<&2, List<&2, U32>>}
  Routes.Shape{count, fixed, Maybe.is_some(&2, List<&2, U32>, to), conflicts(points, points, 0, (count + 1 : U32)), twins(stops, stops, 0), route_return(Rules.returns(visit, 0))}

def end_points(+s: Relax.Space, +world: FilterWorld.World, to: Maybe<&2, List<&2, U32>>) -> Maybe<&2, List<&2, Anchor.Point>>:
  match to:
    case None{}:
      None{}
    case Some{+ids}:
      Some{Relax.points(s, FilterWorld.instances(world, ids))}

def leg_item(+build: Builds.Build, leg: Metric.Leg, +metric: Rules.Metric, +a: Anchor.Point, +b: Anchor.Point) -> String:
  match leg:
    case Metric.Leg{+cost, hops}:
      "{\"from\":" ++ Witness.instance(build, point_inst(a)) ++ ",\"to\":" ++ Witness.instance(build, point_inst(b)) ++ ",\"distance\":" ++ cost_text(cost)
        ++ hops_field(build, metric, hops) ++ "}"

def leg_items(+build: Builds.Build, +metric: Rules.Metric, +s: Relax.Space, path: List<&2, Anchor.Point>) -> List<&2, String>:
  match path:
    case Con{+a, Con{+b, rest}}:
      leg_item(build, Relax.leg(s, a, b), metric, a, b) <> leg_items(build, metric, s, Con{b, rest})
    case _:
      Nil{}

def stop_items(+build: Builds.Build, path: List<&2, Anchor.Point>) -> List<&2, String>:
  match path:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      Witness.instance(build, point_inst(p)) <> stop_items(build, rest)

def route_found(+build: Builds.Build, last: Maybe<&2, Routes.Path>, +metric: Rules.Metric, +s: Relax.Space, +max: F64Repr.F64) -> Check:
  match last:
    case None{}:
      Check{False{}, ",\"length\":null"}
    case Some{+p}:
      +path = Routes.unwind(p)
      Check{Metric.within_max(Routes.path_cost(p), Some{max}), ",\"length\":" ++ cost_text(Routes.path_cost(p)) ++ ",\"stops\":" ++ json_list(stop_items(build, path))
        ++ ",\"legs\":" ++ json_list(leg_items(build, metric, s, path))}

# criteria.py check_route.
def route(+build: Builds.Build, +world: FilterWorld.World, rule: Rules.Route) -> Check:
  match rule:
    case Rules.Route{+from, +visit, +to, +max, +fixed, +metric}:
      +s = Relax.space(world, metric)
      route_found(build, Routes.shortest(s, Relax.points(s, FilterWorld.instances(world, from)), stop_points(s, world, visit), end_points(s, world, to), route_shape(from, visit, to, fixed), None{}), metric, s, max)

def bound_length(+b: Walk.Bound) -> Maybe<&2, Walk.Length>:
  match b:
    case Walk.Bound{+length, _}:
      Some{length}

def bound_of(+d: F64Repr.F64) -> Maybe<&2, Walk.Length>:
  bound_length(Walk.bound_of(d))

def max_bound(m: Maybe<&2, F64Repr.F64>) -> Maybe<&2, Walk.Length>:
  match m:
    case None{}:
      None{}
    case Some{+d}:
      bound_of(d)

def near_count(relaxed: List<&2, Metric.Relaxed>, +within: F64Repr.F64, +n: U32) -> U32:
  match relaxed:
    case Nil{}:
      n
    case Con{Metric.Relaxed{+cost, _}, rest}:
      near_count(rest, within, (n + Bool.to_u32(Metric.is_reached(cost) && Metric.within_max(cost, Some{within})) : U32))

def count_near_holds(+world: FilterWorld.World, +insts: List<&2, FilterWorld.Inst>, near: Rules.Near, +min: Maybe<&2, U32>, +max: Maybe<&2, U32>) -> Bool:
  match near:
    case Rules.Near{+prefabs, +within, +metric}:
      +s = Relax.space(world, metric)
      +anchors = Relax.points(s, FilterWorld.instances(world, prefabs))
      +n = near_count(Relax.relax(s, Relax.zero_sources(s, anchors), Relax.points(s, insts), True{}, bound_of(within)), within, 0)
      at_least(n, min) && at_most(n, max)

def count_holds_with(near: Maybe<&2, Rules.Near>, +world: FilterWorld.World, +insts: List<&2, FilterWorld.Inst>, +min: Maybe<&2, U32>, +max: Maybe<&2, U32>) -> Bool:
  match near:
    case None{}:
      +n = U32.from_nat(List.length(&2, FilterWorld.Inst, insts))
      at_least(n, min) && at_most(n, max)
    case Some{rule}:
      count_near_holds(world, insts, rule, min, max)

def count_holds(+world: FilterWorld.World, rule: Rules.Count) -> Bool:
  match rule:
    case Rules.Count{+prefabs, +min, +max, near}:
      count_holds_with(near, world, FilterWorld.instances(world, prefabs), min, max)

def distance_holds(+world: FilterWorld.World, rule: Rules.Distance) -> Bool:
  match rule:
    case Rules.Distance{+from, +to, +min, +max, +metric}:
      +s = Relax.space(world, metric)
      +sources = Relax.points(s, FilterWorld.instances(world, from))
      +targets = Relax.points(s, FilterWorld.instances(world, to))
      Metric.within(best_cost(Routes.argmin(Relax.relax(s, Relax.zero_sources(s, sources), targets, True{}, max_bound(max)))), min, max)

def route_within(last: Maybe<&2, Routes.Path>, +max: F64Repr.F64) -> Bool:
  match last:
    case None{}:
      False{}
    case Some{+p}:
      Metric.within_max(Routes.path_cost(p), Some{max})

def route_holds(+world: FilterWorld.World, rule: Rules.Route) -> Bool:
  match rule:
    case Rules.Route{+from, +visit, +to, +max, +fixed, +metric}:
      +s = Relax.space(world, metric)
      route_within(Routes.shortest(s, Relax.points(s, FilterWorld.instances(world, from)), stop_points(s, world, visit), end_points(s, world, to), route_shape(from, visit, to, fixed), bound_of(max)), max)

# How many of the plan's pieces named `name` in the scope's tasks (every task when empty) there are, or were placed.
def plan_count(plan: List<&2, FilterDump.Planned>, +scope: List<&2, String>, +name: String, +only_placed: Bool) -> U32:
  match plan:
    case Nil{}:
      0
    case Con{FilterDump.Planned{+task, +piece, +placed}, rest}:
      +counted = String.eq(piece, name) && (placed || Bool.not(only_placed)) && (List.is_empty(&2, String, scope) || Parse.is_member(scope, task))
      (Bool.to_u32(counted) + plan_count(rest, scope, name, only_placed) : U32)

def placed_items(bounds: List<&2, LevelChecks.Bounded>, +plan: List<&2, FilterDump.Planned>, +scope: List<&2, String>) -> List<&2, String>:
  match bounds:
    case Nil{}:
      Nil{}
    case Con{LevelChecks.Bounded{+name, _, _}, rest}:
      ("{\"name\":" ++ Json.quote(True{}, name) ++ ",\"planned\":" ++ U32.show(plan_count(plan, scope, name, False{})) ++ ",\"placed\":"
        ++ U32.show(plan_count(plan, scope, name, True{})) ++ "}") <> placed_items(rest, plan, scope)

def placed_hold(bounds: List<&2, LevelChecks.Bounded>, +plan: List<&2, FilterDump.Planned>, +scope: List<&2, String>) -> Bool:
  match bounds:
    case Nil{}:
      True{}
    case Con{LevelChecks.Bounded{+name, +low, +high}, rest}:
      LevelChecks.bound_holds(plan_count(plan, scope, name, True{}), low, high) && placed_hold(rest, plan, scope)

def member_holds(members: List<&2, Rules.Member>, +levels: List<&2, LevelChecks.Placed>, +plan: List<&2, FilterDump.Planned>) -> Bool:
  match members:
    case Nil{}:
      False{}
    case Con{Rules.Member{LevelChecks.Pieces{+tasks, +bounds}, +placed}, rest}:
      (LevelChecks.pieces_hold(bounds, LevelChecks.scoped(levels, tasks)) && placed_hold(placed, plan, tasks)) || member_holds(rest, levels, plan)

def member_item(got: Bool & String, +placed_ok: Bool, +pieces: List<&2, String>) -> String:
  (+ok, +fields) = got
  "{\"ok\":" ++ Bool.pick(String, ok && placed_ok, "true", "false") ++ fields ++ ",\"pieces\":" ++ json_list(pieces) ++ "}"

def member_items(members: List<&2, Rules.Member>, +levels: List<&2, LevelChecks.Placed>, +plan: List<&2, FilterDump.Planned>) -> List<&2, String>:
  match members:
    case Nil{}:
      Nil{}
    case Con{Rules.Member{+level, +placed}, rest}:
      match level:
        case LevelChecks.Pieces{+tasks, _}:
          member_item(LevelChecks.rule_check(level, levels), placed_hold(placed, plan, tasks), placed_items(placed, plan, tasks))
            <> member_items(rest, levels, plan)

def is_placed(bounds: List<&2, LevelChecks.Bounded>, +name: String) -> Bool:
  match bounds:
    case Nil{}:
      False{}
    case Con{LevelChecks.Bounded{+placed, _, _}, rest}:
      String.eq(placed, name) || is_placed(rest, name)

def names_total(bounds: List<&2, LevelChecks.Bounded>, +placed: List<&2, LevelChecks.Bounded>, +names: List<&2, String>, +plan: List<&2, FilterDump.Planned>, +scope: List<&2, String>) -> U32:
  match bounds:
    case Nil{}:
      0
    case Con{LevelChecks.Bounded{+name, _, _}, rest}:
      +count = Bool.pick(U32, is_placed(placed, name), plan_count(plan, scope, name, True{}), LevelChecks.occurrences(names, name))
      (count + names_total(rest, placed, names, plan, scope) : U32)

# A group's total: the copies of its names in their rules' tasks, the placed ones for `placed` names.
def world_total(members: List<&2, Rules.Member>, +levels: List<&2, LevelChecks.Placed>, +plan: List<&2, FilterDump.Planned>) -> U32:
  match members:
    case Nil{}:
      0
    case Con{Rules.Member{LevelChecks.Pieces{+tasks, +bounds}, +placed}, rest}:
      (names_total(bounds, placed, LevelChecks.scoped(levels, tasks), plan, tasks) + world_total(rest, levels, plan) : U32)

def world_seed(+world: FilterWorld.World) -> U32:
  match world:
    case FilterWorld.World{+seed, _, _, _, _, _, _, _, _, _, _}:
      seed

# A setpieces rule's `placed` names: each bound holds on the copies the world placed. A setpieces group holds when one
# of its rules holds on the level table (of the world's seed) and on the copies the world placed, and its total does.
def placed(+build: Builds.Build, +world: FilterWorld.World, rule: Rules.Placed) -> Check:
  match rule:
    case Rules.Placed{_, +tasks, +bounds}:
      +plan = FilterWorld.planned(world)
      Check{placed_hold(bounds, plan, tasks), ",\"pieces\":" ++ json_list(placed_items(bounds, plan, tasks))}
    case Rules.AnyPlaced{_, +members, +total}:
      +plan = FilterWorld.planned(world)
      +levels = LevelChecks.placed(build, LevelSummary.summary(build, world_seed(world)))
      +sum = world_total(members, levels, plan)
      Check{member_holds(members, levels, plan) && LevelChecks.total_holds(total, sum),
        ",\"any\":[" ++ String.join(member_items(members, levels, plan), ",") ++ "]" ++ LevelChecks.total_field(total, sum)}
