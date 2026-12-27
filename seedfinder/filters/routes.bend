import Base
import ./world.bend as FilterWorld
import ./anchor.bend as Anchor
import ./metric.bend as Metric
import ./relax.bend as Relax
import ./par.bend as Par
import ./walk.bend as Walk

# The exact shortest route that takes no instance twice (criteria.py shortest_route): Held-Karp over the set of
# visited stops, where a path also remembers the instances a point still to come could take and the instance its
# back_to returns to. The paths of a set that remember the same things are relaxed together, to the instances of the
# next stops. A path is only dropped when a cheaper one serves every way of finishing the route.

# A back_to stop and the stop whose instance it takes again.
type Return is Data:
  Return{stop: U32, target: U32}

# The points of a route are its start (0), stop k (k + 1) and its end (count + 1). `conflicts` holds, per point, the
# mask of the points that must take another instance; `twins`, per stop, the mask of the lower stops with its prefabs.
type Shape is Data:
  Shape{count: U32, fixed: Bool, ended: Bool, conflicts: List<&2, U32>, twins: List<&2, U32>, back: Maybe<&2, Return>}

# An instance that a point still to come may not take, and the point that took it.
type Used is Data:
  Used{point: U32, inst: FilterWorld.Inst}

# A route prefix: its last instance, its length, the prefix before it, the instances it remembers and the instance its
# back_to returns to.
type Path is Data:
  PStart{}
  PStop{point: Anchor.Point, cost: Metric.Cost, parent: Path, used: List<&2, Used>, back: Maybe<&2, Anchor.Point>}

def path_point(+p: Path) -> Anchor.Point:
  match p:
    case PStop{+point, _, _, _, _}:
      point
    case PStart{}:
      Anchor.Point{Metric.none_inst(), None{}}

def path_cost(+p: Path) -> Metric.Cost:
  match p:
    case PStop{_, +cost, _, _, _}:
      cost
    case PStart{}:
      Metric.Unreached{}

def bit_count(+mask: U32) -> U32:
  +a = ((mask .&. 21845) + ((mask >> 1n) .&. 21845) : U32)
  +b = ((a .&. 13107) + ((a >> 2n) .&. 13107) : U32)
  +c = ((b .&. 3855) + ((b >> 4n) .&. 3855) : U32)
  ((c .&. 255) + (c >> 8n) : U32)

def masks_of_size(n: Nat, +size: U32, +mask: U32, +limit: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+k:
      +rest = masks_of_size(k, size, (mask + 1 : U32), limit)
      Bool.pick(List<&2, U32>, (mask < limit : U32) && U32.is_eq(bit_count(mask), size), mask <> rest, rest)

def unvisited(n: Nat, +mask: U32, +k: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +rest = unvisited(p, mask, (k + 1 : U32))
      Bool.pick(List<&2, U32>, U32.is_zero(((mask >> U32.to_nat(k)) .&. 1 : U32)), k <> rest, rest)

def mask_at(+masks: List<&2, U32>, +i: U32) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, masks, U32.to_nat(i)), 0)

# The points a route that visited the stops of `mask` has still to take: its other stops, and its end.
def ahead(+shape: Shape, +mask: U32) -> U32:
  match shape:
    case Shape{+count, _, +ended, _, _, _}:
      +stops = ((2 << U32.to_nat(count)) - 2 : U32)
      (Bool.pick(U32, ended, (stops .|. (2 << U32.to_nat(count)) : U32), stops) .&. U32.not((mask << 1n : U32)) : U32)

def conflicts_of(+shape: Shape, +point: U32) -> U32:
  match shape:
    case Shape{_, _, _, +conflicts, _, _}:
      mask_at(conflicts, point)

# The remembered instances that one of the `pending` points could still take.
def remembered(used: List<&2, Used>, +shape: Shape, +pending: U32) -> List<&2, Used>:
  match used:
    case Nil{}:
      Nil{}
    case Con{Used{+point, +inst}, rest}:
      +tail = remembered(rest, shape, pending)
      Bool.pick(List<&2, Used>, U32.is_zero((conflicts_of(shape, point) .&. pending : U32)), tail, Used{point, inst} <> tail)

def return_point(back: Maybe<&2, Return>) -> U32:
  match back:
    case None{}:
      0
    case Some{Return{+stop, _}}:
      (2 << U32.to_nat(stop) : U32)

# How many of the `pending` points take an instance of their own.
def picks_left(+shape: Shape, +pending: U32) -> Nat:
  match shape:
    case Shape{_, _, _, _, _, +back}:
      U32.to_nat(bit_count((pending .&. U32.not(return_point(back)) : U32)))

def untwinned(ks: List<&2, U32>, +twins: List<&2, U32>, +mask: U32) -> List<&2, U32>:
  match ks:
    case Nil{}:
      Nil{}
    case Con{+k, rest}:
      +tail = untwinned(rest, twins, mask)
      Bool.pick(List<&2, U32>, U32.is_zero((mask_at(twins, k) .&. U32.not(mask) : U32)), k <> tail, tail)

# The stops a route may take next: the first unvisited one in a fixed order, else every unvisited one whose twins
# are all visited (stops with the same prefabs are taken in their listed order).
def next_stops(+shape: Shape, +mask: U32) -> List<&2, U32>:
  match shape:
    case Shape{+count, +fixed, _, _, +twins, _}:
      +all = unvisited(U32.to_nat(count), mask, 0)
      Bool.pick(List<&2, U32>, fixed, List.take(&2, U32, all, 1n), untwinned(all, twins, mask))

def stop_points(+stops: List<&2, List<&2, Anchor.Point>>, +k: U32) -> List<&2, Anchor.Point>:
  Maybe.default(&2, List<&2, Anchor.Point>, List.get(&2, List<&2, Anchor.Point>, stops, U32.to_nat(k)), Nil{})

def targets_of(ks: List<&2, U32>, +stops: List<&2, List<&2, Anchor.Point>>) -> List<&2, Anchor.Point>:
  match ks:
    case Nil{}:
      Nil{}
    case Con{+k, rest}:
      List.append(&2, Anchor.Point, stop_points(stops, k), targets_of(rest, stops))

def sources_of(paths: List<&2, Path>) -> List<&2, Relax.Src>:
  match paths:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      Relax.Src{path_point(p), path_cost(p)} <> sources_of(rest)

def frontier_at(+frontier: List<&2, List<&2, Path>>, +mask: U32) -> List<&2, Path>:
  Maybe.default(&2, List<&2, Path>, List.get(&2, List<&2, Path>, frontier, U32.to_nat(mask)), Nil{})

def point_inst(+p: Anchor.Point) -> FilterWorld.Inst:
  match p:
    case Anchor.Point{+inst, _}:
      inst

def is_used(used: List<&2, Used>, +inst: FilterWorld.Inst) -> Bool:
  match used:
    case Nil{}:
      False{}
    case Con{Used{_, +taken}, rest}:
      Metric.same_inst(taken, inst) || is_used(rest, inst)

def same_used(a: List<&2, Used>, b: List<&2, Used>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{Used{+pa, +ia}, ra} Con{Used{+pb, +ib}, rb}:
      U32.is_eq(pa, pb) && Metric.same_inst(ia, ib) && same_used(ra, rb)
    case _ _:
      False{}

def same_back(a: Maybe<&2, Anchor.Point>, b: Maybe<&2, Anchor.Point>) -> Bool:
  match a b:
    case None{} None{}:
      True{}
    case Some{Anchor.Point{+ia, _}} Some{Anchor.Point{+ib, _}}:
      Metric.same_inst(ia, ib)
    case _ _:
      False{}

# The paths of one set of visited stops that remember the same things, which one relaxation serves.
type Class is Data:
  Class{used: List<&2, Used>, back: Maybe<&2, Anchor.Point>, paths: List<&2, Path>}

# The classes with the path in its class (ahead of the class's earlier paths), a new last class when it has none.
def joined(classes: List<&2, Class>, +path: Path) -> List<&2, Class>:
  match classes path:
    case Nil{} PStop{_, _, _, +used, +back}:
      [Class{used, back, [path]}]
    case Con{Class{+used, +back, +paths}, +rest} PStop{_, _, _, +mine, +own}:
      Bool.pick(List<&2, Class>, same_used(used, mine) && same_back(back, own), Class{used, back, path <> paths} <> rest, Class{used, back, paths} <> joined(rest, path))
    case other PStart{}:
      other

def in_path_order(classes: List<&2, Class>) -> List<&2, Class>:
  match classes:
    case Nil{}:
      Nil{}
    case Con{Class{+used, +back, +paths}, rest}:
      Class{used, back, List.reverse(&2, Path, paths)} <> in_path_order(rest)

def grouped(paths: List<&2, Path>, classes: List<&2, Class>) -> List<&2, Class>:
  match paths:
    case Nil{}:
      in_path_order(classes)
    case Con{+path, rest}:
      grouped(rest, joined(classes, path))

def any_set(masks: List<&2, U32>) -> Bool:
  match masks:
    case Nil{}:
      False{}
    case Con{+mask, rest}:
      Bool.not(U32.is_zero(mask)) || any_set(rest)

# Whether some path of the route remembers something: two of its points could take the same instance, or it has a
# back_to stop.
def is_tracked(+shape: Shape) -> Bool:
  match shape:
    case Shape{_, _, _, +conflicts, _, +back}:
      Maybe.is_some(&2, Return, back) || any_set(conflicts)

# The classes of the paths, in the order their first paths come, each with its paths in order; a route that
# remembers nothing has one class.
def classes_of(tracked: Bool, +paths: List<&2, Path>) -> List<&2, Class>:
  match tracked paths:
    case _ Nil{}:
      Nil{}
    case True{} _:
      grouped(paths, Nil{})
    case False{} _:
      [Class{Nil{}, None{}, paths}]

def parent_at(+paths: List<&2, Path>, +seed: U32) -> Path:
  Maybe.default(&2, Path, List.get(&2, Path, paths, U32.to_nat(seed)), PStart{})

def unmet(sets: List<&2, List<&2, Used>>, +inst: FilterWorld.Inst) -> List<&2, List<&2, Used>>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{+set, rest}:
      +tail = unmet(rest, inst)
      Bool.pick(List<&2, List<&2, Used>>, is_used(set, inst), tail, set <> tail)

def outside(used: List<&2, Used>, +avoid: List<&2, Used>) -> List<&2, Used>:
  match used:
    case Nil{}:
      Nil{}
    case Con{Used{+point, +inst}, rest}:
      +tail = outside(rest, avoid)
      Bool.pick(List<&2, Used>, is_used(avoid, inst), tail, Used{point, inst} <> tail)

def first_outside(sets: List<&2, List<&2, Used>>, +avoid: List<&2, Used>) -> List<&2, Used>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{+set, _}:
      outside(set, avoid)

# Whether one of `tries` (the first set's instances outside `avoid`) and at most `budget` - 1 more instances outside
# `avoid` meet every set.
def hit(+budget: Nat, tries: List<&2, Used>, +sets: List<&2, List<&2, Used>>, +avoid: List<&2, Used>) -> Bool:
  match budget tries:
    case 1n+left Con{Used{_, +inst}, rest}:
      +open = unmet(sets, inst)
      List.any.if(u => hit(budget, rest, sets, avoid), List.is_empty(&2, List<&2, Used>, open) || hit(left, first_outside(open, avoid), open, avoid))
    case _ _:
      False{}

# Whether at most `budget` instances outside `avoid` meet every set.
def meets(+sets: List<&2, List<&2, Used>>, +avoid: List<&2, Used>, +budget: Nat) -> Bool:
  List.is_empty(&2, List<&2, Used>, sets) || hit(budget, first_outside(sets, avoid), sets, avoid)

def start_of(used: List<&2, Used>) -> Maybe<&2, FilterWorld.Inst>:
  match used:
    case Nil{}:
      None{}
    case Con{Used{+point, +inst}, rest}:
      Bool.pick(Maybe<&2, FilterWorld.Inst>, U32.is_zero(point), Some{inst}, start_of(rest))

def same_start(a: Maybe<&2, FilterWorld.Inst>, b: Maybe<&2, FilterWorld.Inst>) -> Bool:
  match a b:
    case None{} None{}:
      True{}
    case Some{+ia} Some{+ib}:
      Metric.same_inst(ia, ib)
    case _ _:
      False{}

# What the kept paths that can stand in for a path remember: those with its back_to instance and its remembered
# start (the end may be the start's instance, so paths that remember different starts never stand in for each other).
def peers(kept: List<&2, Path>, +used: List<&2, Used>, +back: Maybe<&2, Anchor.Point>) -> List<&2, List<&2, Used>>:
  match kept:
    case Nil{}:
      Nil{}
    case Con{PStop{_, _, _, +theirs, +other}, rest}:
      +tail = peers(rest, used, back)
      Bool.pick(List<&2, List<&2, Used>>, same_back(other, back) && same_start(start_of(theirs), start_of(used)), theirs <> tail, tail)
    case Con{PStart{}, rest}:
      peers(rest, used, back)

# Whether some way of finishing the route can use the path and none of the kept ones: `budget` instances that the path
# does not remember, at least one of them remembered by each kept peer.
def is_needed(+path: Path, +kept: List<&2, Path>, +budget: Nat) -> Bool:
  match path:
    case PStop{_, _, _, +used, +back}:
      meets(peers(kept, used, back), used, budget)
    case PStart{}:
      False{}

# The needed paths among those of one instance, cheapest first.
def representative(cheapest_first: List<&2, Path>, +budget: Nat, +kept: List<&2, Path>) -> List<&2, Path>:
  match cheapest_first:
    case Nil{}:
      List.reverse(&2, Path, kept)
    case Con{+path, rest}:
      representative(rest, budget, Bool.pick(List<&2, Path>, is_needed(path, kept, budget), path <> kept, kept))

def no_dearer(a: Path, b: Path) -> Bool:
  Bool.not(Metric.cost_lt(path_cost(b), path_cost(a)))

def path_used(+p: Path) -> List<&2, Used>:
  match p:
    case PStop{_, _, _, +used, _}:
      used
    case PStart{}:
      Nil{}

def kept_sets(kept: List<&2, Path>) -> List<&2, List<&2, Used>>:
  match kept:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      path_used(p) <> kept_sets(rest)

def in_all(paths: List<&2, Path>, +inst: FilterWorld.Inst) -> Bool:
  match paths:
    case Nil{}:
      True{}
    case Con{+p, rest}:
      is_used(path_used(p), inst) && in_all(rest, inst)

def shared(used: List<&2, Used>, +paths: List<&2, Path>) -> List<&2, Used>:
  match used:
    case Nil{}:
      Nil{}
    case Con{Used{+point, +inst}, rest}:
      +tail = shared(rest, paths)
      Bool.pick(List<&2, Used>, in_all(paths, inst), Used{point, inst} <> tail, tail)

def alike(paths: List<&2, Path>, +back: Maybe<&2, Anchor.Point>, +start: Maybe<&2, FilterWorld.Inst>) -> Bool:
  match paths:
    case Nil{}:
      True{}
    case Con{PStop{_, _, _, +used, +own}, rest}:
      same_back(own, back) && same_start(start_of(used), start) && alike(rest, back, start)
    case Con{PStart{}, _}:
      False{}

def cheapest_at(paths: List<&2, Path>, +i: U32, +best: U32, +least: Metric.Cost) -> U32:
  match paths:
    case Nil{}:
      best
    case Con{+p, rest}:
      +cheaper = Metric.cost_lt(path_cost(p), least)
      cheapest_at(rest, (i + 1 : U32), Bool.pick(U32, cheaper, i, best), Bool.pick(Metric.Cost, cheaper, path_cost(p), least))

# The paths still to take and the needed ones kept so far, the last kept first.
type Taking is Data:
  Taking{rest: List<&2, Path>, kept: List<&2, Path>}

def taken(open: Bool, +rest: List<&2, Path>, +budget: Nat, +kept: List<&2, Path>) -> Taking:
  match open:
    case False{}:
      Taking{Nil{}, kept}
    case True{}:
      +i = cheapest_at(rest, 0, 0, Metric.Unreached{})
      +path = parent_at(rest, i)
      Taking{List.append(&2, Path, List.take(&2, Path, rest, U32.to_nat(i)), List.drop(&2, Path, rest, U32.to_nat((i + 1 : U32)))),
        Bool.pick(List<&2, Path>, is_needed(path, kept, budget), path <> kept, kept)}

# The needed paths, as representative takes them cheapest first: up to `tries` times the cheapest (the first on ties)
# while a path that remembers `common` could still be needed, then the rest sorted.
def chosen(+tries: Nat, taking: Taking, +budget: Nat, +common: List<&2, Used>) -> List<&2, Path>:
  match tries taking:
    case _ Taking{Nil{}, +kept}:
      List.reverse(&2, Path, kept)
    case 0n Taking{Con{+first, +others}, +kept}:
      representative(List.sort(~Path, ~no_dearer, first <> others), budget, kept)
    case 1n+left Taking{Con{+first, +others}, +kept}:
      chosen(left, taken(meets(kept_sets(kept), common, budget), first <> others, budget, kept), budget, common)

# A family whose paths share their back_to instance and remembered start has every kept path as a peer of every
# other, and none is needed once the kept ones leave no way to finish that avoids what all of them remember.
def settled(family: List<&2, Path>, +budget: Nat) -> List<&2, Path>:
  match family:
    case Con{+only, Nil{}}:
      [only]
    case Con{PStop{+point, +cost, +parent, +used, +back}, +rest}:
      +several = {PStop{point, cost, parent, used, back} <> rest : List<&2, Path>}
      chosen(Bool.pick(Nat, alike(several, back, start_of(used)), 8n, 0n), Taking{several, Nil{}}, budget, shared(used, several))
    case several:
      representative(List.sort(~Path, ~no_dearer, several), budget, Nil{})

# What the paths reaching one stop from one set share: the stop's point, whether a point still to come could take
# its instance, and whether the back_to returns to it.
type Arrival is Data:
  Arrival{point: U32, keeps: Bool, marks: Bool}

def arrived(+target: Anchor.Point, +cost: Metric.Cost, +parent: Path, +carried: List<&2, Used>, +back: Maybe<&2, Anchor.Point>, arrival: Arrival) -> Path:
  match arrival:
    case Arrival{+point, +keeps, +marks}:
      PStop{target, cost, parent, Bool.pick(List<&2, Used>, keeps, List.append(&2, Used, carried, [Used{point, point_inst(target)}]), carried),
        Bool.pick(Maybe<&2, Anchor.Point>, marks, Some{target}, back)}

# The ways to reach one instance, class by class: a class's best one, unless it remembers the instance.
def candidates(classes: List<&2, Class>, carried: List<&2, List<&2, Used>>, firsts: List<&2, Metric.Relaxed>, +target: Anchor.Point, +arrival: Arrival) -> List<&2, Path>:
  match classes carried firsts:
    case Con{Class{+used, +back, +paths}, cs} Con{+kept, us} Con{Metric.Relaxed{+cost, +seed}, rs}:
      +tail = candidates(cs, us, rs, target, arrival)
      Bool.pick(List<&2, Path>, Metric.is_reached(cost) && Bool.not(is_used(used, point_inst(target))),
        arrived(target, cost, parent_at(paths, seed), kept, back, arrival) <> tail, tail)
    case _ _ _:
      Nil{}

def firsts(columns: List<&2, List<&2, Metric.Relaxed>>) -> List<&2, Metric.Relaxed>:
  match columns:
    case Nil{}:
      Nil{}
    case Con{+column, rest}:
      Maybe.default(&2, Metric.Relaxed, List.head(&2, Metric.Relaxed, column), Metric.unreached()) <> firsts(rest)

def dropped(columns: List<&2, List<&2, Metric.Relaxed>>, +n: Nat) -> List<&2, List<&2, Metric.Relaxed>>:
  match columns:
    case Nil{}:
      Nil{}
    case Con{+column, rest}:
      List.drop(&2, Metric.Relaxed, column, n) <> dropped(rest, n)

# The paths that reach the instances of one stop, instance by instance: `columns` holds each class's relaxation of them.
def arrivals(points: List<&2, Anchor.Point>, +columns: List<&2, List<&2, Metric.Relaxed>>, +classes: List<&2, Class>, +carried: List<&2, List<&2, Used>>, +arrival: Arrival, +budget: Nat, acc: List<&2, Path>) -> List<&2, Path>:
  match points:
    case Nil{}:
      List.reverse(&2, Path, acc)
    case Con{+target, rest}:
      arrivals(rest, dropped(columns, 1n), classes, carried, arrival, budget,
        List.reverse.go(&2, Path, settled(candidates(classes, carried, firsts(columns), target, arrival), budget), acc))

def carried_over(classes: List<&2, Class>, +shape: Shape, +pending: U32) -> List<&2, List<&2, Used>>:
  match classes:
    case Nil{}:
      Nil{}
    case Con{Class{+used, _, _}, rest}:
      remembered(used, shape, pending) <> carried_over(rest, shape, pending)

def is_target(back: Maybe<&2, Return>, +k: U32) -> Bool:
  match back:
    case None{}:
      False{}
    case Some{Return{_, +target}}:
      U32.is_eq(target, k)

def arrival_at(+shape: Shape, +k: U32, +pending: U32) -> Arrival:
  match shape:
    case Shape{_, _, _, _, _, +back}:
      Arrival{(k + 1 : U32), Bool.not(U32.is_zero((conflicts_of(shape, (k + 1 : U32)) .&. pending : U32))), is_target(back, k)}

# The paths a relaxation from one set adds to the frontier of one bigger set.
type Growth is Data:
  Growth{mask: U32, paths: List<&2, Path>}

def stop_growth(+shape: Shape, +k: U32, +grown: U32, +points: List<&2, Anchor.Point>, +columns: List<&2, List<&2, Metric.Relaxed>>, +classes: List<&2, Class>) -> Growth:
  +pending = ahead(shape, grown)
  Growth{grown, arrivals(points, columns, classes, carried_over(classes, shape, pending), arrival_at(shape, k, pending), picks_left(shape, pending), Nil{})}

# Stop by stop, the paths that reach the next stops of one set from its classes.
def growths(ks: List<&2, U32>, +columns: List<&2, List<&2, Metric.Relaxed>>, +classes: List<&2, Class>, +shape: Shape, +stops: List<&2, List<&2, Anchor.Point>>, +mask: U32) -> List<&2, Growth>:
  match ks:
    case Nil{}:
      Nil{}
    case Con{+k, rest}:
      +points = stop_points(stops, k)
      stop_growth(shape, k, (mask .|. (1 << U32.to_nat(k)) : U32), points, columns, classes)
        <> growths(rest, dropped(columns, List.length(&2, Anchor.Point, points)), classes, shape, stops, mask)

# The paths that take the back_to instance again, class by class.
def returned(classes: List<&2, Class>, columns: List<&2, List<&2, Metric.Relaxed>>, +shape: Shape, +pending: U32) -> List<&2, Path>:
  match classes columns:
    case Con{Class{+used, Some{+target}, +paths}, cs} Con{Con{Metric.Relaxed{+cost, +seed}, _}, rs}:
      +tail = returned(cs, rs, shape, pending)
      Bool.pick(List<&2, Path>, Metric.is_reached(cost), PStop{target, cost, parent_at(paths, seed), remembered(used, shape, pending), None{}} <> tail, tail)
    case Con{_, cs} Con{_, rs}:
      returned(cs, rs, shape, pending)
    case _ _:
      Nil{}

def returns_next(back: Maybe<&2, Return>, next: List<&2, U32>) -> Bool:
  match back next:
    case Some{Return{+stop, _}} Con{+k, _}:
      U32.is_eq(stop, k)
    case _ _:
      False{}

def shape_back(+shape: Shape) -> Maybe<&2, Return>:
  match shape:
    case Shape{_, _, _, _, _, +back}:
      back

# One relaxation: the paths of a class and the instances they may reach next, each from a path that does not end on
# it when `exclude_self`.
type Task is Data:
  Task{paths: List<&2, Path>, targets: List<&2, Anchor.Point>, exclude_self: Bool}

def back_target(back: Maybe<&2, Anchor.Point>) -> List<&2, Anchor.Point>:
  match back:
    case None{}:
      Nil{}
    case Some{+target}:
      [target]

def class_tasks(classes: List<&2, Class>, +returning: Bool, +targets: List<&2, Anchor.Point>, +exclude_self: Bool) -> List<&2, Task>:
  match classes:
    case Nil{}:
      Nil{}
    case Con{Class{_, +back, +paths}, rest}:
      Task{paths, Bool.pick(List<&2, Anchor.Point>, returning, back_target(back), targets), exclude_self} <> class_tasks(rest, returning, targets, exclude_self)

def reached_tasks(classes: List<&2, Class>, +next: List<&2, U32>, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +exclude_self: Bool) -> List<&2, Task>:
  match classes:
    case Nil{}:
      Nil{}
    case Con{+first, +rest}:
      class_tasks(first <> rest, returns_next(shape_back(shape), next), targets_of(next, places), exclude_self)

# The metric the relaxations run in, the length past which a route is of no use, and, per place (the stops, then the
# route's end), the first place with its instances in its order, whose rows serve it.
type Search is Data:
  Search{space: Relax.Space, bound: Maybe<&2, Walk.Length>, row_stops: List<&2, U32>}

def relaxed_task(+search: Search, +task: Task) -> List<&2, Metric.Relaxed>:
  match search task:
    case Search{+space, +bound, _} Task{+paths, +targets, +exclude_self}:
      Relax.relax(space, sources_of(paths), targets, exclude_self, bound)

def relax_task(search: Search, task: Task) -> List<&2, Metric.Relaxed>:
  relaxed_task(search, task)

def search_bound(+search: Search) -> Maybe<&2, Walk.Length>:
  match search:
    case Search{_, +bound, _}:
      bound

def row_stop(+search: Search, +place: U32) -> U32:
  match search:
    case Search{_, _, +row_stops}:
      mask_at(row_stops, place)

def search_zero(+search: Search) -> Metric.Cost:
  match search:
    case Search{+space, _, _}:
      Relax.zero(space)

def is_rowing(+search: Search) -> Bool:
  match search:
    case Search{_, _, +row_stops}:
      Bool.not(List.is_empty(&2, U32, row_stops))

def is_walked(+space: Relax.Space) -> Bool:
  match space:
    case Relax.Space{+walk, _, _}:
      walk

def same_points(a: List<&2, Anchor.Point>, b: List<&2, Anchor.Point>, same: Bool) -> Bool:
  match a b same:
    case _ _ False{}:
      False{}
    case Nil{} Nil{} True{}:
      True{}
    case Con{Anchor.Point{+ia, _}, ra} Con{Anchor.Point{+ib, _}, rb} True{}:
      same_points(ra, rb, Metric.same_inst(ia, ib))
    case _ _ True{}:
      False{}

def first_same(places: List<&2, List<&2, Anchor.Point>>, +points: List<&2, Anchor.Point>, +place: U32) -> U32:
  match places:
    case Nil{}:
      place
    case Con{+candidate, rest}:
      Bool.pick(U32, same_points(candidate, points, True{}), place, first_same(rest, points, (place + 1 : U32)))

def first_sames(places: List<&2, List<&2, Anchor.Point>>, +all: List<&2, List<&2, Anchor.Point>>) -> List<&2, U32>:
  match places:
    case Nil{}:
      Nil{}
    case Con{+points, rest}:
      first_same(all, points, 0) <> first_sames(rest, all)

def row_stops(rowing: Bool, +places: List<&2, List<&2, Anchor.Point>>) -> List<&2, U32>:
  match rowing:
    case True{}:
      first_sames(places, places)
    case False{}:
      Nil{}

# The walking distances from an instance to every instance of a place. Walk lengths are exact, so a path's cost plus
# its last instance's row is what relaxing from the path gives. A row relaxed under a bound starts at `floor`, the
# least cost of the paths it was relaxed for, and holds every instance a path of that cost or more reaches within
# the bound.
type Row is Data:
  Row{inst: FilterWorld.Inst, stop: U32, floor: Metric.Cost, reach: List<&2, Metric.Relaxed>}

# A row still to relax: from this instance, at the least cost of the paths that end on it, to the instances of that
# place.
type Want is Data:
  Want{point: Anchor.Point, stop: U32, least: Metric.Cost}

def no_row() -> Row:
  Row{Metric.none_inst(), 0, Metric.Unreached{}, Nil{}}

def row_after(rows: List<&2, Row>, found: Bool, +row: Row, +inst: FilterWorld.Inst, +stop: U32) -> Maybe<&2, Row>:
  match rows found:
    case _ True{}:
      Some{row}
    case Nil{} False{}:
      None{}
    case Con{Row{+from, +to, +floor, +reach}, rest} False{}:
      row_after(rest, U32.is_eq(to, stop) && Metric.same_inst(from, inst), Row{from, to, floor, reach}, inst, stop)

# The newest row from the instance to the place, which is the one with the lowest floor.
def row_at(+rows: List<&2, Row>, +inst: FilterWorld.Inst, +stop: U32) -> Maybe<&2, Row>:
  row_after(rows, False{}, no_row(), inst, stop)

def row_reach(row: Maybe<&2, Row>) -> List<&2, Metric.Relaxed>:
  match row:
    case None{}:
      Nil{}
    case Some{Row{_, _, _, +reach}}:
      reach

def serves(row: Maybe<&2, Row>, +least: Metric.Cost) -> Bool:
  match row:
    case None{}:
      False{}
    case Some{Row{_, _, +floor, _}}:
      Bool.not(Metric.cost_lt(least, floor))

def reaching(cost: Metric.Cost, step: Metric.Cost) -> Metric.Cost:
  match cost step:
    case Metric.Walk{+so_far} Metric.Walk{+more}:
      Metric.Walk{Walk.plus(so_far, more)}
    case _ _:
      Metric.Unreached{}

def is_past(+cost: Metric.Cost, bound: Maybe<&2, Walk.Length>) -> Bool:
  match cost bound:
    case Metric.Walk{+length} Some{+limit}:
      U32.is_eq(Walk.compare(length, limit), 2)
    case _ _:
      False{}

def cheapest_reach(costs: List<&2, Metric.Cost>, steps: List<&2, Metric.Relaxed>, +bound: Maybe<&2, Walk.Length>, +seed: U32, +best: Metric.Relaxed) -> Metric.Relaxed:
  match costs steps best:
    case Con{+cost, cs} Con{Metric.Relaxed{+step, _}, ss} Metric.Relaxed{+least, +from}:
      +total = reaching(cost, step)
      cheapest_reach(cs, ss, bound, (seed + 1 : U32), Bool.pick(Metric.Relaxed, Metric.cost_lt(total, least) && Bool.not(is_past(total, bound)), Metric.Relaxed{total, seed}, Metric.Relaxed{least, from}))
    case _ _ other:
      other

# What relaxing paths together to `n` instances gives, from the paths' costs and their last instances' rows: per
# instance the cheapest cost plus distance and its path (the first on ties), unreached when none is within the bound.
def combined(n: Nat, +costs: List<&2, Metric.Cost>, +rows: List<&2, List<&2, Metric.Relaxed>>, +bound: Maybe<&2, Walk.Length>) -> List<&2, Metric.Relaxed>:
  match n:
    case 0n:
      Nil{}
    case 1n+left:
      cheapest_reach(costs, firsts(rows), bound, 0, Metric.unreached()) <> combined(left, costs, dropped(rows, 1n), bound)

def path_costs(paths: List<&2, Path>) -> List<&2, Metric.Cost>:
  match paths:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      path_cost(p) <> path_costs(rest)

def path_rows(paths: List<&2, Path>, +rows: List<&2, Row>, +stop: U32) -> List<&2, List<&2, Metric.Relaxed>>:
  match paths:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      row_reach(row_at(rows, point_inst(path_point(p)), stop)) <> path_rows(rest, rows, stop)

def rowed_column(next: List<&2, U32>, +paths: List<&2, Path>, +search: Search, +places: List<&2, List<&2, Anchor.Point>>, +rows: List<&2, Row>) -> List<&2, Metric.Relaxed>:
  match next:
    case Nil{}:
      Nil{}
    case Con{+k, rest}:
      +points = stop_points(places, k)
      List.append(&2, Metric.Relaxed, combined(List.length(&2, Anchor.Point, points), path_costs(paths), path_rows(paths, rows, row_stop(search, k)), search_bound(search)),
        rowed_column(rest, paths, search, places, rows))

def rowed_columns(classes: List<&2, Class>, +next: List<&2, U32>, +search: Search, +places: List<&2, List<&2, Anchor.Point>>, +rows: List<&2, Row>) -> List<&2, List<&2, Metric.Relaxed>>:
  match classes:
    case Nil{}:
      Nil{}
    case Con{Class{_, _, +paths}, rest}:
      rowed_column(next, paths, search, places, rows) <> rowed_columns(rest, next, search, places, rows)

# A last instance of some paths and the least of their costs.
type Spot is Data:
  Spot{point: Anchor.Point, least: Metric.Cost}

def has_spot(spots: List<&2, Spot>, +inst: FilterWorld.Inst) -> Bool:
  match spots:
    case Nil{}:
      False{}
    case Con{Spot{Anchor.Point{+known, _}, _}, rest}:
      Metric.same_inst(known, inst) || has_spot(rest, inst)

def lowered(spots: List<&2, Spot>, +inst: FilterWorld.Inst, +cost: Metric.Cost) -> List<&2, Spot>:
  match spots:
    case Nil{}:
      Nil{}
    case Con{Spot{+point, +least}, rest}:
      Spot{point, Bool.pick(Metric.Cost, Metric.same_inst(point_inst(point), inst) && Metric.cost_lt(cost, least), cost, least)} <> lowered(rest, inst, cost)

# The distinct last instances of the paths, ahead of the seen ones, as long as there is room.
def last_spots(paths: List<&2, Path>, +seen: List<&2, Spot>, +room: Nat) -> List<&2, Spot>:
  match paths room:
    case Con{+p, rest} 1n+left:
      +known = has_spot(seen, point_inst(path_point(p)))
      last_spots(rest, Bool.pick(List<&2, Spot>, known, lowered(seen, point_inst(path_point(p)), path_cost(p)), Spot{path_point(p), path_cost(p)} <> seen), Bool.pick(Nat, known, room, left))
    case _ _:
      seen

def missing(spots: List<&2, Spot>, +stop: U32, +search: Search, +rows: List<&2, Row>) -> List<&2, Want>:
  match spots:
    case Nil{}:
      Nil{}
    case Con{Spot{+point, +least}, rest}:
      +tail = missing(rest, stop, search, rows)
      +start = Bool.pick(Metric.Cost, Maybe.is_some(&2, Walk.Length, search_bound(search)), least, search_zero(search))
      Bool.pick(List<&2, Want>, serves(row_at(rows, point_inst(point), stop), start), tail, Want{point, stop, start} <> tail)

def missing_rows(next: List<&2, U32>, +spots: List<&2, Spot>, +search: Search, +rows: List<&2, Row>) -> List<&2, Want>:
  match next:
    case Nil{}:
      Nil{}
    case Con{+k, rest}:
      List.append(&2, Want, missing(spots, row_stop(search, k), search, rows), missing_rows(rest, spots, search, rows))

def places_bits(places: List<&2, U32>) -> U32:
  match places:
    case Nil{}:
      0
    case Con{+place, rest}:
      ((1 << U32.to_nat(place)) .|. places_bits(rest) : U32)

def shares_rows(next: List<&2, U32>, +search: Search, +stop: U32) -> Bool:
  match next:
    case Nil{}:
      False{}
    case Con{+k, rest}:
      U32.is_eq(row_stop(search, k), stop) || shares_rows(rest, search, stop)

def later_shares(n: Nat, +search: Search, +taken: U32, +next: List<&2, U32>, +place: U32) -> Bool:
  match n:
    case 0n:
      False{}
    case 1n+left:
      (U32.is_zero(((taken >> U32.to_nat(place)) .&. 1 : U32)) && shares_rows(next, search, row_stop(search, place))) || later_shares(left, search, taken, next, (place + 1 : U32))

# Whether a place the route takes after `next` shares the rows of one of them.
def serves_later(+shape: Shape, +search: Search, +mask: U32, +next: List<&2, U32>) -> Bool:
  match shape:
    case Shape{+count, _, +ended, _, _, _}:
      later_shares(U32.to_nat((count + 1 : U32)), search, (mask .|. places_bits(next) .|. Bool.pick(U32, ended, 0, (1 << U32.to_nat(count) : U32)) : U32), next, 0)

# A set of visited stops with paths: the places they may take next, their classes, when the rows of their last
# instances take fewer relaxations than the classes, the rows still to relax, and whether its one class holds every
# path, which reaches each instance from the paths that do not end on it.
type Reached is Data:
  Reached{mask: U32, next: List<&2, U32>, classes: List<&2, Class>, rowed: Bool, wants: List<&2, Want>, exclude_self: Bool}

# Rows replace the relaxations of the classes when fewer rows are missing than there are classes, or as many when a
# later place shares them.
def planned(rowable: Bool, +shape: Shape, +search: Search, +rows: List<&2, Row>, +mask: U32, +next: List<&2, U32>, +classes: List<&2, Class>, +paths: List<&2, Path>) -> Reached:
  match rowable:
    case False{}:
      Reached{mask, next, classes, False{}, Nil{}, False{}}
    case True{}:
      +count = List.length(&2, Class, classes)
      +room = Nat.add(count, List.length(&2, Row, rows))
      +spots = last_spots(paths, Nil{}, 1n+room)
      +lacking = missing_rows(next, spots, search, rows)
      +short = List.length(&2, Want, lacking)
      +rowed = Nat.is_le(List.length(&2, Spot, spots), room) && (Nat.is_lt(short, count) || (Nat.is_eq(short, count) && serves_later(shape, search, mask, next)))
      Reached{mask, next, classes, rowed, Bool.pick(List<&2, Want>, rowed, lacking, Nil{}), False{}}

def alone_at(classes: List<&2, Class>, +point: U32, +back: Maybe<&2, Anchor.Point>) -> Bool:
  match classes:
    case Nil{}:
      True{}
    case Con{Class{Con{Used{+at, +inst}, Nil{}}, +own, Con{+p, Nil{}}}, rest}:
      U32.is_eq(at, point) && Metric.same_inst(inst, point_inst(path_point(p))) && same_back(own, back) && alone_at(rest, point, back)
    case Con{_, _}:
      False{}

def forgets(ks: List<&2, U32>, +shape: Shape, +count: U32, +mask: U32, +point: U32) -> Bool:
  match ks:
    case Nil{}:
      True{}
    case Con{+k, rest}:
      (k < count : U32) && U32.is_zero((conflicts_of(shape, point) .&. ahead(shape, (mask .|. (1 << U32.to_nat(k)) : U32)) : U32)) && forgets(rest, shape, count, mask, point)

# Every path of a set as one class, when each class is one path that remembers only the instance it ends on, all at one
# point and with one back_to instance, and no point still ahead after a step to a next stop conflicts with that point:
# the paths to an instance then remember the same, so the cheapest one that does not end on it is the only one kept.
def paired(classes: List<&2, Class>, +shape: Shape, +mask: U32, +next: List<&2, U32>, +paths: List<&2, Path>) -> Maybe<&2, Class>:
  match classes shape:
    case Con{Class{Con{Used{+point, +inst}, Nil{}}, +back, +own}, +rest} Shape{+count, _, _, _, _, _}:
      Bool.pick(Maybe<&2, Class>, alone_at(Class{[Used{point, inst}], back, own} <> rest, point, back) && forgets(next, shape, count, mask, point), Some{Class{Nil{}, back, paths}}, None{})
    case _ _:
      None{}

def reached_as(one: Maybe<&2, Class>, +grouped: Bool, +shape: Shape, +search: Search, +rows: List<&2, Row>, +mask: U32, +next: List<&2, U32>, +classes: List<&2, Class>, +paths: List<&2, Path>) -> Reached:
  match one:
    case Some{+all}:
      Reached{mask, next, [all], False{}, Nil{}, True{}}
    case None{}:
      planned(grouped, shape, search, rows, mask, next, classes, paths)

def reached_at(+shape: Shape, +search: Search, +rows: List<&2, Row>, +mask: U32, +next: List<&2, U32>, +paths: List<&2, Path>) -> Reached:
  +classes = classes_of(is_tracked(shape), paths)
  +grouped = is_rowing(search) && Nat.is_gt(List.length(&2, Class, classes), 1n) && Bool.not(returns_next(shape_back(shape), next))
  reached_as(Bool.pick(Maybe<&2, Class>, grouped, paired(classes, shape, mask, next, paths), None{}), grouped, shape, search, rows, mask, next, classes, paths)

def reached_all(masks: List<&2, U32>, +shape: Shape, +search: Search, +rows: List<&2, Row>, +frontier: List<&2, List<&2, Path>>) -> List<&2, Reached>:
  match masks:
    case Nil{}:
      Nil{}
    case Con{+mask, rest}:
      reached_at(shape, search, rows, mask, next_stops(shape, mask), frontier_at(frontier, mask)) <> reached_all(rest, shape, search, rows, frontier)

def group_tasks(sets: List<&2, Reached>, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>) -> List<&2, Task>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{Reached{_, _, _, True{}, _, _}, rest}:
      group_tasks(rest, shape, places)
    case Con{Reached{_, +next, +classes, False{}, _, +exclude_self}, rest}:
      List.append(&2, Task, reached_tasks(classes, next, shape, places, exclude_self), group_tasks(rest, shape, places))

def is_wanted(wants: List<&2, Want>, +inst: FilterWorld.Inst, +stop: U32) -> Bool:
  match wants:
    case Nil{}:
      False{}
    case Con{Want{Anchor.Point{+from, _}, +to, _}, rest}:
      (U32.is_eq(to, stop) && Metric.same_inst(from, inst)) || is_wanted(rest, inst, stop)

def wanted_from(wants: List<&2, Want>, +inst: FilterWorld.Inst, +stop: U32, +cost: Metric.Cost) -> List<&2, Want>:
  match wants:
    case Nil{}:
      Nil{}
    case Con{Want{+point, +to, +least}, rest}:
      Want{point, to, Bool.pick(Metric.Cost, U32.is_eq(to, stop) && Metric.same_inst(point_inst(point), inst) && Metric.cost_lt(cost, least), cost, least)} <> wanted_from(rest, inst, stop, cost)

# The known wants with these: each row once, from the least of its costs.
def with_wants(wants: List<&2, Want>, +known: List<&2, Want>) -> List<&2, Want>:
  match wants:
    case Nil{}:
      known
    case Con{Want{+point, +stop, +least}, rest}:
      with_wants(rest, Bool.pick(List<&2, Want>, is_wanted(known, point_inst(point), stop), wanted_from(known, point_inst(point), stop, least), List.append(&2, Want, known, [Want{point, stop, least}])))

def group_wants(sets: List<&2, Reached>, +known: List<&2, Want>) -> List<&2, Want>:
  match sets:
    case Nil{}:
      known
    case Con{Reached{_, _, _, _, +wants, _}, rest}:
      group_wants(rest, with_wants(wants, known))

def want_tasks(wants: List<&2, Want>, +places: List<&2, List<&2, Anchor.Point>>) -> List<&2, Task>:
  match wants:
    case Nil{}:
      Nil{}
    case Con{Want{+point, +stop, +least}, rest}:
      Task{[PStop{point, least, PStart{}, Nil{}, None{}}], stop_points(places, stop), False{}} <> want_tasks(rest, places)

def apart(relaxed: List<&2, Metric.Relaxed>, +paid: Metric.Cost) -> List<&2, Metric.Relaxed>:
  match relaxed paid:
    case Nil{} _:
      Nil{}
    case Con{Metric.Relaxed{Metric.Walk{+total}, +seed}, rest} Metric.Walk{+start}:
      Metric.Relaxed{Metric.Walk{Walk.minus(total, start)}, seed} <> apart(rest, paid)
    case Con{+other, rest} _:
      other <> apart(rest, paid)

# The rows the relaxations gave: the distances are the costs reached less the cost each row started at.
def rows_of(wants: List<&2, Want>, relaxed: List<&2, List<&2, Metric.Relaxed>>) -> List<&2, Row>:
  match wants relaxed:
    case Con{Want{+point, +stop, +least}, ws} Con{+reach, rs}:
      Row{point_inst(point), stop, least, apart(reach, least)} <> rows_of(ws, rs)
    case _ _:
      Nil{}

# What relaxing some sets gave: a column per class of the sets relaxed by class, in order, and every row known since.
type Relaxations is Data:
  Relaxations{columns: List<&2, List<&2, Metric.Relaxed>>, rows: List<&2, Row>}

# The classes of the sets and the rows they miss relax in parallel.
def relaxations(+sets: List<&2, Reached>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +rows: List<&2, Row>) -> Relaxations:
  +tasks = group_tasks(sets, shape, places)
  +wants = group_wants(sets, Nil{})
  +count = List.length(&2, Task, tasks)
  +relaxed = Par.map(~Task, ~List<&2, Metric.Relaxed>, ~Search, ~relax_task, search, List.append(&2, Task, tasks, want_tasks(wants, places)))
  Relaxations{List.take(&2, List<&2, Metric.Relaxed>, relaxed, count), List.append(&2, Row, rows_of(wants, List.drop(&2, List<&2, Metric.Relaxed>, relaxed, count)), rows)}

def set_columns(rowed: Bool, +classes: List<&2, Class>, +next: List<&2, U32>, +columns: List<&2, List<&2, Metric.Relaxed>>, +search: Search, +places: List<&2, List<&2, Anchor.Point>>, +rows: List<&2, Row>) -> List<&2, List<&2, Metric.Relaxed>>:
  match rowed:
    case True{}:
      rowed_columns(classes, next, search, places, rows)
    case False{}:
      List.take(&2, List<&2, Metric.Relaxed>, columns, List.length(&2, Class, classes))

def merged(gs: List<&2, Growth>, +frontier: List<&2, List<&2, Path>>) -> List<&2, List<&2, Path>>:
  match gs:
    case Nil{}:
      frontier
    case Con{Growth{+mask, +paths}, rest}:
      merged(rest, List.set(&2, List<&2, Path>, frontier, U32.to_nat(mask), List.append(&2, Path, frontier_at(frontier, mask), paths)))

def reached_growths(classes: List<&2, Class>, returning: Bool, +next: List<&2, U32>, +columns: List<&2, List<&2, Metric.Relaxed>>, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +mask: U32) -> List<&2, Growth>:
  match classes returning:
    case Nil{} _:
      Nil{}
    case Con{+first, +rest} True{}:
      +grown = (mask .|. (1 << U32.to_nat(Maybe.default(&2, U32, List.head(&2, U32, next), 0))) : U32)
      [Growth{grown, returned(first <> rest, columns, shape, ahead(shape, grown))}]
    case Con{+first, +rest} False{}:
      growths(next, columns, first <> rest, shape, places, mask)

# Appends, set by set, the paths its classes reach: from their relaxations (`columns`, one per class, in class order)
# or from their rows.
def grown(sets: List<&2, Reached>, +columns: List<&2, List<&2, Metric.Relaxed>>, +rows: List<&2, Row>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +frontier: List<&2, List<&2, Path>>) -> List<&2, List<&2, Path>>:
  match sets:
    case Nil{}:
      frontier
    case Con{Reached{+mask, +next, +classes, +rowed, _, _}, rest}:
      grown(rest, List.drop(&2, List<&2, Metric.Relaxed>, columns, Bool.pick(Nat, rowed, 0n, List.length(&2, Class, classes))), rows, search, shape, places,
        merged(reached_growths(classes, returns_next(shape_back(shape), next), next, set_columns(rowed, classes, next, columns, search, places, rows), shape, places, mask), frontier))

def cleared(masks: List<&2, U32>, +frontier: List<&2, List<&2, Path>>) -> List<&2, List<&2, Path>>:
  match masks:
    case Nil{}:
      frontier
    case Con{+mask, rest}:
      cleared(rest, List.set(&2, List<&2, Path>, frontier, U32.to_nat(mask), Nil{}))

# The frontier of every set of visited stops, and the rows relaxed so far.
type Progress is Data:
  Progress{frontier: List<&2, List<&2, Path>>, rows: List<&2, Row>}

def group_grown(found: Relaxations, +sets: List<&2, Reached>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +frontier: List<&2, List<&2, Path>>) -> Progress:
  match found:
    case Relaxations{+columns, +rows}:
      Progress{grown(sets, columns, rows, search, shape, places, frontier), rows}

def group_run(+sets: List<&2, Reached>, +masks: List<&2, U32>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +frontier: List<&2, List<&2, Path>>, +rows: List<&2, Row>) -> Progress:
  group_grown(relaxations(sets, search, shape, places, rows), sets, search, shape, places, cleared(masks, frontier))

# The sets of one size relax in parallel (each reads only frontiers of its own size, final by then); their paths are
# appended in set order, then class order, as a sequential loop appends them.
def run_group(+masks: List<&2, U32>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, progress: Progress) -> Progress:
  match progress:
    case Progress{+frontier, +rows}:
      group_run(reached_all(masks, shape, search, rows, frontier), masks, search, shape, places, frontier, rows)

def run_groups(groups: List<&2, List<&2, U32>>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, progress: Progress) -> Progress:
  match groups:
    case Nil{}:
      progress
    case Con{+masks, rest}:
      run_groups(rest, search, shape, places, run_group(masks, search, shape, places, progress))

def size_groups(n: Nat, +size: U32, +count: U32, +fixed: Bool) -> List<&2, List<&2, U32>>:
  match n:
    case 0n:
      Nil{}
    case 1n+k:
      Bool.pick(List<&2, U32>, fixed, [((1 << U32.to_nat(size)) - 1 : U32)], masks_of_size(64n, size, 0, ((1 << U32.to_nat(count)) - 1 : U32)))
        <> size_groups(k, (size + 1 : U32), count, fixed)

def cheapest(paths: List<&2, Path>, +best: Path) -> Path:
  match paths:
    case Nil{}:
      best
    case Con{+p, rest}:
      cheapest(rest, Bool.pick(Path, Metric.cost_lt(path_cost(p), path_cost(best)), p, best))

def first_path(+paths: List<&2, Path>) -> Maybe<&2, Path>:
  match paths:
    case Nil{}:
      None{}
    case Con{+p, rest}:
      Some{cheapest(rest, p)}

type Best is Data:
  Best{cost: Metric.Cost, seed: U32, target: U32}

def best_target(relaxed: List<&2, Metric.Relaxed>, +i: U32, +best: Best) -> Best:
  match relaxed best:
    case Con{Metric.Relaxed{+cost, +seed}, rest} Best{+bc, +bs, +bt}:
      best_target(rest, (i + 1 : U32), Bool.pick(Best, Metric.cost_lt(cost, bc), Best{cost, seed, i}, Best{bc, bs, bt}))
    case _ other:
      other

# The target reached most cheaply (the first on ties), or none when every target is unreached.
def argmin(relaxed: List<&2, Metric.Relaxed>) -> Best:
  best_target(relaxed, 0, Best{Metric.Unreached{}, 0, 0})

# The cheapest way found to end a route: the end, its cost, and the path it continues (by position in `paths`).
type Closing is Data:
  Closing{cost: Metric.Cost, end: Anchor.Point, seed: U32, paths: List<&2, Path>}

def closing_cost(+closing: Closing) -> Metric.Cost:
  match closing:
    case Closing{+cost, _, _, _}:
      cost

def class_closing(ends: List<&2, Anchor.Point>, relaxed: List<&2, Metric.Relaxed>, +used: List<&2, Used>, +paths: List<&2, Path>, +best: Closing) -> Closing:
  match ends relaxed:
    case Con{+end, es} Con{Metric.Relaxed{+cost, +seed}, rs}:
      class_closing(es, rs, used, paths, Bool.pick(Closing, Metric.cost_lt(cost, closing_cost(best)) && Bool.not(is_used(used, point_inst(end))), Closing{cost, end, seed, paths}, best))
    case _ _:
      best

# Class by class and end by end, the cheapest end that its class does not remember (the first on ties).
def closing(classes: List<&2, Class>, columns: List<&2, List<&2, Metric.Relaxed>>, +ends: List<&2, Anchor.Point>, +best: Closing) -> Closing:
  match classes columns:
    case Con{Class{+used, _, +paths}, cs} Con{+relaxed, rs}:
      closing(cs, rs, ends, class_closing(ends, relaxed, used, paths, best))
    case _ _:
      best

def closed(found: Closing) -> Maybe<&2, Path>:
  match found:
    case Closing{+cost, +end, +seed, +paths}:
      Bool.pick(Maybe<&2, Path>, Metric.is_reached(cost), Some{PStop{end, cost, parent_at(paths, seed), Nil{}, None{}}}, None{})

def closed_set(found: Relaxations, set: Reached, +search: Search, +places: List<&2, List<&2, Anchor.Point>>, +ends: List<&2, Anchor.Point>) -> Maybe<&2, Path>:
  match found set:
    case Relaxations{+columns, +rows} Reached{_, +next, +classes, +rowed, _, _}:
      closed(closing(classes, set_columns(rowed, classes, next, columns, search, places, rows), ends, Closing{Metric.Unreached{}, Anchor.Point{Metric.none_inst(), None{}}, 0, Nil{}}))

def close_set(+set: Reached, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +rows: List<&2, Row>, +ends: List<&2, Anchor.Point>) -> Maybe<&2, Path>:
  closed_set(relaxations([set], search, shape, places, rows), set, search, places, ends)

def close_with(to: Maybe<&2, List<&2, Anchor.Point>>, +search: Search, +shape: Shape, +places: List<&2, List<&2, Anchor.Point>>, +count: U32, progress: Progress) -> Maybe<&2, Path>:
  match to progress:
    case None{} Progress{+frontier, _}:
      first_path(frontier_at(frontier, ((1 << U32.to_nat(count)) - 1 : U32)))
    case Some{+ends} Progress{+frontier, +rows}:
      +full = ((1 << U32.to_nat(count)) - 1 : U32)
      close_set(reached_at(shape, search, rows, full, [count], frontier_at(frontier, full)), search, shape, places, rows, ends)

def start_paths(points: List<&2, Anchor.Point>, +zero: Metric.Cost, +remembers: Bool) -> List<&2, Path>:
  match points:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      PStop{p, zero, PStart{}, Bool.pick(List<&2, Used>, remembers, [Used{0, point_inst(p)}], Nil{}), None{}} <> start_paths(rest, zero, remembers)

def empty_frontier(n: Nat) -> List<&2, List<&2, Path>>:
  match n:
    case 0n:
      Nil{}
    case 1n+k:
      Nil{} <> empty_frontier(k)

# The last stop of the shortest route from `from` through every stop (to `to` when given), or None; with a bound, a
# route longer than it may come out None. `stops` holds the instances of each stop (none for the back_to stop).
def shortest(+s: Relax.Space, +from: List<&2, Anchor.Point>, +stops: List<&2, List<&2, Anchor.Point>>, +to: Maybe<&2, List<&2, Anchor.Point>>, +shape: Shape, +bound: Maybe<&2, Walk.Length>) -> Maybe<&2, Path>:
  match shape:
    case Shape{+count, +fixed, _, _, _, _}:
      +places = List.append(&2, List<&2, Anchor.Point>, stops, [Maybe.default(&2, List<&2, Anchor.Point>, to, Nil{})])
      +search = {Search{s, bound, row_stops(is_tracked(shape) && is_walked(s), places)} : Search}
      +remembers = Bool.not(U32.is_zero((conflicts_of(shape, 0) .&. ahead(shape, 0) : U32)))
      +frontier = List.set(&2, List<&2, Path>, empty_frontier(128n), 0n, start_paths(from, Relax.zero(s), remembers))
      close_with(to, search, shape, places, count, run_groups(size_groups(U32.to_nat(count), 0, count, fixed), search, shape, places, Progress{frontier, Nil{}}))

def unwound(p: Path, +acc: List<&2, Anchor.Point>) -> List<&2, Anchor.Point>:
  match p:
    case PStart{}:
      acc
    case PStop{+point, _, parent, _, _}:
      unwound(parent, point <> acc)

# The instances of a route, first stop first.
def unwind(+p: Path) -> List<&2, Anchor.Point>:
  unwound(p, Nil{})
