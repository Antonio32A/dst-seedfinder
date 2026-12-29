// Ocean conversion fast paths
// ===========================
// The blend's kernel sums (ocean/convert_blend.bend) and the noise's octave sums (ocean/convert_noise.bend) for several
// cells at a time: a lane does its cell's F32 operations in the Bend order. Each is the first thing its def's spin tries
// (SPIN_FAST) and answers 0 when an index would wrap or a cell it reads is also written, then the Bend body runs. The
// blend also answers 0 when a sum is NaN, whose bits no two platforms agree on: the body starts over from the same cells.
// The noise only compares its sums, and leaves the undecided cells to the exact path as the body does.

#pragma STDC FP_CONTRACT OFF
#pragma clang fp contract(off)

#include <stdint.h>
#include <string.h>

#define OC_IN static inline __attribute__((always_inline))
#if defined(__wasm__)
#define OC_KERNEL static __attribute__((noinline, target("simd128")))
#define OC_LANES 4
#else
#define OC_KERNEL OC_IN
#define OC_LANES 8
#endif
#define OC_TAPS 15
#define OC_BLOCK 32

typedef float OcF __attribute__((vector_size(4 * OC_LANES)));
typedef u32 OcU __attribute__((vector_size(4 * OC_LANES)));
typedef int32_t OcM __attribute__((vector_size(4 * OC_LANES)));
typedef bool OcB __attribute__((ext_vector_type(OC_LANES)));
typedef float OcBlock __attribute__((vector_size(4 * OC_BLOCK)));

typedef struct { u32 octaves, cols, rows; float pers, c, band, amps; } OcField;
typedef struct { OcM above, open; } OcSums;

static float oc_float(u32 bits) { float f; memcpy(&f, &bits, 4); return f; }

OC_KERNEL bool oc_blend(u32a* a, const float* taps, u64 n, u32 at, u32 step, u32 out) {
  bool numbers = true;
  for (; n >= OC_BLOCK; n -= OC_BLOCK, at += OC_BLOCK, out += OC_BLOCK) {
    OcBlock sum = {}, cells;
    for (u32 c = 0; c < OC_TAPS; c++) {
      memcpy(&cells, (const void*)(a + at + c * step), sizeof cells);
      sum = sum + taps[c] * cells;
    }
    memcpy((void*)(a + out), &sum, sizeof sum);
    numbers &= !__builtin_reduce_or(sum != sum);
  }
  for (; n; n--, at++, out++) {
    float sum = 0.0f;
    for (u32 c = 0; c < OC_TAPS; c++) sum = sum + taps[c] * oc_float(a[at + c * step]);
    memcpy((void*)(a + out), &sum, sizeof sum);
    numbers &= sum == sum;
  }
  return numbers;
}

OC_IN u32 oc_bits(OcM m) {
  OcB lanes = __builtin_convertvector(m, OcB);
  u8 bits;
  memcpy(&bits, &lanes, 1);
  return bits & ((1u << OC_LANES) - 1);
}
OC_IN OcU oc_gather(const u32a* t, OcU at) { for (u32 k = 0; k < OC_LANES; k++) at[k] = t[at[k]]; return at; }
OC_IN OcF oc_fraction(OcU w) { return __builtin_convertvector((OcM)(w & 0xFFFFFF), OcF) * 0x1p-24f; }
OC_IN OcF oc_lerp(OcF t, OcF a, OcF b) { return (b - a) * t + a; }
OC_IN OcF oc_coef(OcU h, u32 shift) { return __builtin_convertvector((OcM)(h >> shift & 3), OcF) - 1.0f; }
OC_IN OcF oc_grad(OcU h, u32 shift, OcF x, OcF y) { return oc_coef(h, shift) * x + oc_coef(h, shift + 2) * y; }

OC_IN OcSums oc_sums(const u32a* t, const OcField* f, OcU x, u32 y, OcM live) {
  OcU col = f->cols + x * (f->octaves * 2);
  const u32a* row = t + f->rows + y * f->octaves * 2;
  OcF sum = {};
  OcM open = live;
  float left = f->amps, amp = 1.0f;
  for (u32 k = 0; k < f->octaves && oc_bits(open); k++, col += 2, row += 2) {
    OcU cw = oc_gather(t, col), h = oc_gather(t, (cw >> 16 & 0xFF00) | row[0] >> 24);
    OcF u = (OcF)oc_gather(t, col + 1), v = (OcF){} + oc_float(row[1]);
    OcF x0 = oc_fraction(cw), y0 = oc_fraction((OcU){} + row[0]), x1 = x0 - 1.0f, y1 = y0 - 1.0f;
    OcF top = oc_lerp(u, oc_grad(h, 0, x0, y0), oc_grad(h, 4, x1, y0));
    OcF bottom = oc_lerp(u, oc_grad(h, 8, x0, y1), oc_grad(h, 12, x1, y1));
    sum = (OcF)(((OcM)(sum + amp * oc_lerp(v, top, bottom)) & open) | ((OcM)sum & ~open));
    left = left - amp;
    float bound = left + f->band;
    OcF gap = sum - f->c;
    open &= (gap <= bound) & (0.0f - bound <= gap);
    amp = amp * f->pers;
  }
  return (OcSums){live & ~open & ~(sum <= f->c), open};
}

// fields: the water noise, then the shipgrave noise of the tiles below its level.
OC_KERNEL void oc_noise(u32a* t, u64 cells, const OcField* fields, u32 at, u32 width, u32 y, const u32* gaps) {
  OcU lane;
  for (u32 k = 0; k < OC_LANES; k++) lane[k] = k;
  for (u32 x = 0; cells; cells--, at++, x += 32, y += x == width, x = x == width ? 0 : x) {
    u32 word = t[at], swell = 0, hazard = 0, open = 0;
    for (u32 bit = 0; word >> bit; bit += OC_LANES) {
      OcM live = (word >> bit >> lane & 1) != 0;
      if (oc_bits(live)) {
        OcSums w = oc_sums(t, &fields[0], x + bit + lane, y, live);
        OcSums g = oc_sums(t, &fields[1], x + bit + lane, y, live & ~w.above & ~w.open);
        swell |= oc_bits(w.above) << bit; hazard |= oc_bits(g.above) << bit; open |= oc_bits(w.open | g.open) << bit;
      }
      if (bit + OC_LANES == 32) break;
    }
    t[at + gaps[0]] |= swell; t[at + gaps[1]] |= hazard; t[at + gaps[2]] |= open;
  }
}

static bool oc_plain;
#if defined(__x86_64__)
#define OC_AVX2 __attribute__((target("avx2"))) static
OC_AVX2 bool oc_blend_avx2(u32a* a, const float* taps, u64 n, u32 at, u32 step, u32 out) { return oc_blend(a, taps, n, at, step, out); }
OC_AVX2 void oc_noise_avx2(u32a* t, u64 cells, const OcField* f, u32 at, u32 width, u32 y, const u32* gaps) { oc_noise(t, cells, f, at, width, y, gaps); }
#define OC_RUN(kernel, ...) (!oc_plain && __builtin_cpu_supports("avx2") ? kernel##_avx2(__VA_ARGS__) : kernel(__VA_ARGS__))
#else
#define OC_RUN(kernel, ...) kernel(__VA_ARGS__)
#endif

static Term SPIN_FAST(ocean/convert_blend:sum_run)(Env e, THR Term* o, Term n, Term a, u64 place, u32 w0, u32 w1, u32 w2,
    u32 w3, u32 w4, u32 w5, u32 w6, u32 w7, u32 w8, u32 w9, u32 w10, u32 w11, u32 w12, u32 w13, u32 w14, u32 at, u32 step, u32 out) {
  u64 cells = 1ull << blk_cls(a), end = at + n + (OC_TAPS - 1) * (u64)step;
  if (end > cells || out + n > cells || (out < end && at < out + n)) return 0;
  const u32 bits[OC_TAPS] = {w0, w1, w2, w3, w4, w5, w6, w7, w8, w9, w10, w11, w12, w13, w14};
  float taps[OC_TAPS];
  memcpy(taps, bits, sizeof taps);
  o[0] = a;
  return OC_RUN(oc_blend, blk_ptr(e.mem, place, 0), taps, n, at, step, out);
}

#define OC_FIELD_ARGS(f) u32 f##n, u32 f##ph, u32 f##pl, u32 f##lh, u32 f##ll, u32 f##cols, u32 f##colx, u32 f##rows, \
  u32 f##rowy, u32 f##pers, u32 f##c, u32 f##band, u32 f##amps
#define OC_FIELD(f) {f##n, f##cols, f##rows, oc_float(f##pers), oc_float(f##c), oc_float(f##band), oc_float(f##amps)}

static Term SPIN_FAST(ocean/convert_noise:rows_go)(Env e, THR Term* o, Term n, Term t, u64 place, OC_FIELD_ARGS(w),
    OC_FIELD_ARGS(g), u32 y, u32 at, u32 ww, u32 swell, u32 hazard, u32 open) {
  const OcField fields[2] = {OC_FIELD(w), OC_FIELD(g)};
  const u32 gaps[3] = {swell, hazard, open};
  u64 count = n * ww, end = at + count > 0x10000 ? at + count : 0x10000;
  for (u32 k = 0; k < 2; k++) {
    u64 cols = fields[k].cols + 64ull * ww * fields[k].octaves, rows = fields[k].rows + 2 * (y + n) * fields[k].octaves;
    end = cols > end ? cols : end;
    end = rows > end ? rows : end;
  }
  for (u32 k = 0; k < 3; k++) if (end > (u64)at + gaps[k] || at + count + gaps[k] > 1ull << blk_cls(t)) return 0;
  OC_RUN(oc_noise, blk_ptr(e.mem, place, 0), count, fields, at, 32 * ww, y, gaps);
  o[0] = t;
  return 1;
}

// The check: what the spin does on one array, the Bend body alone on its twin. A run fails when they end differently, or
// when a fast path declines cells that neither wrap nor overlap nor hold a NaN.

#define OC_CLS 18
#define OC_CELLS (1u << OC_CLS)
#define OC_WORDS(w) w[0], w[1], w[2], w[3], w[4], w[5], w[6], w[7], w[8], w[9], w[10], w[11], w[12]
#define OC_AGREE(path, body, pair, may_decline, ...) ({ \
  Term got = 0, want = 0; \
  bool fast = path(e, &got, n, pair[0].term, pair[0].place, __VA_ARGS__) == 1; \
  if (!fast) body(e, &got, n, pair[0].term, pair[0].place, __VA_ARGS__); \
  body(e, &want, n, pair[1].term, pair[1].place, __VA_ARGS__); \
  (fast || may_decline) && got == pair[0].term && want == pair[1].term; })

typedef struct { Term term; u64 place; u32a* cells; } OcArray;

static u32 oc_pick(u64* rng, u32 below) { *rng ^= *rng << 13; *rng ^= *rng >> 7; *rng ^= *rng << 17; return (*rng >> 16) % below; }

// Any sign and mantissa and an exponent below 2^4, or with `wild` a NaN or an infinity.
static u32 oc_operand(u64* rng, bool wild) {
  u32 bits = oc_pick(rng, 1u << 31) << 1 | oc_pick(rng, 2);
  return wild ? bits & 0x80400000 | 0x7F800000 : (bits & 0x807FFFFF) | oc_pick(rng, 131) << 23;
}

static void oc_set(const OcArray* pair, u32 at, u32 v) { pair[0].cells[at % OC_CELLS] = pair[1].cells[at % OC_CELLS] = v; }
static bool oc_same(const OcArray* pair, u32 from, u32 n) {
  for (; n && pair[0].cells[from % OC_CELLS] == pair[1].cells[from % OC_CELLS]; n--) from++;
  return !n;
}

static bool oc_check_blend(Env e, const OcArray* pair, u64* rng) {
  bool wild = !oc_pick(rng, 16), loose = !oc_pick(rng, 16);
  u32 n = oc_pick(rng, 70), step = oc_pick(rng, 3) ? 1 + oc_pick(rng, 600) : 1, span = n + 14 * step, w[OC_TAPS];
  u32 at = oc_pick(rng, 4) ? oc_pick(rng, OC_CELLS - span - n) : 0, out = oc_pick(rng, 2) ? at + span : OC_CELLS - n;
  if (loose && oc_pick(rng, 2)) at = OC_CELLS - oc_pick(rng, span + 1);
  else if (loose) out = oc_pick(rng, 2) ? at + oc_pick(rng, span + 1) : out + 1 + oc_pick(rng, 99);
  for (u32 c = 0; c < OC_TAPS; c++) {
    w[c] = oc_operand(rng, false);
    for (u32 i = 0; i < n; i++) oc_set(pair, at + c * step + i, oc_operand(rng, wild && !oc_pick(rng, 64)));
  }
  return OC_AGREE(SPIN_FAST(ocean/convert_blend:sum_run), SPIN(ocean/convert_blend:sum_run), pair, wild || loose, OC_WORDS(w), w[13], w[14], at, step, out) && oc_same(pair, out, n);
}

static bool oc_check_noise(Env e, const OcArray* pair, u64* rng) {
  bool loose = !oc_pick(rng, 4), same = true;
  u32 n = oc_pick(rng, 4), ww = oc_pick(rng, 4), y = oc_pick(rng, 3), at = 200000 + oc_pick(rng, 1000), f[2][13] = {};
  u32 gaps[3] = {8192 + oc_pick(rng, 99), 16384, OC_CELLS - at - n * ww + (loose && oc_pick(rng, 2))};
  for (u32 k = 0; k < 2; k++) {
    f[k][0] = oc_pick(rng, 9); f[k][5] = 65536 + oc_pick(rng, 60000); f[k][7] = 130000 + oc_pick(rng, 60000);
    f[k][9] = 0x3F000000; f[k][10] = oc_operand(rng, !oc_pick(rng, 16)); f[k][11] = oc_pick(rng, 4) ? 0x39800000 : 0x3F800000; f[k][12] = 0x40000000;
  }
  if (loose && oc_pick(rng, 2)) f[1][5] = at + gaps[0] - 2 * f[1][0] * (24 + oc_pick(rng, 8));
  else if (loose) f[1][7] = at + gaps[0] - 2 * f[1][0] * y;
  for (u32 i = 0; i < n * ww; i++) for (u32 k = 0; k < 4; k++) oc_set(pair, at + i + (k ? gaps[k - 1] : 0), k ? 0 : oc_operand(rng, false));
  bool agree = OC_AGREE(SPIN_FAST(ocean/convert_noise:rows_go), SPIN(ocean/convert_noise:rows_go), pair, loose, OC_WORDS(f[0]), OC_WORDS(f[1]), y, at, ww, gaps[0], gaps[1], gaps[2]);
  for (u32 k = 0; k < 3; k++) same = same && oc_same(pair, at + gaps[k], n * ww);
  return agree && same;
}

Term native_ocean_check_run(Env e, Term* f, IoWork* w) {
  u64 rng = 0x9E3779B97F4A7C15ull, differ = 0;
  OcArray pair[2];
  for (u32 k = 2; k-- > 0;) {
    u64 place = heap_alloc(e, blk_wcls(false, OC_CLS));
    pair[k] = (OcArray){term_blk(false, OC_CLS, place), place, blk_ptr(e.mem, place, 0)};
  }
  for (u32 i = 0; i < OC_CELLS; i++) oc_set(pair, i, oc_operand(&rng, !oc_pick(&rng, 999)));
  for (u64 i = 0; i < (u32)f[0]; i += 16) {
    oc_plain = i & 16;
    differ += !oc_check_blend(e, pair, &rng);
    if (i % 256 < 32) differ += !oc_check_noise(e, pair, &rng);
  }
  oc_plain = false;
  differ += !oc_same(pair, 0, OC_CELLS);
  for (u32 k = 0; k < 2; k++) blk_free(e, pair[k].term);
  return (Term)(u32)differ;
}

static void __attribute__((constructor)) native_ocean_use(void) {
  io_eff(CID(native_ocean_check), native_ocean_check_run);
}
