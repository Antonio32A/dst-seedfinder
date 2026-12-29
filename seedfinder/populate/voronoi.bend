import Base
import ../rng/pcg.bend as Pcg
import ../lua/math_random.bend as MathRandom
import ../data/blob.bend as Blob
import ../data/distribute.bend as Distribute
import ../data/rooms.bend as Rooms
import ../data/story.bend as StoryData
import ../worldsim/grid.bend as Grid
import ../worldsim/points.bend as Points
import ../worldsim/tiles/groups.bend as TileGroups
import ../storygen/graph.bend as StoryGraph
import ./entities.bend as Entities
import ./counts.bend as PopulateCounts
import ./nodes.bend as PopulateNodes
import ./state.bend as PopulateState
import ../data/builds.bend as Builds

# Node:PopulateVoronoi (graphnode.lua) and Graph:PopulateVoronoi's traversal: GetPointsForSite, the countprefabs,
# the map tag items, then the distributed prefabs, each through Node:AddEntity (dropped off land, else ReserveTile
# and a position with the random offset).

def closure_of(+kind: U32, +value: U32) -> U32:
  Bool.pick(U32, U32.is_eq(kind, 1), value, 0)

def found_data(xs: List<&2, PopulateNodes.Count>, found: Bool, +prefab: U32, +closure: U32) -> U32:
  match xs:
    case Nil{}:
      Bool.pick(U32, found, closure, 0)
    case Con{PopulateNodes.Count{+k, +kind, +v}, rest}:
      match found:
        case True{}:
          closure
        case False{}:
          found_data(rest, U32.is_eq(k, prefab), prefab, closure_of(kind, v))

# The prefabdata closure (data/closures.bend id) for a prefab, 0 when it has none.
def data_closure(+xs: List<&2, PopulateNodes.Count>, +prefab: U32) -> U32:
  found_data(xs, False{}, prefab, 0)

# What adding an entity needs of the context.
type Frame is Data:
  Frame{width: U32, height: U32, tracing: Bool}

def frame(+c: PopulateState.Ctx) -> Frame:
  Frame{PopulateState.width_of(c), PopulateState.height_of(c), PopulateState.tracing_of(c)}

def placed(got: Grid.Grid & Bool, +f: Frame, +prefab: U32, +p: Points.Pt, +closure: U32, +rng: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>) -> PopulateState.Land:
  (g, _) = got
  match f p:
    case Frame{+width, +height, +tracing} Points.Pt{+x, +y, _}:
      +e = Entities.tile_entity(prefab, x, y, width, height, True{}, rng)
      PopulateState.added_in(tracing, PopulateState.Land{g, rng, ents, events}, Entities.with_rng(e, PopulateCounts.prefab_data_call(closure, Entities.rng_of(e))))

def add_on(land: Bool, g: Grid.Grid, +f: Frame, +prefab: U32, +p: Points.Pt, +closure: U32, rng: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>) -> PopulateState.Land:
  match land:
    case False{}:
      PopulateState.Land{g, rng, ents, events}
    case True{}:
      match p:
        case Points.Pt{+x, +y, +t}:
          placed(Points.reserve_tile(g, x, y), f, prefab, Points.Pt{x, y, t}, closure, rng, ents, events)

def add_tile(got: Grid.Grid & U32, +f: Frame, +prefab: U32, +p: Points.Pt, +closure: U32, rng: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>) -> PopulateState.Land:
  (g, +tile) = got
  add_on(TileGroups.is_land(tile), g, f, prefab, p, closure, rng, ents, events)

# Node:AddEntity with rand_offset: GetTile, then PopulateWorld_AddEntity on land (a prefabdata `closure` is called after the
# offsets).
def add_entity(+f: Frame, +prefab: U32, +p: Points.Pt, +closure: U32, l: PopulateState.Land) -> PopulateState.Land:
  match p:
    case Points.Pt{+x, +y, +t}:
      match l:
        case PopulateState.Land{g, +rng, +ents, +events}:
          add_tile(Points.get_tile(g, x, y), f, prefab, Points.Pt{x, y, t}, closure, rng, ents, events)

def point_tile(+p: Points.Pt) -> U32:
  match p:
    case Points.Pt{_, _, +t}:
      t

# A node's population in progress: the unused points, and false once PopulateVoronoi returned early.
type Walk is Type:
  Walk{land: PopulateState.Land, pts: List<&2, Points.Pt>, alive: Bool}

def place_count(n: Nat, w: Walk, +f: Frame, +prefab: U32, +closure: U32) -> Walk:
  match n:
    case 0n:
      w
    case 1n+p:
      match w:
        case Walk{l, +pts, +alive}:
          match pts:
            case Nil{}:
              Walk{l, Nil{}, alive}
            case Con{+pt, rest}:
              place_count(p, Walk{add_entity(f, prefab, pt, closure, l), rest, alive}, f, prefab, closure)

def still(w: Walk) -> Walk:
  match w:
    case Walk{l, +pts, +alive}:
      Walk{l, pts, alive && Bool.not(List.is_empty(&2, Points.Pt, pts))}

type Counted is Data:
  Counted{key: U32, count: U32}

def found_count(xs: List<&2, Counted>, found: Bool, +key: U32, +count: U32) -> U32:
  match xs:
    case Nil{}:
      Bool.pick(U32, found, count, 0)
    case Con{Counted{+k, +n}, rest}:
      match found:
        case True{}:
          count
        case False{}:
          found_count(rest, U32.is_eq(k, key), key, n)

def place_counts(keys: List<&2, U32>, w: Walk, +counts: List<&2, Counted>, +data: List<&2, PopulateNodes.Count>, +f: Frame) -> Walk:
  match keys:
    case Nil{}:
      w
    case Con{+key, rest}:
      match w:
        case Walk{l, +pts, +alive}:
          match alive:
            case False{}:
              Walk{l, pts, False{}}
            case True{}:
              +closure = data_closure(data, key)
              +n = found_count(counts, False{}, key, 0)
              place_counts(rest, still(place_count(U32.to_nat(n), Walk{l, pts, True{}}, f, key, closure)), counts, data, f)

type Evaluated is Data:
  Evaluated{counts: List<&2, Counted>, total: U32, rng: Pcg.Rng}

def keep_counted(pending: Bool, +key: U32, +n: U32, +acc: List<&2, Counted>) -> List<&2, Counted>:
  match pending:
    case True{}:
      Counted{key, n} <> acc
    case False{}:
      acc

# The countprefabs values in pairs() order (closures called with the kept point count), and their sum.
def evaluate(xs: List<&2, PopulateNodes.Count>, got: U32 & Pcg.Rng, +key: U32, +pending: Bool, +area: U32, +width: U32, +acc: List<&2, Counted>, +total: U32) -> Evaluated:
  match xs:
    case Nil{}:
      (+n, rng) = got
      Evaluated{keep_counted(pending, key, n, acc), (total + n : U32), rng}
    case Con{PopulateNodes.Count{+k, +kind, +v}, rest}:
      (+n, rng) = got
      evaluate(rest, PopulateCounts.value_of(kind, v, area, width, rng), k, True{}, area, width, keep_counted(pending, key, n, acc), (total + n : U32))

def counts_if(enough: Bool, l: PopulateState.Land, +pts: List<&2, Points.Pt>, +order: List<&2, U32>, +counts: List<&2, Counted>, +data: List<&2, PopulateNodes.Count>, +f: Frame) -> Walk:
  match enough:
    case False{}:
      Walk{l, pts, False{}}
    case True{}:
      place_counts(order, Walk{l, pts, True{}}, counts, data, f)

def counted_walk(e: Evaluated, l: PopulateState.Land, +pts: List<&2, Points.Pt>, +area: U32, +order: List<&2, U32>, +data: List<&2, PopulateNodes.Count>, +f: Frame) -> Walk:
  match e:
    case Evaluated{+counts, +total, +rng}:
      +enough = Bool.not((area < total : U32))
      counts_if(enough, PopulateState.with_rng(l, rng), pts, order, counts, data, f)

def extra_step(alive: Bool, l: PopulateState.Land, +pt: Points.Pt, +more: List<&2, Points.Pt>, +prefab: U32, +f: Frame) -> Walk:
  match alive:
    case False{}:
      Walk{l, pt <> more, False{}}
    case True{}:
      Walk{add_entity(f, prefab, pt, 0, l), more, True{}}

def place_extras(xs: List<&2, U32>, w: Walk, +f: Frame) -> Walk:
  match xs:
    case Nil{}:
      w
    case Con{+prefab, rest}:
      match w:
        case Walk{l, +pts, +alive}:
          match pts:
            case Nil{}:
              Walk{l, Nil{}, False{}}
            case Con{+pt, +more}:
              place_extras(rest, still(extra_step(alive, l, pt, more, prefab, f)), f)

def fold_choice(pending: Bool, +index: U32, +count: U32, +v: U32) -> U32:
  match pending:
    case False{}:
      index
    case True{}:
      ((index * count : U32) + (U32.min(v, count) - 1 : U32) : U32)

# resolveswappableprefabs: one GetRandomItem (math.random(n)) per swappable entry, in pairs() order, as the mixed
# radix case index (first entry most significant).
def resolve(n: Nat, +entries: List<&2, U32>, +index: U32, got: U32 & Pcg.Rng, +count: U32, +pending: Bool) -> U32 & Pcg.Rng:
  match n:
    case 0n:
      (+v, rng) = got
      (fold_choice(pending, index, count, v), rng)
    case 1n+p:
      (+v, rng) = got
      +next = Blob.at(entries, 1)
      resolve(p, Blob.drop(entries, 2), fold_choice(pending, index, count, v), MathRandom.random_upto(rng, next), next, True{})

def distribute_add(skip: Bool, l: PopulateState.Land, +f: Frame, +prefab: U32, +pt: Points.Pt, +data: List<&2, PopulateNodes.Count>) -> PopulateState.Land:
  match skip:
    case True{}:
      l
    case False{}:
      add_entity(f, prefab, pt, data_closure(data, prefab), l)

def distribute_pick(got: U32 & Pcg.Rng, l: PopulateState.Land, +f: Frame, +pt: Points.Pt, +data_of: List<&2, PopulateNodes.Count>) -> PopulateState.Land:
  (+prefab, rng) = got
  distribute_add(U32.is_eq(prefab, 4294967295), PopulateState.with_rng(l, rng), f, prefab, pt, data_of)

# pickspawnprefab's prepared items per tile seen so far in the node (the variant is fixed per node).
type Cached is Data:
  Cached{tile: U32, items: PopulateCounts.Prepared}

def head_is(xs: List<&2, Cached>, +tile: U32) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{Cached{+t, _}, _}:
      U32.is_eq(t, tile)

def cache_hit(xs: List<&2, Cached>, +tile: U32) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{Cached{+t, _}, rest}:
      U32.is_eq(t, tile) || cache_hit(rest, tile)

# pickspawnprefab on the cached items of `tile`; `found`: they are the head's.
def cache_pick(xs: List<&2, Cached>, found: Bool, +tile: U32, rng: Pcg.Rng) -> U32 & Pcg.Rng:
  match xs:
    case Nil{}:
      (4294967295, rng)
    case Con{Cached{_, +p}, +rest}:
      match found:
        case True{}:
          PopulateCounts.pick_prepared(p, rng)
        case False{}:
          cache_pick(rest, head_is(rest, tile), tile, rng)

def cache_with(+build: Builds.Build, hit: Bool, +cache: List<&2, Cached>, +variant: U32, +tile: U32) -> List<&2, Cached>:
  match hit:
    case True{}:
      cache
    case False{}:
      Cached{tile, PopulateCounts.prepare(build, variant, tile)} <> cache

type Spread is Type:
  Spread{land: PopulateState.Land, cache: List<&2, Cached>}

def spread_land(sp: Spread) -> PopulateState.Land:
  match sp:
    case Spread{l, _}:
      l

def distribute_cached(l: PopulateState.Land, +kept: List<&2, Cached>, +f: Frame, +pt: Points.Pt, +data: List<&2, PopulateNodes.Count>) -> Spread:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      +tile = point_tile(pt)
      Spread{distribute_pick(cache_pick(kept, head_is(kept, tile), tile, rng), PopulateState.Land{g, rng, ents, events}, f, pt, data), kept}

def distribute_try(+build: Builds.Build, hit: Bool, l: PopulateState.Land, +cache: List<&2, Cached>, +f: Frame, +variant: U32, +pt: Points.Pt, +data: List<&2, PopulateNodes.Count>) -> Spread:
  match hit:
    case False{}:
      Spread{l, cache}
    case True{}:
      +tile = point_tile(pt)
      distribute_cached(l, cache_with(build, cache_hit(cache, tile), cache, variant, tile), f, pt, data)

# A search for the next point whose math.random() is below the distribute percent: whether `pt` is one, the points after
# it and the RNG after its draw.
type Seek is Data:
  Seek{hit: Bool, pt: Points.Pt, rest: List<&2, Points.Pt>, rng: Pcg.Rng}

def seek(pts: List<&2, Points.Pt>, +hit: Bool, +pt: Points.Pt, +hi: U32, +lo: U32, +threshold: U32) -> Seek:
  match pts:
    case Nil{}:
      Seek{hit, pt, Nil{}, Pcg.Rng{hi, lo}}
    case Con{+next, rest}:
      match hit:
        case True{}:
          Seek{True{}, pt, next <> rest, Pcg.Rng{hi, lo}}
        case False{}:
          seek(rest, (Pcg.output(hi, lo) < threshold : U32), next, Pcg.step_hi(hi, lo), Pcg.step_lo(lo), threshold)

def seek_from(+pt: Points.Pt, rest: List<&2, Points.Pt>, rng: Pcg.Rng, +threshold: U32) -> Seek:
  match rng:
    case Pcg.Rng{+hi, +lo}:
      seek(rest, (Pcg.output(hi, lo) < threshold : U32), pt, Pcg.step_hi(hi, lo), Pcg.step_lo(lo), threshold)

def distribute_sought(+build: Builds.Build, sk: Seek, g: Grid.Grid, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>, +cache: List<&2, Cached>, +f: Frame, +variant: U32, +data: List<&2, PopulateNodes.Count>) -> List<&2, Points.Pt> & Spread:
  match sk:
    case Seek{+hit, +pt, +rest, +rng}:
      (rest, distribute_try(build, hit, PopulateState.Land{g, rng, ents, events}, cache, f, variant, pt, data))

# `n` is at least the number of points.
def distribute_loop(+build: Builds.Build, n: Nat, got: List<&2, Points.Pt> & Spread, +f: Frame, +variant: U32, +threshold: U32, +data: List<&2, PopulateNodes.Count>) -> PopulateState.Land:
  match n:
    case 0n:
      (_, sp) = got
      spread_land(sp)
    case 1n+p:
      (pts, sp) = got
      match pts sp:
        case Nil{} Spread{l, _}:
          l
        case Con{+pt, rest} Spread{PopulateState.Land{g, +rng, +ents, +events}, +cache}:
          distribute_loop(build, p, distribute_sought(build, seek_from(pt, rest, rng, threshold), g, ents, events, cache, f, variant, data), f, variant, threshold, data)

def distribute_resolved(+build: Builds.Build, got: U32 & Pcg.Rng, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32, +pts: List<&2, Points.Pt>) -> PopulateState.Land:
  (+index, rng) = got
  +s = PopulateState.story_of(c)
  +room = PopulateNodes.room(build, s, node)
  +variant = Distribute.variant(build, room, StoryGraph.nf(s, node, StoryGraph.f_depth()), ((index * 8 : U32) + PopulateState.swaps_of(c) : U32))
  +cells = (PopulateState.width_of(c) * PopulateState.height_of(c) : U32)
  distribute_loop(build, U32.to_nat(cells), (pts, Spread{PopulateState.with_rng(l, rng), Nil{}}), frame(c), variant, Rooms.distribute_threshold(build, room), PopulateNodes.prefabdata(build, s, node))

def distribute_if(+build: Builds.Build, go: Bool, l: PopulateState.Land, +pts: List<&2, Points.Pt>, +c: PopulateState.Ctx, +node: U32) -> PopulateState.Land:
  match go:
    case False{}:
      l
    case True{}:
      match l:
        case PopulateState.Land{g, +rng, +ents, +events}:
          +s = PopulateState.story_of(c)
          +row = Distribute.cases(build, PopulateNodes.row(build, s, node))
          distribute_resolved(build, resolve(U32.to_nat(Blob.at(row, 0)), Blob.drop(row, 1), 0, (0, rng), 0, False{}), PopulateState.Land{g, rng, ents, events}, c, node, pts)

def distribute(+build: Builds.Build, on: Bool, w: Walk, +c: PopulateState.Ctx, +node: U32) -> PopulateState.Land:
  match w:
    case Walk{l, +pts, +alive}:
      distribute_if(build, on && alive, l, pts, c, node)

def counted_alive(+build: Builds.Build, alive: Bool, l: PopulateState.Land, +pts: List<&2, Points.Pt>, +c: PopulateState.Ctx, +node: U32) -> Walk:
  match alive:
    case False{}:
      Walk{l, pts, False{}}
    case True{}:
      match l:
        case PopulateState.Land{g, +rng, +ents, +events}:
          +s = PopulateState.story_of(c)
          +area = U32.from_nat(List.length(&2, Points.Pt, pts))
          counted_walk(evaluate(PopulateNodes.countprefabs(build, s, node), (0, rng), 0, False{}, area, PopulateState.width_of(c), Nil{}, 0),
            PopulateState.Land{g, rng, ents, events}, pts, area, PopulateNodes.generate_order(build, s, node), PopulateNodes.prefabdata(build, s, node), frame(c))

def counted(+build: Builds.Build, on: Bool, w: Walk, +c: PopulateState.Ctx, +node: U32) -> Walk:
  match on:
    case False{}:
      w
    case True{}:
      match w:
        case Walk{l, +pts, +alive}:
          counted_alive(build, alive, l, pts, c, node)

def points_noted(tracing: Bool, +ev: PopulateState.Ev, +events: List<&2, PopulateState.Ev>) -> List<&2, PopulateState.Ev>:
  match tracing:
    case True{}:
      ev <> events
    case False{}:
      events

def populate_points(+build: Builds.Build, p: Points.Picked, +c: PopulateState.Ctx, +node: U32, +before: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>) -> PopulateState.Land:
  match p:
    case Points.Picked{g, +rng, +n, +shuffled, +kept}:
      +s = PopulateState.story_of(c)
      +alive = Bool.not(List.is_empty(&2, Points.Pt, kept))
      +on = PopulateNodes.has_distribute_percent(build, s, node) && PopulateNodes.has_distribute(build, s, node)
      +noted = points_noted(PopulateState.tracing_of(c), PopulateState.EPoints{node, n, before, rng, shuffled, kept}, events)
      distribute(build, on, place_extras(PopulateNodes.extra_prefabs(build, s, PopulateState.slots_of(c), node), counted(build, PopulateNodes.has_countprefabs(build, s, node),
        Walk{PopulateState.Land{g, rng, ents, noted}, kept, alive}, c, node), frame(c)), c, node)

def populate_body(+build: Builds.Build, skip: Bool, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32) -> PopulateState.Land:
  match skip:
    case True{}:
      l
    case False{}:
      match l:
        case PopulateState.Land{g, +rng, +ents, +events}:
          populate_points(build, Points.points_for_site(PopulateState.windows_of(c), PopulateState.tracing_of(c), PopulateState.sites_of(c), PopulateState.site_of(c, node), g, rng), c, node, rng, ents, events)

def contentless(+build: Builds.Build, +s: StoryGraph.St, +node: U32) -> Bool:
  +none = Bool.not(PopulateNodes.has_countprefabs(build, s, node)) && Bool.not(PopulateNodes.has_distribute(build, s, node))
  StoryData.is_impassable(build, PopulateNodes.tile(s, node)) || Bool.not(PopulateNodes.has_contents(build, s, node)) || none

def skipped(+build: Builds.Build, +s: StoryGraph.St, +node: U32) -> Bool:
  PopulateNodes.has_custom_tiles(build, s, node) || contentless(build, s, node)

def noted_node(got: PopulateState.Land & Pcg.Rng, +node: U32, +before: Pcg.Rng) -> PopulateState.Land:
  (l, +after) = got
  PopulateState.noted(l, PopulateState.EPopulateNode{node, before, after})

# Node:PopulateVoronoi for one story node.
def populate_node(+build: Builds.Build, +c: PopulateState.Ctx, +node: U32, l: PopulateState.Land) -> PopulateState.Land:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      noted_node(PopulateState.rng_of(populate_body(build, skipped(build, PopulateState.story_of(c), node), PopulateState.Land{g, rng, ents, events}, c, node)), node, rng)

def populate_loop(+build: Builds.Build, nodes: List<&2, U32>, l: PopulateState.Land, +c: PopulateState.Ctx) -> PopulateState.Land:
  match nodes:
    case Nil{}:
      l
    case Con{+node, rest}:
      populate_loop(build, rest, populate_node(build, c, node, l), c)

def noted_land(got: PopulateState.Land & Pcg.Rng, +c: PopulateState.Ctx, +before: Pcg.Rng) -> PopulateState.Land:
  (l, +after) = got
  PopulateState.digest(PopulateState.noted(l, PopulateState.ELand{True{}, before, after}), c, 2)

# Graph:PopulateVoronoi on the root: every node of every child graph in traversal order.
def populate(+build: Builds.Build, +c: PopulateState.Ctx, l: PopulateState.Land) -> PopulateState.Land:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      noted_land(PopulateState.rng_of(populate_loop(build, PopulateNodes.populate_order(PopulateState.story_of(c)), PopulateState.Land{g, rng, ents, events}, c)), c, rng)
