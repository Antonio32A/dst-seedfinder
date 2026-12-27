import Base
import ../filters/world.bend as FilterWorld
import ../filters/anchor.bend as Anchor
import ../filters/metric.bend as Metric
import ../filters/walk.bend as Walk
import ../filters/walking.bend as Walking
import ../filters/relax.bend as Relax
import ../filters/routes.bend as Routes
import ../filters/rules.bend as Rules
import ../filters/checks.bend as Checks
import ../f64/repr.bend as F64Repr
import ../data/builds.bend as Builds

# What a route's paths remember so that it takes no instance twice (docs/config.md section 4 E): which of its points
# must take different instances, in which order its stops are tried, and which ways to an instance are kept.

def one() -> Rules.Stop:
  Rules.Among{[1]}

# Points 0 (start) to count + 1 (end): the stops on prefab 1 conflict with each other and each is the twin of the
# ones before it; a start and an end on one prefab do not conflict; sets that only overlap conflict but are no twins.
law route_shape_of_shared_prefabs:
  {(Checks.route_shape([0], [one(), one(), Rules.Among{[2]}, one()], None{}, False{}), Checks.route_shape([1], [one()], Some{[1]}, True{}),
    Checks.route_shape([0], [Rules.Among{[1, 2]}, Rules.Among{[2]}], None{}, False{}), Checks.route_shape([0], [Rules.Among{[3]}, Rules.Among{[4]}, Rules.Back{0}], None{}, True{}))
    == (Routes.Shape{4, False{}, False{}, [0, 20, 18, 0, 6, 0], [0, 1, 0, 3], None{}}, Routes.Shape{1, True{}, True{}, [2, 5, 2], [0], None{}},
      Routes.Shape{2, False{}, False{}, [0, 4, 2, 0], [0, 0], None{}}, Routes.Shape{3, True{}, False{}, [0, 0, 0, 0, 0], [0, 0, 0], Some{Routes.Return{2, 0}}})
    : Routes.Shape & Routes.Shape & Routes.Shape & Routes.Shape}

def route_shape_of_shared_prefabs():
  {==}

# Stops are twins when their prefab sets are equal, in any order; a set within another is no twin.
law route_twins_have_equal_sets:
  {(Checks.route_shape([0], [Rules.Among{[2]}, Rules.Among{[1, 2]}], None{}, False{}), Checks.route_shape([0], [Rules.Among{[1, 2]}, Rules.Among{[2, 1]}], None{}, False{}))
    == (Routes.Shape{2, False{}, False{}, [0, 4, 2, 0], [0, 0], None{}}, Routes.Shape{2, False{}, False{}, [0, 4, 2, 0], [0, 1], None{}}) : Routes.Shape & Routes.Shape}

def route_twins_have_equal_sets():
  {==}

def repeated() -> Routes.Shape:
  Routes.Shape{4, False{}, False{}, [0, 20, 18, 0, 6, 0], [0, 1, 0, 3], None{}}

def returning() -> Routes.Shape:
  Routes.Shape{3, True{}, False{}, [0, 0, 0, 0, 0], [0, 0, 0], Some{Routes.Return{2, 0}}}

# Stops with the same prefabs are taken in their listed order: stop 1 after stop 0, stop 3 after both.
law route_next_stops_skip_later_twins:
  {(Routes.next_stops(repeated(), 0), Routes.next_stops(repeated(), 1), Routes.next_stops(repeated(), 5), Routes.next_stops(repeated(), 3), Routes.next_stops(returning(), 1))
    == ([0, 2], [1, 2], [1], [2, 3], [1]) : List<&2, U32> & List<&2, U32> & List<&2, U32> & List<&2, U32> & List<&2, U32>}

def route_next_stops_skip_later_twins():
  {==}

def at(+index: U32) -> FilterWorld.Inst:
  FilterWorld.inst_of(1, index, 0, 0)

def used(+point: U32, +index: U32) -> Routes.Used:
  Routes.Used{point, at(index)}

# A path remembers an instance while a point that could take it is still to come: stop 0's while stop 1 or 3 is, and
# never the start's. A back_to stop picks no instance of its own.
law route_remembers_while_a_conflict_is_ahead:
  {(Routes.ahead(repeated(), 1), Routes.remembered([used(0, 9), used(1, 0)], repeated(), 28), Routes.remembered([used(1, 0), used(2, 1)], repeated(), 8),
    Routes.picks_left(repeated(), 28), Routes.picks_left(returning(), Routes.ahead(returning(), 1)))
    == (28, [used(1, 0)], Nil{}, 3n, 1n) : U32 & List<&2, Routes.Used> & List<&2, Routes.Used> & Nat & Nat}

def route_remembers_while_a_conflict_is_ahead():
  {==}

# Whether at most `budget` instances outside `avoid` meet every set.
law route_instances_meet_every_set:
  {(Routes.meets([[used(1, 1)], [used(1, 2)]], [used(1, 3)], 2n), Routes.meets([[used(1, 1)], [used(1, 2)]], [used(1, 3)], 1n), Routes.meets([[used(1, 1), used(2, 2)], [used(1, 2), used(2, 4)]], [used(1, 2)], 2n),
    Routes.meets([[used(1, 1), used(2, 2)], [used(1, 2), used(2, 4)]], [used(1, 2)], 1n), Routes.meets([[used(1, 1), used(2, 2)], [used(1, 2), used(2, 4)]], Nil{}, 1n), Routes.meets(Nil{}, [used(1, 1)], 0n),
    Routes.meets([[used(1, 1)]], [used(1, 1)], 3n))
    == (True{}, False{}, True{}, False{}, True{}, True{}, False{}) : Bool & Bool & Bool & Bool & Bool & Bool & Bool}

def route_instances_meet_every_set():
  {==}

def tiles(+length: U32) -> Metric.Cost:
  Metric.Walk{Walk.Length{length, 0, 0, 0}}

def on(+index: U32) -> Anchor.Point:
  Anchor.Point{at(index), None{}}

def way(+length: U32, +remembers: List<&2, Routes.Used>) -> Routes.Path:
  Routes.PStop{on(9), tiles(length), Routes.PStart{}, remembers, None{}}

def lengths(paths: List<&2, Routes.Path>) -> List<&2, Metric.Cost>:
  match paths:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      Routes.path_cost(p) <> lengths(rest)

def four_ways() -> List<&2, Routes.Path>:
  [way(1, [used(1, 0)]), way(2, [used(1, 1)]), way(3, [used(1, 0)]), way(4, [used(1, 2)])]

# Of the ways to one instance, cheapest first, a dearer one is kept when a later stop could need an instance a cheaper
# one took: with one stop to come, the cheapest and the cheapest that took another instance; with none, the cheapest.
# Ways that remember different starts never stand in for each other.
law route_keeps_representative_ways:
  {(lengths(Routes.representative(four_ways(), 1n, Nil{})), lengths(Routes.representative(four_ways(), 0n, Nil{})), lengths(Routes.representative(four_ways(), 2n, Nil{})),
    lengths(Routes.representative([way(1, [used(0, 0), used(2, 3)]), way(2, [used(0, 1), used(2, 3)])], 0n, Nil{})))
    == ([tiles(1), tiles(2)], [tiles(1)], [tiles(1), tiles(2), tiles(4)], [tiles(1), tiles(2)]) : List<&2, Metric.Cost> & List<&2, Metric.Cost> & List<&2, Metric.Cost> & List<&2, Metric.Cost>}

def route_keeps_representative_ways():
  {==}

def stood(+index: U32) -> Routes.Path:
  Routes.PStop{on(index), tiles(0), Routes.PStart{}, [used(1, index)], None{}}

def standing(+index: U32) -> Routes.Class:
  Routes.Class{[used(1, index)], None{}, [stood(index)]}

def reached(+length: U32) -> Metric.Relaxed:
  Metric.Relaxed{tiles(length), 0}

# A way to an instance: its length, the instance it comes from and the instances it remembers.
type Way is Data:
  Way{length: Metric.Cost, from: U32, remembers: List<&2, U32>}

def indexes(remembers: List<&2, Routes.Used>) -> List<&2, U32>:
  match remembers:
    case Nil{}:
      Nil{}
    case Con{Routes.Used{_, FilterWorld.Inst{_, +index, _, _, _, _, _}}, rest}:
      index <> indexes(rest)

def ways(paths: List<&2, Routes.Path>) -> List<&2, Way>:
  match paths:
    case Con{Routes.PStop{_, +length, Routes.PStop{Anchor.Point{FilterWorld.Inst{_, +from, _, _, _, _, _}, _}, _, _, _, _}, +remembers, _}, rest}:
      Way{length, from, indexes(remembers)} <> ways(rest)
    case _:
      Nil{}

def second_stop(+budget: Nat) -> List<&2, Way>:
  ways(Routes.arrivals([on(0), on(1), on(2)], [[reached(5), reached(6), reached(9)], [reached(5), reached(4), reached(7)], [reached(5), reached(4), reached(1)]], [standing(0), standing(1), standing(2)],
    [[used(1, 0)], [used(1, 1)], [used(1, 2)]], Routes.Arrival{2, True{}, False{}}, budget, Nil{}))

# Three ways stand on instances 0, 1 and 2 of a prefab, each remembering its own, and the next stop takes the prefab
# again: no way reaches the instance it stands on, each instance keeps its cheapest way (the first class on ties),
# and, with another stop on the prefab to come, also the way from the other instance.
law route_arrivals_skip_remembered_instances:
  {(second_stop(1n), second_stop(0n))
    == ([Way{tiles(5), 1, [1, 0]}, Way{tiles(5), 2, [2, 0]}, Way{tiles(4), 2, [2, 1]}, Way{tiles(6), 0, [0, 1]}, Way{tiles(7), 1, [1, 2]}, Way{tiles(9), 0, [0, 2]}],
      [Way{tiles(5), 1, [1, 0]}, Way{tiles(4), 2, [2, 1]}, Way{tiles(7), 1, [1, 2]}]) : List<&2, Way> & List<&2, Way>}

def route_arrivals_skip_remembered_instances():
  {==}

def sets(paths: List<&2, Routes.Path>) -> List<&2, List<&2, U32>>:
  match paths:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      indexes(Routes.path_used(p)) <> sets(rest)

def shuffled() -> List<&2, Routes.Path>:
  [way(3, [used(1, 0)]), way(1, [used(1, 1)]), way(1, [used(1, 2)]), way(2, [used(1, 0)])]

def sharing() -> List<&2, Routes.Path>:
  [way(2, [used(1, 0), used(2, 5)]), way(1, [used(1, 1), used(2, 5)]), way(3, [used(1, 2), used(2, 5)])]

# A family keeps the ways its stable sort gives to representative, cheapest first and the first on ties, though it
# picks the cheapest way again and again and stops once no other way could be needed: with one, none or two stops to
# come; when every way remembers instance 5 too; and when the ways remember different starts.
law route_settles_as_sorted_ways:
  {(sets(Routes.settled(shuffled(), 1n)), sets(Routes.settled(shuffled(), 0n)), sets(Routes.settled(shuffled(), 2n)), sets(Routes.settled(sharing(), 1n)),
    sets(Routes.settled([way(2, [used(0, 9), used(1, 0)]), way(1, [used(0, 8), used(1, 1)])], 0n)))
    == ([[1], [2]], [[1]], [[1], [2], [0]], [[1, 5], [0, 5]], [[8, 1], [9, 0]])
    : List<&2, List<&2, U32>> & List<&2, List<&2, U32>> & List<&2, List<&2, U32>> & List<&2, List<&2, U32>> & List<&2, List<&2, U32>>}

def route_settles_as_sorted_ways():
  {==}

# Two paths of 3 and 1 tiles and the rows of their last instances to three instances: per instance the cheapest
# sum and its path, the first path on ties (5 = 3 + 2 = 1 + 4), and nothing past a bound of 6 tiles.
law route_rows_add_to_path_costs:
  {(Routes.combined(3n, [tiles(3), tiles(1)], [[reached(2), reached(9), Metric.unreached()], [reached(4), reached(5), reached(6)]], None{}),
    Routes.combined(3n, [tiles(3), tiles(1)], [[reached(2), reached(9), Metric.unreached()], [reached(4), reached(5), reached(6)]], Some{Walk.Length{6, 0, 0, 0}}))
    == ([Metric.Relaxed{tiles(5), 0}, Metric.Relaxed{tiles(6), 1}, Metric.Relaxed{tiles(7), 1}], [Metric.Relaxed{tiles(5), 0}, Metric.Relaxed{tiles(6), 1}, Metric.unreached()])
    : List<&2, Metric.Relaxed> & List<&2, Metric.Relaxed>}

def route_rows_add_to_path_costs():
  {==}

def walking(+bound: Maybe<&2, Walk.Length>, +row_stops: List<&2, U32>) -> Routes.Search:
  Routes.Search{Relax.Space{True{}, Relax.no_ends(), Walking.Walker{FilterWorld.World{1, 0, 0, Nil{}, Nil{}, Nil{}, Nil{}, None{}, None{}, Nil{}, None{}}, 0n, Nil{}, Nil{}}}, bound, row_stops}

def twice() -> Routes.Shape:
  Routes.Shape{2, True{}, False{}, [0, 4, 2, 0], [0, 1], None{}}

def thrice() -> Routes.Shape:
  Routes.Shape{3, True{}, False{}, [0, 12, 10, 6, 0], [0, 1, 3], None{}}

# Whether a set takes rows, and how many it still has to relax.
def plan(set: Routes.Reached) -> Bool & Nat:
  match set:
    case Routes.Reached{_, _, _, +rowed, +wants, _}:
      (rowed, List.length(&2, Routes.Want, wants))

def after_first_stop(+shape: Routes.Shape, +row_stops: List<&2, U32>, +rows: List<&2, Routes.Row>, +paths: List<&2, Routes.Path>) -> Bool & Nat:
  plan(Routes.planned(True{}, shape, walking(None{}, row_stops), rows, 1, [1], [standing(0), standing(1), standing(2)], paths))

# Three ways stand on three instances after the first of the stops on one prefab. One row per instance is as many
# relaxations as one per class: rows are taken when a third stop on the prefab uses them again, or when some are
# known already, and never when the paths end on more instances than there are classes and known rows.
law route_takes_rows_when_they_cost_less:
  {(after_first_stop(thrice(), [0, 0, 0, 3], Nil{}, [stood(0), stood(1), stood(2)]), after_first_stop(twice(), [0, 0, 2], Nil{}, [stood(0), stood(1), stood(2)]),
    after_first_stop(twice(), [0, 0, 2], [Routes.Row{at(0), 0, tiles(0), Nil{}}, Routes.Row{at(1), 0, tiles(0), Nil{}}], [stood(0), stood(1), stood(2)]),
    after_first_stop(thrice(), [0, 0, 0, 3], Nil{}, [stood(0), stood(1), stood(2), stood(3)]))
    == ((True{}, 3n), (False{}, 0n), (True{}, 1n), (False{}, 0n)) : (Bool & Nat) & (Bool & Nat) & (Bool & Nat) & (Bool & Nat)}

def route_takes_rows_when_they_cost_less():
  {==}

# Whether a set relaxes its paths as one class, each instance from the paths that do not end on it, and its classes.
def paired(set: Routes.Reached) -> Bool & Nat:
  match set:
    case Routes.Reached{_, _, +classes, _, _, +exclude_self}:
      (exclude_self, List.length(&2, Routes.Class, classes))

def pairing(+shape: Routes.Shape, +row_stops: List<&2, U32>, +mask: U32, +next: List<&2, U32>, +paths: List<&2, Routes.Path>) -> Bool & Nat:
  paired(Routes.reached_at(shape, walking(None{}, row_stops), Nil{}, mask, next, paths))

def from_start(+index: U32) -> Routes.Path:
  Routes.PStop{on(index), tiles(0), Routes.PStart{}, [used(0, 9), used(1, index)], None{}}

# Ways that each stand on their own instance after the first of two stops on one prefab, remembering only it, relax
# together, each instance from the ways that do not stand on it: no later point can take what they remember. Not with
# a third stop on the prefab to come, a remembered start, two ways on one instance, or for the route's end.
law route_pairs_ways_on_their_own_instances:
  {(pairing(twice(), [0, 0, 2], 1, [1], [stood(0), stood(1), stood(2)]), pairing(thrice(), [0, 0, 0, 3], 1, [1], [stood(0), stood(1), stood(2)]),
    pairing(twice(), [0, 0, 2], 1, [1], [from_start(0), from_start(1), from_start(2)]), pairing(twice(), [0, 0, 2], 1, [1], [stood(0), stood(0), stood(1)]),
    pairing(twice(), [0, 0, 2], 3, [2], [stood(0), stood(1), stood(2)]))
    == ((True{}, 1n), (False{}, 3n), (False{}, 3n), (False{}, 2n), (False{}, 3n)) : (Bool & Nat) & (Bool & Nat) & (Bool & Nat) & (Bool & Nat) & (Bool & Nat)}

def route_pairs_ways_on_their_own_instances():
  {==}

def within(+length: U32) -> Maybe<&2, Walk.Length>:
  Some{Walk.Length{length, 0, 0, 0}}

def ended(+length: U32) -> Routes.Path:
  Routes.PStop{on(0), tiles(length), Routes.PStart{}, Nil{}, None{}}

# Under a bound a row starts at the least cost of the paths on its instance (4 of 7 and 4 tiles), so that it stops
# where they do, and its distances are the costs reached less that start; a row that started higher (6) does not
# serve them, one that started at their cost or lower does. Without a bound rows start at 0.
law route_rows_start_at_the_least_cost:
  {(Routes.missing(Routes.last_spots([ended(7), ended(4)], Nil{}, 9n), 0, walking(within(20), [0]), [Routes.Row{at(0), 0, tiles(6), Nil{}}]),
    Routes.missing(Routes.last_spots([ended(7), ended(4)], Nil{}, 9n), 0, walking(within(20), [0]), [Routes.Row{at(0), 0, tiles(4), Nil{}}, Routes.Row{at(0), 0, tiles(6), Nil{}}]),
    Routes.missing(Routes.last_spots([ended(7), ended(4)], Nil{}, 9n), 0, walking(None{}, [0]), Nil{}),
    Routes.rows_of([Routes.Want{on(0), 0, tiles(4)}], [[reached(9), Metric.unreached(), reached(4)]]),
    Walk.minus(Walk.plus(Walk.Length{5, 4294967295, 4294967295, 3}, Walk.Length{2, 1, 1, 7}), Walk.Length{2, 1, 1, 7}))
    == ([Routes.Want{on(0), 0, tiles(4)}], Nil{}, [Routes.Want{on(0), 0, tiles(0)}], [Routes.Row{at(0), 0, tiles(4), [reached(5), Metric.unreached(), reached(0)]}], Walk.Length{5, 4294967295, 4294967295, 3})
    : List<&2, Routes.Want> & List<&2, Routes.Want> & List<&2, Routes.Want> & List<&2, Routes.Row> & Walk.Length}

def route_rows_start_at_the_least_cost():
  {==}

# A back_to stop reads no prefab: cave_exit (vocabulary id 372) to atrium_gate (358), minotaur_spawner (401) and back.
law route_needs_skip_back_to:
  {Rules.needs(Builds.Build{762172}, [Rules.Later{Nil{}, Nil{}, Nil{}, Nil{}, Nil{}, [Rules.Route{[372], [Rules.Among{[358]}, Rules.Among{[401]}, Rules.Back{0}], None{}, F64Repr.zero(), True{}, Rules.Metric{False{}, False{}, True{}}}], Nil{}}])
    == Rules.Needs{[358, 372, 401], False{}, False{}, False{}, False{}, False{}, False{}} : Rules.Needs}

def route_needs_skip_back_to():
  {==}
