import Base
import ../filters/shard_search.bend as ShardSearch
import ../filters/rules.bend as Rules
import ../filters/world.bend as FilterWorld
import ../filters/par.bend as Par
import ../search/generated.bend as SearchGenerated
import ../search/worlds.bend as SearchWorlds
import ../search/timings.bend as Timings
import ../data/builds.bend as Builds
import ./relax.bend as Relax

# Generates a list of seeds with the slots, passes and rounds of the world search (search/generated.bend) and grades
# every filter on each world (Relax.grade). The search's timed mode leaves the worlds it built to its caller.

# What the grading reads: the search with its filters at the loosest step, so its early check drops the worlds that
# hold at none, and the filters' world rules as written.
type Grading is Data:
  Grading{search: ShardSearch.Search, laters: List<&2, Rules.Later>, top: U32}

# A generated seed and the first step each filter holds at (past the loosest one: at none).
type Sample is Data:
  Sample{seed: U32, grades: List<&2, U32>}

type Sampling is Type:
  Sampling{slots: List<&1, SearchGenerated.Slot>, queue: List<&1, SearchGenerated.Request>, flying: U32, idle: Bool, rush: Nat, busy: U32, pending: List<&2, U32>, samples: List<&2, Sample>, count: U32}

def failed(+laters: List<&2, Rules.Later>, +top: U32) -> List<&2, U32>:
  match laters:
    case Nil{}:
      Nil{}
    case Con{_, +rest}:
      (top + 1 : U32) <> failed(rest, top)

def graded(+build: Builds.Build, +on: Grading, +world: Maybe<&2, FilterWorld.World>) -> List<&2, U32>:
  match on world:
    case Grading{+search, +laters, +top} Some{+w}:
      Relax.grades(build, SearchWorlds.prepared(search, w), top, laters)
    case Grading{_, +laters, +top} None{}:
      failed(laters, top)

def search_of(+on: Grading) -> ShardSearch.Search:
  match on:
    case Grading{+search, _, _}:
      search

type Built is Data:
  Built{seed: U32, world: Maybe<&2, FilterWorld.World>}

def sampled(on: Grading, b: Built) -> Sample:
  match on b:
    case Grading{+search, +laters, +top} Built{+seed, +world}:
      Sample{seed, graded(ShardSearch.build(search), Grading{search, laters, top}, world)}

def built(+seeds: List<&2, U32>, +opens: List<&2, Timings.Open>) -> List<&2, Built>:
  match seeds opens:
    case Con{+seed, +ss} Con{Timings.Open{+world, _}, +os}:
      Built{seed, world} <> built(ss, os)
    case _ _:
      Nil{}

def alive(on: Grading, ground: Maybe<&2, FilterWorld.World>) -> Bool:
  +search = search_of(on)
  SearchGenerated.early_alive_on(ShardSearch.build(search), SearchGenerated.early_jobs_of(search), ground)

# The seeds the early check decided: no filter holds on them at any step.
def dropped(done: List<&2, SearchWorlds.Judged>, +none: List<&2, U32>, +acc: List<&2, Sample>) -> List<&2, Sample>:
  match done:
    case Nil{}:
      acc
    case Con{SearchWorlds.Judged{+seed, _}, rest}:
      dropped(rest, none, Sample{seed, none} <> acc)

def freed(h: SearchGenerated.Harvested) -> List<&1, SearchGenerated.Slot>:
  match h:
    case SearchGenerated.Harvested{slots, _}:
      slots

def start_of(+pending: List<&2, U32>) -> U32:
  Maybe.default(&2, U32, List.head(&2, U32, pending), 0)

def filled(f: SearchGenerated.Filled, queue: List<&1, SearchGenerated.Request>, +asked: U32, +flying: U32, +samples: List<&2, Sample>, +ctx: SearchGenerated.Ctx) -> Sampling:
  match f:
    case SearchGenerated.Filled{slots, +pending, _, +busy, +ready, +positions}:
      Sampling{slots, queue, (flying + asked : U32), U32.is_zero(ready) && U32.is_zero(asked), SearchGenerated.rush_at(positions, SearchGenerated.rushed_seeds(ctx)), busy, pending, samples,
        U32.from_nat(List.length(&2, Sample, samples))}

def refilled(+build: Builds.Build, slots: List<&1, SearchGenerated.Slot>, queue: List<&1, SearchGenerated.Request>, +asked: U32, +flying: U32, +pending: List<&2, U32>, +samples: List<&2, Sample>, +ctx: SearchGenerated.Ctx) -> Sampling:
  +search = SearchGenerated.config_of(ctx)
  filled(SearchGenerated.fill(build, slots, pending, ShardSearch.windows(search), ShardSearch.caves(search), SearchGenerated.ctx_start(ctx), 0n, 0, 0, Nil{}, Nil{}),
    queue, asked, flying, samples, ctx)

def harvested(+build: Builds.Build, h: SearchGenerated.Harvested, queue: List<&1, SearchGenerated.Request>, +asked: U32, got: SearchGenerated.Taken, +flying: U32, +pending: List<&2, U32>, +samples: List<&2, Sample>, +none: List<&2, U32>, +ctx: SearchGenerated.Ctx) -> Sampling:
  match h got:
    case SearchGenerated.Harvested{slots, +early} SearchGenerated.Taken{laid, +count}:
      open = SearchGenerated.harvest(SearchGenerated.judged_slots(slots, Nil{}, Nil{}), Nil{}, Nil{})
      refilled(build, SearchGenerated.deliver(freed(open), SearchGenerated.pulled(laid, 0), 0, Nil{}), queue, asked, (flying - U32.from_nat(count) : U32), pending, dropped(early, none, samples), ctx)

def judged(+build: Builds.Build, sp: SearchGenerated.Split, queue: List<&1, SearchGenerated.Request>, +asked: U32, got: SearchGenerated.Taken, +flying: U32, +pending: List<&2, U32>, +samples: List<&2, Sample>, +on: Grading, +ctx: SearchGenerated.Ctx) -> Sampling:
  match sp:
    case SearchGenerated.Split{slots, +opens, +seeds, +grounds}:
      +fresh = Par.map(~Built, ~Sample, ~Grading, ~sampled, on, built(seeds, opens))
      +going = Par.map(~Maybe<&2, FilterWorld.World>, ~Bool, ~Grading, ~alive, on, grounds)
      harvested(build, SearchGenerated.harvest(SearchGenerated.ground_slots(slots, going, Nil{}), Nil{}, Nil{}), queue, asked, got, flying, pending,
        List.append(&2, Sample, fresh, samples), graded(build, on, None{}), ctx)

def round(+build: Builds.Build, m: SearchGenerated.Merged, got: SearchGenerated.Taken, +flying: U32, +pending: List<&2, U32>, +samples: List<&2, Sample>, +on: Grading, +ctx: SearchGenerated.Ctx) -> Sampling:
  match m:
    case SearchGenerated.Merged{slots, asked, +count}:
      judged(build, SearchGenerated.split(slots, search_of(on), Nil{}, Nil{}, Nil{}, Nil{}), asked, count, got, flying, pending, samples, on, ctx)

def rounds(+build: Builds.Build, n: Nat, st: Sampling, +on: Grading, +ctx: SearchGenerated.Ctx, +deadline: Nat, +label: String, +shown: Nat) -> IO(List<&2, Sample>):
  match n st:
    case 0n Sampling{_, _, _, _, _, _, _, +samples, _}:
      IO.pure(List<&2, Sample>, samples)
    case 1n+k Sampling{_, _, _, _, _, 0, _, +samples, _}:
      IO.pure(List<&2, Sample>, samples)
    case 1n+k Sampling{slots, queue, +flying, +idle, +rush, +busy, +pending, +samples, +count}:
      do IO<List<&2, Sample>>:
        SearchGenerated.launched(queue, ctx)
        IO.sleep(0)
        m : SearchGenerated.Merged = SearchGenerated.worked_slots(build, SearchGenerated.gather(slots, Nil{}, Nil{}, Nil{}, SearchGenerated.ctx_start(ctx), rush, ShardSearch.caves(search_of(on))), search_of(on), True{}, True{})
        got : SearchGenerated.Taken <- SearchGenerated.taken(idle, flying, ctx)
        +now : Nat <- IO.now()
        +due : Bool = Nat.is_ge(Nat.sub(now, shown), 1000n)
        SearchGenerated.print_progress(Bool.pick(String, due, label ++ U32.show(count) ++ "/" ++ U32.show((count + busy + U32.from_nat(List.length(&2, U32, pending)) : U32)), ""))
        rounds(build, k, round(build, m, got, flying, Bool.pick(List<&2, U32>, Nat.is_ge(now, deadline), Nil{}, pending), samples, on, ctx), on, ctx, deadline, label, Bool.pick(Nat, due, now, shown))

# The samples of the seeds (ascending), in no particular order; from `deadline` (ms) on no further seed is started.
# Progress goes to stderr as `label`DONE/TOTAL.
def samples(+on: Grading, +seeds: List<&2, U32>, +deadline: Nat, +label: String) -> IO(List<&2, Sample>):
  +build = ShardSearch.build(search_of(on))
  do IO<List<&2, Sample>>:
    +threads : U32 <- IO.thread_count()
    +slots : U32 = SearchGenerated.slots_for(threads)
    +laid : Chan(SearchGenerated.Note) <- Chan.new(SearchGenerated.Note, (slots + 2 : U32))
    +ctx : SearchGenerated.Ctx = SearchGenerated.Ctx{start_of(seeds), 0n, 0, 0n, False{}, search_of(on), 0n, slots, True{}, laid, False{}}
    rounds(build, SearchGenerated.round_limit(), refilled(build, SearchGenerated.free_slots(U32.to_nat(slots)), Nil{}, 0, 0, seeds, Nil{}, ctx), on, ctx, deadline, label, 0n)
