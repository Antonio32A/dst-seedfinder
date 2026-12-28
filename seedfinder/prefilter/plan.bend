import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./beam.bend as Beam
import ./relax.bend as Relax
import ./numbers.bend as Numbers
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp
import ../data/builds.bend as Builds

# What `world prefilter` does next, from everything it has seen so far. It first learns on about half of its worlds:
# which cuts hold more near matches than chance. Then it checks the best ones on worlds it has not used yet, and only
# those decide what it promises.

type Round is Data:
  Round{checks: Bool, top: U32, cut: Cut.Cut, from: U32, to: U32, draws: List<&2, Kept.Draw>}

# What was asked for: the accepted loss in percent and about how many worlds to generate.
type Goal is Data:
  Goal{build: Builds.Build, caves: Bool, loss: U32, worlds: U32}

# How long the search took to decide `worlds` candidates that a cut holds.
type Time is Data:
  Time{cut: Cut.Cut, worlds: U32, ms: U32}

# How many level tables cost as much as one world of the search (0: not measured yet), the candidates' atoms among the
# first `surveyed` seeds, the rounds in order, and the times.
type Seen is Data:
  Seen{tables: U32, surveyed: U32, seeds: List<&2, Atoms.Atoms>, rounds: List<&2, Round>, times: List<&2, Time>}

# A checked cut: the time its candidates take, as a share of the time all candidates take, and what it keeps of the matches.
type Option is Data:
  Option{cut: Cut.Cut, load: F64Repr.F64, kept: Kept.Kept}

type Action is Data:
  Measure{}
  Survey{from: U32, to: U32}
  Generate{round: Round}
  Clock{cut: Cut.Cut, from: U32, to: U32}
  Report{options: List<&2, Option>}

def survey_seeds() -> U32:
  32768

def survey_most() -> U32:
  262144

def enough_seeds() -> U32:
  8192

# The time the search spends on level tables for each candidate, over that of a world.
def table_cost(+seen: Seen) -> F64Repr.F64:
  match seen:
    case Seen{+tables, +surveyed, +seeds, _, _}:
      F64Arith.div(F64Repr.from_u32(surveyed), F64Arith.mul(F64Repr.from_u32((tables .|. 1 : U32)), F64Repr.from_u32((U32.from_nat(List.length(&2, Atoms.Atoms, seeds)) .|. 1 : U32))))

# How many times as many matches the search finds per second with a cut that keeps `kept` of them.
def speedup(+cost: F64Repr.F64, +load: F64Repr.F64, +kept: F64Repr.F64) -> F64Repr.F64:
  F64Arith.div(F64Arith.mul(kept, F64Arith.add(F64Repr.one(), cost)), F64Arith.add(load, cost))

def worth_it() -> F64Repr.F64:
  Numbers.ratio(11, 10)

def share_in(+seeds: List<&2, Atoms.Atoms>, +cut: Cut.Cut) -> F64Repr.F64:
  Numbers.ratio(Beam.count_in(seeds, cut, 0), U32.from_nat(List.length(&2, Atoms.Atoms, seeds)))

def phase(rounds: List<&2, Round>, +checks: Bool) -> List<&2, Round>:
  match rounds:
    case Nil{}:
      Nil{}
    case Con{+round, rest}:
      match round:
        case Round{+checking, _, _, _, _, _}:
          +others = phase(rest, checks)
          Bool.pick(List<&2, Round>, Bool.xor(checking, checks), others, round <> others)

def aims(rounds: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Kept.Aim>:
  match rounds:
    case Nil{}:
      Nil{}
    case Con{Round{_, _, +cut, _, _, +draws}, rest}:
      Kept.Aim{cut, share_in(seeds, cut), U32.from_nat(List.length(&2, Kept.Draw, draws))} <> aims(rest, seeds)

def draws(rounds: List<&2, Round>) -> List<&2, Kept.Draw>:
  match rounds:
    case Nil{}:
      Nil{}
    case Con{Round{_, _, _, _, _, +drawn}, rest}:
      List.append(&2, Kept.Draw, drawn, draws(rest))

# The loosest step that every round graded.
def top_of(rounds: List<&2, Round>, +top: U32) -> U32:
  match rounds:
    case Nil{}:
      top
    case Con{Round{_, +graded, _, _, _, _}, rest}:
      top_of(rest, Bool.pick(U32, (graded < top : U32), graded, top))

def nears(+rounds: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Kept.Near>:
  Kept.near(draws(rounds), aims(rounds, seeds), top_of(rounds, Relax.loosest()), Nil{})

def nears_by(nears: List<&2, Kept.Near>, +step: U32) -> List<&2, Kept.Near>:
  match nears:
    case Nil{}:
      Nil{}
    case Con{+near, rest}:
      match near:
        case Kept.Near{_, +first, _, _}:
          +others = nears_by(rest, step)
          Bool.pick(List<&2, Kept.Near>, (first <= step : U32), near <> others, others)

# The first step from `step` on with `wanted` near matches, at most `top`.
def step_with(n: Nat, +nears: List<&2, Kept.Near>, +wanted: U32, +step: U32, +top: U32) -> U32:
  match n:
    case 0n:
      top
    case 1n+p:
      +count = U32.from_nat(List.length(&2, Kept.Near, nears_by(nears, step)))
      Bool.pick(U32, (wanted <= count : U32) || (top <= step : U32), step, step_with(p, nears, wanted, (step + 1 : U32), top))

# The cuts found at `n` steps from `step` on, `stride` apart, up to `top` (`open`: step is not past it).
def cuts_from(n: Nat, open: Bool, +nears: List<&2, Kept.Near>, +moves: List<&2, Cut.Cut>, +seeds: List<&2, Atoms.Atoms>, +step: U32, +stride: U32, +top: U32) -> List<&2, Cut.Cut>:
  match n open:
    case 1n+p True{}:
      +next = (step + stride : U32)
      List.append(&2, Cut.Cut, Beam.cuts(nears_by(nears, step), moves, seeds), cuts_from(p, (next <= top : U32), nears, moves, seeds, next, stride, top))
    case _ _:
      Nil{}

# The cuts found at four steps, from the strictest with enough near matches to the loosest: strict ones are close to
# real matches, loose ones have more of them to show a rule.
def found_cuts(+nears: List<&2, Kept.Near>, +moves: List<&2, Cut.Cut>, +seeds: List<&2, Atoms.Atoms>, +top: U32) -> List<&2, Cut.Cut>:
  +step = step_with(17n, nears, 12, 0, top)
  +third = ((top - step) / 3 : U32)
  cuts_from(4n, True{}, nears, moves, seeds, step, (third + Bool.to_u32(U32.is_zero(third)) : U32), top)

def options(cuts: List<&2, Cut.Cut>, +nears: List<&2, Kept.Near>, +aims: List<&2, Kept.Aim>, +top: U32, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Option>:
  match cuts:
    case Nil{}:
      Nil{}
    case Con{+cut, rest}:
      Option{cut, share_in(seeds, cut), Kept.kept(nears, aims, cut, top)} <> options(rest, nears, aims, top, seeds)

# Every cut that the learning rounds point at, with what they say it keeps.
def learned(+goal: Goal, +rounds: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Option>:
  match goal:
    case Goal{+build, +caves, _, _}:
      +found = nears(rounds, seeds)
      +top = top_of(rounds, Relax.loosest())
      +moves = Beam.splitting(Cut.moves(build, caves), seeds, U32.from_nat(List.length(&2, Atoms.Atoms, seeds)))
      options(Cut.distinct(found_cuts(found, moves, seeds, top), Nil{}), found, aims(rounds, seeds), top, seeds)

def promised(+cost: F64Repr.F64, +option: Option) -> F64Repr.F64:
  match option:
    case Option{_, +load, +kept}:
      speedup(cost, load, Kept.low(kept))

def loses_at_most(+kept: F64Repr.F64, +loss: U32) -> Bool:
  F64Cmp.le(Numbers.ratio((100 - loss : U32), 100), kept)

def better(+cost: F64Repr.F64, best: Maybe<&2, Option>, +option: Option) -> Maybe<&2, Option>:
  match best:
    case None{}:
      Bool.pick(Maybe<&2, Option>, F64Cmp.le(worth_it(), promised(cost, option)), Some{option}, None{})
    case Some{+other}:
      Some{Bool.pick(Option, F64Cmp.lt(promised(cost, other), promised(cost, option)), option, other)}

# The option that promises the highest speedup among those that likely lose at most `loss` percent.
def likely_best(options: List<&2, Option>, +cost: F64Repr.F64, +loss: U32, +best: Maybe<&2, Option>) -> Maybe<&2, Option>:
  match options:
    case Nil{}:
      best
    case Con{+option, rest}:
      match option:
        case Option{_, _, +kept}:
          likely_best(rest, cost, loss, Bool.pick(Maybe<&2, Option>, loses_at_most(Kept.likely(kept), loss), better(cost, best, option), best))

def within(options: List<&2, Option>, +loss: U32) -> List<&2, Option>:
  match options:
    case Nil{}:
      Nil{}
    case Con{+option, rest}:
      match option:
        case Option{_, _, +kept}:
          +others = within(rest, loss)
          Bool.pick(List<&2, Option>, loses_at_most(Kept.low(kept), loss), option <> others, others)

def fastest(options: List<&2, Option>, +cost: F64Repr.F64, +most: F64Repr.F64) -> F64Repr.F64:
  match options:
    case Nil{}:
      most
    case Con{+option, rest}:
      fastest(rest, cost, Numbers.larger(promised(cost, option), most))

# The option that promises to keep most among those that promise a speedup of at least `speed`.
def keeping_most(options: List<&2, Option>, +cost: F64Repr.F64, +speed: F64Repr.F64, +best: Maybe<&2, Option>, +most: F64Repr.F64) -> Maybe<&2, Option>:
  match options:
    case Nil{}:
      best
    case Con{+option, rest}:
      match option:
        case Option{_, _, +kept}:
          +better = F64Cmp.le(speed, promised(cost, option)) && F64Cmp.lt(most, Kept.low(kept))
          keeping_most(rest, cost, speed, Bool.pick(Maybe<&2, Option>, better, Some{option}, best), F64Repr.pick(better, Kept.low(kept), most))

# Among the options that promise to lose at most `loss` percent and are at most a fifth slower than the fastest of them, the one
# that loses least: a slightly faster search isn't worth many more lost matches.
def recommended(+options: List<&2, Option>, +cost: F64Repr.F64, +loss: U32) -> Maybe<&2, Option>:
  +allowed = within(options, loss)
  keeping_most(allowed, cost, Numbers.larger(worth_it(), F64Arith.mul(fastest(allowed, cost, F64Repr.zero()), Numbers.ratio(4, 5))), None{}, F64Repr.zero())

def cut_of(option: Maybe<&2, Option>) -> Cut.Cut:
  match option:
    case Some{Option{+cut, _, _}}:
      cut
    case None{}:
      Cut.everything()

# The option with the best speedup when a lost match weighs three times as much, so that a cut that loses little is
# checked too.
def careful(options: List<&2, Option>, +cost: F64Repr.F64, +best: Cut.Cut, +most: F64Repr.F64) -> Cut.Cut:
  match options:
    case Nil{}:
      best
    case Con{+option, rest}:
      match option:
        case Option{+cut, _, +kept}:
          +worth = F64Arith.mul(promised(cost, option), F64Arith.mul(Kept.low(kept), Kept.low(kept)))
          +more = F64Cmp.lt(most, worth)
          careful(rest, cost, Bool.pick(Cut.Cut, more, cut, best), F64Repr.pick(more, worth, most))

def best_cuts(+options: List<&2, Option>, +cost: F64Repr.F64, losses: List<&2, U32>) -> List<&2, Cut.Cut>:
  match losses:
    case Nil{}:
      Nil{}
    case Con{+loss, rest}:
      cut_of(likely_best(options, cost, loss, None{})) <> best_cuts(options, cost, rest)

def among(options: List<&2, Option>, +cuts: List<&2, Cut.Cut>) -> List<&2, Option>:
  match options:
    case Nil{}:
      Nil{}
    case Con{+option, rest}:
      +others = among(rest, cuts)
      Bool.pick(List<&2, Option>, Cut.is_known(cuts, cut_of(Some{option})), option <> others, others)

# The cuts to check: the best for the accepted loss and for a few others, so the answer shows what more loss buys, and the
# best single move, which can't owe its place to moves that were only lucky.
def targets(+goal: Goal, +cost: F64Repr.F64, +rounds: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Cut.Cut>:
  match goal:
    case Goal{+build, +caves, +loss, _}:
      +found = learned(goal, rounds, seeds)
      +single = careful(among(found, Cut.moves(build, caves)), cost, Cut.everything(), F64Repr.half())
      Cut.distinct(single <> careful(found, cost, Cut.everything(), F64Repr.half()) <> best_cuts(found, cost, [loss, 20, 50, 80]), Nil{})

def next_seed(rounds: List<&2, Round>, +last: U32) -> U32:
  match rounds:
    case Nil{}:
      last
    case Con{Round{_, _, _, _, +to, _}, rest}:
      next_seed(rest, Bool.pick(U32, (last < to : U32), to, last))

# About how many seeds hold `wanted` candidates in the cut.
def seeds_with(+seen: Seen, +cut: Cut.Cut, +wanted: Nat) -> U32:
  match seen:
    case Seen{_, +surveyed, +seeds, _, _}:
      (U32.from_nat(Nat.div(Nat.mul(wanted, U32.to_nat(surveyed)), U32.to_nat((Beam.count_in(seeds, cut, 0) .|. 1 : U32)))) + 1 : U32)

# A round of about `percent` percent of the goal's worlds: as many seeds as hold that many candidates in the cut.
def round(+goal: Goal, +seen: Seen, +checks: Bool, +top: U32, +cut: Cut.Cut, +percent: U32) -> Action:
  match goal seen:
    case Goal{_, _, _, +worlds} Seen{_, _, _, +rounds, _}:
      +from = next_seed(rounds, 0)
      Generate{Round{checks, top, cut, from, (from + seeds_with(seen, cut, Nat.div(Nat.mul(U32.to_nat(worlds), U32.to_nat(percent)), 100n)) : U32), Nil{}}}

# The step where every eighth world is a near match.
def usual_step(+rounds: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> U32:
  +all = U32.from_nat(List.length(&2, Kept.Draw, draws(rounds)))
  step_with(17n, nears(rounds, seeds), ((all >> 3n) + 1 : U32), 0, Relax.loosest())

def round_count(rounds: List<&2, Round>) -> U32:
  U32.from_nat(List.length(&2, Round, rounds))

def aimed_at(+cuts: List<&2, Cut.Cut>, +i: U32) -> Cut.Cut:
  Maybe.default(&2, Cut.Cut, List.get(&2, Cut.Cut, cuts, U32.to_nat(i)), Cut.everything())

def worthwhile(options: List<&2, Option>, +cost: F64Repr.F64) -> List<&2, Option>:
  match options:
    case Nil{}:
      Nil{}
    case Con{+option, rest}:
      +others = worthwhile(rest, cost)
      Bool.pick(List<&2, Option>, F64Cmp.le(worth_it(), promised(cost, option)), option <> others, others)

def mean_ms(+worlds: U32, +ms: U32, +untimed: F64Repr.F64) -> F64Repr.F64:
  F64Repr.pick(U32.is_zero(worlds) || U32.is_zero(ms), untimed, Numbers.ratio(ms, worlds))

# The ms a candidate in the cut took on average, `untimed` when none was timed; `worlds` and `ms` are summed so far.
def world_ms(times: List<&2, Time>, +cut: Cut.Cut, +untimed: F64Repr.F64, +worlds: U32, +ms: U32) -> F64Repr.F64:
  match times:
    case Nil{}:
      mean_ms(worlds, ms, untimed)
    case Con{Time{+other, +some, +more}, rest}:
      +mine = Cut.is_same(cut, other)
      world_ms(rest, cut, untimed, Bool.pick(U32, mine, (worlds + some : U32), worlds), Bool.pick(U32, mine, (ms + more : U32), ms))

# A cut that keeps more matches also keeps more of the seeds that a search can't drop early, so its worlds can take longer
# than others.
def with_times(options: List<&2, Option>, +times: List<&2, Time>, +usual: F64Repr.F64) -> List<&2, Option>:
  match options:
    case Nil{}:
      Nil{}
    case Con{Option{+cut, +load, +kept}, rest}:
      Option{cut, F64Arith.mul(load, F64Arith.div(world_ms(times, cut, usual, 0, 0), usual)), kept} <> with_times(rest, times, usual)

def is_timed(times: List<&2, Time>, +cut: Cut.Cut) -> Bool:
  match times:
    case Nil{}:
      False{}
    case Con{Time{+other, _, _}, rest}:
      Cut.is_same(cut, other) || is_timed(rest, cut)

# Where the seeds start whose worlds are only timed.
def clocked_seeds() -> U32:
  3000000000

# Reports the options once the time of every option's worlds, and of all candidates', is known.
def clock(cuts: List<&2, Cut.Cut>, +goal: Goal, +seen: Seen, +found: List<&2, Option>) -> Action:
  match cuts goal seen:
    case Con{+cut, +rest} Goal{_, _, _, +worlds} Seen{_, _, _, _, +times}:
      Bool.pick(Action, is_timed(times, cut), clock(rest, goal, seen, found),
        Clock{cut, clocked_seeds(), (clocked_seeds() + seeds_with(seen, cut, Nat.div(U32.to_nat(worlds), 20n)) : U32)})
    case Nil{} _ Seen{_, _, _, _, +times}:
      Report{worthwhile(with_times(found, times, world_ms(times, Cut.everything(), F64Repr.one(), 0, 0)), table_cost(seen))}

def cuts_of(options: List<&2, Option>) -> List<&2, Cut.Cut>:
  match options:
    case Nil{}:
      Nil{}
    case Con{Option{+cut, _, _}, rest}:
      cut <> cuts_of(rest)

def report(+goal: Goal, +seen: Seen, +cuts: List<&2, Cut.Cut>) -> Action:
  match seen:
    case Seen{_, _, +seeds, +rounds, _}:
      +checks = phase(rounds, True{})
      +top = top_of(checks, Relax.loosest())
      +found = worthwhile(options(cuts, nears(checks, seeds), aims(checks, seeds), top, seeds), table_cost(seen))
      Bool.pick(Action, List.is_empty(&2, Option, found), Report{Nil{}}, clock(Cut.everything() <> cuts_of(found), goal, seen, found))

# The checks: seeds of every kind first, then some inside each cut, which says how often its seeds match.
def check(ready: Bool, +goal: Goal, +seen: Seen, +cuts: List<&2, Cut.Cut>, +done: U32, +top: U32) -> Action:
  match ready done:
    case True{} _:
      report(goal, seen, cuts)
    case False{} 0:
      round(goal, seen, True{}, top, Cut.everything(), 32)
    case False{} _:
      round(goal, seen, True{}, top, aimed_at(cuts, (done - 1 : U32)), (18 / U32.from_nat(List.length(&2, Cut.Cut, cuts)) : U32))

def checking(+goal: Goal, +seen: Seen) -> Action:
  match seen:
    case Seen{_, _, +seeds, +rounds, _}:
      +learning = phase(rounds, False{})
      +cuts = targets(goal, table_cost(seen), learning, seeds)
      +done = round_count(phase(rounds, True{}))
      +count = U32.from_nat(List.length(&2, Cut.Cut, cuts))
      check(U32.is_zero(count) || (count < done : U32), goal, seen, cuts, done, top_of(learning, Relax.loosest()))

# Another look inside the best cut, if there is one.
def refine(+goal: Goal, +seen: Seen, +cut: Cut.Cut, +top: U32) -> Action:
  Bool.pick(Action, Cut.is_everything(cut), checking(goal, seen), round(goal, seen, False{}, top, cut, 7))

def rare(cuts: List<&2, Cut.Cut>, +seeds: List<&2, Atoms.Atoms>, +all: U32) -> List<&2, Cut.Cut>:
  match cuts:
    case Nil{}:
      Nil{}
    case Con{+cut, rest}:
      +others = rare(rest, seeds, all)
      Bool.pick(List<&2, Cut.Cut>, ((Beam.count_in(seeds, cut, 0) * 20 : U32) < all : U32), cut <> others, others)

# The groups of seeds without any giver of some key that make up less than a twentieth of all: other rounds hardly meet
# them, and their worlds differ most.
def rare_groups(+goal: Goal, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Cut.Cut>:
  match goal:
    case Goal{+build, +caves, _, _}:
      +all = U32.from_nat(List.length(&2, Atoms.Atoms, seeds))
      rare(Cut.distinct(Beam.splitting(Cut.keyless(128n, build, caves, 1), seeds, all), Nil{}), seeds, all)

# A round inside each rare group, then one inside the best cut so far.
def look(rest: List<&2, Cut.Cut>, +groups: U32, +goal: Goal, +seen: Seen, +learning: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>, +top: U32) -> Action:
  match rest:
    case Con{+group, _}:
      round(goal, seen, False{}, top, group, (12 / groups : U32))
    case Nil{}:
      refine(goal, seen, cut_of(likely_best(learned(goal, learning, seeds), table_cost(seen), 100, None{})), top)

def learn_more(done: Bool, +goal: Goal, +seen: Seen, +groups: List<&2, Cut.Cut>, +count: U32, +learning: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> Action:
  match done:
    case True{}:
      checking(goal, seen)
    case False{}:
      look(groups, count, goal, seen, learning, seeds, top_of(learning, Relax.loosest()))

def learn(+rounds: U32, +goal: Goal, +seen: Seen, +learning: List<&2, Round>, +seeds: List<&2, Atoms.Atoms>) -> Action:
  match rounds:
    case 0:
      round(goal, seen, False{}, Relax.loosest(), Cut.everything(), 8)
    case 1:
      round(goal, seen, False{}, usual_step(learning, seeds), Cut.everything(), 25)
    case _:
      +groups = rare_groups(goal, seeds)
      +count = U32.from_nat(List.length(&2, Cut.Cut, groups))
      learn_more((count + 2 < rounds : U32), goal, seen, List.drop(&2, Cut.Cut, groups, U32.to_nat((rounds - 2 : U32))), count, learning, seeds)

def generate(+goal: Goal, +seen: Seen) -> Action:
  match seen:
    case Seen{_, _, +seeds, +rounds, _}:
      +learning = phase(rounds, False{})
      learn(round_count(learning), goal, seen, learning, seeds)

def survey(short: Bool, empty: Bool, +goal: Goal, +seen: Seen) -> Action:
  match short empty seen:
    case True{} _ Seen{_, 0, _, _, _}:
      Survey{0, survey_seeds()}
    case True{} _ Seen{_, +surveyed, _, _, _}:
      Survey{surveyed, survey_most()}
    case False{} True{} _:
      Report{Nil{}}
    case False{} False{} _:
      generate(goal, seen)

def next(+goal: Goal, +seen: Seen) -> Action:
  match seen:
    case Seen{0, _, _, _, _}:
      Measure{}
    case Seen{_, +surveyed, +seeds, _, _}:
      +count = U32.from_nat(List.length(&2, Atoms.Atoms, seeds))
      survey((count < enough_seeds() : U32) && (surveyed < survey_most() : U32), U32.is_zero(count), goal, seen)
