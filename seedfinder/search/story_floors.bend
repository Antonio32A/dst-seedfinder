import Base
import ../filters/bounds.bend as Bounds
import ../gen/graph.bend as GenGraph
import ../worldsim/tiles/table.bend as TileTable

# How near the rooms of a story can end up, by the hops between their vertices (Bounds.Vertex) in its graph: Bounds'
# checks of pairs and routes, measured from a whole set of places at once. That can only make a leg shorter: every leg
# starts at the set's nearest place and gets its widest `around`.

# The graph's vertex count, every vertex's neighbours, and by hop count how near two rooms that many hops apart can end up.
type Graph is Data:
  Graph{count: U32, targets: TileTable.Tree<List<&2, U32>>, floors: List<&2, U32>}

def graph_with(+count: U32, +edges: List<&2, GenGraph.Link>, +floors: List<&2, U32>) -> Graph:
  Graph{count, TileTable.from_list(~List<&2, U32>, GenGraph.adjacency(count, edges), Nil{}), floors}

def graph_of(+k: GenGraph.Klei, +floors: List<&2, U32>) -> Graph:
  graph_with(GenGraph.count_of(k), GenGraph.edges_of(k), floors)

def marked(got: Array<U32> & U32, +v: U32, +floor: U32, +next: List<&2, U32>) -> Array<U32> & List<&2, U32>:
  (a, +held) = got
  +fresh = U32.is_eq(held, Bounds.far())
  (a[v] <- Bool.pick(U32, fresh, floor, held), Bool.pick(List<&2, U32>, fresh, v <> next, next))

def all_marked(vertices: List<&2, U32>, +floor: U32, got: Array<U32> & List<&2, U32>) -> Array<U32> & List<&2, U32>:
  match vertices:
    case Nil{}:
      got
    case Con{+v, rest}:
      (a, +next) = got
      all_marked(rest, floor, marked(a[v], v, floor, next))

def expanded(frontier: List<&2, U32>, +targets: TileTable.Tree<List<&2, U32>>, +floor: U32, got: Array<U32> & List<&2, U32>) -> Array<U32> & List<&2, U32>:
  match frontier:
    case Nil{}:
      got
    case Con{+v, rest}:
      expanded(rest, targets, floor, all_marked(TileTable.at(~List<&2, U32>, targets, v), floor, got))

def after(+floors: List<&2, U32>) -> List<&2, U32>:
  match floors:
    case Con{_, Con{+f, +rest}}:
      f <> rest
    case _:
      floors

def spread(fuel: Nat, go: Bool, +targets: TileTable.Tree<List<&2, U32>>, +floors: List<&2, U32>, got: Array<U32> & List<&2, U32>) -> Array<U32>:
  match fuel go:
    case 1n+f True{}:
      (a, +frontier) = got
      spread(f, Bool.not(List.is_empty(&2, U32, frontier)), targets, after(floors), expanded(frontier, targets, Maybe.default(&2, U32, List.head(&2, U32, floors), 0), (a, Nil{})))
    case _ _:
      Pair.fst(Array<U32>, List<&2, U32>, got)

def vertices_of(places: List<&2, Bounds.Place>) -> List<&2, U32>:
  match places:
    case Con{Bounds.Vertex{+v, _}, rest}:
      v <> vertices_of(rest)
    case _:
      Nil{}

def widest(places: List<&2, Bounds.Place>, +most: U32) -> U32:
  match places:
    case Con{Bounds.Vertex{_, +around}, rest}:
      widest(rest, U32.max(most, around))
    case _:
      most

# How near every vertex's room can end up to a set of places, whose widest `around` is held.
type Field is Data:
  Field{floors: TileTable.Tree<U32>, around: U32}

def field(+g: Graph, +from: List<&2, Bounds.Place>) -> Field:
  match g:
    case Graph{+count, +targets, +floors}:
      start = {[Bounds.far() : U32^9n] : Array<U32>}
      ended = spread(U32.to_nat(count), True{}, targets, after(floors), all_marked(vertices_of(from), 0, (start, Nil{})))
      Field{TileTable.from_list(~U32, Pair.snd(Array<U32>, List<&2, U32>, GenGraph.slots(ended, 0, count)), 0), widest(from, 0)}

def direct(+f: Field, +p: Bounds.Place) -> U32:
  match f p:
    case Field{+floors, +around} Bounds.Vertex{+v, +by}:
      Bounds.less(TileTable.at(~U32, floors, v), (around + by : U32))
    case _ _:
      0

def nearest(+f: Field, places: List<&2, Bounds.Place>, +least: U32) -> U32:
  match places:
    case Nil{}:
      least
    case Con{+p, rest}:
      nearest(f, rest, U32.min(least, direct(f, p)))

# The legs from a set of places: straight, or through the links, the nearest of which is `link` from the set.
type Legs is Data:
  Straight{from: Field}
  Linked{from: Field, links: Field, link: U32}

def legs(+g: Graph, +from: List<&2, Bounds.Place>, +links: Maybe<&2, Field>) -> Legs:
  match links:
    case None{}:
      Straight{field(g, from)}
    case Some{+ends}:
      Linked{field(g, from), ends, nearest(ends, from, Bounds.far())}

def leg(+l: Legs, +p: Bounds.Place) -> U32:
  match l:
    case Straight{+from}:
      direct(from, p)
    case Linked{+from, +links, +link}:
      U32.min(direct(from, p), (link + direct(links, p) : U32))

def links_field(+g: Graph, +links: List<&2, Bounds.Place>) -> Maybe<&2, Field>:
  match links:
    case Nil{}:
      None{}
    case _:
      Some{field(g, links)}

def any_within(+l: Legs, places: List<&2, Bounds.Place>, +max: U32) -> Bool:
  match places:
    case Nil{}:
      False{}
    case Con{+p, rest}:
      (leg(l, p) <= max : U32) || any_within(l, rest, max)

def reached(+g: Graph, +from: List<&2, Bounds.Place>, +to: List<&2, Bounds.Place>, some: Bool, +links: List<&2, Bounds.Place>, +max: U32) -> Bool:
  match some:
    case True{}:
      any_within(legs(g, from, links_field(g, links)), to, max)
    case False{}:
      False{}

def is_some(+places: List<&2, Bounds.Place>) -> Bool:
  Bool.not(List.is_empty(&2, Bounds.Place, places))

def pair_within(+g: Graph, +from: List<&2, Bounds.Place>, +to: List<&2, Bounds.Place>, +links: List<&2, Bounds.Place>, +max: U32) -> Bool:
  reached(g, from, to, is_some(from) && is_some(to), links, max)

def on_way(stop: List<&2, Bounds.Place>, +there: Legs, +back: Legs, +max: U32) -> Bool:
  match stop:
    case Nil{}:
      False{}
    case Con{+p, rest}:
      (leg(there, p) + leg(back, p) <= max : U32) || on_way(rest, there, back, max)

def all_on_way(stops: List<&2, List<&2, Bounds.Place>>, +there: Legs, +back: Legs, +max: U32) -> Bool:
  match stops:
    case Nil{}:
      True{}
    case Con{+stop, rest}:
      on_way(stop, there, back, max) && all_on_way(rest, there, back, max)

def all_near(stops: List<&2, List<&2, Bounds.Place>>, +there: Legs, +max: U32) -> Bool:
  match stops:
    case Nil{}:
      True{}
    case Con{+stop, rest}:
      any_within(there, stop, max) && all_near(rest, there, max)

def ended(+g: Graph, +there: Legs, +stops: List<&2, List<&2, Bounds.Place>>, +to: Maybe<&2, List<&2, Bounds.Place>>, +links: Maybe<&2, Field>, +max: U32) -> Bool:
  match to:
    case None{}:
      all_near(stops, there, max)
    case Some{+ends}:
      any_within(there, ends, max) && all_on_way(stops, there, legs(g, ends, links), max)

def route_from(+g: Graph, some: Bool, +from: List<&2, Bounds.Place>, +stops: List<&2, List<&2, Bounds.Place>>, +to: Maybe<&2, List<&2, Bounds.Place>>, +links: Maybe<&2, Field>, +max: U32) -> Bool:
  match some:
    case True{}:
      ended(g, legs(g, from, links), stops, to, links, max)
    case False{}:
      False{}

def route_within(+g: Graph, +from: List<&2, Bounds.Place>, +stops: List<&2, List<&2, Bounds.Place>>, +to: Maybe<&2, List<&2, Bounds.Place>>, +links: List<&2, Bounds.Place>, +max: U32) -> Bool:
  route_from(g, is_some(from), from, stops, to, links_field(g, links), max)
