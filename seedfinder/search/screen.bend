import Base
import ../f32/ops.bend as F32Ops
import ../data/builds.bend as Builds
import ../data/prefab_places.bend as PrefabPlaces
import ../filters/bounds.bend as Bounds
import ../gen/generate.bend as Generate
import ../gen/graph.bend as GenGraph
import ../gen/maze_tags.bend as MazeTags
import ../native/voronoi.bend as NativeVoronoi
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../data/draft_limits.bend as DraftLimits
import ../worldsim/layout/space.bend as LayoutSpace
import ../worldsim/tiles/table.bend as TileTable
import ./story_floors.bend as StoryFloors
import ../populate/nodes.bend as PopulateNodes
import ../storygen/catalog.bend as StoryCatalog
import ../storygen/graph.bend as StoryGraph
import ../worldsim/voronoi/polygon.bend as VoronoiPolygon

# The fast search's check of an attempt at JTiles, where its rooms have their final cells: whether some filter can
# still match, by the boxes the prefabs of its bounds (filters/bounds.bend) can be in.
#
# A room's own prefabs stand on its site's tiles: the corners inside its polygon within 20 tiles of the site
# (SiteTiles.counted_site_tiles), or its centroid (the caves' custom tile rooms). A layout's centre is less than a tile
# from one of them, or within 2 tiles of the site when its position is CENTER; a maze's layouts lie on grid cells made
# of its rooms' tiles. The table's reaches hold those snaps.
#
# The fastest search also checks an attempt twice in KK pass 1, by estimates (data/draft_limits.bend) instead of boxes: on
# its story, by the hops between its rooms, and on its draft, the positions after the pass's first runs.

# A room of the attempt: its story node, the place of its tiles, of its polygon and of its site, and what it holds (its row
# of data/rooms.bend, its layouts and its map tag items).
type Room is Data:
  Room{node: U32, tiles: Bounds.Place, cell: Bounds.Place, site: Bounds.Place, row: U32, layouts: List<&2, U32>, items: List<&2, U32>}

type Attempt is Data:
  Attempt{build: Builds.Build, story: StoryGraph.St, rooms: List<&2, Room>}

# A tile coordinate in grains (filters/bounds.bend), rounded down; 64 tiles are added, so what a room off the map's edge
# reaches is no wrapped number.
def grains(+tile: U32) -> U32:
  F32.to_u32((F32Ops.from_bits(tile) * 32.0 + 2048.0 : F32))

def site_radius() -> U32:
  640

# Half a tile between an instance and the tile centre a walk starts from, and the rounding of the boxes.
def slack() -> U32:
  18

def grown(+b: Bounds.Box, +by: U32) -> Bounds.Box:
  match b:
    case Bounds.Box{+x0, +y0, +x1, +y1}:
      Bounds.Box{Bounds.less(x0, by), Bounds.less(y0, by), (x1 + by : U32), (y1 + by : U32)}

def widened(+p: Bounds.Place, +by: U32) -> Bounds.Place:
  match p:
    case Bounds.Cell{+box}:
      Bounds.Cell{grown(box, by)}
    case Bounds.Point{+x, +y, +around, +floors}:
      Bounds.Point{x, y, (around + by : U32), floors}
    case Bounds.Vertex{+v, +around}:
      Bounds.Vertex{v, (around + by : U32)}

def with_point(+b: Bounds.Box, +x: U32, +y: U32) -> Bounds.Box:
  match b:
    case Bounds.Box{+x0, +y0, +x1, +y1}:
      Bounds.Box{U32.min(x0, x), U32.min(y0, y), U32.max(x1, x), U32.max(y1, y)}

def around(points: List<&2, VoronoiPolygon.P32>, +b: Bounds.Box) -> Bounds.Box:
  match points:
    case Nil{}:
      b
    case Con{VoronoiPolygon.P32{+x, +y}, rest}:
      around(rest, with_point(b, grains(x), grains(y)))

def clipped(+b: Bounds.Box, +x: U32, +y: U32) -> Bounds.Box:
  match b:
    case Bounds.Box{+x0, +y0, +x1, +y1}:
      Bounds.Box{U32.max(x0, Bounds.less(x, site_radius())), U32.max(y0, Bounds.less(y, site_radius())),
        U32.min(x1, (x + site_radius() : U32)), U32.min(y1, (y + site_radius() : U32))}

def static_layouts(statics: List<&2, PopulateNodes.Static>) -> List<&2, U32>:
  match statics:
    case Nil{}:
      Nil{}
    case Con{PopulateNodes.Static{_, _, _, +layout}, rest}:
      layout <> static_layouts(rest)

def start_layouts(+build: Builds.Build, +s: StoryGraph.St, +node: U32) -> List<&2, U32>:
  Bool.pick(List<&2, U32>, PopulateNodes.is_start(s, node), [PopulateNodes.start_layout_of(build, PopulateNodes.is_caves(s, node))], Nil{})

def layouts_in(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, +node: U32) -> List<&2, U32>:
  List.append(&2, U32, start_layouts(build, s, node),
    List.append(&2, U32, PopulateNodes.extra_layouts(slots, node), static_layouts(PopulateNodes.pieces(build, slots, node))))

def point_cell(+x: U32, +y: U32) -> Bounds.Place:
  Bounds.Cell{Bounds.Box{x, y, x, y}}

def room_of(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, +node: U32, +tiles: Bounds.Place, +cell: Bounds.Place, +site: Bounds.Place) -> Room:
  Room{node, tiles, cell, site, PopulateNodes.room(build, s, node), layouts_in(build, s, slots, node), PopulateNodes.extra_prefabs(build, s, slots, node)}

# The rooms whose site has a polygon (a site without one has no tiles).
def rooms_of(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, nodes: List<&2, U32>, sites: List<&2, VoronoiPolygon.SiteIn>, polys: List<&2, VoronoiPolygon.Poly>) -> List<&2, Room>:
  match nodes sites polys:
    case Con{+n, ns} Con{VoronoiPolygon.SiteIn{+x, +y, _, _, _}, ss} Con{VoronoiPolygon.Poly{Con{VoronoiPolygon.P32{+px, +py}, +points}, +cx, +cy, _, _}, ps}:
      +cell = around(points, Bounds.Box{grains(px), grains(py), grains(px), grains(py)})
      room_of(build, s, slots, n, Bounds.Cell{with_point(clipped(cell, grains(x), grains(y)), grains(cx), grains(cy))}, Bounds.Cell{cell},
        point_cell(grains(x), grains(y))) <> rooms_of(build, s, slots, ns, ss, ps)
    case Con{_, ns} Con{_, ss} Con{_, ps}:
      rooms_of(build, s, slots, ns, ss, ps)
    case _ _ _:
      Nil{}

def tile_polys(+ahead: Maybe<&2, NativeVoronoi.Ahead>, +c: Generate.Seed, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>) -> List<&2, VoronoiPolygon.Poly>:
  match ahead:
    case Some{NativeVoronoi.Ahead{_, +polys, _}}:
      polys
    case None{}:
      Generate.cells_polys(Generate.tile_build(c, size, sites))

def attempt_of(+build: Builds.Build, +c: Generate.Seed, +s: StoryGraph.St, +k: GenGraph.Klei, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>, +ahead: Maybe<&2, NativeVoronoi.Ahead>) -> Attempt:
  Attempt{build, s, rooms_of(build, s, PopulateNodes.slots(s), GenGraph.vertices_of(k), Generate.tile_centred(size, sites), tile_polys(ahead, c, size, sites))}

# How far a room's tiles usually are from its site.
def tiles_around() -> U32:
  256

def moving_room(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, +node: U32, +site: Bounds.Place) -> Room:
  +tiles = widened(site, tiles_around())
  room_of(build, s, slots, node, tiles, tiles, site)

def story_rooms(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, nodes: List<&2, U32>, +v: U32) -> List<&2, Room>:
  match nodes:
    case Nil{}:
      Nil{}
    case Con{+n, rest}:
      moving_room(build, s, slots, n, Bounds.Vertex{v, 0}) <> story_rooms(build, s, slots, rest, (v + 1 : U32))

def story_attempt(+build: Builds.Build, +s: StoryGraph.St, +k: GenGraph.Klei) -> Attempt:
  Attempt{build, s, story_rooms(build, s, PopulateNodes.slots(s), GenGraph.vertices_of(k), 0)}

# A coordinate of a pass (tiles, around 0) in grains, moved by 2048 tiles so that it is no negative number.
def draft_grains(+at: F64Repr.F64) -> U32:
  F64Repr.to_i32(F64Repr.floor(F64Arith.add(F64Arith.mul(at, F64Repr.from_u32(32)), F64Repr.from_u32(65536))))

def draft_rooms(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, nodes: List<&2, U32>, positions: List<&2, LayoutSpace.Vec>, +floors: TileTable.Tree<U32>) -> List<&2, Room>:
  match nodes positions:
    case Con{+n, ns} Con{LayoutSpace.Vec{+x, +y}, ps}:
      moving_room(build, s, slots, n, Bounds.Point{draft_grains(x), draft_grains(y), 0, floors}) <> draft_rooms(build, s, slots, ns, ps, floors)
    case _ _:
      Nil{}

def draft_attempt(+build: Builds.Build, +caves: Bool, +s: StoryGraph.St, +k: GenGraph.Klei, +positions: List<&2, LayoutSpace.Vec>) -> Attempt:
  Attempt{build, s, draft_rooms(build, s, PopulateNodes.slots(s), GenGraph.vertices_of(k), positions, TileTable.from_list(~U32, DraftLimits.draft_floors(build, Bool.to_u32(caves)), 0))}

def has(keys: List<&2, U32>, +key: U32) -> Bool:
  match keys:
    case Nil{}:
      False{}
    case Con{+k, rest}:
      U32.is_eq(k, key) || has(rest, key)

def has_any(wanted: List<&2, U32>, +keys: List<&2, U32>) -> Bool:
  match wanted:
    case Nil{}:
      False{}
    case Con{+w, rest}:
      has(keys, w) || has_any(rest, keys)

# How far a room's prefabs can be from its tiles and from its site, plus 1 (0: none there).
type Reach is Data:
  Reach{tiles: U32, site: U32}

def reach_grown(+hit: Bool, +centred: Bool, +reach: U32, +r: Reach) -> Reach:
  match r:
    case Reach{+tiles, +site}:
      Reach{Bool.pick(U32, hit && Bool.not(centred), U32.max(tiles, (reach + 1 : U32)), tiles), Bool.pick(U32, hit && centred, U32.max(site, (reach + 1 : U32)), site)}

def is_either(+kind: U32, +a: U32, +b: U32) -> Bool:
  U32.is_eq(kind, a) || U32.is_eq(kind, b)

def held_by(+build: Builds.Build, +room: Room, +kind: U32, +keys: List<&2, U32>) -> Bool:
  match room:
    case Room{_, _, _, _, +row, +layouts, +items}:
      Bool.pick(Bool, U32.is_eq(kind, PrefabPlaces.kind_item(build)), has_any(items, keys),
        Bool.pick(Bool, is_either(kind, PrefabPlaces.kind_layout(build), PrefabPlaces.kind_layout_centre(build)), has_any(layouts, keys),
          is_either(kind, PrefabPlaces.kind_room(build), PrefabPlaces.kind_room_centre(build)) && has(keys, row)))

def reach_in(+build: Builds.Build, sources: List<&2, Bounds.Source>, +room: Room, +r: Reach) -> Reach:
  match sources:
    case Nil{}:
      r
    case Con{Bounds.Source{+kind, +reach, +keys}, rest}:
      reach_in(build, rest, room, reach_grown(held_by(build, room, kind, keys), is_either(kind, PrefabPlaces.kind_room_centre(build), PrefabPlaces.kind_layout_centre(build)), reach, r))

def reach_grains(+build: Builds.Build, +reach: U32) -> U32:
  (reach * (32 / PrefabPlaces.reach_scale(build)) + slack() : U32)

def place_if(+build: Builds.Build, +reach: U32, +p: Bounds.Place, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  Bool.pick(List<&2, Bounds.Place>, U32.is_zero(reach), rest, widened(p, reach_grains(build, (reach - 1 : U32))) <> rest)

def room_places(+build: Builds.Build, +r: Reach, +room: Room, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match r room:
    case Reach{+wide, +centred} Room{_, +tiles, _, +site, _, _, _}:
      place_if(build, wide, tiles, place_if(build, centred, site, rest))

def rooms_places(+build: Builds.Build, rooms: List<&2, Room>, +sources: List<&2, Bounds.Source>, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match rooms:
    case Nil{}:
      rest
    case Con{+room, more}:
      room_places(build, reach_in(build, sources, room, Reach{0, 0}), room, rooms_places(build, more, sources, rest))

def both(+a: Bounds.Box, +b: Bounds.Box) -> Bounds.Box:
  match a:
    case Bounds.Box{+x0, +y0, +x1, +y1}:
      with_point(with_point(b, x0, y0), x1, y1)

# One box around all boxes; rooms that will move stay apart.
def united(+p: Bounds.Place, +found: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match p found:
    case Bounds.Cell{+a} Con{Bounds.Cell{+b}, _}:
      [Bounds.Cell{both(a, b)}]
    case _ _:
      p <> found

# The box of the polygons of the rooms of the given nodes.
def cells_places(rooms: List<&2, Room>, +nodes: List<&2, U32>, +found: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match rooms:
    case Nil{}:
      found
    case Con{Room{+node, _, +cell, _, _, _, _}, rest}:
      cells_places(rest, nodes, Bool.pick(List<&2, Bounds.Place>, has(nodes, node), united(cell, found), found))

def all_widened(places: List<&2, Bounds.Place>, +by: U32, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match places:
    case Nil{}:
      rest
    case Con{+p, more}:
      widened(p, by) <> all_widened(more, by, rest)

def nodes_places(+build: Builds.Build, rooms: List<&2, Room>, +nodes: List<&2, U32>, +reach: U32, +rest: List<&2, Bounds.Place>) -> List<&2, Bounds.Place>:
  match rooms:
    case Nil{}:
      rest
    case Con{Room{+node, +tiles, _, _, _, _, _}, more}:
      +tail = nodes_places(build, more, nodes, reach, rest)
      Bool.pick(List<&2, Bounds.Place>, has(nodes, node), widened(tiles, reach_grains(build, reach)) <> tail, tail)

# The boxes of the mazes of the caves tasks `keys`: every tile of a maze's cell is a tile of one of its rooms.
def mazes_of(+a: Attempt, graphs: List<&2, U32>, +keys: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Place>:
  match a graphs:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, +s, +rooms} Con{+g, rest}:
      +tail = mazes_of(Attempt{build, s, rooms}, rest, keys, reach)
      Bool.pick(List<&2, Bounds.Place>, has(keys, StoryCatalog.cave_task(StoryGraph.gf(s, g, StoryGraph.g_part()))),
        nodes_places(build, rooms, MazeTags.nodes(build, s, "Maze", g), reach, tail), tail)

# The boxes of the labyrinths: a dead end can lie off the rooms' tiles, but not off the box of their polygons.
def labyrinths(+a: Attempt, graphs: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Place>:
  match a graphs:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, +s, +rooms} Con{+g, rest}:
      all_widened(cells_places(rooms, MazeTags.nodes(build, s, "Labyrinth", g), Nil{}), reach_grains(build, reach),
        labyrinths(Attempt{build, s, rooms}, rest, reach))

def maze_places(+a: Attempt, on: Bool, +keys: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Place>:
  match a on:
    case _ False{}:
      Nil{}
    case Attempt{+build, +s, _} True{}:
      mazes_of(a, MazeTags.tasks(build, s, "Maze"), keys, reach)

def labyrinth_places(+a: Attempt, on: Bool, +reach: U32) -> List<&2, Bounds.Place>:
  match a on:
    case _ False{}:
      Nil{}
    case Attempt{+build, +s, _} True{}:
      labyrinths(a, MazeTags.tasks(build, s, "Labyrinth"), reach)

def mazes_places(+a: Attempt, sources: List<&2, Bounds.Source>) -> List<&2, Bounds.Place>:
  match a sources:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, _, _} Con{Bounds.Source{+kind, +reach, +keys}, rest}:
      +maze = U32.is_eq(kind, PrefabPlaces.kind_maze(build))
      List.append(&2, Bounds.Place, maze_places(a, maze, keys, reach),
        List.append(&2, Bounds.Place, labyrinth_places(a, maze && has(keys, PrefabPlaces.labyrinth_task(build)), reach), mazes_places(a, rest)))

def places(+a: Attempt, +at: Bounds.Places) -> List<&2, Bounds.Place>:
  match a at:
    case Attempt{+build, _, +rooms} Bounds.Places{_, _, +sources}:
      rooms_places(build, rooms, sources, mazes_places(a, sources))

def spots(+a: Attempt, +at: Bounds.Places, +links: List<&2, Bounds.Place>) -> List<&2, Bounds.Spot>:
  Bounds.spots(places(a, at), links)

def stops_spots(+a: Attempt, stops: List<&2, Bounds.Places>, +links: List<&2, Bounds.Place>) -> List<&2, List<&2, Bounds.Spot>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+at, rest}:
      spots(a, at, links) <> stops_spots(a, rest, links)

def end_spots(+a: Attempt, +to: Maybe<&2, Bounds.Places>, +links: List<&2, Bounds.Place>) -> Maybe<&2, List<&2, Bounds.Spot>>:
  match to:
    case None{}:
      None{}
    case Some{+at}:
      Some{spots(a, at, links)}

def bound_holds(+a: Attempt, bound: Bounds.Bound) -> Bool:
  match bound:
    case Bounds.Present{+at}:
      Bool.not(List.is_empty(&2, Bounds.Place, places(a, at)))
    case Bounds.Within{+from, +to, +links, +max}:
      +ends = places(a, links)
      Bounds.pair_within(spots(a, from, ends), spots(a, to, ends), max)
    case Bounds.Through{+from, +stops, +to, +links, +max}:
      +ends = places(a, links)
      Bounds.route_within(spots(a, from, ends), stops_spots(a, stops, ends), end_spots(a, to, ends), max)

def bounds_hold(+a: Attempt, bounds: List<&2, Bounds.Bound>, ok: Bool) -> Bool:
  match bounds ok:
    case Con{+b, rest} True{}:
      bounds_hold(a, rest, bound_holds(a, b))
    case _ _:
      ok

def some_filter(+a: Attempt, filters: List<&2, List<&2, Bounds.Bound>>, found: Bool) -> Bool:
  match filters found:
    case Con{+bounds, rest} False{}:
      some_filter(a, rest, bounds_hold(a, bounds, True{}))
    case _ _:
      found

# Whether some filter can still match an attempt at JTiles (its fields).
def possible(+build: Builds.Build, +filters: List<&2, List<&2, Bounds.Bound>>, +c: Generate.Seed, +s: StoryGraph.St, +k: GenGraph.Klei, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>, +ahead: Maybe<&2, NativeVoronoi.Ahead>) -> Bool:
  some_filter(attempt_of(build, c, s, k, size, sites, ahead), filters, False{})

def stops_places(+a: Attempt, stops: List<&2, Bounds.Places>) -> List<&2, List<&2, Bounds.Place>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+at, rest}:
      places(a, at) <> stops_places(a, rest)

def end_places(+a: Attempt, +to: Maybe<&2, Bounds.Places>) -> Maybe<&2, List<&2, Bounds.Place>>:
  match to:
    case None{}:
      None{}
    case Some{+at}:
      Some{places(a, at)}

# bound_holds on an attempt's story.
def bound_told(+a: Attempt, +g: StoryFloors.Graph, bound: Bounds.Bound) -> Bool:
  match bound:
    case Bounds.Present{+at}:
      Bool.not(List.is_empty(&2, Bounds.Place, places(a, at)))
    case Bounds.Within{+from, +to, +links, +max}:
      StoryFloors.pair_within(g, places(a, from), places(a, to), places(a, links), max)
    case Bounds.Through{+from, +stops, +to, +links, +max}:
      StoryFloors.route_within(g, places(a, from), stops_places(a, stops), end_places(a, to), places(a, links), max)

def bounds_told(+a: Attempt, +g: StoryFloors.Graph, bounds: List<&2, Bounds.Bound>, ok: Bool) -> Bool:
  match bounds ok:
    case Con{+b, rest} True{}:
      bounds_told(a, g, rest, bound_told(a, g, b))
    case _ _:
      ok

def some_told(+a: Attempt, +g: StoryFloors.Graph, filters: List<&2, List<&2, Bounds.Bound>>, found: Bool) -> Bool:
  match filters found:
    case Con{+bounds, rest} False{}:
      some_told(a, g, rest, bounds_told(a, g, bounds, True{}))
    case _ _:
      found

# Whether some filter can still match an attempt by its story.
def story_possible(+build: Builds.Build, +filters: List<&2, List<&2, Bounds.Bound>>, +caves: Bool, +s: StoryGraph.St, +k: GenGraph.Klei) -> Bool:
  some_told(story_attempt(build, s, k), StoryFloors.graph_of(k, DraftLimits.hop_floors(build, Bool.to_u32(caves))), filters, False{})

# Whether some filter can still match an attempt by the positions after the first runs of KK pass 1.
def draft_possible(+build: Builds.Build, +filters: List<&2, List<&2, Bounds.Bound>>, +caves: Bool, +s: StoryGraph.St, +k: GenGraph.Klei, +positions: List<&2, LayoutSpace.Vec>) -> Bool:
  some_filter(draft_attempt(build, caves, s, k, positions), filters, False{})
