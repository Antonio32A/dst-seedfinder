import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./numbers.bend as Numbers
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp

# How much of the matches a cut keeps, estimated from worlds drawn in rounds that aim at different seeds. A world counts
# with 1 / (how often the rounds would draw it), so what they aimed at cancels out.

# A world the search drew: its seed, its level table's atoms and the first step of the ladder each filter holds at.
type Draw is Data:
  Draw{seed: U32, atoms: Atoms.Atoms, grades: List<&2, U32>}

# `drawn` worlds of a round that aimed at a cut with this share of all candidates.
type Aim is Data:
  Aim{cut: Cut.Cut, share: F64Repr.F64, drawn: U32}

# A world where some filter holds, first at `step`; `common` when only the rounds that aim at every seed would draw it.
type Near is Data:
  Near{atoms: Atoms.Atoms, step: U32, weight: F64Repr.F64, common: Bool}

# Summed weights, their squares, and how many of the worlds were `common`.
type Sum is Data:
  Sum{weight: F64Repr.F64, squares: F64Repr.F64, common: U32}

# The share of the matches a cut keeps, measured on the worlds that hold up to `step`: the likely share and its bounds.
type Kept is Data:
  Kept{step: U32, low: F64Repr.F64, likely: F64Repr.F64, high: F64Repr.F64}

def low(+kept: Kept) -> F64Repr.F64:
  match kept:
    case Kept{_, +low, _, _}:
      low

def likely(+kept: Kept) -> F64Repr.F64:
  match kept:
    case Kept{_, _, +likely, _}:
      likely

# How often the rounds would draw a world, over how often they draw any one seed.
def density(aims: List<&2, Aim>, +atoms: Atoms.Atoms, +sum: F64Repr.F64) -> F64Repr.F64:
  match aims:
    case Nil{}:
      sum
    case Con{Aim{+cut, +share, +drawn}, rest}:
      density(rest, atoms, F64Arith.add(sum, F64Repr.pick(Cut.holds(cut, atoms), F64Arith.div(F64Repr.from_u32(drawn), share), F64Repr.zero())))

def drawn_anywhere(aims: List<&2, Aim>) -> U32:
  match aims:
    case Nil{}:
      0
    case Con{Aim{+cut, _, +drawn}, rest}:
      (Bool.pick(U32, Cut.is_everything(cut), drawn, 0) + drawn_anywhere(rest) : U32)

def least(grades: List<&2, U32>, +found: U32) -> U32:
  match grades:
    case Nil{}:
      found
    case Con{+grade, rest}:
      least(rest, Bool.pick(U32, (grade < found : U32), grade, found))

# The draws on which some filter holds by `top`.
def near(draws: List<&2, Draw>, +aims: List<&2, Aim>, +top: U32, +rest: List<&2, Near>) -> List<&2, Near>:
  match draws:
    case Nil{}:
      rest
    case Con{Draw{_, +atoms, +grades}, others}:
      +step = least(grades, 4294967295)
      +often = density(aims, atoms, F64Repr.zero())
      +found = {Near{atoms, step, F64Arith.div(F64Repr.one(), often), F64Cmp.le(often, F64Repr.from_u32(drawn_anywhere(aims)))} : Near}
      near(others, aims, top, Bool.pick(List<&2, Near>, (step <= top : U32), found <> rest, rest))

def nothing() -> Sum:
  Sum{F64Repr.zero(), F64Repr.zero(), 0}

def counted(+sum: Sum, +weight: F64Repr.F64, +common: Bool) -> Sum:
  match sum:
    case Sum{+total, +squares, +commons}:
      Sum{F64Arith.add(total, weight), F64Arith.add(squares, F64Arith.mul(weight, weight)), (commons + Bool.to_u32(common) : U32)}

def weight(+sum: Sum) -> F64Repr.F64:
  match sum:
    case Sum{+weight, _, _}:
      weight

# The number of equally weighted worlds that would say as much.
def events(+sum: Sum) -> F64Repr.F64:
  match sum:
    case Sum{+weight, +squares, _}:
      F64Repr.pick(F64Repr.is_zero(squares), F64Repr.zero(), F64Arith.div(F64Arith.mul(weight, weight), squares))

# The worlds that hold by `step`, those inside the cut or those outside.
def total(nears: List<&2, Near>, +cut: Cut.Cut, +inside: Bool, +step: U32, +sum: Sum) -> Sum:
  match nears:
    case Nil{}:
      sum
    case Con{Near{+atoms, +first, +weight, +common}, rest}:
      +chosen = (first <= step : U32) && Bool.xor(Cut.holds(cut, atoms), Bool.not(inside))
      total(rest, cut, inside, step, Bool.pick(Sum, chosen, counted(sum, weight, common), sum))

def share_of(+inside: F64Repr.F64, +outside: F64Repr.F64) -> F64Repr.F64:
  F64Repr.pick(F64Repr.is_zero(inside), F64Repr.zero(), F64Arith.div(inside, F64Arith.add(inside, outside)))

# How many events a share is worth that was measured on these two sums.
def share_events(+inside: Sum, +outside: Sum) -> F64Repr.F64:
  +share = share_of(weight(inside), weight(outside))
  +spread = F64Arith.add(F64Arith.div(F64Repr.one(), events(inside)), F64Arith.div(F64Repr.one(), events(outside)))
  F64Repr.pick(F64Repr.is_zero(weight(outside)), events(inside),
    F64Arith.div(F64Repr.one(), F64Arith.mul(spread, F64Arith.mul(share, F64Arith.sub(F64Repr.one(), share)))))

def scaled(+bound: F64Repr.F64, +sum: Sum) -> F64Repr.F64:
  F64Repr.pick(F64Repr.is_zero(weight(sum)), F64Repr.zero(), F64Arith.mul(bound, F64Arith.div(weight(sum), events(sum))))

# The part of a sum that is not common; `one` is the weight of a common world.
def aimed(+sum: Sum, +one: F64Repr.F64) -> Sum:
  match sum:
    case Sum{+weight, +squares, +common}:
      +commons = F64Arith.mul(F64Repr.from_u32(common), one)
      Bool.pick(Sum, U32.is_zero(common), sum,
        Sum{Numbers.larger(F64Arith.sub(weight, commons), F64Repr.zero()), Numbers.larger(F64Arith.sub(squares, F64Arith.mul(commons, one)), F64Repr.zero()), 0})

def common_of(+sum: Sum) -> F64Repr.F64:
  match sum:
    case Sum{_, _, +common}:
      F64Repr.from_u32(common)

# The most the worlds of a sum may stand for. A place no round aims at counts as one that was only seen by chance, even
# when no world of the sum lies there.
def most(+sum: Sum, +one: F64Repr.F64) -> F64Repr.F64:
  +rest = aimed(sum, one)
  F64Arith.add(F64Arith.mul(Numbers.upper(common_of(sum)), one), scaled(Numbers.upper(events(rest)), rest))

def kept_from(+step: U32, +inside: Sum, +outside: Sum, +one: F64Repr.F64) -> Kept:
  +fewest = scaled(Numbers.lower(events(inside)), inside)
  +rest = aimed(outside, one)
  +missed = F64Arith.add(F64Arith.mul(Numbers.lower(common_of(outside)), one), scaled(Numbers.lower(events(rest)), rest))
  Kept{step, share_of(fewest, most(outside, one)), share_of(weight(inside), weight(outside)), share_of(most(inside, one), missed)}

def kept_at(+nears: List<&2, Near>, +cut: Cut.Cut, +one: F64Repr.F64, +step: U32) -> Kept:
  kept_from(step, total(nears, cut, True{}, step, nothing()), total(nears, cut, False{}, step, nothing()), one)

# A stricter step replaces a looser one when it promises more, or when it contradicts it.
def stricter(+best: Kept, +next: Kept) -> Kept:
  match best next:
    case Kept{_, +low, _, _} Kept{_, +next_low, _, +next_high}:
      Bool.pick(Kept, F64Cmp.lt(low, next_low) || F64Cmp.lt(next_high, low), next, best)

def kept_down(n: Nat, +nears: List<&2, Near>, +cut: Cut.Cut, +one: F64Repr.F64, +best: Kept) -> Kept:
  match n:
    case 0n:
      best
    case 1n++p:
      kept_down(p, nears, cut, one, stricter(best, kept_at(nears, cut, one, U32.from_nat(p))))

# What a cut keeps, from the step up to `top` that promises most. Rules loosened less tie matches closer to the tasks
# that make them, so the share grows towards step 0, and a promise made at a looser step holds there too.
def kept(+nears: List<&2, Near>, +aims: List<&2, Aim>, +cut: Cut.Cut, +top: U32) -> Kept:
  +one = F64Arith.div(F64Repr.one(), F64Repr.from_u32(drawn_anywhere(aims)))
  kept_down(U32.to_nat(top), nears, cut, one, kept_at(nears, cut, one, top))
