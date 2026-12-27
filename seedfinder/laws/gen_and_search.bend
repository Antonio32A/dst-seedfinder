import Base
import ../worldsim/tiles/table.bend as TileTable
import ../worldsim/tiles/topology.bend as TileTopology
import ../gen/graph.bend as GenGraph
import ../gen/world.bend as GenWorld
import ../worldsim/tiles/world.bend as TileWorld
import ../f64/repr.bend as F64Repr
import ../gen/centi.bend as Centi
import ../search/order.bend as SearchOrder
import ../search/bins.bend as SearchBins

# Goldens from Boost's undirected adjacency_list semantics (out-edge lists in insertion order) and ClearNodeLinks
# (every edge at a cleared vertex removed).

# boost::out_edges of vertex 0 in an undirected adjacency_list: its edges in insertion order, the other end of each.
law gen_out_edges_insertion_order:
  {GenGraph.targets([GenGraph.Link{0, 1}, GenGraph.Link{2, 0}, GenGraph.Link{1, 2}, GenGraph.Link{0, 3}], 0) == [1, 2, 3] : List<&2, U32>}

def gen_out_edges_insertion_order():
  {==}

# Every vertex's out-edge list equals boost::out_edges of it, a self loop twice and an edge past the vertex count ignored.
def gen_adjacency_edges() -> List<&2, GenGraph.Link>:
  [GenGraph.Link{0, 1}, GenGraph.Link{2, 0}, GenGraph.Link{1, 2}, GenGraph.Link{0, 3}, GenGraph.Link{2, 2}, GenGraph.Link{3, 5}, GenGraph.Link{1, 0}]

law gen_adjacency_out_edges:
  {GenGraph.adjacency(4, gen_adjacency_edges()) == [GenGraph.targets(gen_adjacency_edges(), 0), GenGraph.targets(gen_adjacency_edges(), 1), GenGraph.targets(gen_adjacency_edges(), 2), GenGraph.targets(gen_adjacency_edges(), 3)] : List<&2, List<&2, U32>>}

def gen_adjacency_out_edges():
  {==}

def gen_cell(+src: U32, +twin: U32) -> TileWorld.Cell:
  TileWorld.Cell{src, [TileWorld.VEdge{twin, None{}, None{}, Nil{}}]}

# Each site's cell is the first cell with its source, and a site without one gets no cell.
law gen_cells_by_site:
  {GenWorld.by_site(4, [gen_cell(2, 7), gen_cell(0, 1), gen_cell(2, 9), gen_cell(3, 4)]) == [gen_cell(0, 1), GenWorld.no_cell(), gen_cell(2, 7), gen_cell(3, 4)] : List<&2, TileWorld.Cell>}

def gen_cells_by_site():
  {==}

# ApplyPoisonTag's ClearNodeLinks of vertex 2 removes both edges at it and keeps the order of the rest.
law gen_clear_node_links:
  {GenGraph.cleared([GenGraph.Link{0, 1}, GenGraph.Link{2, 0}, GenGraph.Link{1, 2}], TileTable.from_list(~U32, [0, 0, 1], 0)) == [GenGraph.Link{0, 1}] : List<&2, GenGraph.Link>}

def gen_clear_node_links():
  {==}

# Reading a table's entry in place answers what reading the entry that `at` hands out does, for every table and index.
def target_read(targets: List<&2, U32>, target: U32) -> Bool:
  TileTopology.contains(targets, target)

law gen_table_read_in_place:
  for t: TileTable.Tree<List<&2, U32>>
  for +i: U32
  for b: Bool
  for +v: U32
  {TileTable.look(~List<&2, U32>, ~U32, ~Bool, ~target_read, t, i, b, v) == target_read(TileTable.look(~List<&2, U32>, ~Unit, ~List<&2, U32>, ~(entry => _ => entry), t, i, b, Unit{}), v) : Bool}

def gen_table_read_in_place(t, i, b, v):
  match t:
    case TileTable.Leaf{_}:
      {==}
    case TileTable.Fork{lo, hi}:
      match b:
        case True{}:
          gen_table_read_in_place(hi, (i >> 1n : U32), U32.is_eq((i .&. 1 : U32), 1), v)
        case False{}:
          gen_table_read_in_place(lo, (i >> 1n : U32), U32.is_eq((i .&. 1 : U32), 1), v)

# Three out-edge lists: vertex 1 has 2 as a target and not 0, and past the table's end the fill (no targets) answers.
def gen_table_targets() -> TileTable.Tree<List<&2, U32>>:
  TileTable.from_list(~List<&2, U32>, [[1], [5, 2], [0]], Nil{})

law gen_table_read_entries:
  {[TileTopology.has_target(gen_table_targets(), 0, 1), TileTopology.has_target(gen_table_targets(), 1, 2), TileTopology.has_target(gen_table_targets(), 1, 0), TileTopology.has_target(gen_table_targets(), 2, 0), TileTopology.has_target(gen_table_targets(), 3, 0)] == [True{}, True{}, False{}, True{}, False{}] : List<&2, Bool>}

def gen_table_read_entries():
  {==}

# Savedata positions as the dump mod prints them, printf("%.2f") on glibc (goldens: Python's '%.2f', the same
# correctly rounded conversion): 1.005 is just below its tie, 0.125 an exact tie (to even), -2.675 just above.
law gen_centi_below_tie:
  {Centi.centi(F64Repr.F64{1072698490, 3779571220}, False{}) == 100 : U32}

def gen_centi_below_tie():
  {==}

law gen_centi_exact_tie:
  {Centi.centi(F64Repr.F64{1069547520, 0}, False{}) == 12 : U32}

def gen_centi_exact_tie():
  {==}

law gen_centi_negative:
  {Centi.centi(F64Repr.F64{3221579366, 1717986918}, False{}) == 4294967029 : U32}

def gen_centi_negative():
  {==}

# Decided candidates wait in scan order from the start seed, across the 2^32 wrap: from 4294967290 the order is
# 4294967295, 1, 3.
law search_scan_order_wraps:
  {SearchOrder.merged(~U32, ~SearchOrder.seed_itself, [3, 4294967295], [1], 4294967290) == [4294967295, 1, 3] : List<&2, U32>}

def search_scan_order_wraps():
  {==}

# A round's bins: the heaviest slot first, each to the least loaded bin, and the bins laid out heaviest first in the
# cube's order (leaf 1 to 7 of a row, then the next row; leaf 0 of a row stays empty).
law search_bins_one_slot_each:
  {SearchBins.placed_leaves([10, 300, 20, 300, 5]) == [4n, 1n, 3n, 2n, 5n] : List<&2, Nat>}

def search_bins_one_slot_each():
  {==}

law search_bins_rows_in_order:
  {SearchBins.placed_leaves([9, 8, 7, 6, 5, 4, 3, 2, 1, 50]) == [2n, 3n, 4n, 5n, 6n, 7n, 9n, 10n, 11n, 1n] : List<&2, Nat>}

def search_bins_rows_in_order():
  {==}

def search_bins_row_start(leaf: Nat) -> Bool:
  Nat.is_eq(Nat.mod(leaf, 8n), 0n)

# With more slots than bins, still no slot lands on leaf 0 of a row.
law search_bins_row_start_empty:
  {List.filter(~Nat, ~search_bins_row_start, SearchBins.placed_leaves(List.replicate(U32, 60n, 1))) == [] : List<&2, Nat>}

def search_bins_row_start_empty():
  {==}
