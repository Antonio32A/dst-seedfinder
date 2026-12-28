import Base
import ./config.bend as Config
import ./cave_config.bend as CaveConfig
import ./rules.bend as Rules
import ./evaluate.bend as Evaluate
import ./bounds.bend as Bounds
import ./mode.bend as Mode
import ../level/summary.bend as LevelSummary
import ../level/cave_summary.bend as CaveSummary
import ../data/gen_tags.bend as GenTagsData
import ../data/builds.bend as Builds
import ../data/draft_limits.bend as DraftLimits

# The part A criteria of either shard.
type Levels is Data:
  ForestLevels{criteria: List<&2, Config.Criteria>}
  CaveLevels{criteria: List<&2, CaveConfig.Criteria>}

# The early check of a caves search (search/generated.bend): per filter the jobs of its rules that a world checks right
# after ConvertGround (Evaluate.early_jobs), what they read, and the string ids of the prefabs they read.
type Early is Data:
  Early{jobs: List<&2, List<&2, Evaluate.Job>>, needs: Rules.Needs, sids: List<&2, U32>}

# How `world find --mode` decides seeds: whether its counts are reported, and the bounds that let a fast search drop an
# attempt early (filters/bounds.bend; none when some filter has no bound), at JTiles and, in a fastest search, by its story
# and its draft before the end of KK pass 1.
type Screen is Data:
  Screen{counted: Bool, filters: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, stories: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>, drafts: Maybe<&2, List<&2, List<&2, Bounds.Bound>>>}

def unscreened() -> Screen:
  Screen{False{}, None{}, None{}, None{}}

# A compiled search config of either shard as the world search sees it: the platform, the game build, the shard, the part A criteria
# of `generation` that pick the candidates, the parts B-E of every filter, what those read from a world, the early check
# of a caves search whose every filter has early jobs (a world that fails one job of every filter is a miss), and the
# search mode (with_mode).
type Search is Data:
  Search{windows: Bool, build: Builds.Build, caves: Bool, level: Levels, laters: List<&2, Rules.Later>, names: List<&2, String>, needs: Rules.Needs, early: Maybe<&2, Early>, screen: Screen}

def of_forest(+config: Config.Config) -> Search:
  match config:
    case Config.Config{+windows, +build, +level, +laters, _, +names}:
      Search{windows, build, False{}, ForestLevels{[level]}, laters, names, Rules.needs(build, laters), None{}, unscreened()}

def early_jobs(+build: Builds.Build, laters: List<&2, Rules.Later>) -> List<&2, List<&2, Evaluate.Job>>:
  match laters:
    case Nil{}:
      Nil{}
    case Con{+later, rest}:
      Evaluate.early_jobs(build, later) <> early_jobs(build, rest)

def each_nonempty(jobs: List<&2, List<&2, Evaluate.Job>>) -> Bool:
  match jobs:
    case Nil{}:
      True{}
    case Con{+js, rest}:
      Bool.not(List.is_empty(&2, Evaluate.Job, js)) && each_nonempty(rest)

def sids_of(+all: List<&2, U32>, ids: List<&2, U32>) -> List<&2, U32>:
  match ids:
    case Nil{}:
      Nil{}
    case Con{+id, rest}:
      Maybe.default(&2, U32, List.get(&2, U32, all, U32.to_nat(id)), 0) <> sids_of(all, rest)

def early_of(+build: Builds.Build, +needs: Rules.Needs, +jobs: List<&2, List<&2, Evaluate.Job>>) -> Early:
  match needs:
    case Rules.Needs{+ids, _, _, _, _, _, _}:
      Early{jobs, needs, sids_of(List.append(&2, U32, GenTagsData.vocab_prefab_sids(build), GenTagsData.cave_vocab_prefab_sids(build)), ids)}

# The early check of a caves config: none when some filter has no early job or the config reads the level plan (which
# a caves world lacks, so no world is usable).
def early_check(+build: Builds.Build, +laters: List<&2, Rules.Later>) -> Maybe<&2, Early>:
  +jobs = early_jobs(build, laters)
  +on = each_nonempty(jobs) && Bool.not(Rules.needs_plan(laters))
  Bool.pick(Maybe<&2, Early>, on, Some{early_of(build, Rules.needs(build, Evaluate.job_laters(List.concat(&2, Evaluate.Job, jobs))), jobs)}, None{})

def of_caves(+config: CaveConfig.Config) -> Search:
  match config:
    case CaveConfig.Config{+windows, +build, +level, +laters, +names}:
      Search{windows, build, True{}, CaveLevels{[level]}, laters, names, Rules.needs(build, laters), early_check(build, laters), unscreened()}

def windows(+search: Search) -> Bool:
  match search:
    case Search{+windows, _, _, _, _, _, _, _, _}:
      windows

def build(+search: Search) -> Builds.Build:
  match search:
    case Search{_, +build, _, _, _, _, _, _, _}:
      build

def caves(+search: Search) -> Bool:
  match search:
    case Search{_, _, +caves, _, _, _, _, _, _}:
      caves

def laters(+search: Search) -> List<&2, Rules.Later>:
  match search:
    case Search{_, _, _, _, +laters, _, _, _, _}:
      laters

def names(+search: Search) -> List<&2, String>:
  match search:
    case Search{_, _, _, _, _, +names, _, _, _}:
      names

def needs(+search: Search) -> Rules.Needs:
  match search:
    case Search{_, _, _, _, _, _, +needs, _, _}:
      needs

def early(+search: Search) -> Maybe<&2, Early>:
  match search:
    case Search{_, _, _, _, _, _, _, +early, _}:
      early

def level(+search: Search) -> Levels:
  match search:
    case Search{_, _, _, +level, _, _, _, _, _}:
      level

def screen(+search: Search) -> Screen:
  match search:
    case Search{_, _, _, _, _, _, _, _, +screen}:
      screen

def with_screen(+search: Search, +screen: Screen) -> Search:
  match search:
    case Search{+windows, +build, +caves, +level, +laters, +names, +needs, +early, _}:
      Search{windows, build, caves, level, laters, names, needs, early, screen}

def counted(+search: Search) -> Bool:
  match search:
    case Search{_, _, _, _, _, _, _, _, Screen{+counted, _, _, _}}:
      counted

def screen_of(+mode: Mode.Mode, +build: Builds.Build, +caves: Bool, +laters: List<&2, Rules.Later>) -> Screen:
  match mode:
    case Mode.Unset{}:
      unscreened()
    case Mode.Lossless{}:
      Screen{True{}, None{}, None{}, None{}}
    case Mode.Fast{}:
      Screen{True{}, Bounds.of_laters(build, caves, laters), None{}, None{}}
    case Mode.Fastest{}:
      +filters = Bounds.of_laters(build, caves, laters)
      +early = Bounds.early_of(filters, DraftLimits.farthest(build, Bool.to_u32(caves)))
      Screen{True{}, filters, early, early}

def with_mode(+search: Search, +mode: Mode.Mode) -> Search:
  match search:
    case Search{+windows, +build, +caves, +level, +laters, +names, +needs, +early, _}:
      Search{windows, build, caves, level, laters, names, needs, early, screen_of(mode, build, caves, laters)}

# The level table of `seed` as JSON, as `world show` prints it.
def summary_json(+build: Builds.Build, +caves: Bool, +seed: U32) -> String:
  Bool.pick(String, caves, CaveSummary.summary_json(build, seed), LevelSummary.summary_json(build, LevelSummary.summary(build, seed)))

def forest_leaf(+build: Builds.Build, n: Nat, +seed: U32, +criteria: List<&2, Config.Criteria>, +hits: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      List.reverse(&2, U32, hits)
    case 1n+p:
      forest_leaf(build, p, (seed + 1 : U32), criteria, Bool.pick(List<&2, U32>, Config.matches(build, criteria, seed), seed <> hits, hits))

def cave_leaf(+build: Builds.Build, n: Nat, +seed: U32, +criteria: List<&2, CaveConfig.Criteria>, +hits: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      List.reverse(&2, U32, hits)
    case 1n+p:
      cave_leaf(build, p, (seed + 1 : U32), criteria, Bool.pick(List<&2, U32>, CaveConfig.matches(build, criteria, seed), seed <> hits, hits))

# The seeds lo..lo+n-1 whose level table satisfies some of the criteria, in order, on one thread (a private copy of the criteria).
def candidates_leaf(+build: Builds.Build, levels: Levels, +lo: U32, n: Nat) -> List<&2, U32>:
  match levels:
    case ForestLevels{criteria}:
      forest_leaf(build, n, lo, Config.local_criteria(criteria), Nil{})
    case CaveLevels{criteria}:
      cave_leaf(build, n, lo, CaveConfig.local_criteria(criteria), Nil{})
