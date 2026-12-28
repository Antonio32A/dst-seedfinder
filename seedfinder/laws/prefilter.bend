import Base
import ../prefilter/atoms.bend as Atoms
import ../prefilter/cut.bend as Cut
import ../prefilter/kept.bend as Kept
import ../prefilter/plan.bend as Plan
import ../prefilter/relax.bend as Relax
import ../prefilter/lines.bend as Lines
import ../filters/rules.bend as Rules
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../data/builds.bend as Builds

# Laws of `world prefilter`: loosened rules, cuts, and what the worlds of its rounds promise.

def rules() -> Rules.Later:
  Rules.Later{Nil{}, [Rules.Count{[1], Some{4}, Some{0}, None{}}], Nil{}, [Rules.Tiles{[1], [2], 7}], Nil{}, Nil{}, [Rules.Island{[1], Some{3}, None{}, False{}, False{}}]}

# The ladder's step 0 is the config as written.
law first_step_as_written:
  {Relax.loosened(Relax.sixteenths(0), rules()) == rules() : Rules.Later}

def first_step_as_written():
  {==}

# At step 4 every bound is twice as loose, and an upper bound of 0 loosens too.
law fourth_step_twice_as_loose:
  {Relax.loosened(Relax.sixteenths(4), rules()) == Rules.Later{Nil{}, [Rules.Count{[1], Some{2}, Some{1}, None{}}], Nil{}, [Rules.Tiles{[1], [2], 15}], Nil{}, Nil{}, [Rules.Island{[1], Some{2}, None{}, False{}, False{}}]} : Rules.Later}

def fourth_step_twice_as_loose():
  {==}

def exits() -> Cut.Cut:
  Cut.Cut{Atoms.none(), Atoms.Atoms{444, 0, 0, 0}}

# The caves' tasks that give the key of the cave exits (tasks 2-5, 7 and 8) are excluded in one move.
law exit_key_move:
  {Cut.is_known(Cut.moves(Builds.Build{756039}, True{}), exits()) == True{} : Bool}

def exit_key_move():
  {==}

law exit_key_generation:
  {Cut.generation(Builds.Build{756039}, True{}, exits()) == "{\"tasks\": {\"excluded\": [\"UndergroundForest\", \"PleasantSinkhole\", \"FungalNoiseForest\", \"FungalNoiseMeadow\", \"RabbitTown\", \"RabbitCity\"]}}" : String}

def exit_key_generation():
  {==}

law cut_words_round_trip:
  {Cut.of_words(Cut.words(Cut.both(exits(), Cut.Cut{Atoms.single(35), Atoms.single(127)}))) == Cut.Cut{Atoms.Atoms{0, 8, 0, 0}, Atoms.Atoms{444, 0, 0, 2147483648}} : Cut.Cut}

def cut_words_round_trip():
  {==}

law cut_needs_and_bans:
  {[Cut.holds(exits(), Atoms.Atoms{3, 5, 0, 0}), Cut.holds(exits(), Atoms.Atoms{259, 5, 0, 0}), Cut.holds(Cut.Cut{Atoms.single(1), Atoms.none()}, Atoms.Atoms{1, 0, 0, 0})]
    == [True{}, False{}, False{}] : List<&2, Bool>}

def cut_needs_and_bans():
  {==}

# Two rounds of 10 worlds, one anywhere and one inside a cut with half of the seeds: a world inside is drawn three times as
# often as one outside, so one near match inside and one outside mean that the cut keeps a quarter.
def inside() -> Cut.Cut:
  Cut.Cut{Atoms.single(0), Atoms.none()}

def aims() -> List<&2, Kept.Aim>:
  [Kept.Aim{Cut.everything(), F64Repr.one(), 10}, Kept.Aim{inside(), F64Repr.half(), 10}]

def draws() -> List<&2, Kept.Draw>:
  [Kept.Draw{1, Atoms.single(0), [2, 0]}, Kept.Draw{2, Atoms.none(), [1, 5]}, Kept.Draw{3, Atoms.none(), [9, 9]}]

law aimed_worlds_count_less:
  {Kept.likely(Kept.kept_at(Kept.near(draws(), aims(), 5, Nil{}), inside(), F64Arith.div(F64Repr.one(), F64Repr.from_u32(10)), 5)) == F64Arith.div(F64Repr.one(), F64Repr.from_u32(4)) : F64Repr.F64}

def aimed_worlds_count_less():
  {==}

# A tuning run surveys the level tables once it knows what they cost.
law first_survey:
  {Plan.next(Plan.Goal{Builds.Build{756039}, True{}, 50, 4000}, Plan.Seen{5000, 0, Nil{}, Nil{}, Nil{}}) == Plan.Survey{0, 32768} : Plan.Action}

def first_survey():
  {==}

# The lines a host collects read back in order.
law seen_reads_back:
  {Lines.seen_in("cost 7000\nsurveyed 8\natoms 1 2 3 4\nround 0 16 0 0 0 0 0 0 0 0 0 9\ndraw 5 1 0 0 0 3 17\ndraw 6 2 0 0 0 0 1\ntimed 1 0 0 0 0 0 0 0 20 900\n")
    == Plan.Seen{7000, 8, [Atoms.Atoms{1, 2, 3, 4}], [Plan.Round{False{}, 16, Cut.everything(), 0, 10, [Kept.Draw{5, Atoms.single(0), [3, 17]}, Kept.Draw{6, Atoms.single(1), [0, 1]}]}], [Plan.Time{inside(), 20, 900}]} : Plan.Seen}

def seen_reads_back():
  {==}

# When only 3 of 12 seeds are candidates, each world costs the search 4 level tables.
law rejected_seeds_cost_too:
  {Plan.table_cost(Plan.Seen{127, 12, [Atoms.none(), Atoms.none(), Atoms.none()], Nil{}, Nil{}}) == F64Arith.div(F64Repr.from_u32(4), F64Repr.from_u32(127)) : F64Repr.F64}

def rejected_seeds_cost_too():
  {==}

def tenths(+n: U32) -> F64Repr.F64:
  F64Arith.div(F64Repr.from_u32(n), F64Repr.from_u32(10))

def option(+atom: U32, +load: U32, +kept: U32) -> Plan.Option:
  Plan.Option{Cut.Cut{Atoms.single(atom), Atoms.none()}, tenths(load), Kept.Kept{0, tenths(kept), tenths(kept), tenths(kept)}}

# Keeping 9 of 10 matches at 2.25 times the speed beats keeping 5 at 2.5 times, but not 5 at 5 times.
law small_speedup_not_worth_matches:
  {[Plan.cut_of(Plan.recommended([option(1, 2, 5), option(2, 4, 9)], F64Repr.zero(), 60)), Plan.cut_of(Plan.recommended([option(1, 1, 5), option(2, 4, 9)], F64Repr.zero(), 60)),
      Plan.cut_of(Plan.recommended([option(1, 1, 5), option(2, 4, 9)], F64Repr.zero(), 20))]
    == [Cut.Cut{Atoms.single(2), Atoms.none()}, Cut.Cut{Atoms.single(1), Atoms.none()}, Cut.Cut{Atoms.single(2), Atoms.none()}] : List<&2, Cut.Cut>}

def small_speedup_not_worth_matches():
  {==}

# Two hosts timed the cut's worlds at 40 ms, all candidates take 20 ms: half of the candidates take all of the time, and a
# cut that nobody timed counts as an average one.
law slow_worlds_weigh_more:
  {Plan.with_times([option(0, 5, 9), option(1, 5, 9)], [Plan.Time{inside(), 10, 300}, Plan.Time{Cut.everything(), 30, 600}, Plan.Time{inside(), 10, 500}],
      F64Repr.from_u32(20))
    == [Plan.Option{inside(), F64Repr.one(), Kept.Kept{0, tenths(9), tenths(9), tenths(9)}}, Plan.Option{Cut.Cut{Atoms.single(1), Atoms.none()}, tenths(5), Kept.Kept{0, tenths(9), tenths(9), tenths(9)}}] : List<&2, Plan.Option>}

def slow_worlds_weigh_more():
  {==}
