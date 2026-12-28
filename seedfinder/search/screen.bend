import Base
import ../f32/ops.bend as F32Ops
import ../data/builds.bend as Builds
import ../data/prefab_places.bend as PrefabPlaces
import ../filters/bounds.bend as Bounds
import ../gen/generate.bend as Generate
import ../gen/graph.bend as GenGraph
import ../gen/maze_tags.bend as MazeTags
import ../native/voronoi.bend as NativeVoronoi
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

# A room of the attempt: its story node, the box of its tiles, the box of its polygon, its site and what it holds (its
# row of data/rooms.bend, its layouts and its map tag items).
type Room is Data:
  Room{node: U32, tiles: Bounds.Box, cell: Bounds.Box, x: U32, y: U32, row: U32, layouts: List<&2, U32>, items: List<&2, U32>}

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

def less(+a: U32, +b: U32) -> U32:
  Bool.pick(U32, (a < b : U32), 0, (a - b : U32))

def grown(+b: Bounds.Box, +by: U32) -> Bounds.Box:
  match b:
    case Bounds.Box{+x0, +y0, +x1, +y1}:
      Bounds.Box{less(x0, by), less(y0, by), (x1 + by : U32), (y1 + by : U32)}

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
      Bounds.Box{U32.max(x0, less(x, site_radius())), U32.max(y0, less(y, site_radius())),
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

def room_of(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, +node: U32, +x: U32, +y: U32, +cx: U32, +cy: U32, +cell: Bounds.Box) -> Room:
  Room{node, with_point(clipped(cell, x, y), cx, cy), cell, x, y, PopulateNodes.room(build, s, node), layouts_in(build, s, slots, node), PopulateNodes.extra_prefabs(build, s, slots, node)}

# The rooms whose site has a polygon (a site without one has no tiles).
def rooms_of(+build: Builds.Build, +s: StoryGraph.St, +slots: PopulateNodes.Slots, nodes: List<&2, U32>, sites: List<&2, VoronoiPolygon.SiteIn>, polys: List<&2, VoronoiPolygon.Poly>) -> List<&2, Room>:
  match nodes sites polys:
    case Con{+n, ns} Con{VoronoiPolygon.SiteIn{+x, +y, _, _, _}, ss} Con{VoronoiPolygon.Poly{Con{VoronoiPolygon.P32{+px, +py}, +points}, +cx, +cy, _, _}, ps}:
      room_of(build, s, slots, n, grains(x), grains(y), grains(cx), grains(cy),
        around(points, Bounds.Box{grains(px), grains(py), grains(px), grains(py)})) <> rooms_of(build, s, slots, ns, ss, ps)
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
    case Room{_, _, _, _, _, +row, +layouts, +items}:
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

def box_if(+build: Builds.Build, +reach: U32, +b: Bounds.Box, +rest: List<&2, Bounds.Box>) -> List<&2, Bounds.Box>:
  Bool.pick(List<&2, Bounds.Box>, U32.is_zero(reach), rest, grown(b, reach_grains(build, (reach - 1 : U32))) <> rest)

def room_boxes(+build: Builds.Build, +r: Reach, +room: Room, +rest: List<&2, Bounds.Box>) -> List<&2, Bounds.Box>:
  match r room:
    case Reach{+wide, +centred} Room{_, +tiles, _, +x, +y, _, _, _}:
      box_if(build, wide, tiles, box_if(build, centred, Bounds.Box{x, y, x, y}, rest))

def rooms_boxes(+build: Builds.Build, rooms: List<&2, Room>, +sources: List<&2, Bounds.Source>, +rest: List<&2, Bounds.Box>) -> List<&2, Bounds.Box>:
  match rooms:
    case Nil{}:
      rest
    case Con{+room, more}:
      room_boxes(build, reach_in(build, sources, room, Reach{0, 0}), room, rooms_boxes(build, more, sources, rest))

def both(+a: Bounds.Box, +b: Maybe<&2, Bounds.Box>) -> Maybe<&2, Bounds.Box>:
  match a b:
    case _ None{}:
      Some{a}
    case Bounds.Box{+x0, +y0, +x1, +y1} Some{+other}:
      Some{with_point(with_point(other, x0, y0), x1, y1)}

# The box of the polygons of the rooms of the given nodes.
def cells_box(rooms: List<&2, Room>, +nodes: List<&2, U32>, +found: Maybe<&2, Bounds.Box>) -> Maybe<&2, Bounds.Box>:
  match rooms:
    case Nil{}:
      found
    case Con{Room{+node, _, +cell, _, _, _, _, _}, rest}:
      cells_box(rest, nodes, Bool.pick(Maybe<&2, Bounds.Box>, has(nodes, node), both(cell, found), found))

def maze_box(+build: Builds.Build, +box: Maybe<&2, Bounds.Box>, +reach: U32, +rest: List<&2, Bounds.Box>) -> List<&2, Bounds.Box>:
  match box:
    case Some{+b}:
      grown(b, reach_grains(build, reach)) <> rest
    case None{}:
      rest

def nodes_boxes(+build: Builds.Build, rooms: List<&2, Room>, +nodes: List<&2, U32>, +reach: U32, +rest: List<&2, Bounds.Box>) -> List<&2, Bounds.Box>:
  match rooms:
    case Nil{}:
      rest
    case Con{Room{+node, +tiles, _, _, _, _, _, _}, more}:
      +tail = nodes_boxes(build, more, nodes, reach, rest)
      Bool.pick(List<&2, Bounds.Box>, has(nodes, node), grown(tiles, reach_grains(build, reach)) <> tail, tail)

# The boxes of the mazes of the caves tasks `keys`: every tile of a maze's cell is a tile of one of its rooms.
def mazes_of(+a: Attempt, graphs: List<&2, U32>, +keys: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Box>:
  match a graphs:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, +s, +rooms} Con{+g, rest}:
      +tail = mazes_of(Attempt{build, s, rooms}, rest, keys, reach)
      Bool.pick(List<&2, Bounds.Box>, has(keys, StoryCatalog.cave_task(StoryGraph.gf(s, g, StoryGraph.g_part()))),
        nodes_boxes(build, rooms, MazeTags.nodes(build, s, "Maze", g), reach, tail), tail)

# The boxes of the labyrinths: a dead end can lie off the rooms' tiles, but not off the box of their polygons.
def labyrinths(+a: Attempt, graphs: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Box>:
  match a graphs:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, +s, +rooms} Con{+g, rest}:
      maze_box(build, cells_box(rooms, MazeTags.nodes(build, s, "Labyrinth", g), None{}), reach, labyrinths(Attempt{build, s, rooms}, rest, reach))

def maze_boxes(+a: Attempt, on: Bool, +keys: List<&2, U32>, +reach: U32) -> List<&2, Bounds.Box>:
  match a on:
    case _ False{}:
      Nil{}
    case Attempt{+build, +s, _} True{}:
      mazes_of(a, MazeTags.tasks(build, s, "Maze"), keys, reach)

def labyrinth_boxes(+a: Attempt, on: Bool, +reach: U32) -> List<&2, Bounds.Box>:
  match a on:
    case _ False{}:
      Nil{}
    case Attempt{+build, +s, _} True{}:
      labyrinths(a, MazeTags.tasks(build, s, "Labyrinth"), reach)

def mazes_boxes(+a: Attempt, sources: List<&2, Bounds.Source>) -> List<&2, Bounds.Box>:
  match a sources:
    case _ Nil{}:
      Nil{}
    case Attempt{+build, _, _} Con{Bounds.Source{+kind, +reach, +keys}, rest}:
      +maze = U32.is_eq(kind, PrefabPlaces.kind_maze(build))
      List.append(&2, Bounds.Box, maze_boxes(a, maze, keys, reach),
        List.append(&2, Bounds.Box, labyrinth_boxes(a, maze && has(keys, PrefabPlaces.labyrinth_task(build)), reach), mazes_boxes(a, rest)))

def boxes(+a: Attempt, +at: Bounds.Places) -> List<&2, Bounds.Box>:
  match a at:
    case Attempt{+build, _, +rooms} Bounds.Places{_, +sources}:
      rooms_boxes(build, rooms, sources, mazes_boxes(a, sources))

def spots(+a: Attempt, +at: Bounds.Places, +links: List<&2, Bounds.Box>) -> List<&2, Bounds.Spot>:
  Bounds.spots(boxes(a, at), links)

def stops_spots(+a: Attempt, stops: List<&2, Bounds.Places>, +links: List<&2, Bounds.Box>) -> List<&2, List<&2, Bounds.Spot>>:
  match stops:
    case Nil{}:
      Nil{}
    case Con{+at, rest}:
      spots(a, at, links) <> stops_spots(a, rest, links)

def end_spots(+a: Attempt, +to: Maybe<&2, Bounds.Places>, +links: List<&2, Bounds.Box>) -> Maybe<&2, List<&2, Bounds.Spot>>:
  match to:
    case None{}:
      None{}
    case Some{+at}:
      Some{spots(a, at, links)}

def bound_holds(+a: Attempt, bound: Bounds.Bound) -> Bool:
  match bound:
    case Bounds.Present{+at}:
      Bool.not(List.is_empty(&2, Bounds.Box, boxes(a, at)))
    case Bounds.Within{+from, +to, +links, +max}:
      +ends = boxes(a, links)
      Bounds.pair_within(spots(a, from, ends), spots(a, to, ends), max)
    case Bounds.Through{+from, +stops, +to, +links, +max}:
      +ends = boxes(a, links)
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
