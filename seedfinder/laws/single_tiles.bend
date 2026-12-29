import Base
import ../worldsim/grid.bend as Grid
import ../worldsim/points.bend as Points

def cells_from(n: Nat, got: Grid.Grid & U32, +i: U32) -> List<&2, U32>:
  match n:
    case 0n:
      (_, _) = got
      Nil{}
    case 1n+p:
      (g, +v) = got
      v <> cells_from(p, Grid.get(g, (i + 1 : U32)), (i + 1 : U32))

def cells_of(g: Grid.Grid) -> List<&2, U32>:
  match g:
    case Grid.Grid{cells, +w, +h}:
      cells_from(U32.to_nat((w * h : U32)), Grid.get(Grid.Grid{cells, w, h}, 0), 0)

def filled(xs: List<&2, U32>, g: Grid.Grid, +i: U32) -> Grid.Grid:
  match xs:
    case Nil{}:
      g
    case Con{+x, rest}:
      filled(rest, Grid.put(g, i, x), (i + 1 : U32))

# The game's order: x outer, y inner, every interior cell looking at its four neighbours.
def plain_column(n: Nat, g: Grid.Grid, +i: U32, +w: U32) -> Grid.Grid:
  match n:
    case 0n:
      g
    case 1n+p:
      plain_column(p, Points.replace_cell(Points.around_c(Grid.get(g, i), i, w), i), (i + w : U32), w)

def plain_columns(n: Nat, g: Grid.Grid, +i: U32, +w: U32, +rows: Nat) -> Grid.Grid:
  match n:
    case 0n:
      g
    case 1n+p:
      plain_columns(p, plain_column(rows, g, i, w), (i + 1 : U32), w, rows)

def plain(g: Grid.Grid) -> Grid.Grid:
  match g:
    case Grid.Grid{cells, +w, +h}:
      plain_columns(Nat.sub(U32.to_nat(w), 2n), Grid.Grid{cells, w, h}, (w + 1 : U32), w, Nat.sub(U32.to_nat(h), 2n))

# Land (6, 7) or sea (201, 202) with flags of its own.
def mixed_cell(+r: U32) -> U32:
  Grid.cell((6 + (r .&. 1) + ((r >> 1n) .&. 1) * 195 : U32), ((r >> 2n) .&. 1 : U32))

def mixed_cells(n: Nat, +r: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      mixed_cell((r >> 16n : U32)) <> mixed_cells(p, (r * 1103515245 + 12345 : U32))

def mixed(+seed: U32, +w: U32, +h: U32) -> Grid.Grid:
  filled(mixed_cells(U32.to_nat((w * h : U32)), seed), Grid.new(w, h, 0), 0)

def replaced_mixed(+seed: U32, +w: U32, +h: U32) -> List<&2, U32>:
  cells_of(Points.replace_single_non_land(mixed(seed, w, h)))

def plain_mixed(+seed: U32, +w: U32, +h: U32) -> List<&2, U32>:
  cells_of(plain(mixed(seed, w, h)))

law single_tiles_replaced_as_column_by_column:
  {[replaced_mixed(5092, 9, 8), replaced_mixed(762, 8, 9), replaced_mixed(1072, 12, 6), replaced_mixed(3899, 3, 9), replaced_mixed(510, 9, 3)]
    == [plain_mixed(5092, 9, 8), plain_mixed(762, 8, 9), plain_mixed(1072, 12, 6), plain_mixed(3899, 3, 9), plain_mixed(510, 9, 3)] : List<&2, List<&2, U32>>}

def single_tiles_replaced_as_column_by_column():
  {==}

law maps_without_interior_stay:
  {[replaced_mixed(1, 7, 1), replaced_mixed(2, 1, 7), replaced_mixed(3, 2, 5), replaced_mixed(4, 5, 2), replaced_mixed(5, 1, 1)]
    == [mixed_cells(7n, 1), mixed_cells(7n, 2), mixed_cells(10n, 3), mixed_cells(10n, 4), mixed_cells(1n, 5)] : List<&2, List<&2, U32>>}

def maps_without_interior_stay():
  {==}

# A lone land tile in the sea and a hole in the land take their left neighbour's tile and keep their own flags; the same
# on the map's edge stays.
law single_tiles_keep_their_flags:
  {cells_of(Points.replace_single_non_land(filled([
      201, 201, 201, 6, 6, 6,
      202, 65542, 201, 7, 65737, 6,
      201, 201, 201, 6, 6, 201], Grid.new(6, 3, 0), 0)))
    == [
      201, 201, 201, 6, 6, 6,
      202, 65738, 201, 7, 65543, 6,
      201, 201, 201, 6, 6, 201] : List<&2, U32>}

def single_tiles_keep_their_flags():
  {==}
