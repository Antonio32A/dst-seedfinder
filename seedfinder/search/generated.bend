import Base
import ../filters/shard_search.bend as ShardSearch
import ../filters/world.bend as FilterWorld
import ../gen/job.bend as GenJob
import ../gen/layout.bend as GenLayout
import ../gen/savedata.bend as SaveData
import ../cli/args.bend as Args
import ./report.bend as SearchReport
import ./worlds.bend as SearchWorlds
import ./order.bend as SearchOrder
import ./screen.bend as SearchScreen
import ./bins.bend as SearchBins
import ./speed.bend as Speed
import ./trial.bend as SearchTrial
import ./timings.bend as Timings
import ../filters/evaluate.bend as Evaluate
import ../data/draft_limits.bend as DraftLimits
import ../filters/bounds.bend as Bounds
import ../gen/generate.bend as Generate
import ../gen/graph.bend as GenGraph
import ../storygen/graph.bend as StoryGraph
import ../filters/rules.bend as Rules
import ../data/builds.bend as Builds

# `world find` for configs with parts B-E, on worlds generated in memory: part A picks the candidates chunk by chunk
# (the level-table scan), and only candidates are generated, many at once, one per slot. A round:
# - starts every KK pass the slots asked for as its own computation (GenLayout.answer: the native KK runs on the runtime's
#   IO helper threads while the rounds go on, on input words the CPU work that reached the pass built), each sending its
#   answer to the search's channel when done;
# - runs the next CPU stage of every other slot in parallel (storygen, Voronoi, commit, tiles, land, ocean, the
#   filters), in bins packed by the stages' estimated cost, which the threads take heaviest first (search/bins.bend);
# - takes the answers of every pass that finished (a marker sent after them ends the take, so no round waits for a
#   pass), hands them back to their slots, harvests the decided seeds, refills the part-A scan and gives the free slots
#   the next candidates in scan order.
# A seed is decided on its world as `world find --worlds` does (the first filter whose parts B-E hold; a seed without
# a world never matches), and decided seeds are released in scan order, so the hits are those of a
# sequential scan whatever the slot or thread count. A caves search with an early check (ShardSearch.Early) decides a
# seed as a miss already when an attempt reaches JGround, passes the required prefab check as it stands (the
# attempt is then the world: later steps only add entities) and fails an early job of every filter (whose inputs
# are final then); every other seed goes on as before. A fast search (--mode fast) also drops a seed as skipped when an
# attempt reaches JTiles and no filter can match its room positions (search/screen.bend). A fastest one (--mode fastest)
# also checks every attempt at JFirst, by its story, and at JDraft, by its positions after the first runs of KK pass 1,
# each only if that pays for the config (search/trial.bend).

# A slot: free, a seed with a CPU stage to run, waiting for its KK pass, with its pass's answer back, one of the
# oldest seeds rushed this round (after its pass's answer when `back`), asking for a pass prepared for its engine (after
# its CPU work), decided, with its world built and its verdict left for the timed checks (--verbose-timings) or
# waiting for them, at JGround with its early world built (None when the early required prefab check failed) and its
# early check left for the timed checks, or held out while its CPU work runs. `cost` estimates the next CPU work (ms).
type Slot is Type:
  Free{}
  Cpu{seed: U32, job: GenJob.Job, cost: U32}
  Awaiting{seed: U32, job: GenJob.Job, cost: U32}
  Back{seed: U32, job: GenJob.Job, answer: GenLayout.Answer, cost: U32}
  Rush{seed: U32, job: GenJob.Job, answer: GenLayout.Answer, back: Bool}
  Asked{seed: U32, job: GenJob.Job, pass: GenLayout.Ready, cost: U32}
  Decided{seed: U32, verdict: SearchWorlds.Verdict}
  Built{seed: U32, world: Maybe<&2, FilterWorld.World>}
  Unjudged{seed: U32}
  Grounded{seed: U32, job: GenJob.Job, world: Maybe<&2, FilterWorld.World>}
  Held{}

# Nat.min by one native comparison. Base's Nat.min recurses once per unit (8 bytes of a worker's 2 GB machine stack),
# so scan positions past 2^28 overflow it.
def lesser(+a: Nat, +b: Nat) -> Nat:
  Bool.pick(Nat, Nat.is_lt(b, a), b, a)

def free_slots(+n: Nat) -> List<&1, Slot>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Free{} <> free_slots(p)

def empty_bins(n: Nat) -> List<&1, List<&1, Slot>>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Nil{} <> empty_bins(p)

def pushed(bins: List<&1, List<&1, Slot>>, +bin: Nat, x: Slot) -> List<&1, List<&1, Slot>>:
  match bins bin:
    case Nil{} _:
      [[x]]
    case Con{slots, rest} 0n:
      (x <> slots) <> rest
    case Con{slots, rest} 1n+b:
      slots <> pushed(rest, b, x)

def reversed_bins(bins: List<&1, List<&1, Slot>>) -> List<&1, List<&1, Slot>>:
  match bins:
    case Nil{}:
      Nil{}
    case Con{slots, rest}:
      List.reverse(&1, Slot, slots) <> reversed_bins(rest)

# The slots dealt to their bins, each bin in slot order.
def dealt(xs: List<&1, Slot>, +bins: List<&2, Nat>, acc: List<&1, List<&1, Slot>>) -> List<&1, List<&1, Slot>>:
  match xs:
    case Nil{}:
      reversed_bins(acc)
    case Con{x, rest}:
      dealt(rest, List.drop(&2, Nat, bins, 1n), pushed(acc, Maybe.default(&2, Nat, List.head(&2, Nat, bins), 0n), x))

type Popped is Type:
  Popped{slot: Slot, bins: List<&1, List<&1, Slot>>}

def popped_first(slots: List<&1, Slot>, rest: List<&1, List<&1, Slot>>) -> Popped:
  match slots:
    case Nil{}:
      Popped{Free{}, Nil{} <> rest}
    case Con{x, more}:
      Popped{x, more <> rest}

def popped_after(slots: List<&1, Slot>, got: Popped) -> Popped:
  match got:
    case Popped{x, bins}:
      Popped{x, slots <> bins}

# The first slot of the given bin, taken out.
def popped(bins: List<&1, List<&1, Slot>>, +bin: Nat) -> Popped:
  match bins bin:
    case Nil{} _:
      Popped{Free{}, Nil{}}
    case Con{slots, rest} 0n:
      popped_first(slots, rest)
    case Con{slots, rest} 1n+b:
      popped_after(slots, popped(rest, b))

def collect(+bins: List<&2, Nat>, got: Popped, acc: List<&1, Slot>) -> List<&1, Slot>:
  match bins got:
    case Nil{} Popped{x, _}:
      List.reverse(&1, Slot, x <> acc)
    case Con{+b, +rest} Popped{x, left}:
      collect(rest, popped(left, b), x <> acc)

# The worked bins' slots back in slot order.
def collected(+bins: List<&2, Nat>, worked: List<&1, List<&1, Slot>>) -> List<&1, Slot>:
  match bins:
    case Nil{}:
      Nil{}
    case Con{+b, +rest}:
      collect(rest, popped(worked, b), Nil{})

type Bins is Type:
  Bin{slots: List<&1, Slot>}
  Pair{a: Bins, b: Bins}

type Halves is Type:
  Halves{front: List<&1, List<&1, Slot>>, back: List<&1, List<&1, Slot>>}

def halves(n: Nat, bins: List<&1, List<&1, Slot>>, acc: List<&1, List<&1, Slot>>) -> Halves:
  match n:
    case 0n:
      Halves{List.reverse(&1, List<&1, Slot>, acc), bins}
    case 1n+p:
      match bins:
        case Nil{}:
          Halves{List.reverse(&1, List<&1, Slot>, acc), Nil{}}
        case Con{x, rest}:
          halves(p, rest, x <> acc)

def single(sp: Halves) -> Bins:
  match sp:
    case Halves{Con{slots, _}, _}:
      Bin{slots}
    case Halves{Nil{}, Con{slots, _}}:
      Bin{slots}
    case Halves{Nil{}, Nil{}}:
      Bin{Nil{}}

# 2^d bins, split in two halves of `half`, in a balanced tree with one bin per leaf.
def bin_tree(+d: Nat, +half: Nat, sp: Halves) -> Bins:
  match d sp:
    case 0n Halves{front, back}:
      single(Halves{front, back})
    case 1n+f Halves{front, back}:
      +quarter = Nat.div(half, 2n)
      Pair{bin_tree(f, quarter, halves(quarter, front, Nil{})), bin_tree(f, quarter, halves(quarter, back, Nil{}))}

def bins_flat(t: Bins) -> List<&1, List<&1, Slot>>:
  match t:
    case Bin{slots}:
      [slots]
    case Pair{a, b}:
      List.append(&1, List<&1, Slot>, bins_flat(a), bins_flat(b))

# The bins in rows of eight, each row's tree balanced.
def row_trees(fuel: Nat, sp: Halves) -> List<&1, Bins>:
  match fuel sp:
    case 0n Halves{_, _}:
      Nil{}
    case 1n+f Halves{row, rest}:
      bin_tree(3n, 4n, halves(4n, row, Nil{})) <> row_trees(f, halves(8n, rest, Nil{}))

def rows_flat(rows: List<&1, Bins>) -> List<&1, List<&1, Slot>>:
  match rows:
    case Nil{}:
      Nil{}
    case Con{t, rest}:
      List.append(&1, List<&1, Slot>, bins_flat(t), rows_flat(rest))

# A KK pass a slot asked for (tag: the slot's index).
type Request is Type:
  Request{tag: U32, pass: GenLayout.Ready}

# What the search's channel carries: a finished pass's answer, or the marker that ends a take.
type Note is Type:
  Laid{tag: U32, answer: GenLayout.Answer}
  Mark{}

# A finished pass's answer for the slot of its tag.
type Got is Type:
  Got{tag: U32, answer: GenLayout.Answer}

# The finished passes a take found, and how many.
type Taken is Type:
  Taken{laid: List<&1, Got>, count: Nat}

# The answer for one tag taken out of the finished passes, and the others.
type Pulled is Type:
  Pulled{found: Maybe<&1, GenLayout.Answer>, rest: List<&1, Got>}

# The per-run constants: scan start and length, hit limit, time limit, output mode, config, the start time, the slots
# (seeds in flight), the KK engine, the channel the passes answer on and whether to time the options (--verbose-timings).
type Ctx is Data:
  Ctx{start: U32, total: Nat, limit: U32, time_ms: Nat, json: Bool, config: ShardSearch.Search, started: Nat, slots: U32, native: Bool, laid: Chan(Note), timings: Bool}

def config_of(+ctx: Ctx) -> ShardSearch.Search:
  match ctx:
    case Ctx{_, _, _, _, _, +config, _, _, _, _, _}:
      config

def windows_of(+config: ShardSearch.Search) -> Bool:
  ShardSearch.windows(config)

def ctx_start(+ctx: Ctx) -> U32:
  match ctx:
    case Ctx{+start, _, _, _, _, _, _, _, _, _, _}:
      start

def json_of(+ctx: Ctx) -> Bool:
  match ctx:
    case Ctx{_, _, _, _, +json, _, _, _, _, _, _}:
      json

def time_ms_of(+ctx: Ctx) -> Nat:
  match ctx:
    case Ctx{_, _, _, +time_ms, _, _, _, _, _, _, _}:
      time_ms

def elapsed(+ctx: Ctx, +now: Nat) -> Nat:
  match ctx:
    case Ctx{_, _, _, _, _, _, +started, _, _, _, _}:
      Nat.sub(now, started)

def criteria_of(+ctx: Ctx) -> ShardSearch.Levels:
  match ctx:
    case Ctx{_, _, _, _, _, +config, _, _, _, _, _}:
      ShardSearch.level(config)

def slots_of(+ctx: Ctx) -> U32:
  match ctx:
    case Ctx{_, _, _, _, _, _, _, +slots, _, _, _}:
      slots

def timings_of(+ctx: Ctx) -> Bool:
  match ctx:
    case Ctx{_, _, _, _, _, _, _, _, _, _, +timings}:
      timings

def laid_of(+ctx: Ctx) -> Chan(Note):
  match ctx:
    case Ctx{_, _, _, _, _, _, _, _, _, +laid, _}:
      laid

def generated_in(+build: Builds.Build, caves: Bool, +windows: Bool, +needs: Rules.Needs, +seed: U32, final: GenJob.Final) -> Result<&1, &1, U32 & String, FilterWorld.Loaded>:
  match caves:
    case True{}:
      Done{FilterWorld.Generated{SaveData.cave_world_for(build, seed, windows, needs, final), 0}}
    case False{}:
      Done{FilterWorld.Generated{SaveData.world_for(build, seed, windows, needs, final), 0}}

def generated_world(+build: Builds.Build, +config: ShardSearch.Search, +seed: U32, final: GenJob.Final) -> Result<&1, &1, U32 & String, FilterWorld.Loaded>:
  generated_in(build, ShardSearch.caves(config), ShardSearch.windows(config), ShardSearch.needs(config), seed, final)

def world_verdict(+build: Builds.Build, job: GenJob.Job, +config: ShardSearch.Search, +seed: U32) -> SearchWorlds.Verdict:
  match job:
    case GenJob.JWorld{_, _, final}:
      SearchWorlds.world_verdict(build, generated_world(build, config, seed, final), config, seed)
    case _:
      SearchWorlds.Miss{}

# The estimated ms of a job's next CPU stage (see GenJob.Job; `gen --times` names a stage line after the stage left).
def stage_cost(+caves: Bool, +stage: U32) -> U32:
  match stage:
    case 3:
      1
    case 4:
      Bool.pick(U32, caves, 12, 10)
    case 5:
      Bool.pick(U32, caves, 16, 57)
    case 6:
      67
    case 10:
      10
    case 11:
      12
    case 12:
      27
    case 13:
      26
    case _:
      8

# The estimated ms of resuming after a native KK pass: its answer's builds, and the story up to pass 2 after the
# forest's pass 1.
def pass_cost(+caves: Bool, +l: GenLayout.Layout) -> U32:
  match l:
    case GenLayout.Layout{+first, _, _, _, _, _}:
      Bool.pick(U32, caves, 4, Bool.pick(U32, U32.is_zero(first), 4, 2))

def asked(got: GenJob.Job & Maybe<&2, GenLayout.Layout>, +seed: U32, +stage: U32, +caves: Bool, +native: Bool) -> Slot:
  (job, pass) = got
  match pass:
    case Some{+l}:
      Asked{seed, job, GenLayout.ready(native, l), pass_cost(caves, l)}
    case None{}:
      Cpu{seed, job, stage_cost(caves, stage)}

def usable_world(loaded: Result<&1, &1, U32 & String, FilterWorld.Loaded>, +config: ShardSearch.Search) -> Maybe<&2, FilterWorld.World>:
  match loaded:
    case Done{FilterWorld.Generated{+world, +platform}}:
      Bool.pick(Maybe<&2, FilterWorld.World>, SearchWorlds.usable(config, platform, world), Some{world}, None{})
    case _:
      None{}

def built_world(+build: Builds.Build, job: GenJob.Job, +config: ShardSearch.Search, +seed: U32) -> Maybe<&2, FilterWorld.World>:
  match job:
    case GenJob.JWorld{_, _, final}:
      usable_world(generated_world(build, config, seed, final), config)
    case _:
      None{}

def decided_now(+build: Builds.Build, timed: Bool, job: GenJob.Job, +config: ShardSearch.Search, +seed: U32) -> Slot:
  match timed:
    case True{}:
      Built{seed, built_world(build, job, config, seed)}
    case False{}:
      Decided{seed, world_verdict(build, job, config, seed)}

def settled_at(+build: Builds.Build, settled: Bool, job: GenJob.Job, +stage: U32, +config: ShardSearch.Search, +native: Bool, +timed: Bool, +seed: U32) -> Slot:
  match settled:
    case True{}:
      decided_now(build, timed, job, config, seed)
    case False{}:
      asked(GenJob.layout(job), seed, stage, ShardSearch.caves(config), native)

# Where a job stands: decided, asking for a KK pass (prepared for its engine), or its next stage for the next round;
# with `timed` a decided job only has its world built.
def placed(+build: Builds.Build, got: GenJob.Job & GenJob.Where, +config: ShardSearch.Search, +native: Bool, +timed: Bool, +seed: U32) -> Slot:
  (job, +at) = got
  match at:
    case GenJob.Where{+stage, _}:
      settled_at(build, GenJob.settled(stage), job, stage, config, native, timed, seed)

# Whether `alive`, or some filter's early jobs all hold on the early world (checked up to the first such filter).
def early_alive(+build: Builds.Build, +world: FilterWorld.World, jobs: List<&2, List<&2, Evaluate.Job>>, alive: Bool) -> Bool:
  match jobs alive:
    case _ True{}:
      True{}
    case Nil{} False{}:
      False{}
    case Con{+js, rest} False{}:
      early_alive(build, world, rest, Evaluate.all_hold(build, world, js, True{}))

def early_world(+build: Builds.Build, found: Maybe<&1, GenJob.Final>, +needs: Rules.Needs, +config: ShardSearch.Search, +seed: U32) -> Maybe<&2, FilterWorld.World>:
  match found:
    case Some{final}:
      Some{SaveData.cave_world_for(build, seed, ShardSearch.windows(config), needs, final)}
    case None{}:
      None{}

def early_alive_on(+build: Builds.Build, +jobs: List<&2, List<&2, Evaluate.Job>>, +world: Maybe<&2, FilterWorld.World>) -> Bool:
  match world:
    case Some{+w}:
      early_alive(build, w, jobs, False{})
    case None{}:
      True{}

# A job at JGround after its early check: on (alive) or a miss.
def ground_slot(alive: Bool, job: GenJob.Job, +seed: U32) -> Slot:
  match alive:
    case True{}:
      Cpu{seed, job, stage_cost(True{}, 13)}
    case False{}:
      Decided{seed, SearchWorlds.Miss{}}

def early_judged_on(+build: Builds.Build, timed: Bool, job: GenJob.Job, +world: Maybe<&2, FilterWorld.World>, +jobs: List<&2, List<&2, Evaluate.Job>>, +seed: U32) -> Slot:
  match timed:
    case True{}:
      Grounded{seed, job, world}
    case False{}:
      ground_slot(early_alive_on(build, jobs, world), job, seed)

def early_judged(+build: Builds.Build, +timed: Bool, got: GenJob.Job & Maybe<&1, GenJob.Final>, +early: ShardSearch.Early, +config: ShardSearch.Search, +seed: U32) -> Slot:
  (job, found) = got
  match early:
    case ShardSearch.Early{+jobs, +needs, _}:
      early_judged_on(build, timed, job, early_world(build, found, needs, config, seed), jobs, seed)

def early_needs_land(+early: ShardSearch.Early) -> Bool:
  match early:
    case ShardSearch.Early{_, Rules.Needs{_, _, _, +land, _, _, _}, _}:
      land

def early_sids(+early: ShardSearch.Early) -> List<&2, U32>:
  match early:
    case ShardSearch.Early{_, _, +sids}:
      sids

# A job that has just reached JGround: its early check, when the search has one (with `timed` only its early world
# built, see Grounded).
def grounded(+build: Builds.Build, +check: Maybe<&2, ShardSearch.Early>, job: GenJob.Job, +config: ShardSearch.Search, +timed: Bool, +seed: U32) -> Slot:
  match check:
    case Some{+early}:
      early_judged(build, timed, GenJob.early(build, job, Some{early_sids(early)}, early_needs_land(early)), early, config, seed)
    case None{}:
      Cpu{seed, job, stage_cost(True{}, 13)}

def parked_at(+build: Builds.Build, ground: Bool, job: GenJob.Job, +at: GenJob.Where, +config: ShardSearch.Search, +native: Bool, +timed: Bool, +seed: U32) -> Slot:
  match ground:
    case True{}:
      grounded(build, ShardSearch.early(config), job, config, timed, seed)
    case False{}:
      placed(build, (job, at), config, native, timed, seed)

def is_ground(+at: GenJob.Where) -> Bool:
  match at:
    case GenJob.Where{+stage, _}:
      U32.is_eq(stage, 13)

# The job that goes on from JFirst: KK pass 1 in two parts when a fastest search looks at the draft.
def first_kept(job: GenJob.Job, +drafts: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, +runs: U32) -> GenJob.Job:
  match drafts:
    case Some{_}:
      GenJob.drafting(job, runs)
    case None{}:
      job

def told(+build: Builds.Build, +stories: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, +caves: Bool, +s: StoryGraph.St, +k: GenGraph.Klei) -> Bool:
  match stories:
    case Some{+bounds}:
      SearchScreen.story_possible(build, bounds, caves, s, k)
    case None{}:
      True{}

# The job, and whether a fast search drops its seed: no filter can match its attempt, which has just reached JTiles, or, in
# a fastest search, JFirst or JDraft.
def screened(+build: Builds.Build, +screen: ShardSearch.Screen, job: GenJob.Job) -> GenJob.Job & Bool:
  match screen job:
    case ShardSearch.Screen{_, _, +stories, +drafts} GenJob.JFirst{+c, +a, +s, +k}:
      +caves = Generate.is_caves(c)
      (first_kept(GenJob.JFirst{c, a, s, k}, drafts, DraftLimits.runs(build, Bool.to_u32(caves))), Bool.not(told(build, stories, caves, s, k)))
    case ShardSearch.Screen{_, _, _, Some{+bounds}} GenJob.JDraft{+c, +a, +s, +k, +runs, +positions}:
      (GenJob.redrafted(GenJob.JDraft{c, a, s, k, runs, positions}), Bool.not(SearchScreen.draft_possible(build, bounds, Generate.is_caves(c), s, k, positions)))
    case ShardSearch.Screen{_, Some{+bounds}, _, _} GenJob.JTiles{+c, +a, +s, +k, +size, +sites, +ahead}:
      (GenJob.JTiles{c, a, s, k, size, sites, ahead}, Bool.not(SearchScreen.possible(build, bounds, c, s, k, size, sites, ahead)))
    case _ other:
      (other, False{})

def parked_unless(+build: Builds.Build, got: GenJob.Job & Bool, +at: GenJob.Where, +config: ShardSearch.Search, +native: Bool, +timed: Bool, +seed: U32) -> Slot:
  (job, dropped) = got
  match dropped:
    case True{}:
      Decided{seed, SearchWorlds.Skipped{}}
    case False{}:
      parked_at(build, is_ground(at), job, at, config, native, timed, seed)

# Where a job stands after a stage transition: as `placed` puts it, after its early check when it has just reached
# JGround, or decided when the fast search drops it.
def parked(+build: Builds.Build, got: GenJob.Job & GenJob.Where, +config: ShardSearch.Search, +native: Bool, +timed: Bool, +seed: U32) -> Slot:
  (job, +at) = got
  parked_unless(build, screened(build, ShardSearch.screen(config), job), at, config, native, timed, seed)

def moved_at(+build: Builds.Build, settled: Bool, job: GenJob.Job) -> GenJob.Job:
  match settled:
    case True{}:
      job
    case False{}:
      GenJob.step(build, job)

# A stage transition; decided jobs and jobs at a KK pass stay.
def moved(+build: Builds.Build, got: GenJob.Job & GenJob.Where) -> GenJob.Job:
  (job, +at) = got
  match at:
    case GenJob.Where{+stage, _}:
      moved_at(build, GenJob.settled(stage), job)

def rush_parked(+build: Builds.Build, ground: Bool, job: GenJob.Job, +config: ShardSearch.Search, +timed: Bool, +seed: U32) -> Slot:
  match ground:
    case True{}:
      grounded(build, ShardSearch.early(config), job, config, timed, seed)
    case False{}:
      Cpu{seed, job, 0}

def rush_unless(+build: Builds.Build, got: GenJob.Job & Bool, +at: GenJob.Where, +config: ShardSearch.Search, +timed: Bool, +seed: U32) -> Slot:
  (job, dropped) = got
  match dropped:
    case True{}:
      Decided{seed, SearchWorlds.Skipped{}}
    case False{}:
      rush_parked(build, is_ground(at), job, config, timed, seed)

# A rushed job after a stage transition: on in the rush, unless the fast search drops it or its early check on reaching
# JGround decided it (or left it to the timed checks).
def rush_moved(+build: Builds.Build, got: GenJob.Job & GenJob.Where, +config: ShardSearch.Search, +timed: Bool, +seed: U32) -> Slot:
  (job, +at) = got
  rush_unless(build, screened(build, ShardSearch.screen(config), job), at, config, timed, seed)

def rushed(+build: Builds.Build, budget: Nat, slot: Slot, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> Slot:
  match budget slot:
    case 0n Cpu{+seed, job, _}:
      placed(build, GenJob.stage(job), config, native, timed, seed)
    case 1n+b Cpu{+seed, job, _}:
      rushed(build, b, rush_moved(build, GenJob.stage(moved(build, GenJob.stage(job))), config, timed, seed), config, native, timed)
    case _ other:
      other

def resumed(+build: Builds.Build, back: Bool, job: GenJob.Job, answer: GenLayout.Answer) -> GenJob.Job:
  match back:
    case True{}:
      GenJob.laid(build, job, answer)
    case False{}:
      job

# Stage transitions of a rushed seed: to its next KK pass or its verdict (seven CPU stages at most in between).
def rush_steps() -> Nat:
  8n

# How many of the oldest seeds are rushed (one per thread): the ones that hold back the release of later hits.
def rushed_seeds(+ctx: Ctx) -> Nat:
  U32.to_nat((slots_of(ctx) >> 4n : U32))

# The estimated ms a rushed seed adds to its stage (the stages up to its next pass or verdict).
def rush_cost(+caves: Bool) -> U32:
  Bool.pick(U32, caves, 200, 180)

# One stage transition per slot and round (or the resume after a pass), so the work of a round splits evenly; a
# rushed seed runs on to its next pass or verdict.
def work(+build: Builds.Build, slot: Slot, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> Slot:
  match slot:
    case Cpu{+seed, job, _}:
      parked(build, GenJob.stage(GenJob.step(build, job)), config, native, timed, seed)
    case Back{+seed, job, answer, _}:
      parked(build, GenJob.stage(GenJob.laid(build, job, answer)), config, native, timed, seed)
    case Rush{+seed, job, answer, back}:
      rushed(build, rush_steps(), Cpu{seed, resumed(build, back, job, answer), 0}, config, native, timed)
    case other:
      other

def worked_bin(+build: Builds.Build, slots: List<&1, Slot>, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> List<&1, Slot>:
  match slots:
    case Nil{}:
      Nil{}
    case Con{x, rest}:
      work(build, x, config, native, timed) <> worked_bin(build, rest, config, native, timed)

# The CPU work of every bin, both halves of each fork in parallel.
def worked_all(+build: Builds.Build, t: Bins, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> Bins:
  match t:
    case Bin{slots}:
      Bin{worked_bin(build, slots, config, native, timed)}
    case Pair{a, b}:
      x y = worked_all(build, a, config, native, timed) worked_all(build, b, config, native, timed)
      Pair{x, y}

# The eight rows' trees, all in parallel.
def rows_worked(+build: Builds.Build, rows: List<&1, Bins>, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> List<&1, Bins>:
  match rows:
    case Con{r0, Con{r1, Con{r2, Con{r3, Con{r4, Con{r5, Con{r6, Con{r7, _}}}}}}}}:
      w0 w1 w2 w3 w4 w5 w6 w7 = worked_all(build, r0, config, native, timed) worked_all(build, r1, config, native, timed) worked_all(build, r2, config, native, timed) worked_all(build, r3, config, native, timed) worked_all(build, r4, config, native, timed) worked_all(build, r5, config, native, timed) worked_all(build, r6, config, native, timed) worked_all(build, r7, config, native, timed)
      [w0, w1, w2, w3, w4, w5, w6, w7]
    case other:
      other

def spread(+build: Builds.Build, small: Bool, todo: List<&1, Slot>, +costs: List<&2, U32>, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> List<&1, Slot>:
  match small:
    case True{}:
      worked_bin(build, todo, config, native, timed)
    case False{}:
      +at = SearchBins.placed_leaves(costs)
      collected(at, rows_flat(rows_worked(build, row_trees(8n, halves(8n, dealt(todo, at, empty_bins(SearchBins.leaves())), Nil{})), config, native, timed)))

# The slots with CPU work taken out (in order) and held, and their costs.
type Gathered is Type:
  Gathered{slots: List<&1, Slot>, todo: List<&1, Slot>, costs: List<&2, U32>}

def as_todo(rush: Bool, slot: Slot) -> Slot:
  match rush:
    case True{}:
      match slot:
        case Cpu{+seed, job, _}:
          Rush{seed, job, GenLayout.Positioned{Nil{}}, False{}}
        case Back{+seed, job, answer, _}:
          Rush{seed, job, answer, True{}}
        case other:
          other
    case False{}:
      slot

# Takes the slots with CPU work out; those at scan positions up to `rush` (the oldest seeds) are rushed.
def gather(xs: List<&1, Slot>, acc: List<&1, Slot>, todo: List<&1, Slot>, +costs: List<&2, U32>, +start: U32, +rush: Nat, +caves: Bool) -> Gathered:
  match xs:
    case Nil{}:
      Gathered{List.reverse(&1, Slot, acc), List.reverse(&1, Slot, todo), List.reverse(&2, U32, costs)}
    case Con{x, rest}:
      match x:
        case Cpu{+seed, job, +cost}:
          +r = Nat.is_le(SearchOrder.position(seed, start), rush)
          gather(rest, Held{} <> acc, as_todo(r, Cpu{seed, job, cost}) <> todo, Bool.pick(U32, r, (cost + rush_cost(caves) : U32), cost) <> costs, start, rush, caves)
        case Back{+seed, job, answer, +cost}:
          +r = Nat.is_le(SearchOrder.position(seed, start), rush)
          gather(rest, Held{} <> acc, as_todo(r, Back{seed, job, answer, cost}) <> todo, Bool.pick(U32, r, (cost + rush_cost(caves) : U32), cost) <> costs, start, rush, caves)
        case other:
          gather(rest, other <> acc, todo, costs, start, rush, caves)

# The slots after their CPU work, and the passes they asked for (tagged with the slot index, in slot order) and their
# count.
type Merged is Type:
  Merged{slots: List<&1, Slot>, asked: List<&1, Request>, count: U32}

def merge(xs: List<&1, Slot>, done: List<&1, Slot>, +tag: U32, acc: List<&1, Slot>, asked: List<&1, Request>, +count: U32) -> Merged:
  match xs:
    case Nil{}:
      Merged{List.reverse(&1, Slot, acc), List.reverse(&1, Request, asked), count}
    case Con{x, rest}:
      match x:
        case Held{}:
          match done:
            case Nil{}:
              merge(rest, Nil{}, (tag + 1 : U32), Free{} <> acc, asked, count)
            case Con{w, more}:
              match w:
                case Asked{+seed, job, pass, +cost}:
                  merge(rest, more, (tag + 1 : U32), Awaiting{seed, job, cost} <> acc, Request{tag, pass} <> asked, (count + 1 : U32))
                case other:
                  merge(rest, more, (tag + 1 : U32), other <> acc, asked, count)
        case other:
          merge(rest, done, (tag + 1 : U32), other <> acc, asked, count)

def worked_slots(+build: Builds.Build, g: Gathered, +config: ShardSearch.Search, +native: Bool, +timed: Bool) -> Merged:
  match g:
    case Gathered{slots, todo, +costs}:
      merge(slots, spread(build, Nat.is_le(List.length(&2, U32, costs), 1n), todo, costs, config, native, timed), 0, Nil{}, Nil{}, 0)


def pulled_from(hit: Bool, +t: U32, answer: GenLayout.Answer, p: Pulled) -> Pulled:
  match hit p:
    case True{} Pulled{_, rest}:
      Pulled{Some{answer}, rest}
    case False{} Pulled{found, rest}:
      Pulled{found, Got{t, answer} <> rest}

def pulled(gots: List<&1, Got>, +tag: U32) -> Pulled:
  match gots:
    case Nil{}:
      Pulled{None{}, Nil{}}
    case Con{Got{+t, answer}, more}:
      pulled_from(U32.is_eq(t, tag), t, answer, pulled(more, tag))

def back(x: Slot, found: Maybe<&1, GenLayout.Answer>) -> Slot:
  match x:
    case Awaiting{+seed, job, +cost}:
      match found:
        case Some{answer}:
          Back{seed, job, answer, cost}
        case None{}:
          Awaiting{seed, job, cost}
    case other:
      other

# The finished passes handed back to their slots (the answer for the slot of `tag` pulled out).
def deliver(xs: List<&1, Slot>, got: Pulled, +tag: U32, acc: List<&1, Slot>) -> List<&1, Slot>:
  match xs got:
    case Nil{} _:
      List.reverse(&1, Slot, acc)
    case Con{x, rest} Pulled{found, gots}:
      deliver(rest, pulled(gots, (tag + 1 : U32)), (tag + 1 : U32), back(x, found) <> acc)

# The decided slots taken out (newest first), the others kept in order.
type Harvested is Type:
  Harvested{slots: List<&1, Slot>, done: List<&2, SearchWorlds.Judged>}

def harvest(xs: List<&1, Slot>, +done: List<&2, SearchWorlds.Judged>, acc: List<&1, Slot>) -> Harvested:
  match xs:
    case Nil{}:
      Harvested{List.reverse(&1, Slot, acc), done}
    case Con{x, rest}:
      match x:
        case Decided{+seed, +v}:
          harvest(rest, SearchWorlds.Judged{seed, v} <> done, Free{} <> acc)
        case other:
          harvest(rest, done, other <> acc)


# The slots after giving free ones the next pending candidates (at most `room`), the candidates left, the smallest
# scan position of a busy slot (`first` when none), the number of busy slots and of slots with CPU work.
type Filled is Type:
  Filled{slots: List<&1, Slot>, pending: List<&2, U32>, first: Nat, busy: U32, ready: U32, positions: List<&2, Nat>}

def started_job(+build: Builds.Build, caves: Bool, +seed: U32, +windows: Bool) -> GenJob.Job:
  match caves:
    case True{}:
      GenJob.start_caves(build, seed, windows, 0, False{})
    case False{}:
      GenJob.start(build, seed, windows, False{})

def fill(+build: Builds.Build, xs: List<&1, Slot>, +pending: List<&2, U32>, +windows: Bool, +caves: Bool, +start: U32, +first: Nat, +busy: U32, +ready: U32, +at: List<&2, Nat>, acc: List<&1, Slot>) -> Filled:
  match xs:
    case Nil{}:
      Filled{List.reverse(&1, Slot, acc), pending, first, busy, ready, at}
    case Con{x, rest}:
      match x:
        case Free{}:
          match pending:
            case Con{+seed, +more}:
              +p = SearchOrder.position(seed, start)
              fill(build, rest, more, windows, caves, start, lesser(first, p), (busy + 1 : U32), (ready + 1 : U32), p <> at, Cpu{seed, started_job(build, caves, seed, windows), stage_cost(caves, 0)} <> acc)
            case Nil{}:
              fill(build, rest, Nil{}, windows, caves, start, first, busy, ready, at, Free{} <> acc)
        case Cpu{+seed, job, +cost}:
          +p = SearchOrder.position(seed, start)
          fill(build, rest, pending, windows, caves, start, lesser(first, p), (busy + 1 : U32), (ready + 1 : U32), p <> at, Cpu{seed, job, cost} <> acc)
        case Awaiting{+seed, job, +cost}:
          +p = SearchOrder.position(seed, start)
          fill(build, rest, pending, windows, caves, start, lesser(first, p), (busy + 1 : U32), ready, p <> at, Awaiting{seed, job, cost} <> acc)
        case Back{+seed, job, answer, +cost}:
          +p = SearchOrder.position(seed, start)
          fill(build, rest, pending, windows, caves, start, lesser(first, p), (busy + 1 : U32), (ready + 1 : U32), p <> at, Back{seed, job, answer, cost} <> acc)
        case other:
          fill(build, rest, pending, windows, caves, start, first, busy, ready, at, other <> acc)

def inserted(+sorted: List<&2, Nat>, +x: Nat) -> List<&2, Nat>:
  match sorted:
    case Nil{}:
      [x]
    case Con{+h, +rest}:
      Bool.pick(List<&2, Nat>, Nat.is_le(x, h), x <> h <> rest, h <> inserted(rest, x))

def sorted_nats(xs: List<&2, Nat>, +acc: List<&2, Nat>) -> List<&2, Nat>:
  match xs:
    case Nil{}:
      acc
    case Con{+x, rest}:
      sorted_nats(rest, inserted(acc, x))

# The scan position of the n-th oldest busy seed (0 when none): the seeds up to it are rushed.
def rush_at(+positions: List<&2, Nat>, +n: Nat) -> Nat:
  +sorted = sorted_nats(positions, Nil{})
  Maybe.default(&2, Nat, List.get(&2, Nat, sorted, Nat.sub(lesser(n, List.length(&2, Nat, sorted)), 1n)), 0n)

def judged_seed(+j: SearchWorlds.Judged) -> U32:
  match j:
    case SearchWorlds.Judged{+seed, _}:
      seed

def judged_position(+j: SearchWorlds.Judged, +start: U32) -> Nat:
  SearchOrder.position(judged_seed(j), start)

# The candidates of the decided prefix of the scan, and those of them the fast search dropped before their world was
# built.
type Seeds is Data:
  Seeds{candidates: U32, skipped: U32}

def seeds_with(+s: Seeds, +v: SearchWorlds.Verdict) -> Seeds:
  match s:
    case Seeds{+candidates, +skipped}:
      Seeds{(candidates + 1 : U32), (skipped + Bool.to_u32(SearchWorlds.is_skipped(v)) : U32)}

def seeds_fields(+s: Seeds) -> String:
  match s:
    case Seeds{+candidates, +skipped}:
      "\"candidates\":" ++ U32.show(candidates) ++ ",\"skipped\":" ++ U32.show(skipped)

# Hits found (JSON objects of the job result), hit lines to print, the scan position after the last hit, the stop
# code (0 running, 1 limit, 2 end, 3 time), the decided prefix of the scan and its seed counts.
type Tally is Data:
  Tally{found: U32, hits: List<&2, String>, lines: List<&2, String>, last: Nat, code: U32, scanned: Nat, seeds: Seeds}

def tally_seeds(+t: Tally, +scanned: Nat) -> String:
  match t:
    case Tally{_, _, _, _, _, _, +seeds}:
      "seeds {\"scanned\":" ++ Nat.show(scanned) ++ "," ++ seeds_fields(seeds) ++ "}"

def tally_scanned(+t: Tally) -> Nat:
  match t:
    case Tally{_, _, _, _, _, +scanned, _}:
      scanned

def tallied(+t: Tally, +seed: U32, +v: SearchWorlds.Verdict, +ctx: Ctx) -> Tally:
  match t ctx:
    case Tally{+found, +hits, +lines, +last, _, +scanned, +seeds} Ctx{+start, _, +limit, _, _, _, _, _, _, _, _}:
      +count = (found + Bool.to_u32(SearchWorlds.is_hit(v)) : U32)
      Tally{count, List.append(&2, String, hits, SearchWorlds.hit_object(seed, v)), List.append(&2, String, lines, SearchWorlds.hit_line(seed, v)),
        Bool.pick(Nat, SearchWorlds.is_hit(v), Nat.add(SearchOrder.position(seed, start), 1n), last), Bool.pick(U32, (count >= limit : U32), 1, 0), scanned, seeds_with(seeds, v)}

def ready(+sorted: List<&2, SearchWorlds.Judged>, +frontier: Nat, +start: U32) -> Bool:
  match sorted:
    case Nil{}:
      False{}
    case Con{+j, _}:
      Nat.is_lt(judged_position(j, start), frontier)

def running(+t: Tally) -> Bool:
  match t:
    case Tally{_, _, _, _, +code, _, _}:
      U32.is_zero(code)

type Released is Data:
  Released{waiting: List<&2, SearchWorlds.Judged>, tally: Tally}

# Decides the waiting candidates before the frontier (the first undecided scan position), in scan order, up to the
# hit limit.
def release(sorted: List<&2, SearchWorlds.Judged>, go: Bool, +frontier: Nat, +t: Tally, +ctx: Ctx) -> Released:
  match sorted:
    case Nil{}:
      Released{Nil{}, t}
    case Con{SearchWorlds.Judged{+seed, +v}, +rest}:
      match go:
        case False{}:
          Released{SearchWorlds.Judged{seed, v} <> rest, t}
        case True{}:
          +next = tallied(t, seed, v, ctx)
          release(rest, ready(rest, frontier, ctx_start(ctx)) && running(next), frontier, next, ctx)

# The part-A scan: next seed to scan, seeds left, the chunk size, and the candidates not yet started.
type Scan is Data:
  Scan{next: U32, left: Nat, size: Nat, pending: List<&2, U32>}

def min_chunk() -> Nat:
  65536n

def max_chunk() -> Nat:
  4194304n

def round_seeds() -> Nat:
  16777216n

def scanned_chunk(+build: Builds.Build, +sc: Scan, +criteria: ShardSearch.Levels, +wanted: Nat) -> Scan:
  match sc:
    case Scan{+next, +left, +size, +pending}:
      +len = lesser(size, left)
      +found = SearchWorlds.candidates(SearchWorlds.chunk_candidates(build, len, next, criteria))
      Scan{(next + U32.from_nat(len) : U32), Nat.sub(left, len), Bool.pick(Nat, Nat.is_lt(List.length(&2, U32, found), wanted), lesser(Nat.mul(size, 2n), max_chunk()), size),
        List.append(&2, U32, pending, found)}

def short(+sc: Scan, +budget: Nat, +wanted: Nat) -> Bool:
  match sc:
    case Scan{_, +left, _, +pending}:
      Nat.is_lt(List.length(&2, U32, pending), wanted) && Nat.is_gt(left, 0n) && Nat.is_gt(budget, 0n)

def chunk_of(+sc: Scan) -> Nat:
  match sc:
    case Scan{_, _, +size, _}:
      size

# Scans part A chunk by chunk while candidates are short of `wanted`, up to round_seeds() seeds.
def refilled(+build: Builds.Build, n: Nat, go: Bool, +sc: Scan, +budget: Nat, +criteria: ShardSearch.Levels, +wanted: Nat) -> Scan:
  match n:
    case 0n:
      sc
    case 1n+p:
      match go:
        case False{}:
          sc
        case True{}:
          +next = scanned_chunk(build, sc, criteria, wanted)
          +rest = Nat.sub(budget, chunk_of(sc))
          refilled(build, p, short(next, rest, wanted), next, rest, criteria, wanted)

def refill(+build: Builds.Build, +sc: Scan, +criteria: ShardSearch.Levels, +wanted: Nat) -> Scan:
  refilled(build, 64n, short(sc, round_seeds(), wanted), sc, round_seeds(), criteria, wanted)

# The refilled scan; with --verbose-timings the round's timed checks refilled it already.
def refilled_now(+build: Builds.Build, timed: Bool, +sc: Scan, +criteria: ShardSearch.Levels, +wanted: Nat) -> Scan:
  match timed:
    case True{}:
      sc
    case False{}:
      refill(build, sc, criteria, wanted)

def chunk_seeds(+sc: Scan) -> Nat:
  match sc:
    case Scan{_, +left, +size, _}:
      lesser(size, left)

# The scan and timings after a --verbose-timings refill.
type Refilled is Data:
  Refilled{scan: Scan, timings: Timings.Timings}

# refill with --verbose-timings: each chunk's scan timed.
def timed_refilled(+build: Builds.Build, n: Nat, go: Bool, +sc: Scan, +budget: Nat, +ctx: Ctx, +t: Timings.Timings) -> IO(Refilled):
  match n:
    case 0n:
      IO.pure(Refilled, Refilled{sc, t})
    case 1n+p:
      match go:
        case False{}:
          IO.pure(Refilled, Refilled{sc, t})
        case True{}:
          +wanted = U32.to_nat(slots_of(ctx))
          +rest = Nat.sub(budget, chunk_of(sc))
          do IO<Refilled>:
            +t0 : Nat <- IO.now()
            +next : Scan = scanned_chunk(build, sc, criteria_of(ctx), wanted)
            +t1 : Nat <- IO.now()
            timed_refilled(build, p, short(next, rest, wanted), next, rest, ctx, Timings.with_prefilter(t, chunk_seeds(sc), Nat.sub(t1, t0)))

def covered(+sc: Scan, +ctx: Ctx) -> Nat:
  match sc ctx:
    case Scan{_, +left, _, _} Ctx{_, +total, _, _, _, _, _, _, _, _, _}:
      Nat.sub(total, left)

def scan_left(+sc: Scan) -> Nat:
  match sc:
    case Scan{_, +left, _, _}:
      left

def first_pending(+pending: List<&2, U32>, +start: U32, +otherwise: Nat) -> Nat:
  match pending:
    case Nil{}:
      otherwise
    case Con{+seed, _}:
      lesser(SearchOrder.position(seed, start), otherwise)

def with_scanned(+t: Tally, +scanned: Nat) -> Tally:
  match t:
    case Tally{+found, +hits, +lines, +last, +code, _, +seeds}:
      Tally{found, hits, lines, last, code, scanned, seeds}

def with_code(+t: Tally, +code: U32) -> Tally:
  match t:
    case Tally{+found, +hits, +lines, +last, _, +scanned, +seeds}:
      Tally{found, hits, lines, last, code, scanned, seeds}

def lines_of(+t: Tally) -> List<&2, String>:
  match t:
    case Tally{_, _, +lines, _, _, _, _}:
      lines

def without_lines(+t: Tally) -> Tally:
  match t:
    case Tally{+found, +hits, _, +last, +code, +scanned, +seeds}:
      Tally{found, hits, Nil{}, last, code, scanned, seeds}

def code_of(+t: Tally) -> U32:
  match t:
    case Tally{_, _, _, _, +code, _, _}:
      code

# Totals for the closing line: rounds, ms in the CPU phases, ms taking finished passes, KK passes finished, when the
# progress line was last printed, the speed points of the progress lines, and the --verbose-timings timings.
type Stats is Data:
  Stats{rounds: Nat, cpu: Nat, take: Nat, passes: Nat, shown: Nat, speed: List<&2, Speed.Point>, timings: Timings.Timings}

def timed(+s: Stats, +t0: Nat, +t1: Nat, +t2: Nat, +passes: Nat) -> Stats:
  match s:
    case Stats{+rounds, +cpu, +take, +tp, +shown, +speed, +timings}:
      Stats{Nat.add(rounds, 1n), Nat.add(cpu, Nat.sub(t1, t0)), Nat.add(take, Nat.sub(t2, t1)), Nat.add(tp, passes), shown, speed, timings}

def shown_at(+s: Stats, +now: Nat, +p: Speed.Point) -> Stats:
  match s:
    case Stats{+rounds, +cpu, +take, +passes, _, +speed, +timings}:
      Stats{rounds, cpu, take, passes, now, Speed.ticked(speed, p), timings}

def due(+s: Stats, +now: Nat) -> Bool:
  match s:
    case Stats{_, _, _, _, +shown, _, _}:
      Nat.is_ge(Nat.sub(now, shown), 1000n)

def stats_speed(+s: Stats) -> List<&2, Speed.Point>:
  match s:
    case Stats{_, _, _, _, _, +speed, _}:
      speed

def stats_timings(+s: Stats) -> Timings.Timings:
  match s:
    case Stats{_, _, _, _, _, _, +timings}:
      timings

def with_timings(+s: Stats, +t: Timings.Timings) -> Stats:
  match s:
    case Stats{+rounds, +cpu, +take, +passes, +shown, +speed, _}:
      Stats{rounds, cpu, take, passes, shown, speed, t}

# The search's data between rounds: the part-A scan, how many passes to start, the decided candidates waiting for an
# earlier one, the tally, how many candidates were decided, the busy slots, the passes in flight and the stats.
type Book is Data:
  Book{scan: Scan, queued: U32, waiting: List<&2, SearchWorlds.Judged>, tally: Tally, made: U32, busy: U32, flying: U32, stats: Stats}

def book_scan(+b: Book) -> Scan:
  match b:
    case Book{+sc, _, _, _, _, _, _, _}:
      sc

def book_waiting(+b: Book) -> List<&2, SearchWorlds.Judged>:
  match b:
    case Book{_, _, +waiting, _, _, _, _, _}:
      waiting

def book_tally(+b: Book) -> Tally:
  match b:
    case Book{_, _, _, +t, _, _, _, _}:
      t

def book_flying(+b: Book) -> U32:
  match b:
    case Book{_, _, _, _, _, _, +flying, _}:
      flying

def book_stats(+b: Book) -> Stats:
  match b:
    case Book{_, _, _, _, _, _, _, +s}:
      s

def with_stats(+b: Book, +s: Stats) -> Book:
  match b:
    case Book{+sc, +queued, +waiting, +t, +made, +busy, +flying, _}:
      Book{sc, queued, waiting, t, made, busy, flying, s}

def with_tally(+b: Book, +waiting: List<&2, SearchWorlds.Judged>, +t: Tally) -> Book:
  match b:
    case Book{+sc, +queued, _, _, +made, +busy, +flying, +s}:
      Book{sc, queued, waiting, t, made, busy, flying, s}

# The book after a round's take: how many passes were asked for (to start next round) and the passes in flight.
def with_flow(+b: Book, +more: U32, +laid: Nat, +s: Stats) -> Book:
  match b:
    case Book{+sc, _, +waiting, +t, +made, +busy, +flying, _}:
      Book{sc, more, waiting, without_lines(t), made, busy, (flying + more - U32.from_nat(laid) : U32), s}

def pending_of(+sc: Scan) -> List<&2, U32>:
  match sc:
    case Scan{_, _, _, +pending}:
      pending

def with_pending(+sc: Scan, +pending: List<&2, U32>) -> Scan:
  match sc:
    case Scan{+next, +left, +size, _}:
      Scan{next, left, size, pending}

# The book after a harvest: the refilled scan and the decided candidates merged into the waiting ones.
def with_decided(+b: Book, +sc: Scan, +done: List<&2, SearchWorlds.Judged>, +ctx: Ctx) -> Book:
  match b:
    case Book{_, +queued, +waiting, +t, +made, +busy, +flying, +s}:
      Book{sc, queued, SearchOrder.merged(~SearchWorlds.Judged, ~judged_seed, done, waiting, ctx_start(ctx)), t,
        (made + U32.from_nat(List.length(&2, SearchWorlds.Judged, done)) : U32), busy, flying, s}

def with_filled(+b: Book, +pending: List<&2, U32>, +busy: U32) -> Book:
  match b:
    case Book{+sc, +queued, +waiting, +t, +made, _, +flying, +s}:
      Book{with_pending(sc, pending), queued, waiting, t, made, busy, flying, s}

def ended(+b: Book, +waiting: List<&2, SearchWorlds.Judged>) -> Bool:
  match b:
    case Book{Scan{_, +left, _, +pending}, _, _, _, _, +busy, _, _}:
      Nat.is_eq(left, 0n) && List.is_empty(&2, U32, pending) && U32.is_zero(busy) && List.is_empty(&2, SearchWorlds.Judged, waiting)

# Whether the next round has nothing to do but wait for passes in flight: no slot with CPU work, no pass to start,
# and no free slot the scan could still fill.
def idle(+b: Book, +ready: U32, +ctx: Ctx) -> Bool:
  match b:
    case Book{Scan{_, +left, _, +pending}, +queued, _, _, _, +busy, +flying, _}:
      +scanning = U32.is_ne(busy, slots_of(ctx)) && Nat.is_gt(left, 0n)
      U32.is_zero(ready) && U32.is_zero(queued) && U32.is_ne(flying, 0) && Bool.not(scanning)

# The search between rounds: the book, the slots (index = request tag) and the passes to start.
type Host is Type:
  Host{book: Book, slots: List<&1, Slot>, queue: List<&1, Request>}

# What a round hands to IO: hit lines to print, the stop code and a progress line ("" for none).
type Out is Data:
  Out{lines: List<&2, String>, code: U32, progress: String}

# The loop's state: the host side, whether the next round only waits for passes, up to which scan position its seeds
# are rushed, and the round's output.
type State is Type:
  State{host: Host, idle: Bool, rush: Nat, out: Out}

def progress(+b: Book, +levels: Nat) -> String:
  match b:
    case Book{_, _, +waiting, Tally{+found, _, _, _, _, +scanned, _}, +made, +busy, +flying, Stats{+rounds, +cpu, +take, +passes, _, +speed, _}}:
      "search: scanned " ++ Nat.show(scanned) ++ ", levels " ++ Nat.show(levels) ++ ", worlds " ++ U32.show(made) ++ ", generating " ++ U32.show(busy)
        ++ " (kk " ++ U32.show(flying) ++ ", passes " ++ Nat.show(passes) ++ "), waiting "
        ++ Nat.show(List.length(&2, SearchWorlds.Judged, waiting)) ++ ", hits " ++ U32.show(found) ++ " (rounds " ++ Nat.show(rounds)
        ++ ", cpu " ++ Nat.show(cpu) ++ " ms, take " ++ Nat.show(take) ++ " ms)\n" ++ Speed.line(speed)

# With --mode, the seed counts of the decided prefix on a line of their own.
def counted_progress(+b: Book, +levels: Nat, +counted: Bool) -> String:
  +tally = book_tally(b)
  progress(b, levels) ++ Bool.pick(String, counted, "\n" ++ tally_seeds(tally, tally_scanned(tally)), "")

# The speed point of the book `ms` into the run: the part-A scan's prefix, the candidates decided and the decided
# prefix of the scan.
def point_of(+b: Book, +ms: Nat, +ctx: Ctx) -> Speed.Point:
  match b:
    case Book{_, _, _, Tally{_, _, _, _, _, +scanned, _}, +made, _, _, _}:
      Speed.Point{ms, covered(book_scan(b), ctx), U32.to_nat(made), scanned}

def worked_round(go: Bool, slots: List<&1, Slot>, +b: Book, +ready: U32, +rush: Nat, +now: Nat, +ctx: Ctx) -> State:
  match go:
    case True{}:
      +show = due(book_stats(b), now)
      +kept = with_stats(b, Bool.pick(Stats, show, shown_at(book_stats(b), now, point_of(b, elapsed(ctx, now), ctx)), book_stats(b)))
      State{Host{kept, slots, Nil{}}, idle(kept, ready, ctx), rush, Out{lines_of(book_tally(b)), 0, Bool.pick(String, show, counted_progress(kept, covered(book_scan(kept), ctx), ShardSearch.counted(config_of(ctx))), "")}}
    case False{}:
      State{Host{b, slots, Nil{}}, False{}, 0n, Out{lines_of(book_tally(b)), code_of(book_tally(b)), ""}}

def released_round(r: Released, slots: List<&1, Slot>, +b: Book, +ready: U32, +rush: Nat, +now: Nat, +ctx: Ctx) -> State:
  match r:
    case Released{+waiting, +t}:
      +code = Bool.pick(U32, running(t), Bool.pick(U32, ended(b, waiting), 2, 0), code_of(t))
      worked_round(U32.is_zero(code), slots, with_tally(b, waiting, with_code(t, code)), ready, rush, now, ctx)

def filled_round(f: Filled, +back: List<&2, U32>, +b: Book, +now: Nat, +ctx: Ctx) -> State:
  match f:
    case Filled{slots, +front, +first, +busy, +cpu, +positions}:
      +pending = List.append(&2, U32, front, back)
      +frontier = first_pending(pending, ctx_start(ctx), first)
      +sorted = book_waiting(b)
      +t = book_tally(b)
      +rush = rush_at(positions, rushed_seeds(ctx))
      released_round(release(sorted, ready(sorted, frontier, ctx_start(ctx)) && running(t), frontier, with_scanned(t, frontier), ctx),
        slots, with_filled(b, pending, busy), cpu, rush, now, ctx)

def ramp_ms() -> Nat:
  3000n

def widen_at_ms() -> Nat:
  10000n

def widen_ms() -> Nat:
  10000n

# How many seeds may be in flight: a quarter of half the slots at the start and that half after ramp_ms(), so the first
# seeds (and hits) come out sooner while the search fills up; the other half joins from widen_at_ms() on, over
# widen_ms(): more seeds per round fill the threads better, and a search that runs that long no longer minds the seeds
# still in flight past its last hit.
def allowed(+ctx: Ctx, +now: Nat) -> Nat:
  +half = Nat.div(U32.to_nat(slots_of(ctx)), 2n)
  +t = elapsed(ctx, now)
  Nat.add(lesser(half, Nat.add(Nat.div(half, 4n), Nat.div(Nat.mul(t, half), ramp_ms()))),
    lesser(half, Nat.div(Nat.mul(Nat.sub(t, widen_at_ms()), half), widen_ms())))

def book_busy(+b: Book) -> U32:
  match b:
    case Book{_, _, _, _, _, +busy, _, _}:
      busy

def harvested(+build: Builds.Build, h: Harvested, +b: Book, +now: Nat, +ctx: Ctx) -> State:
  match h:
    case Harvested{slots, +done}:
      +cap = U32.to_nat(slots_of(ctx))
      +room = Nat.sub(allowed(ctx, now), Nat.sub(U32.to_nat(book_busy(b)), List.length(&2, SearchWorlds.Judged, done)))
      +next = refilled_now(build, timings_of(ctx), book_scan(b), criteria_of(ctx), cap)
      +pending = pending_of(next)
      filled_round(fill(build, slots, List.take(&2, U32, pending, room), windows_of(config_of(ctx)), ShardSearch.caves(config_of(ctx)), ctx_start(ctx), covered(next, ctx), 0, 0, Nil{}, Nil{}),
        List.drop(&2, U32, pending, room), with_decided(b, next, done, ctx), now, ctx)

def late_or(+build: Builds.Build, late: Bool, +b: Book, slots: List<&1, Slot>, laid: List<&1, Got>, +now: Nat, +ctx: Ctx) -> State:
  match late:
    case True{}:
      State{Host{with_tally(b, book_waiting(b), with_code(book_tally(b), 3)), slots, Nil{}}, False{}, 0n, Out{Nil{}, 3, ""}}
    case False{}:
      harvested(build, harvest(deliver(slots, pulled(laid, 0), 0, Nil{}), Nil{}, Nil{}), b, now, ctx)

def with_queue(st: State, reqs: List<&1, Request>) -> State:
  match st:
    case State{Host{+b, slots, _}, +idle, +rush, +out}:
      State{Host{b, slots, reqs}, idle, rush, out}

# The host half of a round (CPU phase from t0 to t1, take until t2): stop at the time limit (dropping the work in
# flight), else hand the finished passes back, harvest, refill, fill and release in scan order; the passes asked for
# start next round.
def hosted(+build: Builds.Build, m: Merged, +b: Book, got: Taken, +t0: Nat, +t1: Nat, +t2: Nat, +ctx: Ctx) -> State:
  match m got:
    case Merged{slots, asked, +count} Taken{laid, +n}:
      +kept = with_flow(b, count, n, timed(book_stats(b), t0, t1, t2, n))
      with_queue(late_or(build, Nat.is_ge(elapsed(ctx, t2), time_ms_of(ctx)), kept, slots, laid, t2, ctx), asked)

# The worlds built this round with their verdicts left out (Unjudged), what --verbose-timings checks on them and their
# seeds, and the early worlds of the jobs at JGround (left out of their Grounded slots).
type Split is Type:
  Split{slots: List<&1, Slot>, opens: List<&2, Timings.Open>, seeds: List<&2, U32>, grounds: List<&2, Maybe<&2, FilterWorld.World>>}

def split(xs: List<&1, Slot>, +config: ShardSearch.Search, acc: List<&1, Slot>, +opens: List<&2, Timings.Open>, +seeds: List<&2, U32>, +grounds: List<&2, Maybe<&2, FilterWorld.World>>) -> Split:
  match xs:
    case Nil{}:
      Split{List.reverse(&1, Slot, acc), List.reverse(&2, Timings.Open, opens), List.reverse(&2, U32, seeds), List.reverse(&2, Maybe<&2, FilterWorld.World>, grounds)}
    case Con{x, rest}:
      match x:
        case Built{+seed, +world}:
          split(rest, config, Unjudged{seed} <> acc, Timings.Open{world, None{}} <> opens, seed <> seeds, grounds)
        case Grounded{+seed, job, +world}:
          split(rest, config, Grounded{seed, job, None{}} <> acc, opens, seeds, world <> grounds)
        case other:
          split(rest, config, other <> acc, opens, seeds, grounds)

# The jobs at JGround after their timed early checks (`on`: whether each goes on).
def ground_slots(xs: List<&1, Slot>, +on: List<&2, Bool>, acc: List<&1, Slot>) -> List<&1, Slot>:
  match xs:
    case Nil{}:
      List.reverse(&1, Slot, acc)
    case Con{x, rest}:
      match x:
        case Grounded{+seed, job, _}:
          ground_slots(rest, List.drop(&2, Bool, on, 1n), ground_slot(Maybe.default(&2, Bool, List.head(&2, Bool, on), True{}), job, seed) <> acc)
        case other:
          ground_slots(rest, on, other <> acc)

def checked_jobs(+check: Maybe<&2, ShardSearch.Early>) -> List<&2, List<&2, Evaluate.Job>>:
  match check:
    case Some{ShardSearch.Early{+jobs, _, _}}:
      jobs
    case None{}:
      Nil{}

def early_jobs_of(+config: ShardSearch.Search) -> List<&2, List<&2, Evaluate.Job>>:
  checked_jobs(ShardSearch.early(config))

def matches_of(+seeds: List<&2, U32>, +opens: List<&2, Timings.Open>) -> List<&2, SearchWorlds.Matched>:
  match seeds opens:
    case Con{+seed, ss} Con{+o, os}:
      SearchWorlds.Matched{seed, o, SearchWorlds.Miss{}} <> matches_of(ss, os)
    case _ _:
      Nil{}

def first_verdict(+judged: List<&2, SearchWorlds.Judged>) -> SearchWorlds.Verdict:
  match judged:
    case Con{SearchWorlds.Judged{_, +v}, _}:
      v
    case Nil{}:
      SearchWorlds.Miss{}

def judged_slots(xs: List<&1, Slot>, +judged: List<&2, SearchWorlds.Judged>, acc: List<&1, Slot>) -> List<&1, Slot>:
  match xs:
    case Nil{}:
      List.reverse(&1, Slot, acc)
    case Con{x, rest}:
      match x:
        case Unjudged{+seed}:
          judged_slots(rest, List.drop(&2, SearchWorlds.Judged, judged, 1n), Decided{seed, first_verdict(judged)} <> acc)
        case other:
          judged_slots(rest, judged, other <> acc)

def with_judged(+b: Book, +sc: Scan, +t: Timings.Timings) -> Book:
  match b:
    case Book{_, +queued, +waiting, +tally, +made, +busy, +flying, +s}:
      Book{sc, queued, waiting, tally, made, busy, flying, with_timings(s, t)}

def refilled_scan(+r: Refilled) -> Scan:
  match r:
    case Refilled{+sc, _}:
      sc

def refilled_timings(+r: Refilled) -> Timings.Timings:
  match r:
    case Refilled{_, +t}:
      t

def judged_opens(+j: Timings.Judged) -> List<&2, Timings.Open>:
  match j:
    case Timings.Judged{_, +opens}:
      opens

def judged_timings(+j: Timings.Judged) -> Timings.Timings:
  match j:
    case Timings.Judged{+t, _}:
      t

# A round's slots and book after its timed checks.
type Judging is Type:
  Judging{merged: Merged, book: Book}

def checked_timings(+c: Timings.Checked) -> Timings.Timings:
  match c:
    case Timings.Checked{+t, _}:
      t

def checked_on(+c: Timings.Checked) -> List<&2, Bool>:
  match c:
    case Timings.Checked{_, +on}:
      on

def judging(+build: Builds.Build, sp: Split, asked: List<&1, Request>, +count: U32, +b: Book, +ms: Nat, +ctx: Ctx) -> IO(Judging):
  match sp:
    case Split{slots, +opens, +seeds, +grounds}:
      +sc = book_scan(b)
      do IO<Judging>:
        +refilled : Refilled <- timed_refilled(build, 64n, short(sc, round_seeds(), U32.to_nat(slots_of(ctx))), sc, round_seeds(), ctx,
          Timings.with_generation(stats_timings(book_stats(b)), ms))
        +j : Timings.Judged <- Timings.judged(build, refilled_timings(refilled), ShardSearch.laters(config_of(ctx)), opens)
        +e : Timings.Checked <- Timings.early_judged(build, judged_timings(j), early_jobs_of(config_of(ctx)), grounds)
        +t0 : Nat <- IO.now()
        +verdicts : List<&2, SearchWorlds.Judged> = SearchWorlds.matched_verdicts(config_of(ctx), matches_of(seeds, judged_opens(j)))
        +t1 : Nat <- IO.now()
        return Judging{Merged{judged_slots(ground_slots(slots, checked_on(e), Nil{}), verdicts, Nil{}), asked, count}, with_judged(b, refilled_scan(refilled), Timings.with_hits(checked_timings(e), Nat.sub(t1, t0)))}

# With --verbose-timings, the round's generation (`ms`) is counted, the part-A scan refilled and the worlds built this
# round decided, all timed per option; the host half then finds the scan refilled and the slots decided.
def judged_round(+build: Builds.Build, timed: Bool, m: Merged, +b: Book, +ms: Nat, +ctx: Ctx) -> IO(Judging):
  match timed:
    case False{}:
      IO.pure(Judging, Judging{m, b})
    case True{}:
      match m:
        case Merged{slots, asked, +count}:
          judging(build, split(slots, config_of(ctx), Nil{}, Nil{}, Nil{}, Nil{}), asked, count, b, ms, ctx)

def judged_hosted(+build: Builds.Build, j: Judging, got: Taken, +t0: Nat, +t1: Nat, +t2: Nat, +ctx: Ctx) -> State:
  match j:
    case Judging{m, +b}:
      hosted(build, m, b, got, t0, t1, t2, ctx)

def native_of(+ctx: Ctx) -> Bool:
  match ctx:
    case Ctx{_, _, _, _, _, _, _, _, +native, _, _}:
      native

# A pass as its own computation: its answer goes to the search's channel.
def solved(+tag: U32, pass: GenLayout.Ready, +ctx: Ctx) -> IO(Result<&1, &1, Note, Unit>):
  do IO<Result<&1, &1, Note, Unit>>:
    answer : GenLayout.Answer <- GenLayout.answer(pass)
    Chan.send(Note, laid_of(ctx), Laid{tag, answer})

def launched(reqs: List<&1, Request>, +ctx: Ctx) -> IO(Unit):
  match reqs:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{Request{+tag, pass}, rest}:
      do IO<Unit>:
        IO.spawn(Result<&1, &1, Note, Unit>, solved(tag, pass, ctx))
        launched(rest, ctx)

# The finished passes in the channel up to the marker.
def drained(n: Nat, got: Maybe<&1, Note>, +ch: Chan(Note), acc: List<&1, Got>, +count: Nat) -> IO(Taken):
  match n:
    case 0n:
      IO.pure(Taken, Taken{acc, count})
    case 1n+k:
      match got:
        case Some{note}:
          match note:
            case Laid{+tag, answer}:
              do IO<Taken>:
                next : Maybe<&1, Note> <- Chan.recv(Note, ch)
                drained(k, next, ch, Got{tag, answer} <> acc, Nat.add(count, 1n))
            case Mark{}:
              IO.pure(Taken, Taken{acc, count})
        case None{}:
          IO.pure(Taken, Taken{acc, count})

def idle_ms() -> U32:
  2

# Every pass finished by now: a yield lets the finished computations send, then a marker sent after them ends the
# take (an idle round sleeps idle_ms() first).
def taken(+idle: Bool, +flying: U32, +ctx: Ctx) -> IO(Taken):
  +ch = laid_of(ctx)
  do IO<Taken>:
    IO.sleep(Bool.pick(U32, idle, idle_ms(), 0))
    sent : Result<&1, &1, Note, Unit> <- Chan.send(Note, ch, Mark{})
    first : Maybe<&1, Note> <- Chan.recv(Note, ch)
    drained(U32.to_nat((flying + 2 : U32)), first, ch, Nil{}, 0n)

def print_hits(+json: Bool, lines: List<&2, String>) -> IO(Unit):
  match lines:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+line, rest}:
      do IO<Unit>:
        Bool.pick(IO(Unit), json, IO.pure(Unit, Unit{}), IO.print(line))
        print_hits(json, rest)

def print_progress(+line: String) -> IO(Unit):
  Bool.pick(IO(Unit), String.is_empty(line), IO.pure(Unit, Unit{}), IO.print_err(line))

def scanned_at(+t: Tally, +code: U32, +total: Nat) -> Nat:
  match t:
    case Tally{_, _, _, +last, _, +scanned, _}:
      Bool.pick(Nat, U32.is_eq(code, 1), last, Bool.pick(Nat, U32.is_eq(code, 2), total, scanned))

def stats_line(+s: Stats) -> String:
  match s:
    case Stats{+rounds, +cpu, +take, +passes, _, _, _}:
      "search: " ++ Nat.show(rounds) ++ " rounds, cpu " ++ Nat.show(cpu) ++ " ms, take " ++ Nat.show(take) ++ " ms, "
        ++ Nat.show(passes) ++ " KK passes"

def report(host: Host, +code: U32, +ctx: Ctx) -> IO(Unit):
  match host ctx:
    case Host{Book{+sc, _, _, Tally{+found, +hits, _, +last, _, +scanned, +seeds}, +made, _, _, +stats}, _, _} Ctx{+start, +total, _, _, +json, +config, +started, _, _, _, +timings}:
      +decided = scanned_at(Tally{found, hits, Nil{}, last, code, scanned, seeds}, code, total)
      +position = SearchReport.position_json(start, decided, code)
      +extra = Bool.pick(String, ShardSearch.counted(config), "," ++ seeds_fields(seeds), "")
      do IO<Unit>:
        +now : Nat <- IO.now()
        IO.print_err("search: " ++ U32.show(made) ++ " candidates decided")
        IO.print_err(stats_line(stats))
        IO.print_err(Speed.line(Speed.ticked(stats_speed(stats), Speed.Point{Nat.sub(now, started), Nat.sub(total, scan_left(sc)), U32.to_nat(made), decided})))
        print_progress(Bool.pick(String, ShardSearch.counted(config), tally_seeds(Tally{found, hits, Nil{}, last, code, scanned, seeds}, decided), ""))
        Timings.print_if(timings, stats_timings(stats), Nat.sub(now, started))
        IO.print(Bool.pick(String, json,
          "{\"version\":1,\"platform\":\"" ++ SearchWorlds.platform_name(ShardSearch.windows(config)) ++ "\",\"hits\":[" ++ String.join(hits, ",") ++ "]," ++ position ++ ",\"stopped\":\"" ++ SearchReport.stop_name(code) ++ "\"" ++ extra ++ "}",
          "done {" ++ position ++ ",\"hits\":" ++ U32.show(found) ++ ",\"stopped\":\"" ++ SearchReport.stop_name(code) ++ "\"" ++ extra ++ "}"))
        SearchReport.exit_status(found)

# The rounds: print the last round's hits and progress, start the passes asked for (a yield lets them reach the KK
# engine), run the CPU phase, take the finished passes, then the host half.
def rounds(+build: Builds.Build, n: Nat, st: State, +ctx: Ctx) -> IO(Unit):
  match n:
    case 0n:
      match st:
        case State{host, _, _, _}:
          report(host, 3, ctx)
    case 1n+k:
      match st:
        case State{Host{+b, slots, queue}, +idle, +rush, Out{+lines, 0, +line}}:
          do IO<Unit>:
            print_hits(json_of(ctx), lines)
            print_progress(line)
            +shown : Nat <- IO.now()
            Timings.print_if(timings_of(ctx) && Bool.not(String.is_empty(line)), stats_timings(book_stats(b)), elapsed(ctx, shown))
            launched(queue, ctx)
            IO.sleep(0)
            +t0 : Nat <- IO.now()
            m : Merged = worked_slots(build, gather(slots, Nil{}, Nil{}, Nil{}, ctx_start(ctx), rush, ShardSearch.caves(config_of(ctx))), config_of(ctx), native_of(ctx), timings_of(ctx))
            +t1 : Nat <- IO.now()
            laid : Taken <- taken(idle, book_flying(b), ctx)
            +t2 : Nat <- IO.now()
            j : Judging <- judged_round(build, timings_of(ctx), m, b, Nat.sub(t2, t0), ctx)
            rounds(build, k, judged_hosted(build, j, laid, t0, t1, t2, ctx), ctx)
        case State{host, _, _, Out{+lines, +code, _}}:
          do IO<Unit>:
            print_hits(json_of(ctx), lines)
            report(host, code, ctx)

def round_limit() -> Nat:
  Nat.mul(1000000n, 1000000n)

# The slots (seeds in flight): sixteen per thread (eight at first, see allowed), so a round has enough CPU stages to
# split evenly across the threads (one ocean stage is ~100 ms) while the KK passes of the other slots run on the helper
# threads.
def slots_for(+threads: U32) -> U32:
  (threads * 16 : U32)

def started(+ctx: Ctx) -> State:
  match ctx:
    case Ctx{+start, +total, _, _, _, +config, +now, +slots, _, _, _}:
      +stats = {Stats{0n, 0n, 0n, 0n, now, Speed.started(), Timings.with_early_jobs(Timings.started(ShardSearch.laters(config)), early_jobs_of(config))} : Stats}
      +book = {Book{Scan{start, total, min_chunk(), Nil{}}, 0, Nil{}, Tally{0, Nil{}, Nil{}, 0n, 0, 0n, Seeds{0, 0}}, 0, 0, 0, stats} : Book}
      State{Host{book, free_slots(U32.to_nat(slots)), Nil{}}, False{}, 0n, Out{Nil{}, 0, "search: " ++ U32.show(slots) ++ " slots"}}

# world find on generated worlds for a config with parts B-E (docs/config.md section 8 output).
def run(+build: Builds.Build, +q: Args.Query, +config: ShardSearch.Search) -> IO(Unit):
  match q:
    case Args.Query{+start, +total, +limit, +time_ms, +json, _, _, _, +native, +timings, _, +mode}:
      do IO<Unit>:
        +threads : U32 <- IO.thread_count()
        +started_ms : Nat <- IO.now()
        +slots : U32 = slots_for(threads)
        +laid : Chan(Note) <- Chan.new(Note, (slots + 2 : U32))
        +ctx : Ctx = Ctx{start, total, limit, time_ms, json, SearchTrial.tried(ShardSearch.with_mode(config, mode)), started_ms, slots, native, laid, timings}
        rounds(build, round_limit(), started(ctx), ctx)
