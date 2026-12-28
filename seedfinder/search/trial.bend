import Base
import ../data/builds.bend as Builds
import ../data/draft_limits.bend as DraftLimits
import ../data/draft_trials.bend as DraftTrials
import ../data/prefab_places.bend as PrefabPlaces
import ../filters/bounds.bend as Bounds
import ../filters/shard_search.bend as ShardSearch
import ../gen/graph.bend as GenGraph
import ../worldsim/tiles/table.bend as TileTable
import ./screen.bend as SearchScreen
import ./story_floors.bend as StoryFloors

# Which of the fastest search's two looks at an attempt before the end of KK pass 1 (search/screen.bend) pay for a config:
# both are tried on the same few stored attempts of the build (data/draft_trials.bend), and one that would drop too few of
# them stays off. The answer depends only on the build, the shard and the filters, so it is the same for every part of a
# scan, thread count and machine.
#
# A look costs the same whether it drops an attempt or not. The draft's splits KK pass 1, which costs a caves search up to a
# sixth of its speed and a forest search up to a tenth, and pays from about 43% (caves) and 20% (forest) of the attempts
# dropped; the story's costs 1 to 7% and pays from about 4%. These are the percentages that turn them on.
def story_worth() -> U32:
  12

def draft_worth(+caves: Bool) -> U32:
  Bool.pick(U32, caves, 50, 25)

# A room of a stored attempt that can hold what a bound is about, and how far from it (SearchScreen.Reach).
type Held is Data:
  Held{trial: U32, vertex: U32, reach: SearchScreen.Reach}

# A bound with its prefabs' rooms in all the stored attempts; a pair is a way without stops.
type Rule is Data:
  There{at: List<&2, Held>}
  Way{from: List<&2, Held>, stops: List<&2, List<&2, Held>>, to: Maybe<&2, List<&2, Held>>, links: List<&2, Held>, max: U32}

# How a look places a room: by its vertex, or by its place on the draft (x and y in steps of Bounds.floor_step() grains,
# 10 bits each).
type Sight is Data:
  Story{graph: StoryFloors.Graph}
  Draft{places: TileTable.Tree<U32>, floors: TileTable.Tree<U32>}

type Seen is Data:
  Seen{trial: U32, sight: Sight}

def counted_from(n: Nat, +i: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      i <> counted_from(p, (i + 1 : U32))

def room_at(+site: Bounds.Place, +row: U32, +layouts: List<&2, U32>, +items: List<&2, U32>) -> SearchScreen.Room:
  +tiles = SearchScreen.widened(site, SearchScreen.tiles_around())
  SearchScreen.Room{0, tiles, tiles, site, row, layouts, items}

def maze_reach(+build: Builds.Build, sources: List<&2, Bounds.Source>, +task: U32, +most: U32) -> U32:
  match sources:
    case Nil{}:
      most
    case Con{Bounds.Source{+kind, +reach, +keys}, rest}:
      maze_reach(build, rest, task, Bool.pick(U32, U32.is_eq(kind, PrefabPlaces.kind_maze(build)) && SearchScreen.has(keys, task), U32.max(most, (reach + 1 : U32)), most))

# How far a kind of room, or a room of a maze, can hold the sources' prefabs.
def kind_reach(+build: Builds.Build, kind: List<&2, U32>, +sources: List<&2, Bounds.Source>) -> SearchScreen.Reach:
  match kind:
    case Con{0, Con{+row, Con{+layouts, +held}}}:
      SearchScreen.reach_in(build, sources, room_at(SearchScreen.point_cell(0, 0), row, List.take(&2, U32, held, U32.to_nat(layouts)), List.drop(&2, U32, held, U32.to_nat(layouts))), SearchScreen.Reach{0, 0})
    case Con{_, Con{+task, _}}:
      SearchScreen.Reach{maze_reach(build, sources, task, 0), 0}
    case _:
      SearchScreen.Reach{0, 0}

def held_in(holders: List<&2, U32>, +reach: SearchScreen.Reach, +rest: List<&2, Held>) -> List<&2, Held>:
  match holders:
    case Nil{}:
      rest
    case Con{+h, more}:
      Held{(h >> 10n : U32), (h .&. 1023 : U32), reach} <> held_in(more, reach, rest)

def holding(+build: Builds.Build, +reach: SearchScreen.Reach, +i: U32, +rest: List<&2, Held>) -> List<&2, Held>:
  match reach:
    case SearchScreen.Reach{0, 0}:
      rest
    case _:
      held_in(DraftTrials.holders(build, i), reach, rest)

# A kind of room with its row of the holders' table.
type Content is Data:
  Content{row: U32, holds: List<&2, U32>}

def kinds_from(+build: Builds.Build, rows: List<&2, U32>) -> List<&2, Content>:
  match rows:
    case Nil{}:
      Nil{}
    case Con{+i, rest}:
      Content{i, DraftTrials.kinds(build, i)} <> kinds_from(build, rest)

def held_by(+build: Builds.Build, kinds: List<&2, Content>, +sources: List<&2, Bounds.Source>) -> List<&2, Held>:
  match kinds:
    case Nil{}:
      Nil{}
    case Con{Content{+i, +holds}, rest}:
      holding(build, kind_reach(build, holds, sources), i, held_by(build, rest, sources))

def held(+build: Builds.Build, +kinds: List<&2, Content>, +at: Bounds.Places) -> List<&2, Held>:
  match at:
    case Bounds.Places{_, _, +sources}:
      held_by(build, kinds, sources)

def each_held(+build: Builds.Build, +kinds: List<&2, Content>, stops: List<&2, Bounds.Places>) -> List<&2, List<&2, Held>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+at, rest}:
      held(build, kinds, at) <> each_held(build, kinds, rest)

def end_held(+build: Builds.Build, +kinds: List<&2, Content>, +to: Maybe<&2, Bounds.Places>) -> Maybe<&2, List<&2, Held>>:
  match to:
    case None{}:
      None{}
    case Some{+at}:
      Some{held(build, kinds, at)}

def rule_of(+build: Builds.Build, +kinds: List<&2, Content>, bound: Bounds.Bound) -> Rule:
  match bound:
    case Bounds.Present{+at}:
      There{held(build, kinds, at)}
    case Bounds.Within{+from, +to, +links, +max}:
      Way{held(build, kinds, from), Nil{}, Some{held(build, kinds, to)}, held(build, kinds, links), max}
    case Bounds.Through{+from, +stops, +to, +links, +max}:
      Way{held(build, kinds, from), each_held(build, kinds, stops), end_held(build, kinds, to), held(build, kinds, links), max}

def rules_of(+build: Builds.Build, +kinds: List<&2, Content>, bounds: List<&2, Bounds.Bound>) -> List<&2, Rule>:
  match bounds:
    case Nil{}:
      Nil{}
    case Con{+b, rest}:
      rule_of(build, kinds, b) <> rules_of(build, kinds, rest)

def all_rules(+build: Builds.Build, +kinds: List<&2, Content>, filters: List<&2, List<&2, Bounds.Bound>>) -> List<&2, List<&2, Rule>>:
  match filters:
    case Nil{}:
      Nil{}
    case Con{+bounds, rest}:
      rules_of(build, kinds, bounds) <> all_rules(build, kinds, rest)

def site_at(+mark: U32, +floors: TileTable.Tree<U32>) -> Bounds.Place:
  Bounds.Point{((mark >> 10n) * Bounds.floor_step() : U32), ((mark .&. 1023) * Bounds.floor_step() : U32), 0, floors}

def site_of(+sight: Sight, +vertex: U32) -> Bounds.Place:
  match sight:
    case Story{_}:
      Bounds.Vertex{vertex, 0}
    case Draft{+places, +floors}:
      site_at(TileTable.at(~U32, places, vertex), floors)

def with_room(mine: Bool, +build: Builds.Build, +sight: Sight, +vertex: U32, +reach: SearchScreen.Reach, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match mine:
    case True{}:
      SearchScreen.room_places(build, reach, room_at(site_of(sight, vertex), 0, Nil{}, Nil{}), rest)
    case False{}:
      rest

# SearchScreen.places on a stored attempt.
def places(+build: Builds.Build, +a: Seen, all: List<&2, Held>) -> List<&2, Bounds.Place>:
  match a all:
    case _ Nil{}:
      Nil{}
    case Seen{+trial, +sight} Con{Held{+in, +vertex, +reach}, rest}:
      with_room(U32.is_eq(in, trial), build, sight, vertex, reach, places(build, Seen{trial, sight}, rest))

def each_places(+build: Builds.Build, +a: Seen, stops: List<&2, List<&2, Held>>) -> List<&2, List<&2, Bounds.Place>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+stop, rest}:
      places(build, a, stop) <> each_places(build, a, rest)

def end_places(+build: Builds.Build, +a: Seen, +to: Maybe<&2, List<&2, Held>>) -> Maybe<&2, List<&2, Bounds.Place>>:
  match to:
    case None{}:
      None{}
    case Some{+ends}:
      Some{places(build, a, ends)}

def each_spots(stops: List<&2, List<&2, Bounds.Place>>, +links: List<&2, Bounds.Place>) -> List<&2, List<&2, Bounds.Spot>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+stop, rest}:
      Bounds.spots(stop, links) <> each_spots(rest, links)

def end_spots(+to: Maybe<&2, List<&2, Bounds.Place>>, +links: List<&2, Bounds.Place>) -> Maybe<&2, List<&2, Bounds.Spot>>:
  match to:
    case None{}:
      None{}
    case Some{+ends}:
      Some{Bounds.spots(ends, links)}

def way_holds(+a: Seen, +from: List<&2, Bounds.Place>, +stops: List<&2, List<&2, Bounds.Place>>, +to: Maybe<&2, List<&2, Bounds.Place>>, +links: List<&2, Bounds.Place>, +max: U32) -> Bool:
  match a:
    case Seen{_, Story{+graph}}:
      StoryFloors.route_within(graph, from, stops, to, links, max)
    case Seen{_, Draft{_, _}}:
      Bounds.route_within(Bounds.spots(from, links), each_spots(stops, links), end_spots(to, links), max)

# SearchScreen's bound_told and bound_holds on a stored attempt.
def rule_holds(+build: Builds.Build, +a: Seen, rule: Rule) -> Bool:
  match rule:
    case There{+at}:
      Bool.not(List.is_empty(&2, Bounds.Place, places(build, a, at)))
    case Way{+from, +stops, +to, +links, +max}:
      way_holds(a, places(build, a, from), each_places(build, a, stops), end_places(build, a, to), places(build, a, links), max)

def rules_hold(+build: Builds.Build, +a: Seen, rules: List<&2, Rule>, ok: Bool) -> Bool:
  match rules ok:
    case Con{+r, rest} True{}:
      rules_hold(build, a, rest, rule_holds(build, a, r))
    case _ _:
      ok

def some_holds(+build: Builds.Build, +a: Seen, filters: List<&2, List<&2, Rule>>, found: Bool) -> Bool:
  match filters found:
    case Con{+rules, rest} False{}:
      some_holds(build, a, rest, rules_hold(build, a, rules, True{}))
    case _ _:
      found

# The attempts a look would drop.
def drops(+build: Builds.Build, attempts: List<&2, Seen>, +filters: List<&2, List<&2, Rule>>) -> List<&2, U32>:
  match attempts:
    case Nil{}:
      Nil{}
    case Con{Seen{+trial, +sight}, rest}:
      +more = drops(build, rest, filters)
      Bool.pick(List<&2, U32>, some_holds(build, Seen{trial, sight}, filters, False{}), more, trial <> more)

def links_of(edges: List<&2, U32>) -> List<&2, GenGraph.Link>:
  match edges:
    case Nil{}:
      Nil{}
    case Con{+e, rest}:
      GenGraph.Link{(e >> 10n : U32), (e .&. 1023 : U32)} <> links_of(rest)

# The stored attempts as each look sees them. They are numbered from 0 in each shard; `first` is the shard's first row.
def stories(+build: Builds.Build, trials: List<&2, U32>, +first: U32, +floors: List<&2, U32>) -> List<&2, Seen>:
  match trials:
    case Nil{}:
      Nil{}
    case Con{+t, rest}:
      +count = U32.from_nat(List.length(&2, U32, DraftTrials.places(build, (first + t : U32))))
      Seen{t, Story{StoryFloors.graph_with(count, links_of(DraftTrials.edges(build, (first + t : U32))), floors)}} <> stories(build, rest, first, floors)

def drafts(+build: Builds.Build, trials: List<&2, U32>, +first: U32, +floors: TileTable.Tree<U32>) -> List<&2, Seen>:
  match trials:
    case Nil{}:
      Nil{}
    case Con{+t, rest}:
      Seen{t, Draft{TileTable.from_list(~U32, DraftTrials.places(build, (first + t : U32)), 0), floors}} <> drafts(build, rest, first, floors)

# How many stored attempts each look would drop. The story's is only tried on those the draft's drops: it hardly ever drops
# another one, and takes longer to try.
type Dropped is Data:
  Dropped{trials: U32, stories: U32, drafts: U32}

def dropped(+build: Builds.Build, +shard: U32, +filters: List<&2, List<&2, Bounds.Bound>>) -> Dropped:
  +trials = DraftTrials.trials_of(build, shard)
  +first = DraftTrials.first_trial(build, shard)
  +rules = all_rules(build, kinds_from(build, counted_from(U32.to_nat(DraftTrials.kinds_of(build, shard)), DraftTrials.first_kind(build, shard))), filters)
  +far = drops(build, drafts(build, counted_from(U32.to_nat(trials), 0), first, TileTable.from_list(~U32, DraftLimits.draft_floors(build, shard), 0)), rules)
  +told = drops(build, stories(build, far, first, DraftLimits.hop_floors(build, shard)), rules)
  Dropped{trials, U32.from_nat(List.length(&2, U32, told)), U32.from_nat(List.length(&2, U32, far))}

def paying(+filters: List<&2, List<&2, Bounds.Bound>>, +drops: U32, +trials: U32, +worth: U32) -> Maybe<&2, List<&2, List<&2, Bounds.Bound>>>:
  Bool.pick(Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, (trials > 0 : U32) && (drops * 100 >= trials * worth : U32), Some{filters}, None{})

def with_paying(+screen: ShardSearch.Screen, +early: List<&2, List<&2, Bounds.Bound>>, +caves: Bool, +d: Dropped) -> ShardSearch.Screen:
  match screen d:
    case ShardSearch.Screen{+counted, +filters, _, _} Dropped{+trials, +stories, +drafts}:
      ShardSearch.Screen{counted, filters, paying(early, stories, trials, story_worth()), paying(early, drafts, trials, draft_worth(caves))}

def tried_on(+build: Builds.Build, +caves: Bool, +screen: ShardSearch.Screen) -> ShardSearch.Screen:
  match screen:
    case ShardSearch.Screen{_, _, Some{+early}, _}:
      with_paying(screen, early, caves, dropped(build, Bool.to_u32(caves), early))
    case _:
      screen

# A search with the looks that pay for its config.
def tried(+search: ShardSearch.Search) -> ShardSearch.Search:
  ShardSearch.with_screen(search, tried_on(ShardSearch.build(search), ShardSearch.caves(search), ShardSearch.screen(search)))

def look_of(+look: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, +chosen: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>) -> Maybe<&2, List<&2, List<&2, Bounds.Bound>>>:
  match chosen:
    case None{}:
      None{}
    case Some{_}:
      look

def looks_of(+screen: ShardSearch.Screen, +chosen: ShardSearch.Screen) -> ShardSearch.Screen:
  match screen chosen:
    case ShardSearch.Screen{+counted, +filters, +stories, +drafts} ShardSearch.Screen{_, _, +told, +drawn}:
      ShardSearch.Screen{counted, filters, look_of(stories, told), look_of(drafts, drawn)}

# A search that uses only the looks that `chosen` uses, whatever pays for its own filters.
def with_looks_of(+search: ShardSearch.Search, +chosen: ShardSearch.Search) -> ShardSearch.Search:
  ShardSearch.with_screen(search, looks_of(ShardSearch.screen(search), ShardSearch.screen(chosen)))
