import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./beam.bend as Beam
import ./plan.bend as Plan
import ./relax.bend as Relax
import ./numbers.bend as Numbers
import ../filters/parse.bend as Parse
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../data/builds.bend as Builds

# What `world prefilter` answers (docs/config.md, section 10).

def tenths(+x: F64Repr.F64) -> String:
  +n = F64Repr.to_u32(F64Arith.add(F64Arith.mul(x, F64Repr.from_u32(10)), F64Repr.half()))
  U32.show((n / 10 : U32)) ++ "." ++ U32.show((n % 10 : U32))

def lost_percent(+kept: F64Repr.F64) -> String:
  tenths(F64Arith.mul(F64Repr.from_u32(100), F64Arith.sub(F64Repr.one(), kept)))

# How many times looser than written the rules were at a step.
def looser(+step: U32) -> String:
  tenths(Relax.factor(Relax.sixteenths(step)))

# How many of all 2^32 seeds are candidates that the cut holds.
def seeds_left(+seen: Plan.Seen, +cut: Cut.Cut) -> String:
  match seen:
    case Plan.Seen{_, +surveyed, +seeds, _, _}:
      Nat.show(Nat.div(Nat.mul(U32.to_nat(Beam.count_in(seeds, cut, 0)), 4294967295n), U32.to_nat(surveyed)))

def bumped(counts: List<&2, U32>, grades: List<&2, U32>, +step: U32) -> List<&2, U32>:
  match counts grades:
    case Con{+count, rest} Con{+grade, others}:
      (count + Bool.to_u32((grade <= step : U32)) : U32) <> bumped(rest, others, step)
    case +left _:
      left

# How many worlds each filter holds on by `step`.
def near_counts(draws: List<&2, Kept.Draw>, +step: U32, +counts: List<&2, U32>) -> List<&2, U32>:
  match draws:
    case Nil{}:
      counts
    case Con{Kept.Draw{_, _, +grades}, rest}:
      near_counts(rest, step, bumped(counts, grades, step))

def zeros(names: List<&2, String>) -> List<&2, U32>:
  match names:
    case Nil{}:
      Nil{}
    case Con{_, rest}:
      0 <> zeros(rest)

def shown(numbers: List<&2, U32>) -> List<&2, String>:
  match numbers:
    case Nil{}:
      Nil{}
    case Con{+n, rest}:
      U32.show(n) <> shown(rest)

def list(+numbers: List<&2, U32>) -> String:
  "[" ++ String.join(shown(numbers), ", ") ++ "]"

def matches(draws: List<&2, Kept.Draw>) -> List<&2, U32>:
  match draws:
    case Nil{}:
      Nil{}
    case Con{Kept.Draw{+seed, _, +grades}, rest}:
      +others = matches(rest)
      Bool.pick(List<&2, U32>, U32.is_zero(Kept.least(grades, 1)), seed <> others, others)

def quoted(names: List<&2, String>) -> List<&2, String>:
  match names:
    case Nil{}:
      Nil{}
    case Con{+name, rest}:
      Parse.quoted(name) <> quoted(rest)

def option_json(+goal: Plan.Goal, +seen: Plan.Seen, +option: Plan.Option, +best: Cut.Cut, +names: List<&2, String>, +draws: List<&2, Kept.Draw>) -> String:
  match goal option:
    case Plan.Goal{+build, +caves, _, _} Plan.Option{+cut, +load, Kept.Kept{+step, +low, +likely, _}}:
      +cost = Plan.table_cost(seen)
      "{\"generation\": " ++ Cut.generation(build, caves, cut) ++ ", \"recommended\": " ++ Bool.pick(String, Cut.is_same(cut, best), "true", "false")
        ++ ", \"loss\": {\"likely\": " ++ lost_percent(likely) ++ ", \"at_most\": " ++ lost_percent(low)
        ++ "}, \"speedup\": {\"likely\": " ++ tenths(Plan.speedup(cost, load, likely)) ++ ", \"at_least\": " ++ tenths(Plan.speedup(cost, load, low))
        ++ "}, \"seeds\": " ++ seeds_left(seen, cut) ++ ", \"loosened\": " ++ looser(step) ++ ", \"near\": " ++ list(near_counts(draws, step, zeros(names))) ++ "}"

def options_json(options: List<&2, Plan.Option>, +goal: Plan.Goal, +seen: Plan.Seen, +best: Cut.Cut, +names: List<&2, String>, +draws: List<&2, Kept.Draw>) -> List<&2, String>:
  match options:
    case Nil{}:
      Nil{}
    case Con{+option, rest}:
      option_json(goal, seen, option, best, names, draws) <> options_json(rest, goal, seen, best, names, draws)

def status(+options: List<&2, Plan.Option>, +best: Cut.Cut, +nears: U32) -> String:
  Bool.pick(String, Bool.not(Cut.is_everything(best)), "found",
    Bool.pick(String, Bool.not(List.is_empty(&2, Plan.Option, options)), "over_loss", Bool.pick(String, (nears < 12 : U32), "no_evidence", "no_gain")))

# The answer as JSON.
def json(+goal: Plan.Goal, +seen: Plan.Seen, +options: List<&2, Plan.Option>, +names: List<&2, String>) -> String:
  match goal seen:
    case Plan.Goal{_, _, +loss, _} Plan.Seen{+tables, _, +seeds, +rounds, _}:
      +draws = Plan.draws(rounds)
      +best = Plan.cut_of(Plan.recommended(options, Plan.table_cost(seen), loss))
      +nears = U32.from_nat(List.length(&2, Kept.Near, Plan.nears(rounds, seeds)))
      "{\"status\": \"" ++ status(options, best, nears) ++ "\", \"accepted_loss\": " ++ U32.show(loss)
        ++ ", \"worlds\": " ++ U32.show(U32.from_nat(List.length(&2, Kept.Draw, draws))) ++ ", \"tables_per_world\": " ++ U32.show(tables) ++ ", \"matches\": " ++ list(matches(draws))
        ++ ", \"filters\": [" ++ String.join(quoted(names), ", ")
        ++ "], \"options\": [" ++ String.join(options_json(options, goal, seen, best, names, draws), ", ") ++ "]}"
