import Base
import ../filters/cave_config.bend as CaveConfig
import ../filters/shard_search.bend as ShardSearch
import ../cli/args.bend as Args
import ../filters/mode.bend as Mode
import ../level/cave_summary.bend as CaveSummary
import ./common.bend as SearchCommon
import ./report.bend as SearchReport
import ./scan.bend as SearchScan
import ./generated.bend as SearchGenerated
import ./worlds.bend as SearchWorlds
import ./speed.bend as Speed
import ./timings.bend as Timings
import ../data/builds.bend as Builds

# `world find` and `world show` on the caves shard: the level table scan of scan.bend over CaveConfig criteria.

def world_line(+build: Builds.Build, +seed: U32) -> String:
  U32.show(seed) ++ " " ++ CaveSummary.summary_json(build, seed)

def world_print_seeds(+build: Builds.Build, n: Nat, +seed: U32) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        IO.print(world_line(build, seed))
        world_print_seeds(build, p, (seed + 1 : U32))

def world_scan(
  +build: Builds.Build, n: Nat, +seed: U32, +criteria: List<&2, CaveConfig.Criteria>, +cap: U32, +count: U32, hits: List<&2, U32>
) -> U32 & List<&2, U32>:
  match n:
    case 0n:
      (count, List.reverse(&2, U32, hits))
    case 1n+p:
      +hit = CaveConfig.matches(build, criteria, seed)
      world_scan(build, p, (seed + 1 : U32), criteria, cap, (count + Bool.to_u32(hit) : U32), SearchCommon.keep_hit(hit, seed, count, cap, hits))

def world_search(+build: Builds.Build, +depth: Nat, +lo: U32, +n: Nat, +criteria: List<&2, CaveConfig.Criteria>, +cap: U32) -> U32 & List<&2, U32>:
  match depth:
    case 0n:
      world_scan(build, n, lo, CaveConfig.local_criteria(criteria), cap, 0, Nil{})
    case 1n+d:
      +half = Nat.div(n, 2n)
      a b = world_search(build, d, lo, half, criteria, cap) world_search(build, d, (lo + U32.from_nat(half) : U32), Nat.sub(n, half), criteria, cap)
      SearchCommon.combine(a, b)

# A level-table hit's fields: without world rules, the first filter (named `name`) matches every candidate.
def hit_fields(+build: Builds.Build, +name: String, +seed: U32) -> String:
  SearchReport.entry_json(0, name) ++ ",\"level\":" ++ CaveSummary.summary_json(build, seed) ++ ",\"results\":[]"

def hits_of(+build: Builds.Build, +name: String, hits: List<&2, U32>) -> List<&2, SearchReport.Hit>:
  match hits:
    case Nil{}:
      Nil{}
    case Con{+seed, rest}:
      SearchReport.Hit{seed, hit_fields(build, name, seed)} <> hits_of(build, name, rest)

def report(+build: Builds.Build, +q: Args.Query, +scan: SearchScan.Scan, +name: String) -> IO(Unit):
  match q:
    case Args.Query{+start, +total, _, _, json, _, +platform, _, _, _, _, _}:
      match scan:
        case SearchScan.Scan{_, +left, _, +found, +hits, +code, _}:
          SearchReport.print_hits_report(json, U32.is_ne(platform, 2), hits_of(build, name, hits), start, SearchReport.scanned_of(code, hits, start, total, left), found, code)

# SearchScan.next_round over CaveConfig criteria.
def next_round(
  +build: Builds.Build, timings: Bool, +t: Timings.Timings, +from: U32, +len: Nat, +criteria: List<&2, CaveConfig.Criteria>, +room: U32
) -> IO(SearchScan.Round):
  match timings:
    case False{}:
      IO.pure(SearchScan.Round, SearchScan.round_of(world_search(build, SearchCommon.search_depth(), from, len, criteria, room), t))
    case True{}:
      do IO<SearchScan.Round>:
        +t0 : Nat <- IO.now()
        +r : SearchScan.Round = SearchScan.round_of(world_search(build, SearchCommon.search_depth(), from, len, criteria, room), t)
        +t1 : Nat <- IO.now()
        return SearchScan.prefiltered_by(r, len, Nat.sub(t1, t0))

def world_rounds(
  +build: Builds.Build, k: Nat, +round: SearchScan.Round, +scan: SearchScan.Scan, +q: Args.Query, +criteria: List<&2, CaveConfig.Criteria>,
  +started: Nat, +ticked: Nat, +points: List<&2, Speed.Point>, +name: String
) -> IO(Unit):
  match k:
    case 0n:
      report(build, q, scan, name)
    case 1n+p:
      match round scan:
        case SearchScan.Round{+count, +got, +t} SearchScan.Scan{_, _, _, _, _, +code, _}:
          match code:
            case 0:
              match q:
                case Args.Query{_, +total, +limit, +time_ms, _, _, _, _, _, +timings, _, _}:
                  do IO<Unit>:
                    +now : Nat <- IO.now()
                    +after : SearchScan.Scan = SearchScan.advance(scan, count, got, limit, time_ms, Nat.sub(now, started), Nat.sub(now, ticked))
                    +ticks : List<&2, Speed.Point> = Speed.ticked(points, SearchScan.point_of(after, total, Nat.sub(now, started)))
                    IO.print_err(SearchScan.progress_of(after, total, Nat.sub(now, started)))
                    IO.print_err(Speed.line(ticks))
                    Timings.print_if(timings, t, Nat.sub(now, started))
                    +next : SearchScan.Round <- next_round(build, timings, t, SearchScan.next_seed_of(after), SearchScan.round_len_of(after), criteria, SearchScan.room_of(after, limit))
                    world_rounds(build, p, next, after, q, criteria, started, now, ticks, name)
            case _:
              report(build, q, scan, name)

def level_rounds(+build: Builds.Build, +q: Args.Query, +config: CaveConfig.Config) -> IO(Unit):
  match q config:
    case Args.Query{+start, +total, +limit, +time_ms, +json, _, _, _, _, +timings, _, _} CaveConfig.Config{+windows, _, +level, +laters, +names}:
      do IO<Unit>:
        +started : Nat <- IO.now()
        world_rounds(build, SearchScan.round_fuel(), SearchScan.Round{0, Nil{}, Timings.started(laters)}, SearchScan.Scan{start, total, SearchScan.min_round(), 0, Nil{}, 0, 0n},
          Args.Query{start, total, limit, time_ms, json, None{}, Bool.pick(U32, windows, 1, 2), None{}, True{}, timings, None{}, Mode.Unset{}}, [level], started, started, Speed.started(), SearchReport.name_at(names, 0))

def with_platform(+config: CaveConfig.Config, +platform: U32) -> CaveConfig.Config:
  match config:
    case CaveConfig.Config{+windows, +build, +level, +laters, +names}:
      CaveConfig.Config{Bool.pick(Bool, U32.is_zero(platform), windows, U32.is_eq(platform, 1)), build, level, laters, names}

def with_worlds(+build: Builds.Build, worlds: Maybe<&2, String>, +q: Args.Query, +config: CaveConfig.Config) -> IO(Unit):
  match worlds config:
    case None{} CaveConfig.Config{_, _, _, +laters, _}:
      Bool.pick(IO(Unit), SearchScan.any_rules(laters), SearchGenerated.run(build, q, ShardSearch.of_caves(config)), level_rounds(build, q, config))
    case Some{+dir} CaveConfig.Config{_, _, _, +laters, _}:
      Bool.pick(IO(Unit), SearchScan.any_rules(laters), SearchWorlds.run(build, q, ShardSearch.of_caves(config), dir), level_rounds(build, q, config))

# world find on the caves shard: the level table scan, or (with parts B-E) the search over caves worlds generated in
# memory, or with --worlds DIR over pre-generated caves world dumps. --platform overrides the config's platform.
def run_query(+q: Args.Query, +config: CaveConfig.Config) -> IO(Unit):
  match q config:
    case Args.Query{_, _, _, _, _, _, +platform, +worlds, _, _, _, _} CaveConfig.Config{+windows, +build, +level, +laters, +names}:
      with_worlds(build, worlds, q, with_platform(CaveConfig.Config{windows, build, level, laters, names}, platform))
