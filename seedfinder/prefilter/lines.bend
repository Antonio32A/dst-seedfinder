import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./plan.bend as Plan
import ./report.bend as Report

# The lines of `world prefilter`. A host that spreads the work over processes keeps the ones they print in one file and
# asks `world prefilter next` for the step after them:
#   cost TABLES                                  how many level tables cost as much as one world of the search
#   surveyed N                                   the seeds whose level tables the `atoms` lines after it cover
#   atoms TASKS LOW HIGH SPECIAL                 a candidate among them
#   round CHECKS TOP CUT.. FROM TO               a round of worlds, as `next` printed it
#   draw SEED TASKS LOW HIGH SPECIAL GRADE..     a world of the round above it
#   timed CUT.. WORLDS MS                        how long the search took to decide some candidates in a cut

def numbers(texts: List<&2, String>) -> List<&2, U32>:
  match texts:
    case Nil{}:
      Nil{}
    case Con{+text, rest}:
      Maybe.default(&2, U32, U32.read(text), 0) <> numbers(rest)

def at(+ns: List<&2, U32>, i: Nat) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, ns, i), 0)

def atoms_at(+ns: List<&2, U32>, +i: Nat) -> Atoms.Atoms:
  Atoms.Atoms{at(ns, i), at(ns, Nat.add(i, 1n)), at(ns, Nat.add(i, 2n)), at(ns, Nat.add(i, 3n))}

def words(numbers: List<&2, U32>) -> String:
  String.join(Report.shown(numbers), " ")

def survey_line(+from: U32, +to: U32) -> String:
  "survey " ++ U32.show(from) ++ " " ++ U32.show((to - 1 : U32))

def timed_line(+time: Plan.Time) -> String:
  match time:
    case Plan.Time{+cut, +worlds, +ms}:
      "timed " ++ words(List.append(&2, U32, Cut.words(cut), [worlds, ms]))

def round_line(+round: Plan.Round) -> String:
  match round:
    case Plan.Round{+checks, +top, +cut, +from, +to, _}:
      "round " ++ words(Bool.to_u32(checks) <> top <> List.append(&2, U32, Cut.words(cut), [from, (to - 1 : U32)]))

def atoms_line(+atoms: Atoms.Atoms) -> String:
  "atoms " ++ words(Atoms.words(atoms))

def draw_line(+draw: Kept.Draw) -> String:
  match draw:
    case Kept.Draw{+seed, +atoms, +grades}:
      "draw " ++ words(seed <> List.append(&2, U32, Atoms.words(atoms), grades))

def round_of(+ns: List<&2, U32>, +draws: List<&2, Kept.Draw>) -> Plan.Round:
  Plan.Round{U32.is_eq(at(ns, 0n), 1), at(ns, 1n), Cut.of_words(List.drop(&2, U32, ns, 2n)), at(ns, 10n), (at(ns, 11n) + 1 : U32), draws}

# Reads the lines from the last one up, so that a round meets its draws before its own line.
type Reading is Data:
  Reading{tables: U32, surveyed: U32, seeds: List<&2, Atoms.Atoms>, rounds: List<&2, Plan.Round>, draws: List<&2, Kept.Draw>, times: List<&2, Plan.Time>}

def read_line(+kind: String, +ns: List<&2, U32>, +reading: Reading) -> Reading:
  match reading:
    case Reading{+tables, +surveyed, +seeds, +rounds, +draws, +times}:
      Bool.pick(Reading, String.eq(kind, "draw"), Reading{tables, surveyed, seeds, rounds, Kept.Draw{at(ns, 0n), atoms_at(ns, 1n), List.drop(&2, U32, ns, 5n)} <> draws, times},
        Bool.pick(Reading, String.eq(kind, "atoms"), Reading{tables, surveyed, atoms_at(ns, 0n) <> seeds, rounds, draws, times},
          Bool.pick(Reading, String.eq(kind, "round"), Reading{tables, surveyed, seeds, round_of(ns, draws) <> rounds, Nil{}, times},
            Bool.pick(Reading, String.eq(kind, "surveyed"), Reading{tables, (surveyed + at(ns, 0n) : U32), seeds, rounds, draws, times},
              Bool.pick(Reading, String.eq(kind, "timed"), Reading{tables, surveyed, seeds, rounds, draws, Plan.Time{Cut.of_words(ns), at(ns, 8n), at(ns, 9n)} <> times},
                Bool.pick(Reading, String.eq(kind, "cost"), Reading{at(ns, 0n), surveyed, seeds, rounds, draws, times}, reading))))))

def read_words(words: List<&2, String>, +reading: Reading) -> Reading:
  match words:
    case Nil{}:
      reading
    case Con{+kind, +rest}:
      read_line(kind, numbers(rest), reading)

def read_lines(lines: List<&2, String>, +reading: Reading) -> Reading:
  match lines:
    case Nil{}:
      reading
    case Con{+line, rest}:
      read_lines(rest, read_words(String.split(line, ' '), reading))

def seen_of(+reading: Reading) -> Plan.Seen:
  match reading:
    case Reading{+tables, +surveyed, +seeds, +rounds, _, +times}:
      Plan.Seen{tables, surveyed, seeds, rounds, times}

# The lines of a text, last one first. A tail call per character: String.split would need a stack as deep as the text.
def lines_back(text: String, +line: String, +lines: List<&2, String>) -> List<&2, String>:
  match text:
    case SNil{}:
      String.reverse(line) <> lines
    case SCon{'\n', rest}:
      lines_back(rest, "", String.reverse(line) <> lines)
    case SCon{+char, rest}:
      lines_back(rest, SCon{char, line}, lines)

def seen_in(text: String) -> Plan.Seen:
  seen_of(read_lines(lines_back(text, "", Nil{}), Reading{0, 0, Nil{}, Nil{}, Nil{}, Nil{}}))

def atoms_lines(seeds: List<&2, Atoms.Atoms>) -> List<&2, String>:
  match seeds:
    case Nil{}:
      Nil{}
    case Con{+atoms, rest}:
      atoms_line(atoms) <> atoms_lines(rest)

def draw_lines(draws: List<&2, Kept.Draw>) -> List<&2, String>:
  match draws:
    case Nil{}:
      Nil{}
    case Con{+draw, rest}:
      draw_line(draw) <> draw_lines(rest)

def action_line(+goal: Plan.Goal, +seen: Plan.Seen, +names: List<&2, String>, +action: Plan.Action) -> String:
  match action:
    case Plan.Measure{}:
      "measure"
    case Plan.Survey{+from, +to}:
      survey_line(from, to)
    case Plan.Generate{+round}:
      round_line(round)
    case Plan.Clock{+cut, +from, +to}:
      "time " ++ words(List.append(&2, U32, Cut.words(cut), [from, (to - 1 : U32)]))
    case Plan.Report{+options}:
      "prefilter " ++ Report.json(goal, seen, options, names)
