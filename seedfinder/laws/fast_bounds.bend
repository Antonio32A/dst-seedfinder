import Base
import ../data/builds.bend as Builds
import ../f64/repr.bend as F64Repr
import ../filters/bounds.bend as Bounds
import ../filters/config.bend as Config
import ../search/screen.bend as SearchScreen

# The fast search's bounds (filters/bounds.bend): which rules of a config have one, and when boxes rule one out. Lengths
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

def compiled(config: Result<&1, &1, U32 & String, Config.Config>) -> Maybe<&2, List<&2, List<&2, U32>>>:
  match config:
    case Done{Config.Config{_, _, _, +laters, _, _}}:
      shapes_of(Bounds.of_laters(build(), False{}, laters))
    case Fail{_}:
      Some{[[9]]}

def bounds_of(+filters: String) -> Maybe<&2, List<&2, List<&2, U32>>>:
  compiled(Config.config_of("{\"version\": 3, \"build\": 762172, \"filters\": " ++ filters ++ "}", None{}))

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

def spot(+x: U32, +links: List<&2, Bounds.Box>) -> List<&2, Bounds.Spot>:
  Bounds.spots([box(x, 0, (x + 10 : U32), 10)], links)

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
