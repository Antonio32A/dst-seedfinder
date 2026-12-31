import Base
import ../../f32/ops.bend as F32Ops
import ./world.bend as TileWorld

# PolygonTilesWithinRadius (boostmap.cpp): the integer corners (x, y) of the polygon's float bounding box, x outer
# and y inner, with sqrtf((x - cx)^2 + (y - cy)^2) < radius and inside the polygon by the float winding number
# (per row, over the edges spanning it: the others add nothing).
# A tile is packed as x | y << 16, a run of tiles with one x and `count` consecutive y as x | y << 13 | count << 26
# (a column of a radius 20 disk has at most 40 tiles). A run with a coordinate past 8191 is one tile, x | y << 15 under
# two set bits, which no count reaches.

def pack(+x: U32, +y: U32) -> U32:
  (x .|. (y << 16n) : U32)

def unpack_x(+p: U32) -> U32:
  (p .&. 65535 : U32)

def unpack_y(+p: U32) -> U32:
  (p >> 16n : U32)

def run_of(+x: U32, +y: U32, +count: U32) -> U32:
  (x .|. (y << 13n) .|. (count << 26n) : U32)

def is_far(+x: U32, +y: U32) -> Bool:
  ((x .|. y : U32) > 8191 : U32)

def far_mark() -> U32:
  3221225472

def is_far_run(+run: U32) -> Bool:
  (run >= far_mark() : U32)

# The run of the one tile (x, y).
def tile_run(+x: U32, +y: U32) -> U32:
  Bool.pick(U32, is_far(x, y), (far_mark() .|. x .|. (y << 15n) : U32), run_of(x, y, 1))

def run_x(+run: U32) -> U32:
  Bool.pick(U32, is_far_run(run), (run .&. 32767 : U32), (run .&. 8191 : U32))

def run_y(+run: U32) -> U32:
  Bool.pick(U32, is_far_run(run), ((run >> 15n) .&. 32767 : U32), ((run >> 13n) .&. 8191 : U32))

def run_count(+run: U32) -> U32:
  Bool.pick(U32, is_far_run(run), 1, (run >> 26n : U32))

def is_left(+px: F32, +py: F32, +ax: F32, +ay: F32, +bx: F32, +by: F32) -> F32:
  ((bx - ax) * (py - ay) - (px - ax) * (by - ay) : F32)

# A polygon edge that spans a scan row (ay <= py < by upward, by <= py < ay downward): the only edges the winding
# number of a point on that row can count.
type Seg is Data:
  Seg{ax: F32, ay: F32, bx: F32, by: F32, up: Bool}

def crossing(+s: Seg, +px: F32, +py: F32, +wn: U32) -> U32:
  match s:
    case Seg{+ax, +ay, +bx, +by, +up}:
      match up:
        case True{}:
          (wn + Bool.to_u32((is_left(px, py, ax, ay, bx, by) > 0.0 : F32)) : U32)
        case False{}:
          (wn - Bool.to_u32((is_left(px, py, ax, ay, bx, by) < 0.0 : F32)) : U32)

def winding(segs: List<&2, Seg>, +px: F32, +py: F32, +wn: U32) -> U32:
  match segs:
    case Nil{}:
      wn
    case Con{+s, rest}:
      winding(rest, px, py, crossing(s, px, py, wn))

def seg_keep(spans: Bool, +s: Seg, tail: List<&2, Seg>) -> List<&2, Seg>:
  match spans:
    case True{}:
      s <> tail
    case False{}:
      tail

def spanning(+py: F32, a: TileWorld.Point, b: TileWorld.Point, tail: List<&2, Seg>) -> List<&2, Seg>:
  match a:
    case TileWorld.Point{+ax, +ay}:
      match b:
        case TileWorld.Point{+bx, +by}:
          +below = (ay <= py : F32)
          +up = below && (py < by : F32)
          +down = Bool.not(below) && (by <= py : F32)
          seg_keep(up || down, Seg{ax, ay, bx, by, up}, tail)

def row_loop(poly: List<&2, TileWorld.Point>, +first: TileWorld.Point, +prev: TileWorld.Point, +py: F32) -> List<&2, Seg>:
  match poly:
    case Nil{}:
      spanning(py, prev, first, Nil{})
    case Con{+q, rest}:
      spanning(py, prev, q, row_loop(rest, first, q, py))

# The edges of the polygon (in ring order, the closing edge last) that span row py.
def row_segs(poly: List<&2, TileWorld.Point>, +py: F32) -> List<&2, Seg>:
  match poly:
    case Nil{}:
      Nil{}
    case Con{+first, rest}:
      row_loop(rest, first, first, py)

type Box is Data:
  Box{minx: F32, maxx: F32, miny: F32, maxy: F32}

def grow(b: Box, p: TileWorld.Point) -> Box:
  match b:
    case Box{+minx, +maxx, +miny, +maxy}:
      match p:
        case TileWorld.Point{+x, +y}:
          Box{Bool.pick(F32, (x < minx : F32), x, minx), Bool.pick(F32, (maxx < x : F32), x, maxx),
            Bool.pick(F32, (y < miny : F32), y, miny), Bool.pick(F32, (maxy < y : F32), y, maxy)}

def bounds(poly: List<&2, TileWorld.Point>, b: Box) -> Box:
  match poly:
    case Nil{}:
      b
    case Con{+p, rest}:
      bounds(rest, grow(b, p))

def max_float() -> F32:
  F32Ops.from_bits(2139095039)

# (uint32_t)(int64_t)v: truncation toward zero, modulo 2^32.
def trunc_wrap(+v: F32) -> U32:
  Bool.pick(U32, (v < 0.0 : F32), (0 - F32.to_u32((0.0 - v : F32)) : U32), F32.to_u32(v))

type Disk is Data:
  Disk{cx: F32, cy: F32, radius: F32}

def near(+d: Disk, +x: U32, +y: U32) -> Bool:
  match d:
    case Disk{+cx, +cy, +radius}:
      +dx = (U32.to_f32(x) - cx : F32)
      +dy = (U32.to_f32(y) - cy : F32)
      (F32.sqrt((dx * dx + dy * dy : F32)) < radius : F32)

def add_if(hit: Bool, +p: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match hit:
    case False{}:
      acc
    case True{}:
      p <> acc

def inside(close: Bool, +segs: List<&2, Seg>, +x: U32, +y: U32) -> Bool:
  match close:
    case False{}:
      False{}
    case True{}:
      U32.is_ne(winding(segs, U32.to_f32(x), U32.to_f32(y), 0), 0)

def tile_runs(n: Nat, +x: U32, +y: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      acc
    case 1n+p:
      tile_runs(p, x, (y + 1 : U32), tile_run(x, y) <> acc)

def close_by(far: Bool, +open: U32, +x: U32, +y: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match far:
    case False{}:
      add_if(U32.is_ne(open, 0), run_of(x, (y - open : U32), open), acc)
    case True{}:
      tile_runs(U32.to_nat(open), x, (y - open : U32), acc)

# Closes the run of the `open` tiles before row y, if there are any.
def close_run(+open: U32, +x: U32, +y: U32, acc: List<&2, U32>) -> List<&2, U32>:
  close_by(is_far(x, y), open, x, y, acc)

def step_run(hit: Bool, +open: U32, +x: U32, +y: U32, acc: List<&2, U32>) -> U32 & List<&2, U32>:
  match hit:
    case True{}:
      ((open + 1 : U32), acc)
    case False{}:
      (0, close_run(open, x, y, acc))

# The runs of column x from row y on in front of `got`'s, the last one first; `got` starts with the open run's length.
def column(rows: List<&2, List<&2, Seg>>, go: Bool, +d: Disk, +maxy: F32, +x: U32, +y: U32, got: U32 & List<&2, U32>) -> List<&2, U32>:
  match rows:
    case Nil{}:
      (+open, acc) = got
      close_run(open, x, y, acc)
    case Con{+segs, rest}:
      match go:
        case False{}:
          (+open, acc) = got
          close_run(open, x, y, acc)
        case True{}:
          (+open, acc) = got
          column(rest, (U32.to_f32((y + 1 : U32)) < maxy : F32), d, maxy, x, (y + 1 : U32), step_run(inside(near(d, x, y), segs, x, y), open, x, y, acc))

def columns(n: Nat, go: Bool, +rows: List<&2, List<&2, Seg>>, +d: Disk, +b: Box, +x: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      acc
    case 1n+p:
      match go:
        case False{}:
          acc
        case True{}:
          match b:
            case Box{_, +maxx, +miny, +maxy}:
              +y0 = trunc_wrap(miny)
              columns(p, (U32.to_f32((x + 1 : U32)) < maxx : F32), rows, d, b, (x + 1 : U32),
                column(rows, (U32.to_f32(y0) < maxy : F32), d, maxy, x, y0, (0, acc)))

# Per scan row y0, y0 + 1, ... below maxy, the polygon edges spanning it.
def rows_of(n: Nat, go: Bool, +poly: List<&2, TileWorld.Point>, +maxy: F32, +y: U32) -> List<&2, List<&2, Seg>>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      match go:
        case False{}:
          Nil{}
        case True{}:
          row_segs(poly, U32.to_f32(y)) <> rows_of(p, (U32.to_f32((y + 1 : U32)) < maxy : F32), poly, maxy, (y + 1 : U32))

# Packed runs in scan order and the number of their tiles.
type Counted is Data:
  Counted{runs: List<&2, U32>, count: U32}

def run_tiles(n: Nat, +tile: U32, tail: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      tail
    case 1n+p:
      tile <> run_tiles(p, (tile + pack(0, 1) : U32), tail)

def tiles_from(runs: List<&2, U32>) -> List<&2, U32>:
  match runs:
    case Nil{}:
      Nil{}
    case Con{+run, rest}:
      run_tiles(U32.to_nat(run_count(run)), pack(run_x(run), run_y(run)), tiles_from(rest))

# The packed tiles in scan order.
def tiles_of(c: Counted) -> List<&2, U32>:
  match c:
    case Counted{runs, _}:
      tiles_from(runs)

def counted_reverse(runs: List<&2, U32>, acc: List<&2, U32>, +n: U32) -> Counted:
  match runs:
    case Nil{}:
      Counted{acc, n}
    case Con{+run, rest}:
      counted_reverse(rest, run <> acc, (n + run_count(run) : U32))

def scan(+poly: List<&2, TileWorld.Point>, +d: Disk, b: Box) -> Counted:
  match b:
    case Box{+minx, +maxx, +miny, +maxy}:
      +x0 = trunc_wrap(minx)
      +y0 = trunc_wrap(miny)
      +rows = rows_of(U32.to_nat(65536), (U32.to_f32(y0) < maxy : F32), poly, maxy, y0)
      counted_reverse(columns(U32.to_nat(65536), (U32.to_f32(x0) < maxx : F32), rows, d, Box{minx, maxx, miny, maxy}, x0, Nil{}), Nil{}, 0)

# PolygonTilesWithinRadius(poly, (cx, cy), radius) as counted runs.
def within_radius(+poly: List<&2, TileWorld.Point>, +cx: F32, +cy: F32, +radius: F32) -> Counted:
  match poly:
    case Nil{}:
      Counted{Nil{}, 0}
    case Con{_, _}:
      scan(poly, Disk{cx, cy, radius}, bounds(poly, Box{max_float(), (0.0 - max_float() : F32), max_float(), (0.0 - max_float() : F32)}))

# SiteTiles / SitePoints with its size (GetSiteArea) as counted runs: the site's polygon within radius 20 of the site.
def counted_site_tiles(s: TileWorld.Site) -> Counted:
  match s:
    case TileWorld.Site{_, +x, +y, _, _, +polygon}:
      within_radius(polygon, x, y, 20.0)

# SiteTiles / SitePoints as packed tiles.
def site_tiles(s: TileWorld.Site) -> List<&2, U32>:
  tiles_of(counted_site_tiles(s))
