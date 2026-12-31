import Base
import ../f64/repr.bend as F64Repr
import ../f64/arith.bend as F64Arith
import ../f64/cmp.bend as F64Cmp
import ../f32/ops.bend as F32Ops
import ../data/blob.bend as Blob
import ../data/constants.bend as Constants
import ../data/enums.bend as Enums
import ../data/ocean.bend as OceanData
import ../data/ocean_convert.bend as OceanConvertData
import ../worldsim/grid.bend as Grid
import ../worldsim/tiles/groups.bend as TileGroups
import ./convert_plane.bend as ConvertPlane
import ./convert_fills.bend as ConvertFills

# Ocean_ConvertImpassibleToWater's do_blend: three WorldSim:GenerateBlendedMap calls (encode.cpp: each tile's level
# as a float, a horizontal then a vertical pass of the float kernel, zero padding, sums in tap order) and the tile
# choice per ocean or impassable tile. All sums are of non-negative terms from +0, so a zero term or a tap past the
# map adds exactly nothing. The levels compare as doubles: (double)float is exact, the edge falloff is a multiple of
# 1/4, so every product is exact.
#
# The blend array holds, N = w * h cells each: the g and el results and the pass buffer, then the block planes, the
# kernel, a tile -> level table and a zero cell. A map's source is written where its result goes: the vertical pass
# reads the pass buffer alone, and writes every block with a nonzero source. The cm map is made in g's place and moved
# to an array of its own, as one block for all five would take twice the memory on a map thousands of tiles wide.

type Level is Data:
  Level{tile: U32, bits: U32}

def f32_bits_of(bits: U32 & U32) -> U32:
  (+hi, +lo) = bits
  F64Repr.to_f32_bits(F64Repr.F64{hi, lo})

def level_row(+row: List<&2, U32>) -> Level:
  Level{Blob.at(row, 0), f32_bits_of(Blob.f64(row, 1))}

def el_rows(n: Nat, +i: U32) -> List<&2, Level>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      level_row(OceanData.config_ellevels(i)) <> el_rows(p, (i + 1 : U32))

# A map's (tile, level) rows in table order (a later duplicate overrides an earlier one, as GenerateBlendedMap's
# unordered_map does) and its default level, as F32 bits.
type Levels is Data:
  Levels{rows: List<&2, Level>, fallback: U32}

def el_levels() -> Levels:
  Levels{el_rows(U32.to_nat(OceanData.config_ellevels_count()), 0), f32_bits_of(OceanConvertData.el_default())}

def cm_levels() -> Levels:
  Levels{[Level{OceanConvertData.cm_level_tile(), f32_bits_of(OceanConvertData.cm_level_value())}], f32_bits_of(OceanConvertData.cm_default())}

def g_levels() -> Levels:
  Levels{[Level{OceanConvertData.g_level_tile(), f32_bits_of(OceanConvertData.g_level_value())}], f32_bits_of(OceanConvertData.g_default())}

def g_base(+n: U32) -> U32:
  0

def el_base(+n: U32) -> U32:
  n

def tmp_base(+n: U32) -> U32:
  (2 * n : U32)

def zero_go(n: Nat, a: Array<U32>, +i: U32) -> Array<U32>:
  match n:
    case 0n:
      a
    case 1n+p:
      a[i] <- 0
      zero_go(p, a, (i + 1 : U32))

def fill_go(n: Nat, a: Array<U32>, +i: U32, +v: U32) -> Array<U32>:
  match n:
    case 0n:
      a
    case 1n+p:
      a[i] <- v
      fill_go(p, a, (i + 1 : U32), v)

def lut_rows(rows: List<&2, Level>, o: Array<U32>, +lut: U32) -> Array<U32>:
  match rows:
    case Nil{}:
      o
    case Con{Level{+t, +bits}, rest}:
      o[(lut + (t .&. 65535) : U32)] <- bits
      lut_rows(rest, o, lut)

# The tile -> level table (65536 entries from `lut` on) of a map.
def lut_fill(o: Array<U32>, +lut: U32, +l: Levels) -> Array<U32>:
  match l:
    case Levels{+rows, +fallback}:
      lut_rows(rows, fill_go(65536n, o, lut, fallback), lut)

def source_level(got: Array<U32> & U32, cells: Array<U32>, +at: U32) -> Array<U32> & Array<U32>:
  (o, +v) = got
  o[at] <- v
  (cells, o)

def source_cell(got: Array<U32> & U32, o: Array<U32>, +at: U32, +lut: U32) -> Array<U32> & Array<U32>:
  (cells, +v) = got
  source_level(o[(lut + Grid.tile_of(v) : U32)], cells, at)

def source_go(n: Nat, got: Array<U32> & Array<U32>, +i: U32, +base: U32, +lut: U32) -> Array<U32> & Array<U32>:
  match n:
    case 0n:
      got
    case 1n+p:
      (cells, o) = got
      source_go(p, source_cell(cells[i], o, (base + i : U32), lut), (i + 1 : U32), base, lut)

# The kernel, first tap first.
type Taps is Data:
  Taps{w0: F32, w1: F32, w2: F32, w3: F32, w4: F32, w5: F32, w6: F32, w7: F32, w8: F32, w9: F32, w10: F32, w11: F32, w12: F32, w13: F32, w14: F32}

def weight(+c: U32) -> F32:
  F32Ops.from_bits(Constants.blur_weight(c))

def taps() -> Taps:
  Taps{weight(0), weight(1), weight(2), weight(3), weight(4), weight(5), weight(6), weight(7), weight(8), weight(9), weight(10), weight(11), weight(12), weight(13), weight(14)}

def added(got: Array<U32> & U32, +s: F32, +w: F32) -> Array<U32> & F32:
  (a, +v) = got
  (a, F32Ops.add(s, F32Ops.mul(w, F32Ops.from_bits(v))))

def tapped(got: Array<U32> & F32, +at: U32, +w: F32) -> Array<U32> & F32:
  (a, +s) = got
  added(a[at], s, w)

def stored(got: Array<U32> & F32, +at: U32) -> Array<U32>:
  (a, +s) = got
  a[at] <- F32Ops.bits(s)

# The kernel's sum over the cells at, at + step, ..
def summed(a: Array<U32>, +t: Taps, +at: U32, +step: U32) -> Array<U32> & F32:
  match t:
    case Taps{+w0, +w1, +w2, +w3, +w4, +w5, +w6, +w7, +w8, +w9, +w10, +w11, +w12, +w13, +w14}:
      s0 = tapped((a, 0.0), at, w0)
      s1 = tapped(s0, (at + step : U32), w1)
      s2 = tapped(s1, (at + 2 * step : U32), w2)
      s3 = tapped(s2, (at + 3 * step : U32), w3)
      s4 = tapped(s3, (at + 4 * step : U32), w4)
      s5 = tapped(s4, (at + 5 * step : U32), w5)
      s6 = tapped(s5, (at + 6 * step : U32), w6)
      s7 = tapped(s6, (at + 7 * step : U32), w7)
      s8 = tapped(s7, (at + 8 * step : U32), w8)
      s9 = tapped(s8, (at + 9 * step : U32), w9)
      s10 = tapped(s9, (at + 10 * step : U32), w10)
      s11 = tapped(s10, (at + 11 * step : U32), w11)
      s12 = tapped(s11, (at + 12 * step : U32), w12)
      s13 = tapped(s12, (at + 13 * step : U32), w13)
      tapped(s13, (at + 14 * step : U32), w14)

def sum_run(n: Nat, a: Array<U32>, +t: Taps, +at: U32, +step: U32, +out: U32) -> Array<U32>:
  match n:
    case 0n:
      a
    case 1n+p:
      sum_run(p, stored(summed(a, t, at, step), out), t, (at + 1 : U32), step, (out + 1 : U32))

def half() -> U32:
  (OceanConvertData.kernel_size() >> 1n : U32)

# One blur: map size, words per mask row, and the source, pass-buffer, result, kernel and zero cell bases in the
# blend array.
type Blur is Data:
  Blur{w: U32, h: U32, ww: U32, src: U32, tmp: U32, out: U32, kernel: U32, zero: U32}

def min_u32(+a: U32, +b: U32) -> U32:
  Bool.pick(U32, (b < a : U32), b, a)

def edge_weighted(got: Array<U32> & U32, +s: F32, +at: U32) -> Array<U32> & F32:
  (a, +w) = got
  added(a[at], s, F32Ops.from_bits(w))

# `summed` for a kernel reaching over the map's edge: its taps are places p, p + 1, .. of a line of `size` cells, and
# one outside the line reads the zero cell.
def edge_summed(n: Nat, got: Array<U32> & F32, +b: Blur, +c: U32, +p: U32, +size: U32, +at: U32, +step: U32) -> Array<U32> & F32:
  match n:
    case 0n:
      got
    case 1n+k:
      (a, +s) = got
      match b:
        case Blur{_, _, _, _, _, _, +kernel, +zero}:
          +tap = Bool.pick(U32, (p < size : U32), at, zero)
          edge_summed(k, edge_weighted(a[(kernel + c : U32)], s, tap), b, (c + 1 : U32), (p + 1 : U32), size, (at + step : U32), step)

# `sum_run` with the edge cells' sums; `across`: the cells follow each other on one line, else they start lines of their own.
def edge_run(n: Nat, a: Array<U32>, +b: Blur, +across: Bool, +p: U32, +size: U32, +at: U32, +step: U32, +out: U32) -> Array<U32>:
  match n:
    case 0n:
      a
    case 1n+k:
      cell = edge_summed(U32.to_nat(OceanConvertData.kernel_size()), (a, 0.0), b, 0, p, size, at, step)
      edge_run(k, stored(cell, out), b, across, (p + Bool.to_u32(across) : U32), size, (at + 1 : U32), step, (out + 1 : U32))

def block_run(inside: Bool, a: Array<U32>, +t: Taps, +b: Blur, +across: Bool, +k: U32, +p: U32, +size: U32, +at: U32, +step: U32, +out: U32) -> Array<U32>:
  match inside:
    case True{}:
      sum_run(U32.to_nat(k), a, t, at, step, out)
    case False{}:
      edge_run(U32.to_nat(k), a, b, across, p, size, at, step, out)

# Whether the kernels around the cells from .. from + k - 1 stay within a line of `size` cells.
def interior(+from: U32, +k: U32, +size: U32) -> Bool:
  (from >= half() : U32) && ((from + k + half() : U32) <= size : U32)

def block_cells(+w: U32, +j: U32) -> U32:
  min_u32((w - j * 32 : U32), 32)

def hblock(o: Array<U32>, +t: Taps, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  match b:
    case Blur{+w, _, _, +src, +tmp, _, _, _}:
      +x = (j * 32 : U32)
      +k = block_cells(w, j)
      +p = (x - half() : U32)
      block_run(interior(x, k, w), o, t, b, True{}, k, p, w, (src + y * w + p : U32), 1, (tmp + y * w + x : U32))

def vblock(o: Array<U32>, +t: Taps, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  match b:
    case Blur{+w, +h, _, _, +tmp, +out, _, _}:
      +x = (j * 32 : U32)
      +p = (y - half() : U32)
      block_run(interior(y, 1, h), o, t, b, False{}, block_cells(w, j), p, h, (tmp + p * w + x : U32), w, (out + y * w + x : U32))

def cblock(o: Array<U32>, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  match b:
    case Blur{+w, _, _, _, +tmp, _, _, _}:
      zero_go(U32.to_nat(block_cells(w, j)), o, (tmp + y * w + j * 32 : U32))

# kind 0: the horizontal pass of the block's cells, 1: the vertical pass, 2: clear the block's pass buffer.
def block(+kind: U32, o: Array<U32>, +t: Taps, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  match kind:
    case 0:
      hblock(o, t, b, y, j)
    case 1:
      vblock(o, t, b, y, j)
    case _:
      cblock(o, b, y, j)

def block_if(hit: Bool, o: Array<U32>, +kind: U32, +t: Taps, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  match hit:
    case True{}:
      block(kind, o, t, b, y, j)
    case False{}:
      o

def block_read(got: Array<U32> & U32, +kind: U32, +t: Taps, +b: Blur, +y: U32, +j: U32) -> Array<U32>:
  (o, +m) = got
  block_if(U32.is_ne(m, 0), o, kind, t, b, y, j)

def blocks_go(n: Nat, o: Array<U32>, +kind: U32, +t: Taps, +b: Blur, +mask: U32, +y: U32, +j: U32) -> Array<U32>:
  match n:
    case 0n:
      o
    case 1n+p:
      match b:
        case Blur{_, _, +ww, _, _, _, _, _}:
          +wrap = U32.is_eq((j + 1 : U32), ww)
          done = block_read(o[(mask + y * ww + j : U32)], kind, t, b, y, j)
          blocks_go(p, done, kind, t, b, mask, Bool.pick(U32, wrap, (y + 1 : U32), y), Bool.pick(U32, wrap, 0, (j + 1 : U32)))

def fork_depth() -> Nat:
  5n

def blocks_leaf(got: Array<U32> & Array<U32>, +kind: U32, +t: Taps, +b: Blur, +mask: U32, +y: U32, +rows: U32) -> Array<U32>:
  (o, other) = got
  match b:
    case Blur{_, _, +ww, _, _, _, _, _}:
      Array.join(U32, blocks_go(U32.to_nat((rows * ww : U32)), o, kind, t, b, mask, y, 0), other)

# The block op for every 32-cell block whose word in the mask plane at `mask` is nonzero, rows split over a balanced
# fork tree sharing the blend array (each leaf writes only its own rows).
def blocks_par(+d: Nat, got: Array<U32> & Array<U32>, +kind: U32, +t: Taps, +b: Blur, +mask: U32, +y: U32, +rows: U32) -> Array<U32>:
  match d:
    case 0n:
      blocks_leaf(got, kind, t, b, mask, y, rows)
    case 1n+p:
      (l, r) = got
      +half = (rows >> 1n : U32)
      top bottom = blocks_par(p, Array.fork(U32, l), kind, t, b, mask, y, half) blocks_par(p, Array.fork(U32, r), kind, t, b, mask, (y + half : U32), (rows - half : U32))
      Array.join(U32, top, bottom)

def blocks(o: Array<U32>, +kind: U32, +t: Taps, +b: Blur, +mask: U32) -> Array<U32>:
  match b:
    case Blur{_, +h, _, _, _, _, _, _}:
      blocks_par(fork_depth(), Array.fork(U32, o), kind, t, b, mask, 0, h)

def plane_at(+n: U32, +g: ConvertPlane.Geo, +k: U32) -> U32:
  (3 * n + ConvertPlane.base(g, k) : U32)

def kernel_base(+n: U32, +g: ConvertPlane.Geo) -> U32:
  plane_at(n, g, 4)

def put_kernel(n: Nat, o: Array<U32>, +at: U32, +c: U32) -> Array<U32>:
  match n:
    case 0n:
      o
    case 1n+p:
      o[(at + c : U32)] <- Constants.blur_weight(c)
      put_kernel(p, o, at, (c + 1 : U32))

def lut_base(+n: U32, +g: ConvertPlane.Geo) -> U32:
  (kernel_base(n, g) + OceanConvertData.kernel_size() : U32)

def zero_slot(+n: U32, +g: ConvertPlane.Geo) -> U32:
  (lut_base(n, g) + 65536 : U32)

def blurred(got: Array<U32> & Array<U32>, +w: U32, +h: U32, +out: U32, +t: Taps) -> Array<U32> & Array<U32>:
  (cells, o) = got
  +n = (w * h : U32)
  +g = ConvertPlane.geo(w, h)
  +b = {Blur{w, h, ConvertPlane.words_of(w), out, tmp_base(n), out, kernel_base(n, g), zero_slot(n, g)} : Blur}
  +z = plane_at(n, g, 0)
  +mh = plane_at(n, g, 1)
  +mv = plane_at(n, g, 2)
  spread = ConvertPlane.word_spread(ConvertPlane.nonzero(o, g, z, out), g, mh, z)
  reached = ConvertPlane.vspread(spread, g, mv, mh, plane_at(n, g, 3), half())
  (cells, blocks(blocks(blocks(reached, 0, t, b, mh), 1, t, b, mv), 2, t, b, mh))

# GenerateBlendedMap(kernelSize, sigma, levels, default) into the blend array from `out` on. Only the blocks within
# half the kernel (< 32) of a nonzero source are summed (the others are exactly zero).
def blend_map(got: Array<U32> & Array<U32>, +w: U32, +h: U32, +l: Levels, +out: U32) -> Array<U32> & Array<U32>:
  (cells, o) = got
  +n = (w * h : U32)
  +g = ConvertPlane.geo(w, h)
  +lut = lut_base(n, g)
  blurred(source_go(U32.to_nat(n), (cells, lut_fill(o, lut, l)), 0, out, lut), w, h, out, taps())

def blank(+size: U32) -> Array<U32>:
  Grid.alloc(Grid.depth(size), 0)

# The three blended maps of do_blend as F32 bits: cm (OCEAN_BRINEPOOL) from 0 in its own array, in the blend array g
# (OCEAN_HAZARDOUS) from g_base and el (ellevels) from el_base.
type Maps is Type:
  Maps{cm: Array<U32>, o: Array<U32>}

def maps_done(got: Array<U32> & Array<U32>, cm: Array<U32>, +w: U32, +h: U32) -> Grid.Grid & Maps:
  (cells, o) = got
  (Grid.Grid{cells, w, h}, Maps{cm, o})

def after_cm(got: Array<U32> & Array<U32>, cells: Array<U32>, +w: U32, +h: U32) -> Grid.Grid & Maps:
  (o, cm) = got
  +n = (w * h : U32)
  maps_done(blend_map(blend_map((cells, o), w, h, g_levels(), g_base(n)), w, h, el_levels(), el_base(n)), cm, w, h)

def cm_moved(got: Array<U32> & Array<U32>, +w: U32, +h: U32) -> Grid.Grid & Maps:
  (cells, o) = got
  +n = (w * h : U32)
  after_cm(Grid.copy_loop(U32.to_nat(n), o[g_base(n)], 0, blank(n)), cells, w, h)

def maps(g: Grid.Grid) -> Grid.Grid & Maps:
  match g:
    case Grid.Grid{cells, +w, +h}:
      +n = (w * h : U32)
      +geo = ConvertPlane.geo(w, h)
      o = put_kernel(U32.to_nat(OceanConvertData.kernel_size()), blank((zero_slot(n, geo) + 1 : U32)), kernel_base(n, geo), 0)
      cm_moved(blend_map((cells, o), w, h, cm_levels(), g_base(n)), w, h)

def is_sea(+tile: U32) -> Bool:
  TileGroups.is_ocean(tile) || U32.is_eq(tile, Enums.tile_impassable())

def hash_go(n: Nat, got: Array<U32> & U32, +i: U32, +acc: Grid.Hash) -> Array<U32> & Grid.Hash:
  match n:
    case 0n:
      (o, _) = got
      (o, acc)
    case 1n+p:
      (o, +v) = got
      hash_go(p, o[(i + 1 : U32)], (i + 1 : U32), Grid.fnv_u32(acc, v))

# FNV-1a 64 over the F32 bits of the n cells from `base` on (the oracle's `oblend` hash).
def map_hash(o: Array<U32>, +base: U32, +n: U32) -> Array<U32> & Grid.Hash:
  hash_go(U32.to_nat(n), o[base], base, Grid.fnv_offset())

def cm_hashed(got: Array<U32> & Grid.Hash, o: Array<U32>) -> Maps & Grid.Hash:
  (cm, +h) = got
  (Maps{cm, o}, h)

def cm_hash(m: Maps, +n: U32) -> Maps & Grid.Hash:
  match m:
    case Maps{cm, o}:
      cm_hashed(map_hash(cm, 0, n), o)

def o_hashed(got: Array<U32> & Grid.Hash, cm: Array<U32>) -> Maps & Grid.Hash:
  (o, +h) = got
  (Maps{cm, o}, h)

def g_hash(m: Maps, +n: U32) -> Maps & Grid.Hash:
  match m:
    case Maps{cm, o}:
      o_hashed(map_hash(o, g_base(n), n), cm)

def el_hash(m: Maps, +n: U32) -> Maps & Grid.Hash:
  match m:
    case Maps{cm, o}:
      o_hashed(map_hash(o, el_base(n), n), cm)

def smallest_above(+t: F64Repr.F64) -> F32:
  +r = F64Repr.to_f32_bits(t)
  F32Ops.from_bits(Bool.pick(U32, F64Cmp.gt(F64Repr.from_f32_bits(r), t), r, (r + 1 : U32)))

def f64_of(bits: U32 & U32) -> F64Repr.F64:
  (+hi, +lo) = bits
  F64Repr.F64{hi, lo}

# The first F32 above final_level_shallow and final_level_medium (a non-negative float is above the double level
# exactly when it is at least that float).
type Rule is Data:
  Rule{shallow: F32, medium: F32, coral_hi: U32, coral_lo: U32, grave_hi: U32, grave_lo: U32, zero_grave: Bool}

def rule_of(+coral: F64Repr.F64, +grave: F64Repr.F64) -> Rule:
  match coral grave:
    case F64Repr.F64{+ch, +cl} F64Repr.F64{+gh, +gl}:
      Rule{smallest_above(f64_of(OceanConvertData.final_level_shallow())), smallest_above(f64_of(OceanConvertData.final_level_medium())),
        ch, cl, gh, gl, F64Cmp.gt(F64Repr.zero(), grave)}

def rule() -> Rule:
  rule_of(f64_of(OceanConvertData.final_level_coral()), f64_of(OceanConvertData.final_level_grave()))

def between(inside: Bool, +edge: U32, +near: U32, +far: U32) -> F64Repr.F64:
  match inside:
    case True{}:
      F64Arith.div(F64Repr.from_i32((edge - near : U32)), F64Repr.from_i32((far - near : U32)))
    case False{}:
      Bool.pick(F64Repr.F64, (edge >= far : U32), F64Repr.one(), F64Repr.zero())

# getEdgeFalloff(x, y, w, h, WARN_RANGE + near, WARN_RANGE + far, low, high): math.clamp(dist, 0.0, 1.0) answers
# 1.0 from the far edge distance on (an integer quotient of at least 1) and 0.0 up to the near one.
def falloff(+x: U32, +y: U32, +w: U32, +h: U32) -> F64Repr.F64:
  +edge = min_u32(min_u32(x, (w - x : U32)), min_u32(y, (h - y : U32)))
  +near = (OceanConvertData.warn_range() + OceanConvertData.falloff_near() : U32)
  +far = (OceanConvertData.warn_range() + OceanConvertData.falloff_far() : U32)
  +low = f64_of(OceanConvertData.falloff_low())
  +high = f64_of(OceanConvertData.falloff_high())
  F64Arith.add(F64Arith.mul(F64Arith.sub(high, low), between((edge > near : U32) && (edge < far : U32), edge, near, far)), low)

def scaled_above(+level: F32, +x: U32, +y: U32, +w: U32, +h: U32, +t: F64Repr.F64) -> Bool:
  F64Cmp.gt(F64Arith.mul(F32Ops.to_f64(level), falloff(x, y, w, h)), t)

def deep_route(zero: Bool, +gl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> Bool:
  match zero:
    case True{}:
      match r:
        case Rule{_, _, _, _, _, _, +zero_grave}:
          zero_grave
    case False{}:
      match r:
        case Rule{_, _, _, _, +gh, +glo, _}:
          scaled_above(gl, x, y, w, h, F64Repr.F64{gh, glo})

def brine_route(brine: Bool, +cl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> Bool:
  match brine:
    case True{}:
      match r:
        case Rule{_, _, +ch, +clo, _, _, _}:
          scaled_above(cl, x, y, w, h, F64Repr.F64{ch, clo})
    case False{}:
      False{}

def shallow_route(waterlog: Bool, +tile: U32, +cl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> U32:
  match waterlog:
    case True{}:
      tile
    case False{}:
      +brine = brine_route(U32.is_eq(tile, Enums.tile_ocean_brinepool()), cl, r, x, y, w, h)
      Bool.pick(U32, brine, tile, Enums.tile_ocean_coastal())

def medium_route(medium: Bool, +gl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> U32:
  match medium:
    case True{}:
      Enums.tile_ocean_swell()
    case False{}:
      +hit = deep_route(U32.is_eq(F32Ops.bits(gl), 0), gl, r, x, y, w, h)
      Bool.pick(U32, hit, Enums.tile_ocean_hazardous(), Enums.tile_ocean_rough())

def level_route(shallow: Bool, +tile: U32, +el: F32, +cl: F32, +gl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> U32:
  match shallow:
    case True{}:
      shallow_route(U32.is_eq(tile, Enums.tile_ocean_waterlog()), tile, cl, r, x, y, w, h)
    case False{}:
      match r:
        case Rule{_, +medium, _, _, _, _, _}:
          medium_route(F32Ops.le(medium, el), gl, r, x, y, w, h)

# The do_blend loop's tile for an ocean or impassable tile with blended levels el, cm and g at (x, y).
def blended_tile(+tile: U32, +el: F32, +cl: F32, +gl: F32, +r: Rule, +x: U32, +y: U32, +w: U32, +h: U32) -> U32:
  match r:
    case Rule{+shallow, _, _, _, _, _, _}:
      level_route(F32Ops.le(shallow, el), tile, el, cl, gl, r, x, y, w, h)

type Spot is Data:
  Spot{i: U32, x: U32, y: U32, w: U32, h: U32, n: U32}

def spot_next(+s: Spot) -> Spot:
  match s:
    case Spot{+i, +x, +y, +w, +h, +n}:
      +last = U32.is_eq((x + 1 : U32), w)
      Spot{(i + 1 : U32), Bool.pick(U32, last, 0, (x + 1 : U32)), Bool.pick(U32, last, (y + 1 : U32), y), w, h, n}

type Route is Type:
  Route{cells: Array<U32>, maps: Maps}

def with_g(got: Array<U32> & U32, cells: Array<U32>, cm: Array<U32>, +v: U32, +el: F32, +cl: F32, +s: Spot, +r: Rule) -> Route:
  (o, +gl) = got
  match s:
    case Spot{+i, +x, +y, +w, +h, _}:
      cells[i] <- ConvertFills.set_tile(blended_tile(Grid.tile_of(v), el, cl, F32Ops.from_bits(gl), r, x, y, w, h), v)
      Route{cells, Maps{cm, o}}

def with_cm(got: Array<U32> & U32, cells: Array<U32>, o: Array<U32>, +v: U32, +el: F32, +s: Spot, +r: Rule) -> Route:
  (cm, +cl) = got
  match s:
    case Spot{+i, _, _, _, _, +n}:
      with_g(o[(g_base(n) + i : U32)], cells, cm, v, el, F32Ops.from_bits(cl), s, r)

def with_el(got: Array<U32> & U32, cells: Array<U32>, cm: Array<U32>, +v: U32, +s: Spot, +r: Rule) -> Route:
  (o, +el) = got
  match s:
    case Spot{+i, _, _, _, _, _}:
      with_cm(cm[i], cells, o, v, F32Ops.from_bits(el), s, r)

def cell_route(sea: Bool, cells: Array<U32>, m: Maps, +v: U32, +s: Spot, +r: Rule) -> Route:
  match sea:
    case True{}:
      match m s:
        case Maps{cm, o} Spot{+i, _, _, _, _, +n}:
          with_el(o[(el_base(n) + i : U32)], cells, cm, v, s, r)
    case False{}:
      Route{cells, m}

def cell_read(got: Array<U32> & U32, m: Maps, +s: Spot, +r: Rule) -> Route:
  (cells, +v) = got
  cell_route(is_sea(Grid.tile_of(v)), cells, m, v, s, r)

def apply_go(n: Nat, route: Route, +s: Spot, +r: Rule) -> Route:
  match n:
    case 0n:
      route
    case 1n+p:
      match route s:
        case Route{cells, m} Spot{+i, _, _, _, _, _}:
          apply_go(p, cell_read(cells[i], m, s, r), spot_next(s), r)

def applied(route: Route, +w: U32, +h: U32) -> Grid.Grid:
  match route:
    case Route{cells, _}:
      Grid.Grid{cells, w, h}

# The do_blend loop over the map with the three blended maps of `maps`.
def apply(g: Grid.Grid, m: Maps) -> Grid.Grid:
  match g:
    case Grid.Grid{cells, +w, +h}:
      +n = (w * h : U32)
      applied(apply_go(U32.to_nat(n), Route{cells, m}, Spot{0, 0, 0, w, h, n}, rule()), w, h)

def mapped(got: Grid.Grid & Maps) -> Grid.Grid:
  (g, m) = got
  apply(g, m)

# do_blend: the three blended maps, then each ocean or IMPASSABLE tile's new tile.
def blend(g: Grid.Grid) -> Grid.Grid:
  mapped(maps(g))
