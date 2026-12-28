import Base
import ../data/builds.bend as Builds
import ../f64/repr.bend as F64Repr
import ../filters/bounds.bend as Bounds
import ../filters/config.bend as Config
import ../filters/mode.bend as Mode
import ../search/screen.bend as SearchScreen
import ../search/story_floors.bend as StoryFloors
import ../filters/shard_search.bend as ShardSearch
import ../search/trial.bend as SearchTrial
import ../worldsim/tiles/table.bend as TileTable

# The fast searches' bounds (filters/bounds.bend): which rules of a config have one, and when places rule one out. Lengths
# are in grains (32 to a tile, 8 to a unit of a config's distances).

def build() -> Builds.Build:
  Builds.Build{762172}

# A bound as its length, and a million for a count, two for a distance or three for a route.
def shape(+b: Bounds.Bound) -> U32:
  match b:
    case Bounds.Present{_}:
      1000000
    case Bounds.Within{_, _, _, +max}:
      (2000000 + max : U32)
    case Bounds.Through{_, _, _, _, +max}:
      (3000000 + max : U32)

def shapes(bounds: List<&2, Bounds.Bound>) -> List<&2, U32>:
  match bounds:
    case Nil{}:
      Nil{}
    case Con{+b, rest}:
      shape(b) <> shapes(rest)

def filters_shapes(filters: List<&2, List<&2, Bounds.Bound>>) -> List<&2, List<&2, U32>>:
  match filters:
    case Nil{}:
      Nil{}
    case Con{+bounds, rest}:
      shapes(bounds) <> filters_shapes(rest)

def shapes_of(filters: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>) -> Maybe<&2, List<&2, List<&2, U32>>>:
  match filters:
    case None{}:
      None{}
    case Some{+found}:
      Some{filters_shapes(found)}

def bounds_in(config: Result<&1, &1, U32 & String, Config.Config>) -> Maybe<&2, List<&2, List<&2, Bounds.Bound>>>:
  match config:
    case Done{Config.Config{_, _, _, +laters, _, _}}:
      Bounds.of_laters(build(), False{}, laters)
    case Fail{_}:
      Some{[[Bounds.Present{Bounds.nowhere()}]]}

def filters_in(+filters: String) -> Maybe<&2, List<&2, List<&2, Bounds.Bound>>>:
  bounds_in(Config.config_of("{\"version\": 3, \"build\": 762172, \"filters\": " ++ filters ++ "}", None{}))

def bounds_of(+filters: String) -> Maybe<&2, List<&2, List<&2, U32>>>:
  shapes_of(filters_in(filters))

# Counts with a minimum, distances and routes with a maximum have a bound; the other rules are left out of a filter's.
law bounds_of_rules:
  {bounds_of("[{\"counts\": [{\"prefab\": \"pigking\", \"min\": 1}, {\"prefab\": \"beefalo\", \"max\": 9}], \"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}, {\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"min\": 30}]}, {\"routes\": [{\"from\": \"multiplayer_portal\", \"visit\": [\"moonbase\", \"pigking\"], \"max\": 900.5}]}]")
    == Some{[[1000000, 2002401], [3007205]]} : Maybe<&2, List<&2, List<&2, U32>>>}

def bounds_of_rules():
  {==}

# A filter without a bound can match anywhere, so no seed is dropped, whatever the other filters say: here a rule with only
# a maximum, one on a prefab of the ocean, and a rule type without bounds.
law bounds_need_every_filter:
  {[bounds_of("[{\"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}]}, {\"counts\": [{\"prefab\": \"beefalo\", \"max\": 9}]}]"),
    bounds_of("[{\"counts\": [{\"prefab\": \"bullkelp_plant\", \"min\": 1}]}]"), bounds_of("[{\"islands\": [{\"at\": \"pigking\", \"min\": 100}]}]")]
    == [None{}, None{}, None{}] : List<&2, Maybe<&2, List<&2, List<&2, U32>>>>}

def bounds_need_every_filter():
  {==}

# A length no U32 of grains holds is over every leg.
law bounds_of_a_huge_distance:
  {(Bounds.grains_of(F64Repr.from_u32(4294967295)) > Bounds.far() : U32) == True{} : Bool}

def bounds_of_a_huge_distance():
  {==}

law roots_round_down:
  {[Bounds.root_of(0), Bounds.root_of(1), Bounds.root_of(24), Bounds.root_of(25), Bounds.root_of(999999), Bounds.root_of(1000000), Bounds.root_of(4294836224), Bounds.root_of(4294836225), Bounds.root_of(4294967295)]
    == [0, 1, 4, 5, 999, 1000, 65534, 65535, 65535] : List<&2, U32>}

def roots_round_down():
  {==}

def box(+x0: U32, +y0: U32, +x1: U32, +y1: U32) -> Bounds.Box:
  Bounds.Box{x0, y0, x1, y1}

# Boxes that touch or overlap are 0 apart, others as their nearest corners or sides are, in either order.
law gaps_between_boxes:
  {[Bounds.gap(box(0, 0, 10, 10), box(5, 5, 20, 20)), Bounds.gap(box(0, 0, 10, 10), box(10, 10, 20, 20)), Bounds.gap(box(0, 0, 10, 10), box(40, 5, 50, 6)),
    Bounds.gap(box(0, 0, 10, 10), box(40, 50, 50, 60)), Bounds.gap(box(40, 50, 50, 60), box(0, 0, 10, 10))]
    == [0, 0, 30, 50, 50] : List<&2, U32>}

def gaps_between_boxes():
  {==}

def cells(boxes: List<&2, Bounds.Box>) -> List<&2, Bounds.Place>:
  match boxes:
    case Nil{}:
      Nil{}
    case Con{+b, rest}:
      Bounds.Cell{b} <> cells(rest)

def spot(+x: U32, +links: List<&2, Bounds.Box>) -> List<&2, Bounds.Spot>:
  Bounds.spots([Bounds.Cell{box(x, 0, (x + 10 : U32), 10)}], cells(links))

# Two boxes 990 apart: a pair within 990, not within 989; with link ends 20 from one and 30 from the other, within 50.
law pairs_within:
  {[Bounds.pair_within(spot(0, []), spot(1000, []), 990), Bounds.pair_within(spot(0, []), spot(1000, []), 989),
    Bounds.pair_within(spot(0, [box(30, 0, 30, 10), box(1040, 0, 1040, 10)]), spot(1000, [box(30, 0, 30, 10), box(1040, 0, 1040, 10)]), 50),
    Bounds.pair_within(spot(0, [box(30, 0, 30, 10), box(1040, 0, 1040, 10)]), spot(1000, [box(30, 0, 30, 10), box(1040, 0, 1040, 10)]), 49),
    Bounds.pair_within([], spot(1000, []), 5000)]
    == [True{}, False{}, True{}, False{}, False{}] : List<&2, Bool>}

def pairs_within():
  {==}

# A stop 90 from the start and 290 from the end: a route of 380 through it; one start has to have every stop near.
law routes_within:
  {[Bounds.route_within(spot(100, []), [spot(0, [])], Some{spot(300, [])}, 380), Bounds.route_within(spot(100, []), [spot(0, [])], Some{spot(300, [])}, 379),
    Bounds.route_within(spot(0, []), [spot(100, []), spot(300, [])], None{}, 290), Bounds.route_within(spot(0, []), [spot(100, []), spot(300, [])], None{}, 289),
    Bounds.route_within(List.append(&2, Bounds.Spot, spot(0, []), spot(900, [])), [spot(100, []), spot(1000, [])], None{}, 100)]
    == [True{}, False{}, True{}, False{}, False{}] : List<&2, Bool>}

def routes_within():
  {==}

# A room's tiles: its polygon's box cut to 20 tiles around the site; a box grows by its reach without wrapping.
law tiles_of_a_room:
  {[SearchScreen.clipped(box(100, 2000, 5000, 2600), 2100, 2300), SearchScreen.grown(box(10, 30, 40, 50), 20)]
    == [box(1460, 2000, 2740, 2600), box(0, 10, 60, 70)] : List<&2, Bounds.Box>}

def tiles_of_a_room():
  {==}

def late() -> Bounds.Places:
  Bounds.Places{False{}, True{}, Nil{}}

# Before the end of KK pass 1 the moon island's rooms are missing and no two rooms are known to end up more than `farthest`
# apart, here 4000: a bound on a late prefab or a longer one says nothing yet.
law early_bounds_leave_out_late_and_long_ones:
  {Bounds.early_bounds([Bounds.Present{Bounds.nowhere()}, Bounds.Present{late()}, Bounds.Within{Bounds.nowhere(), Bounds.nowhere(), Bounds.nowhere(), 3999},
      Bounds.Within{Bounds.nowhere(), Bounds.nowhere(), Bounds.nowhere(), 4000}, Bounds.Within{Bounds.nowhere(), late(), Bounds.nowhere(), 900}], 4000)
    == [Bounds.Present{Bounds.nowhere()}, Bounds.Within{Bounds.nowhere(), Bounds.nowhere(), Bounds.nowhere(), 3999}] : List<&2, Bounds.Bound>}

def early_bounds_leave_out_late_and_long_ones():
  {==}

# A route leaves out a late stop or end. With both a stop and an end left it is two legs long.
law early_routes:
  {Bounds.early_bounds([Bounds.Through{Bounds.nowhere(), [late(), Bounds.nowhere()], Some{late()}, Bounds.nowhere(), 3999}, Bounds.Through{Bounds.nowhere(), [late(), Bounds.nowhere()], Some{late()}, Bounds.nowhere(), 4000},
      Bounds.Through{Bounds.nowhere(), [Bounds.nowhere()], Some{Bounds.nowhere()}, Bounds.nowhere(), 7999}, Bounds.Through{Bounds.nowhere(), [Bounds.nowhere()], Some{Bounds.nowhere()}, Bounds.nowhere(), 8000},
      Bounds.Through{Bounds.nowhere(), [late()], None{}, Bounds.nowhere(), 900}, Bounds.Through{late(), [Bounds.nowhere()], None{}, Bounds.nowhere(), 900}], 4000)
    == [Bounds.Through{Bounds.nowhere(), [Bounds.nowhere()], None{}, Bounds.nowhere(), 3999}, Bounds.Through{Bounds.nowhere(), [Bounds.nowhere()], Some{Bounds.nowhere()}, Bounds.nowhere(), 7999}] : List<&2, Bounds.Bound>}

def early_routes():
  {==}

def early_shapes(+filters: String, +farthest: U32) -> Maybe<&2, List<&2, List<&2, U32>>>:
  shapes_of(Bounds.early_of(filters_in(filters), farthest))

# The early checks need a length in every filter: none on a build without limits (0), with a filter of only counts or of only
# the moon island's prefabs.
law early_checks_need_a_length_in_every_filter:
  {[early_shapes("[{\"counts\": [{\"prefab\": \"moon_fissure\", \"min\": 1}], \"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}]}]", 4000),
    early_shapes("[{\"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}]}]", 0),
    early_shapes("[{\"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}]}, {\"counts\": [{\"prefab\": \"pigking\", \"min\": 1}]}]", 4000),
    early_shapes("[{\"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"moon_fissure\", \"max\": 300}]}]", 4000)]
    == [Some{[[2002401]]}, None{}, None{}, None{}] : List<&2, Maybe<&2, List<&2, List<&2, U32>>>>}

def early_checks_need_a_length_in_every_filter():
  {==}

def point(+x: U32, +around: U32) -> Bounds.Place:
  Bounds.Point{x, 0, around, TileTable.from_list(~U32, [0, 0, 500, 900], 900)}

# Rooms of an unfinished layout: the floor of their distance (an entry for every 64 grains), less what is around them.
law apart_on_a_draft:
  {[Bounds.apart(point(0, 0), point(127, 0)), Bounds.apart(point(0, 0), point(128, 0)), Bounds.apart(point(200, 20), point(0, 30)), Bounds.apart(point(0, 300), point(128, 300))]
    == [0, 500, 850, 0] : List<&2, U32>}

def apart_on_a_draft():
  {==}

def vertex(+v: U32, +around: U32) -> Bounds.Place:
  Bounds.Vertex{v, around}

# Rooms 0 to 4 in a row, one or two hops apart 0 and three or more 900 apart; room 5 is on its own.
def row() -> StoryFloors.Graph:
  StoryFloors.Graph{6, TileTable.from_list(~List<&2, U32>, [[1], [0, 2], [1, 3], [2, 4], [3], []], Nil{}), [0, 0, 0, 900]}

law pairs_within_a_story:
  {[StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(3, 0)], [], 900), StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(3, 0)], [], 899),
    StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(4, 0)], [], 899), StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(2, 0)], [], 0),
    StoryFloors.pair_within(row(), [vertex(0, 100)], [vertex(3, 50)], [], 750), StoryFloors.pair_within(row(), [vertex(0, 0), vertex(1, 0)], [vertex(3, 0)], [], 0),
    StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(4, 0)], [vertex(1, 0), vertex(3, 0)], 0), StoryFloors.pair_within(row(), [vertex(0, 0)], [vertex(5, 0)], [], 5000),
    StoryFloors.pair_within(row(), [], [vertex(3, 0)], [], 5000)]
    == [True{}, False{}, False{}, True{}, True{}, True{}, True{}, False{}, False{}] : List<&2, Bool>}

def pairs_within_a_story():
  {==}

law routes_within_a_story:
  {[StoryFloors.route_within(row(), [vertex(0, 0)], [[vertex(1, 0)]], Some{[vertex(4, 0)]}, [], 900), StoryFloors.route_within(row(), [vertex(0, 0)], [[vertex(1, 0)]], Some{[vertex(4, 0)]}, [], 899),
    StoryFloors.route_within(row(), [vertex(0, 0)], [[vertex(1, 0)], [vertex(2, 0)]], None{}, [], 0), StoryFloors.route_within(row(), [vertex(0, 0)], [[vertex(1, 0)], []], None{}, [], 5000)]
    == [True{}, False{}, True{}, False{}] : List<&2, Bool>}

def routes_within_a_story():
  {==}

law modes_by_name:
  {[Mode.named("lossless"), Mode.named("fast"), Mode.named("fastest"), Mode.named("Fast")]
    == [Some{Mode.Lossless{}}, Some{Mode.Fast{}}, Some{Mode.Fastest{}}, None{}] : List<&2, Maybe<&2, Mode.Mode>>}

def modes_by_name():
  {==}

def on(+look: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>) -> Bool:
  Maybe.is_some(&2, List<&2, List<&2, Bounds.Bound>>, look)

# A look is on from its share of the stored attempts, and off on a build without any.
law looks_that_pay:
  {[on(SearchTrial.paying(Nil{}, 8, 16, 50)), on(SearchTrial.paying(Nil{}, 7, 16, 50)), on(SearchTrial.paying(Nil{}, 0, 0, 50))] == [True{}, False{}, False{}] : List<&2, Bool>}

def looks_that_pay():
  {==}

def looks_on(+screen: ShardSearch.Screen) -> List<&2, Bool>:
  match screen:
    case ShardSearch.Screen{_, _, +stories, +drafts}:
      [on(stories), on(drafts)]

# The prefilter tuner grades with loosened filters and must drop attempts by the looks of the config as written.
law looks_of_another_search:
  {[looks_on(SearchTrial.looks_of(ShardSearch.Screen{True{}, None{}, Some{Nil{}}, Some{Nil{}}}, ShardSearch.Screen{True{}, None{}, Some{Nil{}}, None{}})),
    looks_on(SearchTrial.looks_of(ShardSearch.Screen{True{}, None{}, None{}, Some{Nil{}}}, ShardSearch.Screen{True{}, None{}, Some{Nil{}}, Some{Nil{}}}))]
    == [[True{}, False{}], [False{}, True{}]] : List<&2, List<&2, Bool>>}

def looks_of_another_search():
  {==}

def dropped_in_forest(+filters: String) -> SearchTrial.Dropped:
  SearchTrial.dropped(Builds.Build{762172}, 0, Maybe.default(&2, List<&2, List<&2, Bounds.Bound>>, filters_in(filters), Nil{}))

law looks_at_the_stored_attempts:
  {dropped_in_forest("[{\"distances\": [{\"from\": \"multiplayer_portal\", \"to\": \"pigking\", \"max\": 300}]}]") == SearchTrial.Dropped{16, 5, 12} : SearchTrial.Dropped}

def looks_at_the_stored_attempts():
  {==}
