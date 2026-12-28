import Base
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp

def ratio(+a: U32, +b: U32) -> F64Repr.F64:
  F64Arith.div(F64Repr.from_u32(a), F64Repr.from_u32(b))

def larger(+a: F64Repr.F64, +b: F64Repr.F64) -> F64Repr.F64:
  F64Repr.pick(F64Cmp.lt(a, b), b, a)

# 2 * (y + y^3/3 + y^5/5 + ..), the logarithm of (1 + y) / (1 - y).
def ln_series(n: Nat, +y: F64Repr.F64, +power: F64Repr.F64, +k: U32, +sum: F64Repr.F64) -> F64Repr.F64:
  match n:
    case 0n:
      F64Arith.mul(F64Repr.two(), sum)
    case 1n+p:
      ln_series(p, y, F64Arith.mul(power, F64Arith.mul(y, y)), (k + 2 : U32), F64Arith.add(sum, F64Arith.div(power, F64Repr.from_u32(k))))

def ln_small(+x: F64Repr.F64) -> F64Repr.F64:
  +y = F64Arith.div(F64Arith.sub(x, F64Repr.one()), F64Arith.add(x, F64Repr.one()))
  ln_series(10n, y, y, 1, F64Repr.zero())

# The natural logarithm of x >= 1, to about 1e-10.
def ln_halving(n: Nat, +x: F64Repr.F64, +halvings: U32) -> F64Repr.F64:
  match n:
    case 0n:
      F64Arith.add(ln_small(x), F64Arith.mul(F64Repr.from_u32(halvings), ln_small(F64Repr.two())))
    case 1n+p:
      +big = F64Cmp.le(F64Repr.two(), x)
      ln_halving(p, F64Repr.pick(big, F64Arith.mul(x, F64Repr.half()), x), (halvings + Bool.to_u32(big) : U32))

def ln(+x: F64Repr.F64) -> F64Repr.F64:
  ln_halving(64n, x, 0)

# How surprising a share `seen` of `events` events is where chance puts `due` of them, as a log-likelihood ratio; 0 when
# it is not above chance.
def surprise(+events: F64Repr.F64, +seen: F64Repr.F64, +due: F64Repr.F64) -> F64Repr.F64:
  +missing = F64Arith.sub(F64Repr.one(), seen)
  +missed = F64Repr.pick(F64Cmp.le(missing, F64Repr.zero()), F64Repr.zero(),
    F64Arith.mul(missing, ln(F64Arith.div(F64Arith.sub(F64Repr.one(), due), missing))))
  F64Repr.pick(F64Cmp.le(seen, due), F64Repr.zero(), F64Arith.mul(events, F64Arith.sub(F64Arith.mul(seen, ln(F64Arith.div(seen, due))), missed)))

# One-sided 84% bounds of a Poisson mean after `seen` events.
def upper(+seen: F64Repr.F64) -> F64Repr.F64:
  F64Arith.add(F64Arith.add(seen, F64Arith.sqrt(F64Arith.add(seen, ratio(3, 4)))), F64Repr.one())

def lower(+seen: F64Repr.F64) -> F64Repr.F64:
  F64Repr.pick(F64Cmp.lt(seen, F64Repr.one()), F64Repr.zero(), F64Arith.sub(seen, F64Arith.sqrt(F64Arith.sub(seen, ratio(1, 4)))))
