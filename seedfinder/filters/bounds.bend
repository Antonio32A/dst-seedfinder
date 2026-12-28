import Base
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../data/builds.bend as Builds
import ../data/prefab_places.bend as PrefabPlaces
import ../worldsim/tiles/table.bend as TileTable
import ./evaluate.bend as Evaluate
import ./rules.bend as Rules

# What a filter's world rules need of the boxes its prefabs can be in, so a fast search can drop an attempt whose room
# positions already rule every filter out (search/screen.bend finds the boxes). A bound never fails on a world its rule
# holds on: a leg between two boxes is at most the straight distance, and the walk, between any instances in them, and
# links are free. A rule without a safe bound has none. Lengths are whole grains (1/32 tile), rounded so that a bound
# only gets looser.

# Rooms or layouts (data/prefab_places.bend) whose prefab is at most `reach` from them.
type Source is Data:
  Source{kind: U32, reach: U32, keys: List<&2, U32>}

# Where the instances of a prefab set can be; `late` when some of them can be in rooms the story only adds after KK pass 1
# (the moon island).
type Places is Data:
  Places{anywhere: Bool, late: Bool, sources: List<&2, Source>}

# Some instance exists; two instances are at most `max` grains apart; a route from `from` through every stop (and to
# `to`) is at most `max` grains long.
type Bound is Data:
  Present{at: Places}
  Within{from: Places, to: Places, links: Places, max: U32}
  Through{from: Places, stops: List<&2, Places>, to: Maybe<&2, Places>, links: Places, max: U32}

def nowhere() -> Places:
  Places{False{}, False{}, Nil{}}

def sources_of(n: Nat, +row: List<&2, U32>) -> List<&2, Source>:
  match n row:
    case 1n+p Con{+kind, Con{+reach, Con{+count, +rest}}}:
      Source{kind, reach, List.take(&2, U32, rest, U32.to_nat(count))} <> sources_of(p, List.drop(&2, U32, rest, U32.to_nat(count)))
    case _ _:
      Nil{}

def places_in(+row: List<&2, U32>, +shard: U32, +late: U32) -> Places:
  match row:
    case Nil{}:
      Places{True{}, True{}, Nil{}}
    case Con{+flags, +groups}:
      Places{U32.is_ne((flags .&. shard : U32), 0), U32.is_ne((flags .&. late : U32), 0), sources_of(List.length(&2, U32, groups), groups)}

def joined(+a: Places, +b: Places) -> Places:
  match a b:
    case Places{+x, +l, +xs} Places{+y, +m, +ys}:
      Places{x || y, l || m, List.append(&2, Source, xs, ys)}

def places_from(+build: Builds.Build, +shard: U32, +late: U32, prefabs: List<&2, U32>) -> Places:
  match prefabs:
    case Nil{}:
      nowhere()
    case Con{+id, rest}:
      joined(places_in(PrefabPlaces.places(build, id), shard, late), places_from(build, shard, late, rest))

def places_of(+build: Builds.Build, +caves: Bool, +prefabs: List<&2, U32>) -> Places:
  places_from(build, Bool.pick(U32, caves, PrefabPlaces.anywhere_caves(build), PrefabPlaces.anywhere_forest(build)), Bool.pick(U32, caves, 0, PrefabPlaces.late_forest(build)), prefabs)

def is_anywhere(+p: Places) -> Bool:
  match p:
    case Places{+anywhere, _, _}:
      anywhere

def is_late(+p: Places) -> Bool:
  match p:
    case Places{_, +late, _}:
      late

# A distance of a config (4 to a tile) in grains.
def grains_of(+distance: F64Repr.F64) -> U32:
  (F64Repr.to_i32(F64Repr.floor(F64Arith.mul(distance, F64Repr.from_u32(8)))) + 1 : U32)

def links_of(+build: Builds.Build, +caves: Bool, +metric: Rules.Metric) -> Places:
  match metric:
    case Rules.Metric{_, +linked, _}:
      Bool.pick(Places, linked, places_of(build, caves, Rules.linked_prefabs(build, caves)), nowhere())

def within(+from: Places, +to: Places, +links: Places, +max: U32) -> List<&2, Bound>:
  Bool.pick(List<&2, Bound>, is_anywhere(from) || is_anywhere(to) || is_anywhere(links), Nil{}, [Within{from, to, links, max}])

def present(+at: Places) -> List<&2, Bound>:
  Bool.pick(List<&2, Bound>, is_anywhere(at), Nil{}, [Present{at}])

def known_stops(+build: Builds.Build, +caves: Bool, visit: List<&2, Rules.Stop>) -> List<&2, Places>:
  match visit:
    case Nil{}:
      Nil{}
    case Con{Rules.Among{+prefabs}, rest}:
      +at = places_of(build, caves, prefabs)
      +tail = known_stops(build, caves, rest)
      Bool.pick(List<&2, Places>, is_anywhere(at), tail, at <> tail)
    case Con{Rules.Back{_}, rest}:
      known_stops(build, caves, rest)

def known_end(+build: Builds.Build, +caves: Bool, +to: Maybe<&2, List<&2, U32>>) -> Maybe<&2, Places>:
  match to:
    case None{}:
      None{}
    case Some{+prefabs}:
      +at = places_of(build, caves, prefabs)
      Bool.pick(Maybe<&2, Places>, is_anywhere(at), None{}, Some{at})

def through(+from: Places, +stops: List<&2, Places>, +to: Maybe<&2, Places>, +links: Places, +max: U32) -> List<&2, Bound>:
  Bool.pick(List<&2, Bound>, is_anywhere(from) || is_anywhere(links), Nil{}, [Through{from, stops, to, links, max}])

def positive(+m: Maybe<&2, U32>) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{+n}:
      U32.is_ne(n, 0)

def count_bounds(+build: Builds.Build, +caves: Bool, +prefabs: List<&2, U32>, +near: Maybe<&2, Rules.Near>) -> List<&2, Bound>:
  match near:
    case None{}:
      present(places_of(build, caves, prefabs))
    case Some{Rules.Near{+others, +reach, +metric}}:
      within(places_of(build, caves, others), places_of(build, caves, prefabs), links_of(build, caves, metric), grains_of(reach))

def job_bounds(+build: Builds.Build, +caves: Bool, job: Evaluate.Job) -> List<&2, Bound>:
  match job:
    case Evaluate.JCount{_, Rules.Count{+prefabs, +min, _, +near}}:
      Bool.pick(List<&2, Bound>, positive(min), count_bounds(build, caves, prefabs, near), Nil{})
    case Evaluate.JDistance{_, Rules.Distance{+from, +to, _, Some{+max}, +metric}}:
      within(places_of(build, caves, from), places_of(build, caves, to), links_of(build, caves, metric), grains_of(max))
    case Evaluate.JRoute{_, Rules.Route{+from, +visit, +to, +max, _, +metric}}:
      through(places_of(build, caves, from), known_stops(build, caves, visit), known_end(build, caves, to), links_of(build, caves, metric), grains_of(max))
    case _:
      Nil{}

def jobs_bounds(+build: Builds.Build, +caves: Bool, jobs: List<&2, Evaluate.Job>) -> List<&2, Bound>:
  match jobs:
    case Nil{}:
      Nil{}
    case Con{+job, rest}:
      List.append(&2, Bound, job_bounds(build, caves, job), jobs_bounds(build, caves, rest))

def filter_bounds(+build: Builds.Build, +caves: Bool, laters: List<&2, Rules.Later>) -> List<&2, List<&2, Bound>>:
  match laters:
    case Nil{}:
      Nil{}
    case Con{+later, rest}:
      jobs_bounds(build, caves, Evaluate.jobs_of(later)) <> filter_bounds(build, caves, rest)

def all_bounded(filters: List<&2, List<&2, Bound>>) -> Bool:
  match filters:
    case Nil{}:
      True{}
    case Con{+bounds, rest}:
      Bool.not(List.is_empty(&2, Bound, bounds)) && all_bounded(rest)

# Every filter's bounds, or none when some filter has no bound and so can always match.
def of_laters(+build: Builds.Build, +caves: Bool, +laters: List<&2, Rules.Later>) -> Maybe<&2, List<&2, List<&2, Bound>>>:
  +filters = filter_bounds(build, caves, laters)
  Bool.pick(Maybe<&2, List<&2, List<&2, Bound>>>, all_bounded(filters), Some{filters}, None{})

def early_stops(stops: List<&2, Places>) -> List<&2, Places>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+at, rest}:
      +tail = early_stops(rest)
      Bool.pick(List<&2, Places>, is_late(at), tail, at <> tail)

def early_end(+to: Maybe<&2, Places>) -> Maybe<&2, Places>:
  match to:
    case None{}:
      None{}
    case Some{+at}:
      Bool.pick(Maybe<&2, Places>, is_late(at), None{}, Some{at})

def early_legs(+stops: List<&2, Places>, +to: Maybe<&2, Places>) -> U32:
  (Bool.to_u32(Bool.not(List.is_empty(&2, Places, stops))) + Bool.to_u32(Maybe.is_some(&2, Places, to)) : U32)

def early_route(+from: Places, +stops: List<&2, Places>, +to: Maybe<&2, Places>, +links: Places, +max: U32, +farthest: U32) -> List<&2, Bound>:
  Bool.pick(List<&2, Bound>, (max < farthest * early_legs(stops, to) : U32), [Through{from, stops, to, links, max}], Nil{})

# What a bound still says about an attempt before KK pass 1 has ended, when the late rooms are missing and no two rooms are
# known to end up more than `farthest` apart (data/draft_limits.bend).
def early_bound(bound: Bound, +farthest: U32) -> List<&2, Bound>:
  match bound:
    case Present{+at}:
      Bool.pick(List<&2, Bound>, is_late(at), Nil{}, [Present{at}])
    case Within{+from, +to, +links, +max}:
      Bool.pick(List<&2, Bound>, is_late(from) || is_late(to) || is_late(links) || (max >= farthest : U32), Nil{}, [Within{from, to, links, max}])
    case Through{+from, +stops, +to, +links, +max}:
      Bool.pick(List<&2, Bound>, is_late(from) || is_late(links), Nil{}, early_route(from, early_stops(stops), early_end(to), links, max, farthest))

def early_bounds(bounds: List<&2, Bound>, +farthest: U32) -> List<&2, Bound>:
  match bounds:
    case Nil{}:
      Nil{}
    case Con{+b, rest}:
      List.append(&2, Bound, early_bound(b, farthest), early_bounds(rest, farthest))

def early_filters(filters: List<&2, List<&2, Bound>>, +farthest: U32) -> List<&2, List<&2, Bound>>:
  match filters:
    case Nil{}:
      Nil{}
    case Con{+bounds, rest}:
      early_bounds(bounds, farthest) <> early_filters(rest, farthest)

def is_measured(bounds: List<&2, Bound>) -> Bool:
  match bounds:
    case Nil{}:
      False{}
    case Con{Present{_}, rest}:
      is_measured(rest)
    case Con{_, _}:
      True{}

def all_measured(filters: List<&2, List<&2, Bound>>) -> Bool:
  match filters:
    case Nil{}:
      True{}
    case Con{+bounds, rest}:
      is_measured(bounds) && all_measured(rest)

# of_laters' bounds for an attempt before KK pass 1 has ended: none when a filter has no length left that could be too short
# by then, as on a build without limits (`farthest` is 0).
def early_of(filters: Maybe<&2, List<&2, List<&2, Bound>>>, +farthest: U32) -> Maybe<&2, List<&2, List<&2, Bound>>>:
  match filters:
    case None{}:
      None{}
    case Some{+all}:
      +early = early_filters(all, farthest)
      Bool.pick(Maybe<&2, List<&2, List<&2, Bound>>>, all_measured(early), Some{early}, None{})

# A rectangle that holds some instances.
type Box is Data:
  Box{x0: U32, y0: U32, x1: U32, y1: U32}

# Where some instances are, as far as an attempt knows: in a box, or within `around` of a room that will move. Such a
# room is a point of an unfinished layout, whose `floors` hold for every floor_step() grains between two points how near
# their rooms can end up, or only a vertex of the story's graph (search/story_floors.bend measures between those).
type Place is Data:
  Cell{box: Box}
  Point{x: U32, y: U32, around: U32, floors: TileTable.Tree<U32>}
  Vertex{v: U32, around: U32}

# A place and the shortest leg from it to a place with a link end.
type Spot is Data:
  Spot{place: Place, link: U32}

def less(+a: U32, +b: U32) -> U32:
  Bool.pick(U32, (a < b : U32), 0, (a - b : U32))

def far() -> U32:
  1000000000

# The gap between two ranges on one axis (0 when they meet).
def axis_gap(+a0: U32, +a1: U32, +b0: U32, +b1: U32) -> U32:
  Bool.pick(U32, (a1 < b0 : U32), (b0 - a1 : U32), Bool.pick(U32, (b1 < a0 : U32), (a0 - b1 : U32), 0))

def root_step(+fits: Bool, +bit: U32, +left: U32, +root: U32) -> U32 & U32:
  Bool.pick(U32 & U32, fits, ((left - root - bit : U32), ((root >> 1n) + bit : U32)), (left, (root >> 1n : U32)))

def root_loop(n: Nat, +bit: U32, got: U32 & U32) -> U32:
  match n:
    case 0n:
      Pair.snd(U32, U32, got)
    case 1n+p:
      (+left, +root) = got
      root_loop(p, (bit >> 2n : U32), root_step((left >= (root + bit : U32) : U32), bit, left, root))

# The square root, rounded down.
def root_of(+square: U32) -> U32:
  root_loop(16n, 1073741824, (square, 0))

def gap(+a: Box, +b: Box) -> U32:
  match a b:
    case Box{+ax0, +ay0, +ax1, +ay1} Box{+bx0, +by0, +bx1, +by1}:
      +dx = axis_gap(ax0, ax1, bx0, bx1)
      +dy = axis_gap(ay0, ay1, by0, by1)
      root_of((dx * dx + dy * dy : U32))

def floor_step() -> U32:
  64

def last_floor() -> U32:
  127

# The least distance two places can have in the world.
def apart(+a: Place, +b: Place) -> U32:
  match a b:
    case Cell{+p} Cell{+q}:
      gap(p, q)
    case Point{+ax, +ay, +i, +floors} Point{+bx, +by, +j, _}:
      less(TileTable.at(~U32, floors, U32.min((gap(Box{ax, ay, ax, ay}, Box{bx, by, bx, by}) / floor_step() : U32), last_floor())), (i + j : U32))
    case _ _:
      0

def nearest(places: List<&2, Place>, +to: Place, +least: U32) -> U32:
  match places:
    case Nil{}:
      least
    case Con{+p, rest}:
      nearest(rest, to, U32.min(least, apart(to, p)))

def spots(places: List<&2, Place>, +links: List<&2, Place>) -> List<&2, Spot>:
  match places:
    case Nil{}:
      Nil{}
    case Con{+b, rest}:
      Spot{b, nearest(links, b, far())} <> spots(rest, links)

def leg(+a: Spot, +b: Spot) -> U32:
  match a b:
    case Spot{+p, +i} Spot{+q, +j}:
      U32.min(apart(p, q), (i + j : U32))

def any_within(to: List<&2, Spot>, +from: Spot, +max: U32) -> Bool:
  match to:
    case Nil{}:
      False{}
    case Con{+b, rest}:
      (leg(from, b) <= max : U32) || any_within(rest, from, max)

def pair_within(from: List<&2, Spot>, +to: List<&2, Spot>, +max: U32) -> Bool:
  match from:
    case Nil{}:
      False{}
    case Con{+a, rest}:
      any_within(to, a, max) || pair_within(rest, to, max)

def stop_on_way(stop: List<&2, Spot>, +from: Spot, +to: Spot, +max: U32) -> Bool:
  match stop:
    case Nil{}:
      False{}
    case Con{+b, rest}:
      (leg(from, b) + leg(b, to) <= max : U32) || stop_on_way(rest, from, to, max)

def stops_on_way(stops: List<&2, List<&2, Spot>>, +from: Spot, +to: Spot, +max: U32) -> Bool:
  match stops:
    case Nil{}:
      True{}
    case Con{+stop, rest}:
      stop_on_way(stop, from, to, max) && stops_on_way(rest, from, to, max)

def end_reached(to: List<&2, Spot>, +stops: List<&2, List<&2, Spot>>, +from: Spot, +max: U32) -> Bool:
  match to:
    case Nil{}:
      False{}
    case Con{+end, rest}:
      ((leg(from, end) <= max : U32) && stops_on_way(stops, from, end, max)) || end_reached(rest, stops, from, max)

def stops_near(stops: List<&2, List<&2, Spot>>, +from: Spot, +max: U32) -> Bool:
  match stops:
    case Nil{}:
      True{}
    case Con{+stop, rest}:
      any_within(stop, from, max) && stops_near(rest, from, max)

def route_from(+from: Spot, +stops: List<&2, List<&2, Spot>>, +to: Maybe<&2, List<&2, Spot>>, +max: U32) -> Bool:
  match to:
    case None{}:
      stops_near(stops, from, max)
    case Some{+ends}:
      end_reached(ends, stops, from, max)

# Whether some start has every stop (and an end) on a way of at most `max`.
def route_within(from: List<&2, Spot>, +stops: List<&2, List<&2, Spot>>, +to: Maybe<&2, List<&2, Spot>>, +max: U32) -> Bool:
  match from:
    case Nil{}:
      False{}
    case Con{+a, rest}:
      route_from(a, stops, to, max) || route_within(rest, stops, to, max)
