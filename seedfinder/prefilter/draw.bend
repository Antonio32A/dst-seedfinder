import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./plan.bend as Plan
import ./relax.bend as Relax
import ./sample.bend as Sample
import ../filters/par.bend as Par
import ../filters/config.bend as Config
import ../filters/cave_config.bend as CaveConfig
import ../filters/mode.bend as Mode
import ../filters/shard_search.bend as ShardSearch
import ../search/trial.bend as SearchTrial
import ../cli/config_file.bend as ConfigFile
import ../cli/args.bend as Args
import ../data/builds.bend as Builds

# The worlds and level tables `world prefilter` looks at.

type Scan is Data:
  Scan{build: Builds.Build, caves: Bool, levels: ShardSearch.Levels, cut: Cut.Cut, from: U32, to: U32}

# A chunk of a scan, from seed `from` on.
type Chunk is Data:
  Chunk{from: U32}

type Found is Data:
  Found{seed: U32, atoms: Atoms.Atoms}

# The search to speed up: its config, its mode and both compiled, as `world find` compiles them.
type Subject is Data:
  Subject{loaded: ConfigFile.Loaded, mode: Mode.Mode, search: ShardSearch.Search}

def of_loaded(+loaded: ConfigFile.Loaded) -> ShardSearch.Search:
  match loaded:
    case ConfigFile.Forest{+config}:
      ShardSearch.of_forest(config)
    case ConfigFile.Caves{+config}:
      ShardSearch.of_caves(config)

def subject_of(+loaded: ConfigFile.Loaded, +mode: Mode.Mode) -> Subject:
  Subject{loaded, mode, SearchTrial.tried(ShardSearch.with_mode(of_loaded(loaded), mode))}

def search_of(+subject: Subject) -> ShardSearch.Search:
  match subject:
    case Subject{_, _, +search}:
      search

# A config whose world rules are loosened to a step of the ladder.
def loosened(+loaded: ConfigFile.Loaded, +step: U32) -> ConfigFile.Loaded:
  match loaded:
    case ConfigFile.Forest{Config.Config{+windows, +build, +level, +laters, +needs, +names}}:
      ConfigFile.Forest{Config.Config{windows, build, level, Relax.all_loosened(Relax.sixteenths(step), laters), needs, names}}
    case ConfigFile.Caves{CaveConfig.Config{+windows, +build, +level, +laters, +names}}:
      ConfigFile.Caves{CaveConfig.Config{windows, build, level, Relax.all_loosened(Relax.sixteenths(step), laters), names}}

# The search with its world rules loosened to a step of the ladder. It drops attempts by the looks of the config as
# written, which its own bounds could turn on or off.
def loose_search(+subject: Subject, +step: U32) -> ShardSearch.Search:
  match subject:
    case Subject{+loaded, +mode, +search}:
      SearchTrial.with_looks_of(ShardSearch.with_mode(of_loaded(loosened(loaded, step)), mode), search)

def scan_of(+search: ShardSearch.Search, +cut: Cut.Cut, +from: U32, +to: U32) -> Scan:
  Scan{ShardSearch.build(search), ShardSearch.caves(search), ShardSearch.level(search), cut, from, to}

def with_seed(atoms: Maybe<&2, Atoms.Atoms>, +cut: Cut.Cut, +seed: U32, +rest: List<&2, Found>) -> List<&2, Found>:
  match atoms:
    case None{}:
      rest
    case Some{+there}:
      Bool.pick(List<&2, Found>, Cut.holds(cut, there), Found{seed, there} <> rest, rest)

def in_cut(seeds: List<&2, U32>, +build: Builds.Build, +caves: Bool, +cut: Cut.Cut) -> List<&2, Found>:
  match seeds:
    case Nil{}:
      Nil{}
    case Con{+seed, rest}:
      with_seed(Atoms.of_seed(build, caves, seed), cut, seed, in_cut(rest, build, caves, cut))

def chunk_seeds() -> U32:
  256

# The candidates of one chunk of a scan that its cut holds.
def scan_chunk(scan: Scan, chunk: Chunk) -> List<&2, Found>:
  match scan chunk:
    case Scan{+build, +caves, +levels, +cut, _, +to} Chunk{+lo}:
      +n = Bool.pick(U32, ((to - lo : U32) < chunk_seeds() : U32), (to - lo : U32), chunk_seeds())
      in_cut(ShardSearch.candidates_leaf(build, levels, lo, U32.to_nat(n)), build, caves, cut)

def chunks(n: Nat, +from: U32) -> List<&2, Chunk>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Chunk{from} <> chunks(p, (from + chunk_seeds() : U32))

# The candidates in from..to-1 that the cut holds, in order.
def candidates(+scan: Scan) -> List<&2, Found>:
  match scan:
    case Scan{_, _, _, _, +from, +to}:
      +count = U32.to_nat(((to - from + chunk_seeds() - 1 : U32) / chunk_seeds() : U32))
      List.concat(&2, Found, Par.map(~Chunk, ~List<&2, Found>, ~Scan, ~scan_chunk, scan, chunks(count, from)))

def atoms_of(found: List<&2, Found>) -> List<&2, Atoms.Atoms>:
  match found:
    case Nil{}:
      Nil{}
    case Con{Found{_, +atoms}, rest}:
      atoms <> atoms_of(rest)

def seeds_of(found: List<&2, Found>) -> List<&2, U32>:
  match found:
    case Nil{}:
      Nil{}
    case Con{Found{+seed, _}, rest}:
      seed <> seeds_of(rest)

def drawn(samples: List<&2, Sample.Sample>, +build: Builds.Build, +caves: Bool) -> List<&2, Kept.Draw>:
  match samples:
    case Nil{}:
      Nil{}
    case Con{Sample.Sample{+seed, +grades}, rest}:
      Kept.Draw{seed, Maybe.default(&2, Atoms.Atoms, Atoms.of_seed(build, caves, seed), Atoms.none()), grades} <> drawn(rest, build, caves)

# The seeds of a scan's candidates, scanned when the action runs, not when it is made.
def scanned(+scan: Scan) -> IO(List<&2, U32>):
  do IO<List<&2, U32>>:
    _ : Nat <- IO.now()
    IO.pure(List<&2, U32>, seeds_of(candidates(scan)))

# Generates the worlds of from..to-1 that the config's level table rules and the cut hold, and grades them up to `top`.
def draws(+subject: Subject, +cut: Cut.Cut, +from: U32, +to: U32, +top: U32, +label: String) -> IO(List<&2, Kept.Draw>):
  +search = search_of(subject)
  do IO<List<&2, Kept.Draw>>:
    +seeds : List<&2, U32> <- scanned(scan_of(search, cut, from, to))
    +samples : List<&2, Sample.Sample> <- Sample.samples(Sample.Grading{loose_search(subject, top), ShardSearch.laters(search), top}, seeds, Args.no_time_limit(), label)
    IO.pure(List<&2, Kept.Draw>, drawn(samples, ShardSearch.build(search), ShardSearch.caves(search)))

# How long the search takes to decide the seeds, which the cut holds.
def clocked(+search: ShardSearch.Search, +cut: Cut.Cut, +seeds: List<&2, U32>, +label: String) -> IO(Plan.Time):
  do IO<Plan.Time>:
    +started : Nat <- IO.now()
    +samples : List<&2, Sample.Sample> <- Sample.samples(Sample.Grading{search, ShardSearch.laters(search), 0}, seeds, Args.no_time_limit(), label)
    +ended : Nat <- IO.now()
    IO.pure(Plan.Time, Plan.Time{cut, U32.from_nat(List.length(&2, Sample.Sample, samples)), U32.from_nat(Nat.sub(ended, started))})

# How long the search takes to decide the candidates of from..to-1 that the cut holds.
def timed(+subject: Subject, +cut: Cut.Cut, +from: U32, +to: U32) -> IO(Plan.Time):
  +search = search_of(subject)
  do IO<Plan.Time>:
    +seeds : List<&2, U32> <- scanned(scan_of(search, cut, from, to))
    clocked(search, cut, seeds, "timing ")

def tables_leaf(scan: Scan, chunk: Chunk) -> List<&2, U32>:
  match scan chunk:
    case Scan{+build, _, +levels, _, _, _} Chunk{+lo}:
      ShardSearch.candidates_leaf(build, levels, lo, U32.to_nat(chunk_seeds()))

# The chunks each thread scans to measure the time of a level table, on seeds far from the rounds'.
def measured_chunks(+threads: U32) -> List<&2, Chunk>:
  chunks(Nat.mul(64n, U32.to_nat(threads)), 4000000000)

def per_world(+time: Plan.Time, +tables: Nat, +tables_ms: Nat) -> U32:
  match time:
    case Plan.Time{_, +worlds, +ms}:
      Bool.pick(U32, U32.is_zero(worlds), 1, U32.from_nat(Nat.add(Nat.div(Nat.mul(U32.to_nat(ms), tables), Nat.mul(U32.to_nat(worlds), Nat.add(tables_ms, 1n))), 1n)))

# Measures how many level tables take as long as one world of the search, on all threads. Without a candidate to generate it
# answers 1.
def tables_per_world(+subject: Subject) -> IO(U32):
  +search = search_of(subject)
  do IO<U32>:
    +threads : U32 <- IO.thread_count()
    +started : Nat <- IO.now()
    +found : List<&2, U32> = List.concat(&2, U32, Par.map(~Chunk, ~List<&2, U32>, ~Scan, ~tables_leaf, scan_of(search, Cut.everything(), 0, 0), measured_chunks(threads)))
    +seeds : List<&2, U32> = List.take(&2, U32, found, Nat.add(8n, Nat.mul(16n, U32.to_nat(threads))))
    +ended : Nat <- IO.now()
    +time : Plan.Time <- clocked(search, Cut.everything(), seeds, "measuring ")
    IO.pure(U32, per_world(time, Nat.mul(U32.to_nat((64 * chunk_seeds() : U32)), U32.to_nat(threads)), Nat.sub(ended, started)))
