import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./plan.bend as Plan
import ./draw.bend as Draw
import ./lines.bend as Lines
import ../cli/args.bend as Args
import ../cli/config_file.bend as ConfigFile
import ../cli/files.bend as Files
import ../filters/config.bend as Config
import ../filters/mode.bend as Mode
import ../filters/shard_search.bend as ShardSearch
import ../data/builds.bend as Builds

# `world prefilter`: finds a level table prefilter for a config, in one process or step by step (lines.bend).

def print_lines(lines: List<&2, String>) -> IO(Unit):
  match lines:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+line, rest}:
      do IO<Unit>:
        IO.print(line)
        print_lines(rest)

def range_atoms(+search: ShardSearch.Search, +from: U32, +to: U32) -> List<&2, Atoms.Atoms>:
  Draw.atoms_of(Draw.candidates(Draw.scan_of(search, Cut.everything(), from, to)))

def survey(+subject: Draw.Subject, +ns: List<&2, U32>) -> IO(Unit):
  +from = Lines.at(ns, 0n)
  +to = (Lines.at(ns, 1n) + 1 : U32)
  do IO<Unit>:
    IO.print("surveyed " ++ U32.show((to - from : U32)))
    print_lines(Lines.atoms_lines(range_atoms(Draw.search_of(subject), from, to)))

# grade TOP CUT.. FROM TO
def grade(+subject: Draw.Subject, +ns: List<&2, U32>) -> IO(Unit):
  do IO<Unit>:
    +draws : List<&2, Kept.Draw> <- Draw.draws(subject, Cut.of_words(List.drop(&2, U32, ns, 1n)), Lines.at(ns, 9n), (Lines.at(ns, 10n) + 1 : U32), Lines.at(ns, 0n), "graded ")
    print_lines(Lines.draw_lines(draws))

# time CUT.. FROM TO
def time(+subject: Draw.Subject, +ns: List<&2, U32>) -> IO(Unit):
  do IO<Unit>:
    taken : Plan.Time <- Draw.timed(subject, Cut.of_words(ns), Lines.at(ns, 8n), (Lines.at(ns, 9n) + 1 : U32))
    IO.print(Lines.timed_line(taken))

def measure(+subject: Draw.Subject) -> IO(Unit):
  do IO<Unit>:
    tables : U32 <- Draw.tables_per_world(subject)
    IO.print("cost " ++ U32.show(tables))

def next(+subject: Draw.Subject, +goal: Plan.Goal, path: Maybe<&2, String>) -> IO(Unit):
  do IO<Unit>:
    text : Result<&1, &1, U32 & String, String> <- Files.read_text("samples: ", Maybe.default(&2, String, path, ""))
    +lines : String <- IO.pass(String, text)
    +seen : Plan.Seen = Lines.seen_in(lines)
    IO.print(Lines.action_line(goal, seen, ShardSearch.names(Draw.search_of(subject)), Plan.next(goal, seen)))

def surveyed(+seen: Plan.Seen, +to: U32, +atoms: List<&2, Atoms.Atoms>) -> Plan.Seen:
  match seen:
    case Plan.Seen{+tables, _, +seeds, +rounds, +times}:
      Plan.Seen{tables, to, List.append(&2, Atoms.Atoms, seeds, atoms), rounds, times}

def generated(+seen: Plan.Seen, +round: Plan.Round, +draws: List<&2, Kept.Draw>) -> Plan.Seen:
  match seen round:
    case Plan.Seen{+tables, +surveyed, +seeds, +rounds, +times} Plan.Round{+checks, +top, +cut, +from, +to, _}:
      Plan.Seen{tables, surveyed, seeds, List.append(&2, Plan.Round, rounds, [Plan.Round{checks, top, cut, from, to, draws}]), times}

def measured(+seen: Plan.Seen, +tables: U32) -> Plan.Seen:
  match seen:
    case Plan.Seen{_, +surveyed, +seeds, +rounds, +times}:
      Plan.Seen{tables, surveyed, seeds, rounds, times}

def clocked(+seen: Plan.Seen, +time: Plan.Time) -> Plan.Seen:
  match seen:
    case Plan.Seen{+tables, +surveyed, +seeds, +rounds, +times}:
      Plan.Seen{tables, surveyed, seeds, rounds, time <> times}

def round_label(+round: Plan.Round) -> String:
  match round:
    case Plan.Round{+checks, _, _, _, _, _}:
      Bool.pick(String, checks, "checking ", "learning ")

# Carries out the plan's steps until its report; `fuel` bounds them.
def carry_out(fuel: Nat, action: Plan.Action, +subject: Draw.Subject, +goal: Plan.Goal, +seen: Plan.Seen) -> IO(Unit):
  match fuel action:
    case 0n _:
      IO.pure(Unit, Unit{})
    case 1n+k Plan.Measure{}:
      do IO<Unit>:
        tables : U32 <- Draw.tables_per_world(subject)
        +known : Plan.Seen = measured(seen, tables)
        carry_out(k, Plan.next(goal, known), subject, goal, known)
    case 1n+k Plan.Survey{+from, +to}:
      +wider = surveyed(seen, to, range_atoms(Draw.search_of(subject), from, to))
      carry_out(k, Plan.next(goal, wider), subject, goal, wider)
    case 1n+k Plan.Generate{+round}:
      match round:
        case Plan.Round{_, +top, +cut, +from, +to, _}:
          do IO<Unit>:
            +draws : List<&2, Kept.Draw> <- Draw.draws(subject, cut, from, to, top, round_label(round))
            +after : Plan.Seen = generated(seen, round, draws)
            carry_out(k, Plan.next(goal, after), subject, goal, after)
    case 1n+k Plan.Clock{+cut, +from, +to}:
      do IO<Unit>:
        time : Plan.Time <- Draw.timed(subject, cut, from, to)
        +known : Plan.Seen = clocked(seen, time)
        carry_out(k, Plan.next(goal, known), subject, goal, known)
    case 1n+k Plan.Report{+options}:
      IO.print(Lines.action_line(goal, seen, ShardSearch.names(Draw.search_of(subject)), {Plan.Report{options} : Plan.Action}))

def ranged(+n: U32, +low: U32, +high: U32, +flag: String) -> Result<&1, &1, U32 & String, U32>:
  Bool.pick(Result<&1, &1, U32 & String, U32>, (low <= n : U32) && (n <= high : U32), Done{n},
    Fail{(2, "prefilter: " ++ flag ++ " must be in " ++ U32.show(low) ++ ".." ++ U32.show(high))})

def has_filters(+search: ShardSearch.Search) -> Result<&1, &1, U32 & String, Unit>:
  Bool.pick(Result<&1, &1, U32 & String, Unit>, List.is_empty(&2, String, ShardSearch.names(search)),
    Fail{(2, "prefilter: the config has no filters, so every candidate matches and nothing speeds the search up")}, Done{Unit{}})

def goal_of(+args: List<&2, String>, +search: ShardSearch.Search) -> Result<&1, &1, U32 & String, Plan.Goal>:
  do Result<&1, &1, U32 & String, Plan.Goal>:
    has_filters(search)
    asked_loss : U32 <- Args.number_arg(Args.flag_value(args, "--loss"), 50, "prefilter: ", "--loss")
    +loss : U32 <- ranged(asked_loss, 1, 99, "--loss")
    asked_worlds : U32 <- Args.number_arg(Args.flag_value(args, "--samples"), 4000, "prefilter: ", "--samples")
    +worlds : U32 <- ranged(asked_worlds, 500, 100000, "--samples")
    return Plan.Goal{ShardSearch.build(search), ShardSearch.caves(search), loss, worlds}

def all(+subject: Draw.Subject, +goal: Plan.Goal) -> IO(Unit):
  +seen = {Plan.Seen{0, 0, Nil{}, Nil{}, Nil{}} : Plan.Seen}
  carry_out(40n, Plan.next(goal, seen), subject, goal, seen)

def step(+name: String, +subject: Draw.Subject, +goal: Plan.Goal, +ns: List<&2, U32>, +args: List<&2, String>) -> IO(Unit):
  Bool.pick(IO(Unit), String.eq(name, "measure"), measure(subject), Bool.pick(IO(Unit), String.eq(name, "survey"), survey(subject, ns),
    Bool.pick(IO(Unit), String.eq(name, "grade"), grade(subject, ns),
      Bool.pick(IO(Unit), String.eq(name, "time"), time(subject, ns), Bool.pick(IO(Unit), String.eq(name, "next"), next(subject, goal, Args.flag_value(args, "--seen")),
        Bool.pick(IO(Unit), String.is_empty(name), all(subject, goal),
          IO.die(Unit, 2, "prefilter: " ++ name ++ " is not a step; they are measure, survey, grade, time and next")))))))

# world prefilter [measure | survey FROM TO | grade TOP CUT.. FROM TO | time CUT.. FROM TO | next --seen FILE] --config FILE [--loss PERCENT]
# [--samples WORLDS] [--mode MODE] (args start with "prefilter").
def run(+args: List<&2, String>) -> IO(Unit):
  do IO<Unit>:
    +given : List<&2, String> <- IO.pass(List<&2, String>, Args.positionals(List.drop(&2, String, args, 1n), False{}, "prefilter: "))
    +shard : U32 <- IO.pass(U32, Args.shard_flag(Args.flag_value(args, "--shard")))
    +build : Maybe<&2, Builds.Build> <- IO.pass(Maybe<&2, Builds.Build>, Args.build_flag(Args.flag_value(args, "--build")))
    +mode : Mode.Mode <- IO.pass(Mode.Mode, Args.mode_flag(Args.flag_value(args, "--mode")))
    loaded : Result<&1, &1, U32 & String, ConfigFile.Loaded> <- ConfigFile.load_config(Args.flag_value(args, "--config"), shard, build)
    +config : ConfigFile.Loaded <- IO.pass(ConfigFile.Loaded, loaded)
    +subject : Draw.Subject = Draw.subject_of(config, mode)
    +goal : Plan.Goal <- IO.pass(Plan.Goal, goal_of(args, Draw.search_of(subject)))
    step(Args.word(given, 0n), subject, goal, Lines.numbers(List.drop(&2, String, given, 1n)), args)
