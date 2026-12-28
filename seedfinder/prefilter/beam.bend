import Base
import ./atoms.bend as Atoms
import ./cut.bend as Cut
import ./kept.bend as Kept
import ./numbers.bend as Numbers
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp

# The search for cuts that hold more matches than chance puts there. It starts from every seed and adds one move
# (Cut.moves) at a time, keeping the few cuts with the best match rates; every move must beat chance on its own.

# A cut with the candidates (`seeds`) and matches it holds.
type Node is Data:
  Node{cut: Cut.Cut, seeds: List<&2, Atoms.Atoms>, count: U32, nears: List<&2, Kept.Near>, sum: Kept.Sum}

def cut_of(+node: Node) -> Cut.Cut:
  match node:
    case Node{+cut, _, _, _, _}:
      cut

# How surprising a move must be: chance alone gets one of ~100 moves there in about one of twenty tries.
def bar() -> F64Repr.F64:
  F64Repr.from_u32(6)

def fewest_events() -> F64Repr.F64:
  F64Repr.from_u32(4)

def fewest_seeds() -> U32:
  24

def width() -> Nat:
  6n

def seeds_in(seeds: List<&2, Atoms.Atoms>, +cut: Cut.Cut, +kept: List<&2, Atoms.Atoms>) -> List<&2, Atoms.Atoms>:
  match seeds:
    case Nil{}:
      kept
    case Con{+atoms, rest}:
      seeds_in(rest, cut, Bool.pick(List<&2, Atoms.Atoms>, Cut.holds(cut, atoms), atoms <> kept, kept))

def count_in(seeds: List<&2, Atoms.Atoms>, +cut: Cut.Cut, +n: U32) -> U32:
  match seeds:
    case Nil{}:
      n
    case Con{+atoms, rest}:
      count_in(rest, cut, (n + Bool.to_u32(Cut.holds(cut, atoms)) : U32))

def nears_in(nears: List<&2, Kept.Near>, +cut: Cut.Cut, +kept: List<&2, Kept.Near>) -> List<&2, Kept.Near>:
  match nears:
    case Nil{}:
      kept
    case Con{+near, rest}:
      match near:
        case Kept.Near{+atoms, _, _, _}:
          nears_in(rest, cut, Bool.pick(List<&2, Kept.Near>, Cut.holds(cut, atoms), near <> kept, kept))

# The worlds inside the cut or those outside.
def sum_of(nears: List<&2, Kept.Near>, +cut: Cut.Cut, +inside: Bool, +sum: Kept.Sum) -> Kept.Sum:
  match nears:
    case Nil{}:
      sum
    case Con{Kept.Near{+atoms, _, +weight, +common}, rest}:
      sum_of(rest, cut, inside, Bool.pick(Kept.Sum, Bool.xor(Cut.holds(cut, atoms), Bool.not(inside)), Kept.counted(sum, weight, common), sum))

def node_of(+cut: Cut.Cut, +seeds: List<&2, Atoms.Atoms>, +nears: List<&2, Kept.Near>) -> Node:
  Node{cut, seeds, U32.from_nat(List.length(&2, Atoms.Atoms, seeds)), nears, sum_of(nears, cut, True{}, Kept.nothing())}

# Whether a move holds more of a node's matches than its share of the node's seeds.
def beats_chance(+node: Node, +move: Cut.Cut) -> Bool:
  match node:
    case Node{_, +seeds, +among, +nears, _}:
      +count = count_in(seeds, move, 0)
      +inside = sum_of(nears, move, True{}, Kept.nothing())
      +outside = sum_of(nears, move, False{}, Kept.nothing())
      +surprise = Numbers.surprise(Kept.share_events(inside, outside), Kept.share_of(Kept.weight(inside), Kept.weight(outside)), Numbers.ratio(count, among))
      F64Cmp.le(fewest_events(), Kept.events(inside)) && (fewest_seeds() <= count : U32) && F64Cmp.le(bar(), surprise)

def rate(+node: Node) -> F64Repr.F64:
  match node:
    case Node{_, _, +count, _, +sum}:
      F64Arith.div(Kept.weight(sum), F64Repr.from_u32((count + 1 : U32)))

def is_new(nodes: List<&2, Node>, +cut: Cut.Cut) -> Bool:
  match nodes:
    case Nil{}:
      True{}
    case Con{+node, rest}:
      Bool.not(Cut.is_same(cut_of(node), cut)) && is_new(rest, cut)

# `node` among `nodes`, best match rate first.
def placed(nodes: List<&2, Node>, +node: Node) -> List<&2, Node>:
  match nodes:
    case Nil{}:
      [node]
    case Con{+first, +rest}:
      Bool.pick(List<&2, Node>, F64Cmp.lt(rate(first), rate(node)), node <> first <> rest, first <> placed(rest, node))

def child(+parent: Node, +move: Cut.Cut) -> Node:
  match parent:
    case Node{+cut, +seeds, _, +nears, _}:
      node_of(Cut.both(cut, move), seeds_in(seeds, move, Nil{}), nears_in(nears, move, Nil{}))

def with_child(new: Bool, +parent: Node, +move: Cut.Cut, +found: List<&2, Node>) -> List<&2, Node>:
  match new:
    case True{}:
      placed(found, child(parent, move))
    case False{}:
      found

def children(moves: List<&2, Cut.Cut>, +parent: Node, +found: List<&2, Node>) -> List<&2, Node>:
  match moves:
    case Nil{}:
      found
    case Con{+move, rest}:
      +new = beats_chance(parent, move) && is_new(found, Cut.both(cut_of(parent), move))
      children(rest, parent, with_child(new, parent, move, found))

def all_children(parents: List<&2, Node>, +moves: List<&2, Cut.Cut>, +found: List<&2, Node>) -> List<&2, Node>:
  match parents:
    case Nil{}:
      found
    case Con{+parent, rest}:
      all_children(rest, moves, children(moves, parent, found))

def cuts_of(nodes: List<&2, Node>) -> List<&2, Cut.Cut>:
  match nodes:
    case Nil{}:
      Nil{}
    case Con{+node, rest}:
      cut_of(node) <> cuts_of(rest)

def deeper(depth: Nat, +parents: List<&2, Node>, +moves: List<&2, Cut.Cut>, +found: List<&2, Cut.Cut>) -> List<&2, Cut.Cut>:
  match depth parents:
    case 0n _:
      found
    case _ Nil{}:
      found
    case 1n+d _:
      +next = List.take(&2, Node, all_children(parents, moves, Nil{}), width())
      deeper(d, next, moves, List.append(&2, Cut.Cut, cuts_of(next), found))

# The moves that split the candidates: those that hold enough of them, but not nearly all.
def splitting(moves: List<&2, Cut.Cut>, +seeds: List<&2, Atoms.Atoms>, +count: U32) -> List<&2, Cut.Cut>:
  match moves:
    case Nil{}:
      Nil{}
    case Con{+move, rest}:
      +in = count_in(seeds, move, 0)
      +splits = (fewest_seeds() <= in : U32) && ((in * 50 : U32) <= (count * 49 : U32) : U32)
      +others = splitting(rest, seeds, count)
      Bool.pick(List<&2, Cut.Cut>, splits, move <> others, others)

# The cuts found on the matches that hold by `step`, at most six moves each.
def cuts(+nears: List<&2, Kept.Near>, +moves: List<&2, Cut.Cut>, +seeds: List<&2, Atoms.Atoms>) -> List<&2, Cut.Cut>:
  deeper(6n, [node_of(Cut.everything(), seeds, nears)], moves, Nil{})
