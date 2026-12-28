import Base
import ../rng/pcg.bend as Pcg
import ../storygen/graph.bend as StoryGraph
import ../storygen/plan.bend as StoryPlan
import ../worldsim/layout/space.bend as LayoutSpace
import ../worldsim/voronoi/polygon.bend as VoronoiPolygon
import ../worldsim/commit.bend as Commit
import ../worldsim/grid.bend as Grid
import ../worldsim/points.bend as Points
import ../worldsim/tiles/world.bend as TileWorld
import ../worldsim/tiles/convert.bend as TileConvert
import ../lua/math_random.bend as MathRandom
import ../populate/entities.bend as Entities
import ../populate/state.bend as PopulateState
import ../populate/setpiece.bend as PopulateSetpiece
import ../populate/planned.bend as PopulatePlanned
import ../ocean/state.bend as OceanState
import ../ocean/ents.bend as OceanEnts
import ../ocean/required.bend as OceanRequired
import ../ocean/ocean.bend as Ocean
import ../ocean/post.bend as OceanPost
import ../post/atrium.bend as Atrium
import ../post/finish.bend as Finish
import ../populate/land.bend as PopulateLand
import ../filters/dump.bend as FilterDump
import ./graph.bend as GenGraph
import ./generate.bend as Generate
import ./layout.bend as GenLayout
import ../native/kk.bend as NativeKK
import ../native/voronoi.bend as NativeVoronoi
import ./cave_custom.bend as CaveCustom
import ./cave_maze.bend as CaveMaze
import ./maze_pieces.bend as MazePieces
import ./cave_names.bend as CaveNames
import ./cave_required.bend as CaveRequired
import ./topology.bend as Topology
import ../data/gen_tags.bend as GenTagsData
import ../data/builds.bend as Builds

# A resumable per-seed generator (forest_map.Generate's attempts, as worldgen_main retries them), for bounded search
# rounds: `step` does one bounded stage transition; at a KK pass the job waits for a layout engine (gen/layout.bend):
# `layout` hands over the pass, `laid` resumes with its answer, `advance` runs the pass on this thread (trace) and
# `advance_io` through GenLayout.answer (gen). A native answer also brings the pass's BuildVoronoi, and after the last
# pass Commit's and ConvertToTileMap's, which JCommit and JTiles then use. At land_done the ocean stage
# (ocean/ocean.bend) decides whether the attempt is the world.

# What the ocean stage starts from at land_done (Ocean.run's input): the tile grid, the RNG, the land entities (newest
# first), the finished story (required prefabs, topology), the map size, the land's placed layouts (when recorded),
# GetRoads' polylines (tile world units), the savedata topology (gen/topology.bend) and the level plan's task set pieces
# with whether the land placed them.
type Landed is Type:
  Landed{grid: Grid.Grid, rng: Pcg.Rng, ents: List<&2, Entities.Ent>, story: StoryGraph.St, width: U32, pieces: List<&2, PopulateSetpiece.Piece>, roads: List<&2, List<&2, TileWorld.Point>>, graph: FilterDump.Graph, plan: List<&2, PopulatePlanned.Planned>}

# The attempt that is the world: its encoded tile map, the RNG after Generate's last draw, savedata.ents (newest
# first; per prefab in savedata order), the map size and, for a job started to record them, the layouts it placed
# (in placement order; each entity's `piece` numbers them from 1), GetRoads' polylines, the shortest road the game
# keeps (its math.random(3, 5) draw), the savedata topology and the level plan's task set pieces with whether this
# attempt placed them (none in the caves).
type Final is Type:
  Final{grid: Grid.Grid, rng: Pcg.Rng, ents: List<&2, OceanEnts.Ent>, width: U32, pieces: List<&2, PopulateSetpiece.Piece>, roads: List<&2, List<&2, TileWorld.Point>>, min_road: U32, graph: FilterDump.Graph, plan: List<&2, PopulatePlanned.Planned>}

# Why a seed has no world: the game crashes (the level table raises a Lua error, or the caves' custom tile pass runs
# RunCA on a site without a polygon), or all 5 attempts failed.
type Outcome is Data:
  Crashed{}
  GaveUp{}

# The stages of attempt a (numbered as `stage` reports them):
# 0 JStart: the attempt begins from rng. 1 JFirst / 2 JSecond: waiting for KK pass 1 / 2 (s, k: the story and graph
# of the pass). 3 JCommit: VoronoiPass(50) built, WorldGen_Commit next. 4 JTiles: the Commit passed CheckForValidCells
# (its size and centred sites with the Commit centroids); ConvertToTileMap and the GetSiteArea check next. 5 JLand: the
# check passed (the tile world of ConvertToTileMap, its site tile lists and point sites); the tile stages and the land
# population next. 6 JOcean: land_done, the ocean stage next. 7 JWorld: the attempt is the world. 8 JDone: no world.
# The caves: 10 JTiled: after the custom tile pass (the tile map right before the mazes run). 11 JMazed: after the mazes,
# with the entities so far. 13 JGround: after ConvertGround, ReplaceSingleNonLandTiles and a passed DetectDisconnect (the
# tile map final, every layout and maze placed), Graph:PopulateVoronoi next. 12 JPost: after the land population, with
# the savedata topology, the post-populate steps and the required prefab check next.
# A search that checks its attempts early runs pass 1 in two parts (`drafting` at JFirst, `redrafted` at JDraft): 9
# JDrafting: waiting for its first `runs` runs. 14 JDraft: their positions, to be checked. 15 JResumed: waiting for the
# pass's other runs, which end where the whole pass does.
type Job is Type:
  JStart{c: Generate.Seed, a: U32, rng: Pcg.Rng}
  JFirst{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei}
  JDrafting{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, runs: U32}
  JDraft{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, runs: U32, positions: List<&2, LayoutSpace.Vec>}
  JResumed{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, runs: U32, positions: List<&2, LayoutSpace.Vec>}
  JSecond{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, first: Generate.Pass}
  JCommit{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, second: Generate.Pass}
  JTiles{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, size: U32, sites: List<&2, VoronoiPolygon.SiteIn>, ahead: Maybe<&2, NativeVoronoi.Ahead>}
  JLand{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, w: U32, world: TileWorld.World, lists: List<&2, List<&2, U32>>, sites: Points.Sites}
  JOcean{c: Generate.Seed, a: U32, landed: Landed}
  JTiled{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, w: U32, grid: Grid.Grid, rng: Pcg.Rng, placed: List<&2, CaveCustom.Placed>, sites: Points.Sites}
  JMazed{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, w: U32, land: PopulateState.Land, sites: Points.Sites}
  JPost{c: Generate.Seed, a: U32, s: StoryGraph.St, w: U32, land: PopulateState.Land, graph: FilterDump.Graph}
  JGround{c: Generate.Seed, a: U32, s: StoryGraph.St, k: GenGraph.Klei, w: U32, land: PopulateState.Land, sites: Points.Sites}
  JWorld{c: Generate.Seed, a: U32, world: Final}
  JDone{c: Generate.Seed, a: U32, outcome: Outcome}

# A new job for seed on the platform, recording the layouts it places when `pieces` (Final.pieces).
def start(+build: Builds.Build, +seed: U32, +windows: Bool, +pieces: Bool) -> Job:
  +c = Generate.seed_inputs(build, seed, windows, pieces)
  JStart{c, 1, Generate.first_rng(build, c)}

def cave_start(+build: Builds.Build, first: Bool, +c: Generate.Seed, +seed: U32, +draws: U32) -> Job:
  match first:
    case True{}:
      JStart{c, 1, Generate.first_rng(build, c)}
    case False{}:
      JStart{Generate.entrance_resolved(c), 1, Pcg.at_counter(seed, draws)}

# A new caves job for seed on the platform, recording the mazes and layouts it places when `pieces` (Final.pieces). With draws > 0 the attempt starts that many draws into the seed's stream
# (the counter of a real later attempt), with the entrance list pick as the earlier attempts made it.
def start_caves(+build: Builds.Build, +seed: U32, +windows: Bool, +draws: U32, +pieces: Bool) -> Job:
  cave_start(build, U32.is_zero(draws), Generate.cave_inputs(build, seed, windows, pieces), seed, draws)

def retry_if(more: Bool, +c: Generate.Seed, +a: U32, +rng: Pcg.Rng) -> Job:
  match more:
    case True{}:
      JStart{c, (a + 1 : U32), rng}
    case False{}:
      JDone{c, a, GaveUp{}}

# The next attempt from rng, or no world after the last one.
def retry(+c: Generate.Seed, +a: U32, +rng: Pcg.Rng) -> Job:
  retry_if((a < Generate.max_attempts() : U32), c, a, rng)

def started(+build: Builds.Build, crashed: Bool, +c: Generate.Seed, +a: U32, +rng: Pcg.Rng) -> Job:
  match crashed:
    case True{}:
      JDone{c, a, Crashed{}}
    case False{}:
      +s = Generate.first_story(build, c, rng)
      JFirst{c, a, s, GenGraph.klei(s)}

def voronoi_of(+c: Generate.Seed, +last: Bool, +s: StoryGraph.St, +k: GenGraph.Klei, +before: List<&2, VoronoiPolygon.Poly>) -> GenLayout.Voronoi:
  GenLayout.Voronoi{Generate.windows_of(c), Generate.world_size(), last, Generate.unplaced_sites(s, k, before)}

# A job at JFirst that will stop after the pass's first `runs` runs.
def drafting(job: Job, +runs: U32) -> Job:
  match job:
    case JFirst{+c, +a, +s, +k}:
      JDrafting{c, a, s, k, runs}
    case other:
      other

# A job at JDraft on its way to the pass's end.
def redrafted(job: Job) -> Job:
  match job:
    case JDraft{+c, +a, +s, +k, +runs, +positions}:
      JResumed{c, a, s, k, runs, positions}
    case other:
      other

def resumed_layout(+c: Generate.Seed, +s: StoryGraph.St, +k: GenGraph.Klei, +runs: U32, +positions: List<&2, LayoutSpace.Vec>) -> GenLayout.Layout:
  GenLayout.Layout{GenGraph.count_of(k), GenGraph.count_of(k), GenGraph.arcs(k), (Generate.first_runs() - runs - 1 : U32), positions, voronoi_of(c, Generate.is_caves(c), s, k, Nil{})}

# The KK pass the job waits for, if any (the caves' first pass is their last, the forest's second).
def layout(job: Job) -> Job & Maybe<&2, GenLayout.Layout>:
  match job:
    case JFirst{+c, +a, +s, +k}:
      +voronoi = voronoi_of(c, Generate.is_caves(c), s, k, Nil{})
      (JFirst{c, a, s, k}, Some{GenLayout.Layout{0, GenGraph.count_of(k), GenGraph.arcs(k), (Generate.first_runs() - 1 : U32), Nil{}, voronoi}})
    case JDrafting{+c, +a, +s, +k, +runs}:
      (JDrafting{c, a, s, k, runs}, Some{GenLayout.Layout{0, GenGraph.count_of(k), GenGraph.arcs(k), (runs - 1 : U32), Nil{}, GenLayout.Unbuilt{}}})
    case JDraft{+c, +a, +s, +k, +runs, +positions}:
      (JDraft{c, a, s, k, runs, positions}, Some{resumed_layout(c, s, k, runs, positions)})
    case JResumed{+c, +a, +s, +k, +runs, +positions}:
      (JResumed{c, a, s, k, runs, positions}, Some{resumed_layout(c, s, k, runs, positions)})
    case JSecond{+c, +a, +s, +k, +first}:
      +prior = Generate.pass_positions(first)
      +voronoi = voronoi_of(c, True{}, s, k, Generate.pass_polys(first))
      (JSecond{c, a, s, k, first}, Some{GenLayout.Layout{U32.from_nat(List.length(&2, LayoutSpace.Vec, prior)), GenGraph.count_of(k), GenGraph.arcs(k), (Generate.second_runs() - 1 : U32), prior, voronoi}})
    case other:
      (other, None{})

def second_by(caves: Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +first: Generate.Pass) -> Job:
  match caves:
    case True{}:
      JCommit{c, a, s, GenGraph.klei(s), first}
    case False{}:
      JSecond{c, a, s, GenGraph.klei(s), first}

# The story after pass 1 (Story:AddRegionsToMainland): the forest adds the moon island and waits for its KK pass 2; the
# caves have no regions, so their Commit follows pass 1.
def second_of(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +first: Generate.Pass) -> Job:
  second_by(Generate.is_caves(c), c, a, Generate.second_story(build, c, s, k, Generate.pass_site_list(first)), first)

# A pass ended by its answer: the native engine's builds, or the positions of kk.bend with VoronoiPass's BuildVoronoi
# here.
def passed(+c: Generate.Seed, +s: StoryGraph.St, +k: GenGraph.Klei, +before: List<&2, VoronoiPolygon.Poly>, answer: GenLayout.Answer) -> Generate.Pass:
  match answer:
    case GenLayout.Answered{ws}:
      Generate.pass_answered(s, k, before, NativeVoronoi.answer(ws))
    case GenLayout.Bared{ws}:
      Generate.pass_of(c, s, k, NativeKK.vecs(ws), before)
    case GenLayout.Positioned{+ps}:
      Generate.pass_of(c, s, k, ps, before)

def drafted(answer: GenLayout.Answer) -> List<&2, LayoutSpace.Vec>:
  match answer:
    case GenLayout.Bared{ws}:
      NativeKK.vecs(ws)
    case GenLayout.Positioned{+ps}:
      ps
    case GenLayout.Answered{_}:
      Nil{}

# The waiting job resumed with its pass's answer (VoronoiPass's BuildVoronoi, and after pass 1 the story up to pass 2);
# any other job as it is.
def laid(+build: Builds.Build, job: Job, answer: GenLayout.Answer) -> Job:
  match job:
    case JFirst{+c, +a, +s, +k}:
      second_of(build, c, a, s, k, passed(c, s, k, Nil{}, answer))
    case JDrafting{+c, +a, +s, +k, +runs}:
      JDraft{c, a, s, k, runs, drafted(answer)}
    case JDraft{+c, +a, +s, +k, _, _}:
      second_of(build, c, a, s, k, passed(c, s, k, Nil{}, answer))
    case JResumed{+c, +a, +s, +k, _, _}:
      second_of(build, c, a, s, k, passed(c, s, k, Nil{}, answer))
    case JSecond{+c, +a, +s, +k, +first}:
      JCommit{c, a, s, k, passed(c, s, k, Generate.pass_polys(first), answer)}
    case other:
      other

def commit_checked(ok: Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>, +ahead: Maybe<&2, NativeVoronoi.Ahead>) -> Job:
  match ok:
    case True{}:
      JTiles{c, a, s, k, size, sites, ahead}
    case False{}:
      retry(Generate.carried(c, s), a, StoryGraph.rng_of(s))

def committed_polys(+size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>, +polys: List<&2, VoronoiPolygon.Poly>, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +ahead: Maybe<&2, NativeVoronoi.Ahead>) -> Job:
  commit_checked(Generate.valid_cells(s, k, polys), c, a, s, k, size, Generate.with_centroids(sites, polys), ahead)

def committed(cm: Commit.Committed, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei) -> Job:
  match cm:
    case Commit.Committed{+size, +sites, _, cells}:
      committed_polys(size, sites, Generate.cells_polys(cells), c, a, s, k, None{})

def committed_ahead(+sz: Commit.Sized, +built: NativeVoronoi.Ahead, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei) -> Job:
  match sz built:
    case Commit.Sized{+size, Commit.Centred{+sites, _}} NativeVoronoi.Ahead{+polys, +tile, +cells}:
      committed_polys(size, sites, polys, c, a, s, k, Some{NativeVoronoi.Ahead{polys, tile, cells}})

def committed_by(ahead: Maybe<&2, NativeVoronoi.Ahead>, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +second: Generate.Pass) -> Job:
  match ahead:
    case Some{+built}:
      committed_ahead(Generate.commit_sized(second), built, c, a, s, k)
    case None{}:
      committed(Generate.commit(c, second), c, a, s, k)

# WorldGen_Commit (built ahead by a native answer, or here) and CheckForValidCells; a failure retries from the RNG at
# Commit.
def commit(+c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +second: Generate.Pass) -> Job:
  committed_by(Generate.pass_ahead(second), c, a, s, k, second)

def areas_checked(+build: Builds.Build, ok: Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  match ok:
    case True{}:
      JLand{c, a, s, k, w, world, lists, sites}
    case False{}:
      retry(Generate.carried(c, s), a, Generate.rng_after_land(build, c, s, k, w, world, lists, sites))

def crash_checked(+build: Builds.Build, crashed: Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  match crashed:
    case True{}:
      JDone{c, a, Crashed{}}
    case False{}:
      areas_checked(build, Generate.site_areas_ok(s, k, sites), c, a, s, k, w, world, lists, sites)

def tiled(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World) -> Job:
  +counted = TileConvert.counted_site_tiles(world)
  +lists = TileConvert.lists_of(counted)
  +sites = Points.sized_sites(world, lists, TileConvert.sizes_of(counted))
  crash_checked(build, Generate.custom_crashes(build, c, s, k, sites), c, a, s, k, w, world, lists, sites)

def tile_world_by(ahead: Maybe<&2, NativeVoronoi.Ahead>, +build: Builds.Build, +c: Generate.Seed, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>) -> TileWorld.World:
  match ahead:
    case Some{NativeVoronoi.Ahead{_, +polys, +cells}}:
      Generate.tile_world_of(build, s, k, w, Generate.tile_centred(size, sites), polys, cells)
    case None{}:
      Generate.tile_world(build, s, k, w, Generate.tile_centred(size, sites), Generate.tile_build(c, size, sites))

# ConvertToTileMap's build (built ahead by a native answer, or here) and the GetSiteArea < 8 check; a failure retries
# from the RNG after ConvertToTileMap (the caves: after their custom tile pass, which crashes the game first when
# Generate.custom_crashes).
def tiles(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +size: U32, +sites: List<&2, VoronoiPolygon.SiteIn>, +ahead: Maybe<&2, NativeVoronoi.Ahead>) -> Job:
  +w = Generate.tile_size(size)
  tiled(build, c, a, s, k, w, tile_world_by(ahead, build, c, s, k, w, size, sites))

def landed_of(+build: Builds.Build, l: PopulateState.Land, +roads: List<&2, List<&2, TileWorld.Point>>, +s: StoryGraph.St, +w: U32, +graph: FilterDump.Graph, +plan: StoryPlan.Plan) -> Landed:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      Landed{g, rng, ents, s, w, PopulateState.pieces(events), roads, graph, PopulatePlanned.planned(build, plan, s, events)}

def grounded(+build: Builds.Build, got: Grid.Grid & List<&2, List<&2, TileWorld.Point>>, +ctx: PopulateState.Ctx, +s: StoryGraph.St, +w: U32, +graph: FilterDump.Graph, +plan: StoryPlan.Plan) -> Landed:
  (g, +roads) = got
  landed_of(build, Generate.land(build, ctx, g, w), roads, s, w, graph, plan)

def land_forest(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  +ctx = Generate.land_context(c, s, k, sites, w, False{})
  JOcean{c, a, grounded(build, Generate.tile_grid(Generate.windows_of(c), world, lists), ctx, s, w, Topology.graph(build, s, k, world), Generate.plan_of(c))}

def tiled_by(done: CaveCustom.Tiles, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +sites: Points.Sites) -> Job:
  match done:
    case CaveCustom.Tiles{g, rng, placed}:
      JTiled{c, a, s, k, w, g, rng, placed, sites}

def land_caves(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  tiled_by(Generate.cave_land(build, c, s, k, w, world, lists, sites), c, a, s, k, w, sites)

def land_by(+build: Builds.Build, caves: Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  match caves:
    case True{}:
      land_caves(build, c, a, s, k, w, world, lists, sites)
    case False{}:
      land_forest(build, c, a, s, k, w, world, lists, sites)

# The tile stages and the land population, up to land_done (the caves stop after ForceConnectivity).
def land(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +world: TileWorld.World, +lists: List<&2, List<&2, U32>>, +sites: Points.Sites) -> Job:
  land_by(build, Generate.is_caves(c), c, a, s, k, w, world, lists, sites)

# #save.map.topology.ids: every story node (graph nodes and exit nodes of every graph).
def topology_count(+s: StoryGraph.St) -> U32:
  StoryGraph.get(s, StoryGraph.s_nodes())

def piece_events(ps: List<&2, PopulateSetpiece.Piece>, +acc: List<&2, OceanState.Ev>) -> List<&2, OceanState.Ev>:
  match ps:
    case Nil{}:
      acc
    case Con{+p, rest}:
      piece_events(rest, OceanState.EPiece{p} <> acc)

def ocean_ents(+ents: List<&2, Entities.Ent>, +pieces: List<&2, PopulateSetpiece.Piece>) -> List<&2, OceanEnts.Ent>:
  match pieces:
    case Nil{}:
      OceanEnts.of_land(ents)
    case Con{+p, rest}:
      OceanEnts.tagged(OceanEnts.of_land(ents), p <> rest)

def sea_of(landed: Landed) -> OceanState.Sea:
  match landed:
    case Landed{g, +rng, +ents, +s, _, +pieces, _, _, _}:
      OceanState.Sea{g, Grid.new(0, 0, 0), rng, ocean_ents(ents, pieces), topology_count(s), piece_events(pieces, Nil{})}

def drawn(got: U32 & Pcg.Rng, +c: Generate.Seed, +a: U32, g: Grid.Grid, +ents: List<&2, OceanEnts.Ent>, +w: U32, +pieces: List<&2, PopulateSetpiece.Piece>, +roads: List<&2, List<&2, TileWorld.Point>>, +graph: FilterDump.Graph, +plan: List<&2, PopulatePlanned.Planned>) -> Job:
  (+min_road, +rng) = got
  JWorld{c, a, Final{g, rng, ents, w, pieces, roads, min_road, graph, plan}}

# The required prefab check's verdict: the world (after the road length draw, math.random(3, 5)), or the next attempt
# from the RNG after the ocean stage.
def verdict(ok: Bool, +c: Generate.Seed, +a: U32, sea: OceanState.Sea, +w: U32, +roads: List<&2, List<&2, TileWorld.Point>>, +graph: FilterDump.Graph, +plan: List<&2, PopulatePlanned.Planned>) -> Job:
  match ok:
    case True{}:
      match sea:
        case OceanState.Sea{g, _, +rng, +ents, _, +events}:
          drawn(MathRandom.random_range(rng, 3, 5), c, a, g, ents, w, OceanState.pieces(events), roads, graph, plan)
    case False{}:
      match sea:
        case OceanState.Sea{_, _, +rng, _, _, _}:
          retry(c, a, rng)

def oceaned(got: OceanState.Sea & Bool, +c: Generate.Seed, +a: U32, +w: U32, +roads: List<&2, List<&2, TileWorld.Point>>, +graph: FilterDump.Graph, +plan: List<&2, PopulatePlanned.Planned>) -> Job:
  (sea, +ok) = got
  verdict(ok, c, a, sea, w, roads, graph, plan)

# The ocean stage from land_done to the required prefab check (no node-id map, no tracing).
def ocean(+build: Builds.Build, +c: Generate.Seed, +a: U32, landed: Landed) -> Job:
  match landed:
    case Landed{g, +rng, +ents, +s, +w, +pieces, +roads, +graph, +plan}:
      +ctx = {OceanState.Ctx{Generate.windows_of(c), Generate.swaps_of(c), w, w, False{}, Generate.pieces_of(c)} : OceanState.Ctx}
      oceaned(Ocean.run(build, ctx, OceanRequired.required(build, s), sea_of(Landed{g, rng, ents, s, w, pieces, roads, graph, plan})), c, a, w, roads, graph, plan)

def maze_landed(m: CaveMaze.Mazed, +cave: List<&2, Entities.Ent>, +w: U32) -> PopulateState.Land:
  match m:
    case CaveMaze.Mazed{g, rng, +ents, built}:
      PopulateState.Land{g, rng, List.append(&2, Entities.Ent, ents, cave),
        MazePieces.events(built, ents, U32.from_nat(List.length(&2, Entities.Ent, cave)), w)}

def mazed_job(land: PopulateState.Land, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +sites: Points.Sites) -> Job:
  JMazed{c, a, s, k, w, land, sites}

# The Labyrinth and Maze passes (cave_maze.bend) on the tile map, with the custom tile pass's items as the first entities.
def mazes(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, g: Grid.Grid, +rng: Pcg.Rng, +placed: List<&2, CaveCustom.Placed>, +sites: Points.Sites) -> Job:
  mazed_job(maze_landed(CaveMaze.run(build, c, s, k, w, g, rng, placed, sites), CaveCustom.entities(build, placed, w, w, rng), w), c, a, s, k, w, sites)

def cave_failed(land: PopulateState.Land, +c: Generate.Seed, +a: U32, +s: StoryGraph.St) -> Job:
  match land:
    case PopulateState.Land{_, +rng, _, _}:
      retry(Generate.carried(c, s), a, rng)

def cave_populated(got: PopulateState.Land & Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +w: U32, +graph: FilterDump.Graph) -> Job:
  (land, +ok) = got
  match ok:
    case True{}:
      JPost{c, a, s, w, land, graph}
    case False{}:
      cave_failed(land, c, a, s)

def sites_graph(+build: Builds.Build, +s: StoryGraph.St, +k: GenGraph.Klei, +sites: Points.Sites) -> FilterDump.Graph:
  match sites:
    case Points.Sites{_, _, +world}:
      Topology.graph(build, s, k, world)

def cave_grounded(got: PopulateState.Land & Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +sites: Points.Sites) -> Job:
  (land, +ok) = got
  match ok:
    case True{}:
      JGround{c, a, s, k, w, land, sites}
    case False{}:
      cave_failed(land, c, a, s)

def cave_ground_of(+build: Builds.Build, start: U32 & U32, land: PopulateState.Land, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +sites: Points.Sites) -> Job:
  (+sx, +sy) = start
  cave_grounded(PopulateLand.ground_caves(build, Generate.land_context(c, s, k, sites, w, False{}), sx, sy, land), c, a, s, k, w, sites)

# ConvertGround to DetectDisconnect; a failed DetectDisconnect retries from the RNG then.
def populate_caves(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, land: PopulateState.Land, +sites: Points.Sites) -> Job:
  cave_ground_of(build, Generate.cave_start(s, k, sites), land, c, a, s, k, w, sites)

# Graph:PopulateVoronoi, and the savedata topology.
def voronoi_caves(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, land: PopulateState.Land, +sites: Points.Sites) -> Job:
  JPost{c, a, s, w, PopulateLand.voronoi_caves(build, Generate.land_context(c, s, k, sites, w, False{}), land), sites_graph(build, s, k, sites)}

# The layouts and mazes the land placed, when the job records them.
def cave_pieces(recording: Bool, +events: List<&2, PopulateState.Ev>) -> List<&2, PopulateSetpiece.Piece>:
  match recording:
    case True{}:
      PopulateState.pieces(events)
    case False{}:
      Nil{}

def cave_shard(+build: Builds.Build) -> Finish.Shard:
  Finish.Shard{CaveNames.wormhole(build), CaveNames.dispenser(build), CaveNames.temporary(build)}

def cave_verdict(ok: Bool, sea: OceanState.Sea, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +w: U32, +graph: FilterDump.Graph) -> Job:
  match ok:
    case True{}:
      match sea:
        case OceanState.Sea{g, _, +rng, +ents, _, +events}:
          JWorld{c, a, Final{g, rng, ents, w, OceanState.pieces(events), Nil{}, 0, graph, Nil{}}}
    case False{}:
      match sea:
        case OceanState.Sea{_, _, +rng, _, _, _}:
          retry(Generate.carried(c, s), a, rng)

def cave_posted(got: OceanState.Sea & Bool, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +w: U32, +graph: FilterDump.Graph) -> Job:
  (sea, +ok) = got
  cave_verdict(ok, sea, c, a, s, w, graph)

def atriumed(+build: Builds.Build, got: OceanState.Sea & List<&2, OceanEnts.Ent>) -> OceanState.Sea:
  (s, +ents) = got
  OceanState.with_ents(s, Atrium.paired(ents, CaveNames.atrium(build)))

# GlobalPostPopulate to the required prefab check on the caves' land (no roads: the world has no road length draw).
def post_caves(+build: Builds.Build, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +w: U32, land: PopulateState.Land, +graph: FilterDump.Graph) -> Job:
  match land:
    case PopulateState.Land{g, +rng, +ents, +events}:
      +ctx = {OceanState.Ctx{Generate.windows_of(c), Generate.swaps_of(c), w, w, False{}, Generate.pieces_of(c)} : OceanState.Ctx}
      cave_posted(Finish.run(build, ctx, cave_shard(build), CaveRequired.required(build, s), atriumed(build, OceanState.ents_of(sea_of(Landed{g, rng, ents, s, w, cave_pieces(Generate.pieces_of(c), events), Nil{}, graph, Nil{}})))), c, a, s, w, graph)

def flag_if(fits: Bool, a: Array<U32>, +sid: U32) -> Array<U32>:
  match fits:
    case True{}:
      a[sid] <- 1
      a
    case False{}:
      a

def flagged(sids: List<&2, U32>, +slots: U32, a: Array<U32>) -> Array<U32>:
  match sids:
    case Nil{}:
      a
    case Con{+sid, rest}:
      flagged(rest, slots, flag_if((sid < slots : U32), a, sid))

def kept_if(keep: Bool, +e: Entities.Ent, +acc: List<&2, Entities.Ent>) -> List<&2, Entities.Ent>:
  match keep:
    case True{}:
      e <> acc
    case False{}:
      acc

def kept_step(got: Array<U32> & U32, +e: Entities.Ent, +acc: List<&2, Entities.Ent>) -> Array<U32> & List<&2, Entities.Ent>:
  (flags, +flag) = got
  (flags, kept_if(U32.is_ne(flag, 0), e, acc))

def kept_loop(ents: List<&2, Entities.Ent>, got: Array<U32> & List<&2, Entities.Ent>) -> List<&2, Entities.Ent>:
  match ents:
    case Nil{}:
      (_, +acc) = got
      List.reverse(&2, Entities.Ent, acc)
    case Con{Entities.Ent{+prefab, +tx, +ty, +x, +z, +xk, +zk, +rng}, rest}:
      (flags, +acc) = got
      kept_loop(rest, kept_step(flags[prefab], Entities.Ent{prefab, tx, ty, x, z, xk, zk, rng}, acc))

# The entities of these string ids, in order (all of them for None).
def kept_ents(+build: Builds.Build, +keep: Maybe<&2, List<&2, U32>>, +ents: List<&2, Entities.Ent>) -> List<&2, Entities.Ent>:
  match keep:
    case None{}:
      ents
    case Some{+sids}:
      +depth = GenTagsData.cave_sid_depth(build)
      kept_loop(ents, (flagged(sids, U32.pow(2, depth), Array.new(U32, depth, 0)), Nil{}))

def sids_wanted(+build: Builds.Build, +keep: Maybe<&2, List<&2, U32>>, +reqs: List<&2, OceanPost.Req>) -> Maybe<&2, List<&2, U32>>:
  match keep:
    case None{}:
      None{}
    case Some{+sids}:
      Some{Finish.early_sids(build, cave_shard(build), reqs, sids)}

def encoded_copy(got: Grid.Grid & Grid.Grid) -> Grid.Grid & Grid.Grid:
  (g, copy) = got
  (g, Points.replace_single_non_land(copy))

def early_grid(tiled: Bool, g: Grid.Grid) -> Grid.Grid & Grid.Grid:
  match tiled:
    case True{}:
      encoded_copy(Grid.copied(g))
    case False{}:
      (g, Grid.new(0, 0, 0))

def early_graph(+build: Builds.Build, +every: Bool, +s: StoryGraph.St, +k: GenGraph.Klei, +sites: Points.Sites) -> FilterDump.Graph:
  match every:
    case True{}:
      sites_graph(build, s, k, sites)
    case False{}:
      FilterDump.Graph{Nil{}, Nil{}}

def early_final(got: Grid.Grid & Grid.Grid, +rng: Pcg.Rng, +ents: List<&2, OceanEnts.Ent>, +w: U32, +events: List<&2, OceanState.Ev>, +graph: FilterDump.Graph) -> Grid.Grid & Maybe<&1, Final>:
  (g, copy) = got
  (g, Some{Final{copy, rng, ents, w, OceanState.pieces(events), Nil{}, 0, graph, Nil{}}})

def early_world(ok: Bool, g: Grid.Grid, +tiled: Bool, +rng: Pcg.Rng, +ents: List<&2, OceanEnts.Ent>, +w: U32, +events: List<&2, OceanState.Ev>, +graph: FilterDump.Graph) -> Grid.Grid & Maybe<&1, Final>:
  match ok:
    case True{}:
      early_final(early_grid(tiled, g), rng, ents, w, events, graph)
    case False{}:
      (g, None{})

def land_back(got: Grid.Grid & Maybe<&1, Final>, +rng: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>) -> PopulateState.Land & Maybe<&1, Final>:
  (g, found) = got
  (PopulateState.Land{g, rng, ents, events}, found)

def early_land_done(got: OceanState.Sea & Bool, +tiled: Bool, +w: U32, +rng: Pcg.Rng, +ents: List<&2, Entities.Ent>, +events: List<&2, PopulateState.Ev>, +graph: FilterDump.Graph) -> PopulateState.Land & Maybe<&1, Final>:
  (sea, +ok) = got
  match sea:
    case OceanState.Sea{g, _, +after, +kept, _, +noted}:
      land_back(early_world(ok, g, tiled, after, kept, w, noted, graph), rng, ents, events)

# `early` on the land of an attempt at JGround (story s, map size w), with the topology `graph`; the land comes back
# as it was.
def early_land(+build: Builds.Build, +c: Generate.Seed, +s: StoryGraph.St, +w: U32, land: PopulateState.Land, +keep: Maybe<&2, List<&2, U32>>, +tiled: Bool, +graph: FilterDump.Graph) -> PopulateState.Land & Maybe<&1, Final>:
  match land:
    case PopulateState.Land{g, +rng, +ents, +events}:
      +ctx = {OceanState.Ctx{Generate.windows_of(c), Generate.swaps_of(c), w, w, False{}, Generate.pieces_of(c)} : OceanState.Ctx}
      +reqs = CaveRequired.required(build, s)
      +kept = kept_ents(build, sids_wanted(build, keep, reqs), ents)
      sea = {Landed{g, rng, kept, s, w, cave_pieces(Generate.pieces_of(c), events), Nil{}, FilterDump.Graph{Nil{}, Nil{}}, Nil{}} : Landed}
      early_land_done(Finish.early(build, ctx, cave_shard(build), reqs, atriumed(build, OceanState.ents_of(sea_of(sea)))), tiled, w, rng, ents, events, graph)

def ground_job(got: PopulateState.Land & Maybe<&1, Final>, +c: Generate.Seed, +a: U32, +s: StoryGraph.St, +k: GenGraph.Klei, +w: U32, +sites: Points.Sites) -> Job & Maybe<&1, Final>:
  (land, found) = got
  (JGround{c, a, s, k, w, land, sites}, found)

# The world an attempt at JGround ends as if Graph:PopulateVoronoi and BunchSpawnerRun add nothing, when that passes the
# required prefab check (later steps only add entities, so the attempt is then the world): the entities of the string
# ids `keep` and of those the post-populate steps and the check read (every entity, and the topology, for None), with
# a copy of the tile map when `tiled` (else an empty one). The job comes back as it was: the steps draw from a copy of
# its RNG and only read its tile map.
def early(+build: Builds.Build, job: Job, +keep: Maybe<&2, List<&2, U32>>, +tiled: Bool) -> Job & Maybe<&1, Final>:
  match job:
    case JGround{+c, +a, +s, +k, +w, land, +sites}:
      ground_job(early_land(build, c, s, w, land, keep, tiled, early_graph(build, Maybe.is_none(&2, List<&2, U32>, keep), s, k, sites)), c, a, s, k, w, sites)
    case other:
      (other, None{})

def ended_as(job: Job, found: Maybe<&1, Final>) -> Job:
  match job found:
    case JGround{+c, +a, _, _, _, _, _} Some{final}:
      JWorld{c, a, final}
    case other _:
      other

def early_taken(got: Job & Maybe<&1, Final>) -> Job:
  (job, found) = got
  ended_as(job, found)

# One stage transition. JFirst, JDrafting, JDraft, JResumed and JSecond wait (see layout), JWorld and JDone stay as they are.
def step(+build: Builds.Build, job: Job) -> Job:
  match job:
    case JStart{+c, +a, +rng}:
      started(build, Generate.crashed(c), c, a, rng)
    case JCommit{+c, +a, +s, +k, +second}:
      commit(c, a, s, k, second)
    case JTiles{+c, +a, +s, +k, +size, +sites, +ahead}:
      tiles(build, c, a, s, k, size, sites, ahead)
    case JLand{+c, +a, +s, +k, +w, +world, +lists, +sites}:
      land(build, c, a, s, k, w, world, lists, sites)
    case JOcean{+c, +a, landed}:
      ocean(build, c, a, landed)
    case JTiled{+c, +a, +s, +k, +w, grid, +rng, +placed, +sites}:
      mazes(build, c, a, s, k, w, grid, rng, placed, sites)
    case JMazed{+c, +a, +s, +k, +w, land, +sites}:
      populate_caves(build, c, a, s, k, w, land, sites)
    case JPost{+c, +a, +s, +w, land, +graph}:
      post_caves(build, c, a, s, w, land, graph)
    case JGround{+c, +a, +s, +k, +w, land, +sites}:
      voronoi_caves(build, c, a, s, k, w, land, sites)
    case other:
      other

# With `early`, an attempt at JGround whose early world (every entity, `early`) passes the required prefab check ends
# as that world, a view for comparing it with the world (world dump --early); every other job takes its next stage.
def step_early(+build: Builds.Build, early_on: Bool, job: Job) -> Job:
  match early_on:
    case True{}:
      step(build, early_taken(early(build, job, None{}, True{})))
    case False{}:
      step(build, job)

def advanced(+build: Builds.Build, got: Job & Maybe<&2, GenLayout.Layout>) -> Job:
  (job, pass) = got
  match pass:
    case Some{+l}:
      laid(build, job, GenLayout.Positioned{GenLayout.local(l)})
    case None{}:
      step(build, job)

# One step, a waiting job's whole KK pass on this thread (GenLayout.local) included.
def advance(+build: Builds.Build, job: Job) -> Job:
  advanced(build, layout(job))

def solved(+build: Builds.Build, got: Job & Maybe<&2, GenLayout.Layout>, +native: Bool) -> IO(Job):
  (job, pass) = got
  match pass:
    case Some{+l}:
      do IO<Job>:
        answer : GenLayout.Answer <- GenLayout.answer(GenLayout.ready(native, l))
        return laid(build, job, answer)
    case None{}:
      IO.pure(Job, step(build, job))

# One step, a waiting job's KK pass from GenLayout.answer included.
def advance_io(+build: Builds.Build, +native: Bool, job: Job) -> IO(Job):
  solved(build, layout(job), native)

# Where a job is: its stage number (see Job) and attempt.
type Where is Data:
  Where{stage: U32, a: U32}

def stage(job: Job) -> Job & Where:
  match job:
    case JStart{+c, +a, +rng}:
      (JStart{c, a, rng}, Where{0, a})
    case JFirst{+c, +a, +s, +k}:
      (JFirst{c, a, s, k}, Where{1, a})
    case JDrafting{+c, +a, +s, +k, +runs}:
      (JDrafting{c, a, s, k, runs}, Where{9, a})
    case JDraft{+c, +a, +s, +k, +runs, +positions}:
      (JDraft{c, a, s, k, runs, positions}, Where{14, a})
    case JResumed{+c, +a, +s, +k, +runs, +positions}:
      (JResumed{c, a, s, k, runs, positions}, Where{15, a})
    case JSecond{+c, +a, +s, +k, +first}:
      (JSecond{c, a, s, k, first}, Where{2, a})
    case JCommit{+c, +a, +s, +k, +second}:
      (JCommit{c, a, s, k, second}, Where{3, a})
    case JTiles{+c, +a, +s, +k, +size, +sites, +ahead}:
      (JTiles{c, a, s, k, size, sites, ahead}, Where{4, a})
    case JLand{+c, +a, +s, +k, +w, +world, +lists, +sites}:
      (JLand{c, a, s, k, w, world, lists, sites}, Where{5, a})
    case JOcean{+c, +a, landed}:
      (JOcean{c, a, landed}, Where{6, a})
    case JWorld{+c, +a, world}:
      (JWorld{c, a, world}, Where{7, a})
    case JDone{+c, +a, +o}:
      (JDone{c, a, o}, Where{8, a})
    case JTiled{+c, +a, +s, +k, +w, grid, +rng, placed, +sites}:
      (JTiled{c, a, s, k, w, grid, rng, placed, sites}, Where{10, a})
    case JMazed{+c, +a, +s, +k, +w, land, +sites}:
      (JMazed{c, a, s, k, w, land, sites}, Where{11, a})
    case JPost{+c, +a, +s, +w, land, +graph}:
      (JPost{c, a, s, w, land, graph}, Where{12, a})
    case JGround{+c, +a, +s, +k, +w, land, +sites}:
      (JGround{c, a, s, k, w, land, sites}, Where{13, a})

# Whether the job is decided (a world, or no world).
def settled(+stage: U32) -> Bool:
  U32.is_eq(stage, 7) || U32.is_eq(stage, 8)
