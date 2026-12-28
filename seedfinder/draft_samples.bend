import Base
import ./cli/args.bend as Args
import ./data/builds.bend as Builds
import ./data/prefab_places.bend as PrefabPlaces
import ./filters/bounds.bend as Bounds
import ./gen/graph.bend as GenGraph
import ./gen/job.bend as GenJob
import ./gen/maze_tags.bend as MazeTags
import ./populate/nodes.bend as PopulateNodes
import ./search/screen.bend as SearchScreen
import ./storygen/catalog.bend as StoryCatalog
import ./storygen/graph.bend as StoryGraph
import ./worldsim/layout/space.bend as LayoutSpace
import ./worldsim/layout/hops.bend as LayoutHops

# What scripts/gen/calibrate_drafts.sh measures the fastest search's limits on: for every seed, how the rooms of its first
# laid out attempt stand to each other in the story's graph, on the draft after the first runs of KK pass 1 and in the end.
# Lines: `s SEED`; per maze `m TASK NODE ...`; per vertex of the graph `v NODE ROW N LAYOUT ... ITEM ...`, what the
# room holds (SearchScreen.Room) with its N layouts; `a FROM TO ...` the graph's arcs; `q X Y ...` the draft's
# positions, vertex by vertex, and `r NODE X Y` the final site of a room, all in grains (1/32 tile); `e` ends a seed.

def numbers(xs: List<&2, U32>) -> String:
  match xs:
    case Nil{}:
      ""
    case Con{+x, rest}:
      " " ++ U32.show(x) ++ numbers(rest)

def vertices(rooms: List<&2, SearchScreen.Room>) -> String:
  match rooms:
    case Nil{}:
      ""
    case Con{SearchScreen.Room{+node, _, _, _, +row, +layouts, +items}, rest}:
      "v" ++ numbers([node, row, U32.from_nat(List.length(&2, U32, layouts))]) ++ numbers(layouts) ++ numbers(items) ++ "\n" ++ vertices(rest)

# The mazes of a tag by the task that a Bounds.Source of theirs names (data/prefab_places.bend).
def mazes(+build: Builds.Build, graphs: List<&2, U32>, +s: StoryGraph.St, +tag: String) -> String:
  match graphs:
    case Nil{}:
      ""
    case Con{+g, rest}:
      +task = Bool.pick(U32, String.eq(tag, "Labyrinth"), PrefabPlaces.labyrinth_task(build), StoryCatalog.cave_task(StoryGraph.gf(s, g, StoryGraph.g_part())))
      "m" ++ numbers(task <> MazeTags.nodes(build, s, tag, g)) ++ "\n" ++ mazes(build, rest, s, tag)

def contents(+build: Builds.Build, +s: StoryGraph.St, +k: GenGraph.Klei) -> String:
  mazes(build, MazeTags.tasks(build, s, "Maze"), s, "Maze") ++ mazes(build, MazeTags.tasks(build, s, "Labyrinth"), s, "Labyrinth") ++
    vertices(SearchScreen.story_rooms(build, s, PopulateNodes.slots(s), GenGraph.vertices_of(k), 0))

def arcs(xs: List<&2, LayoutHops.Arc>) -> String:
  match xs:
    case Nil{}:
      ""
    case Con{LayoutHops.Arc{+from, +to}, rest}:
      numbers([from, to]) ++ arcs(rest)

def positions(ps: List<&2, LayoutSpace.Vec>) -> String:
  match ps:
    case Nil{}:
      ""
    case Con{LayoutSpace.Vec{+x, +y}, rest}:
      numbers([SearchScreen.draft_grains(x), SearchScreen.draft_grains(y)]) ++ positions(rest)

def sites(rooms: List<&2, SearchScreen.Room>) -> String:
  match rooms:
    case Con{SearchScreen.Room{+node, _, _, Bounds.Cell{Bounds.Box{+x, +y, _, _}}, _, _, _}, rest}:
      "r" ++ numbers([node, x, y]) ++ "\n" ++ sites(rest)
    case _:
      ""

def attempt_sites(+a: SearchScreen.Attempt) -> String:
  match a:
    case SearchScreen.Attempt{_, _, +rooms}:
      sites(rooms)

# A job on its way to JTiles, or over.
type Turn is Type:
  Going{job: GenJob.Job}
  Over{}

def sampled(+build: Builds.Build, job: GenJob.Job, +runs: U32) -> IO(Turn):
  match job:
    case GenJob.JFirst{+c, +a, +s, +k}:
      do IO<Turn>:
        IO.print(contents(build, s, k) ++ "a" ++ arcs(GenGraph.arcs(k)))
        return Going{GenJob.drafting(GenJob.JFirst{c, a, s, k}, runs)}
    case GenJob.JDraft{+c, +a, +s, +k, +n, +ps}:
      do IO<Turn>:
        IO.print("q" ++ positions(ps))
        return Going{GenJob.JDraft{c, a, s, k, n, ps}}
    case GenJob.JTiles{+c, _, +s, +k, +size, +at, +ahead}:
      do IO<Turn>:
        IO.print(attempt_sites(SearchScreen.attempt_of(build, c, s, k, size, at, ahead)) ++ "e")
        return Over{}
    case GenJob.JDone{_, _, _}:
      IO.pure(Turn, Over{})
    case other:
      IO.pure(Turn, Going{other})

def followed(fuel: Nat, turn: Turn, +build: Builds.Build, +runs: U32) -> IO(Unit):
  match fuel turn:
    case 1n+f Going{job}:
      do IO<Unit>:
        next : GenJob.Job <- GenJob.advance_io(build, True{}, job)
        then : Turn <- sampled(build, next, runs)
        followed(f, then, build, runs)
    case _ _:
      IO.pure(Unit, Unit{})

def started(+build: Builds.Build, caves: Bool, +seed: U32) -> GenJob.Job:
  match caves:
    case True{}:
      GenJob.start_caves(build, seed, True{}, 0, False{})
    case False{}:
      GenJob.start(build, seed, True{}, False{})

def sample_seeds(n: Nat, +seed: U32, +build: Builds.Build, +caves: Bool, +runs: U32) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        IO.print("s " ++ U32.show(seed))
        followed(64n, Going{started(build, caves, seed)}, build, runs)
        sample_seeds(p, (seed + 1 : U32), build, caves, runs)

# draft_samples FROM TO RUNS --shard forest|caves --build NUMBER
def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = Args.share(raw)
    +build : Builds.Build <- IO.pass(Builds.Build, Args.flag_build(args))
    +from : U32 = Args.arg_u32(args, 1n, 1)
    +to : U32 = Args.arg_u32(args, 2n, from)
    +caves : Bool = String.eq(Maybe.default(&2, String, Args.flag_value(args, "--shard"), "forest"), "caves")
    sample_seeds(Nat.add(U32.to_nat((to - from : U32)), 1n), from, build, caves, Args.arg_u32(args, 3n, 30))
