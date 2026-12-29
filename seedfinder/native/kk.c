// Native KK
// =========
// worldsim/layout/kk.bend in IEEE doubles, same operation order (exact caches, cycle skipping, norm bound).
// Words in (an array, consumed): n, left, arc count, arcs (from, to), then n positions (x hi, x lo, y hi, y lo). Words
// out (a new array): n, then the n positions.
// Four lanes (AVX2 when the CPU has it, two registers each elsewhere; two lanes in WebAssembly, where V8 spills four) do
// the scalar pair's IEEE operations and every sum adds the pairs in index order. kn_legs and the diagonal's constants
// (stiffness 0, length 0, distance 1, which add 0 to every sum) are only right in rows of finite sums, so a row with any
// other sum is redone by the scalar pairs.
// The matrices are symmetric: the partial of (i, p) is 0.0 minus the (p, i) one, so column p is written from row p once
// its Newton steps end. Only the sign of a zero can differ, and no sum or gradient, which are never -0, can show it. The
// hop graph must be undirected (every arc in both directions, as the Bend side builds it).
// The kernels, the inner loop and the run are exported from WebAssembly: V8 tiers a function up only for the calls after
// it got hot, and wasm-opt inlines a function with one caller, noinline or not, unless it is exported. A map preview
// makes one or two passes, so a loop inlined into the pass would run unoptimized.
// Distances are kept for one row at a time: they follow from the positions, and a matrix of them would push the other
// solvers' matrices out of the shared cache. When the gradient norm before a Newton step is at least 0.25, another step
// almost always follows, so that step's refresh also sums the next step's Hessian.

#pragma STDC FP_CONTRACT OFF
#pragma clang fp contract(off)

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  u32 n, left, arcs, *arc, *len;
  double *x, *y, *ck, *pd, *xy, *g, *q;
} Kn;

static uint64_t kn_bits(double x) { uint64_t u; memcpy(&u, &x, 8); return u; }
static double kn_dbl(uint64_t u) { double x; memcpy(&x, &u, 8); return x; }

static double kn_quiet(double x) { return x != x ? kn_dbl(kn_bits(x) | 0x0008000000000000ull) : x; }

static double kn_hypot(double x, double y) {
  x = fabs(x); y = fabs(y);
  if (isinf(x) || isinf(y)) return INFINITY;
  if (x < y) { double t = x; x = y; y = t; }
  if (x * 2.220446049250313e-16 >= y) return x;
  double rat = y / x;
  return x * sqrt(1.0 + rat * rat);
}
static double kn_norm(double dx, double dy) { return kn_hypot(kn_quiet(fabs(dx)), dy); }

#define KN_AT(k, m, i) ((size_t)(m) * (k)->n + (i))

static void kn_refresh_pair(Kn* k, u32 m, u32 i, double* sums) {
  size_t at = KN_AT(k, m, i);
  double dx = k->x[m] - k->x[i], dy = k->y[m] - k->y[i], d = kn_norm(dx, dy), r = (double)k->len[at] / d;
  k->xy[2 * at] = k->ck[at] * (dx - r * dx); k->xy[2 * at + 1] = k->ck[at] * (dy - r * dy);
  sums[0] = sums[0] + k->xy[2 * at]; sums[1] = sums[1] + k->xy[2 * at + 1];
}

static void kn_hessian_pair(const Kn* k, u32 p, u32 i, double* hs) {
  size_t at = KN_AT(k, p, i);
  double dx = k->x[p] - k->x[i], dy = k->y[p] - k->y[i], d = kn_norm(dx, dy), c = k->ck[at], l = (double)k->len[at];
  double d2 = d * d, inv = 1.0 / (d2 * d), cl = c * l;
  hs[0] = hs[0] + c * (1.0 + (l * (dx * dx - d2)) * inv);
  hs[1] = hs[1] + ((cl * dx) * dy) * inv;
  hs[2] = hs[2] + ((cl * dy) * dx) * inv;
  hs[3] = hs[3] + c * (1.0 + (l * (dy * dy - d2)) * inv);
}

#define KN_IN static inline __attribute__((always_inline))
#if defined(__wasm__)
#define KN_KERNEL __attribute__((used, noinline, target("simd128")))
#define KN_LANES 2
#define KN_DEEP 0
#else
#define KN_KERNEL KN_IN
#define KN_LANES 4
#define KN_DEEP 1
#endif

typedef double Kn2 __attribute__((vector_size(16)));
typedef double KnV __attribute__((vector_size(8 * KN_LANES)));
typedef int64_t KnM __attribute__((vector_size(8 * KN_LANES)));
typedef int32_t KnS __attribute__((vector_size(4 * KN_LANES)));

KN_IN Kn2 kn_2_load(const double* p) { Kn2 v; memcpy(&v, p, sizeof v); return v; }
KN_IN void kn_2_save(double* p, Kn2 v) { memcpy(p, &v, sizeof v); }
KN_IN KnV kn_v_load(const double* p) { KnV v; memcpy(&v, p, sizeof v); return v; }
KN_IN void kn_v_save(double* p, KnV v) { memcpy(p, &v, sizeof v); }
KN_IN KnV kn_v_lens(const u32* p) { KnS v; memcpy(&v, p, sizeof v); return __builtin_convertvector(v, KnV); }
KN_IN KnV kn_v_pick(KnM m, KnV a, KnV b) { return (KnV)((m & (KnM)a) | (~m & (KnM)b)); }

// Read from memory once per kernel: V8 builds a vector constant again at every use.
KN_IN KnV kn_v_one(void) { static const volatile double one = 1.0; return (KnV){} + one; }

typedef struct { const double *x, *y, *ck; const u32* len; double *pd, *xy; KnV xp, yp, one; u32 p, end; } KnRow;
typedef struct { KnV dx, dy, c; } KnGroup;
typedef struct { KnV hi, square; } KnLegs;
typedef struct { KnV ratio, cube; } KnQuotients;
typedef struct { Kn2 g; KnV h[4 / KN_LANES]; } KnSums;

KN_IN KnRow kn_row(const Kn* k, u32 p) {
  size_t row = KN_AT(k, p, 0);
  return (KnRow){k->x, k->y, k->ck + row, k->len + row, k->pd, k->xy + 2 * row,
                 (KnV){} + k->x[p], (KnV){} + k->y[p], kn_v_one(), p, k->n / KN_LANES * KN_LANES};
}

// kn_norm in two steps, for finite legs that are not both 0; with any other legs both versions leave a partial that is NaN.
KN_IN KnLegs kn_legs(const KnRow* r, u32 i) {
  KnV x = __builtin_elementwise_abs(r->xp - kn_v_load(r->x + i));
  KnV y = __builtin_elementwise_abs(r->yp - kn_v_load(r->y + i));
  KnV hi = kn_v_pick(x > y, x, y), ratio = kn_v_pick(x < y, x, y) / hi;
  return (KnLegs){hi, r->one + ratio * ratio};
}
KN_IN void kn_distance(const KnRow* r, u32 i, KnLegs legs) {
  kn_v_save(r->pd + i, legs.hi * __builtin_elementwise_sqrt(legs.square));
}

KN_IN void kn_distances(const KnRow* r) {
  for (u32 i = 0; i < r->end; i += KN_LANES) kn_distance(r, i, kn_legs(r, i));
  r->pd[r->p] = 1.0;
}

KN_IN KnQuotients kn_quotients(const KnRow* r, u32 i, int hessian) {
  KnV d = kn_v_load(r->pd + i);
  KnQuotients q = {kn_v_lens(r->len + i) / d};
  if (hessian) q.cube = r->one / (d * d * d);
  return q;
}

#if KN_LANES == 2
KN_IN void kn_add_pairs(KnSums* t, KnV px, KnV py, double* xy) {
  Kn2 first = {px[0], py[0]}, second = {px[1], py[1]};
  kn_2_save(xy, first); kn_2_save(xy + 2, second);
  t->g = t->g + first; t->g = t->g + second;
}
KN_IN void kn_add_terms(KnSums* t, KnV xx, KnV xy, KnV yx, KnV yy) {
  for (int j = 0; j < 2; j++) {
    t->h[0] = t->h[0] + (Kn2){xx[j], xy[j]};
    t->h[1] = t->h[1] + (Kn2){yx[j], yy[j]};
  }
}
#else
KN_IN void kn_add_pairs(KnSums* t, KnV px, KnV py, double* xy) {
  KnV even = __builtin_shufflevector(px, py, 0, 4, 2, 6), odd = __builtin_shufflevector(px, py, 1, 5, 3, 7);
  KnV lo = __builtin_shufflevector(even, odd, 0, 1, 4, 5), hi = __builtin_shufflevector(even, odd, 2, 3, 6, 7);
  kn_v_save(xy, lo); kn_v_save(xy + 4, hi);
  t->g = t->g + __builtin_shufflevector(lo, lo, 0, 1); t->g = t->g + __builtin_shufflevector(lo, lo, 2, 3);
  t->g = t->g + __builtin_shufflevector(hi, hi, 0, 1); t->g = t->g + __builtin_shufflevector(hi, hi, 2, 3);
}
KN_IN void kn_add_terms(KnSums* t, KnV xx, KnV xy, KnV yx, KnV yy) {
  KnV xeven = __builtin_shufflevector(xx, xy, 0, 4, 2, 6), xodd = __builtin_shufflevector(xx, xy, 1, 5, 3, 7);
  KnV yeven = __builtin_shufflevector(yx, yy, 0, 4, 2, 6), yodd = __builtin_shufflevector(yx, yy, 1, 5, 3, 7);
  t->h[0] = t->h[0] + __builtin_shufflevector(xeven, yeven, 0, 1, 4, 5);
  t->h[0] = t->h[0] + __builtin_shufflevector(xodd, yodd, 0, 1, 4, 5);
  t->h[0] = t->h[0] + __builtin_shufflevector(xeven, yeven, 2, 3, 6, 7);
  t->h[0] = t->h[0] + __builtin_shufflevector(xodd, yodd, 2, 3, 6, 7);
}
#endif

KN_IN KnGroup kn_group(const KnRow* r, u32 i) {
  return (KnGroup){r->xp - kn_v_load(r->x + i), r->yp - kn_v_load(r->y + i), kn_v_load(r->ck + i)};
}
KN_IN void kn_add_partials(KnSums* t, KnGroup g, KnV ratio, double* xy) {
  kn_add_pairs(t, g.c * (g.dx - ratio * g.dx), g.c * (g.dy - ratio * g.dy), xy);
}
KN_IN void kn_add_hessian(KnSums* t, const KnRow* r, u32 i, KnGroup g, KnV cube) {
  KnV d = kn_v_load(r->pd + i), l = kn_v_lens(r->len + i), d2 = d * d, cl = g.c * l;
  KnV xx = g.c * (r->one + (l * (g.dx * g.dx - d2)) * cube), yy = g.c * (r->one + (l * (g.dy * g.dy - d2)) * cube);
  kn_add_terms(t, xx, ((cl * g.dx) * g.dy) * cube, ((cl * g.dy) * g.dx) * cube, yy);
}

typedef struct { KnLegs legs; KnQuotients quotients; } KnStages;

// The stages in front of a sum: the divisions of group `next` and, in the deep pipeline, the distances of the group after
// it and the legs of the one after that.
KN_IN void kn_advance(KnStages* s, const KnRow* r, u32 next, int hessian) {
  u32 measured = next + KN_LANES, entered = measured + KN_LANES;
  if (next < r->end) s->quotients = kn_quotients(r, next, hessian);
  if (!KN_DEEP) return;
  if (measured < r->end) kn_distance(r, measured, s->legs);
  if (r->p - measured < KN_LANES) r->pd[r->p] = 1.0;
  if (entered < r->end) s->legs = kn_legs(r, entered);
}

// Row p's distances and, over the columns in whole lane groups, its partials with their sums, its Hessian, or both; answers
// the first column left. Each stage works a group in front of the next, so that no sum waits for a division. The deep
// pipeline starts two groups before the row, at columns that wrap around past its end.
KN_IN u32 kn_v_row(const Kn* k, u32 p, double* sums, double* hs, int partials, int hessian) {
  KnRow r = kn_row(k, p);
  KnStages s = {{{0.0}}};
  KnSums t = {{0.0}};
  if (!KN_DEEP) kn_distances(&r);
  for (u32 next = KN_DEEP ? 0u - 2 * KN_LANES : 0; next != KN_LANES; next += KN_LANES) kn_advance(&s, &r, next, hessian);
  for (u32 i = 0; i < r.end; i += KN_LANES) {
    KnQuotients q = s.quotients;
    kn_advance(&s, &r, i + KN_LANES, hessian);
    KnGroup g = kn_group(&r, i);
    if (partials) kn_add_partials(&t, g, q.ratio, r.xy + 2 * i);
    if (hessian) kn_add_hessian(&t, &r, i, g, q.cube);
  }
  kn_2_save(sums, t.g); memcpy(hs, t.h, sizeof t.h);
  return r.end;
}
KN_KERNEL u32 kn_v_refresh(const Kn* k, u32 p, double* sums, double* hs) { return kn_v_row(k, p, sums, hs, 1, 0); }
KN_KERNEL u32 kn_v_refresh_ahead(const Kn* k, u32 p, double* sums, double* hs) { return kn_v_row(k, p, sums, hs, 1, 1); }
KN_KERNEL u32 kn_v_hessian(const Kn* k, u32 p, double* sums, double* hs) { return kn_v_row(k, p, sums, hs, 0, 1); }

// Where the scalar pairs take over from a vector pass: its end, or column 0 with fresh sums after one that is not finite.
static u32 kn_resume(u32 end, double* sums, double* hs) {
  double nan = (sums[0] - sums[0]) + (sums[1] - sums[1]);
  for (int j = 0; j < 4; j++) nan = nan + (hs[j] - hs[j]);
  if (nan == 0.0) return end;
  memset(sums, 0, 16); memset(hs, 0, 32);
  return 0;
}

KN_IN void kn_hessian_row(Kn* k, u32 p, double* hs) {
  double unused[2];
  for (u32 i = kn_resume(kn_v_hessian(k, p, unused, hs), unused, hs); i < k->n; i++)
    if (i != p) kn_hessian_pair(k, p, i, hs);
}

KN_IN double kn_refresh_row(Kn* k, u32 p, double* hs, int ahead) {
  double s[2];
  u32 end = ahead ? kn_v_refresh_ahead(k, p, s, hs) : kn_v_refresh(k, p, s, hs);
  k->xy[2 * KN_AT(k, p, p)] = 0.0; k->xy[2 * KN_AT(k, p, p) + 1] = 0.0;
  for (u32 i = kn_resume(end, s, hs); i < k->n; i++) {
    if (i == p) continue;
    kn_refresh_pair(k, p, i, s);
    if (ahead) kn_hessian_pair(k, p, i, hs);
  }
  kn_2_save(k->g + 2 * p, kn_2_load(s));
  return kn_norm(s[0], s[1]);
}

// A sum of squares from 2^-900 to just under the square of `top` belongs to a norm under it.
typedef struct { double top, bar; u32 at; } KnTop;
KN_IN double kn_bar(double top) { return top < 0x1p450 ? top * top * 0.99999999999 : 0.0; }
KN_IN void kn_contend(Kn2 g, u32 u, KnTop* t) {
  Kn2 square = g * g;
  double sum = square[0] + square[1];
  if (__builtin_expect(sum >= 0x1p-900 && sum < t->bar, 1)) return;
  double d = kn_norm(g[0], g[1]);
  if (d > t->top) *t = (KnTop){d, kn_bar(d), u};
}

// The gradients of rows u.. from their partials, `rows` add chains side by side.
KN_IN void kn_sum_rows(Kn* k, u32 u, u32 rows) {
  size_t wide = 2 * (size_t)k->n;
  const double* xy = k->xy + u * wide;
  Kn2 s[8] = {{0.0}};
  for (size_t i = 0; i < wide; i += 2)
    for (u32 r = 0; r < rows; r++) s[r] = s[r] + kn_2_load(xy + r * wide + i);
  for (u32 r = 0; r < rows; r++) kn_2_save(k->g + 2 * (u + r), s[r]);
}

KN_KERNEL u32 kn_pick(Kn* k, double* delta) {
  u32 u = 0;
  KnTop t = {*delta, kn_bar(*delta), 0};
  for (; u + 8 <= k->n; u += 8) kn_sum_rows(k, u, 8);
  for (; u < k->n; u++) kn_sum_rows(k, u, 1);
  for (u = 0; u < k->n; u++) kn_contend(kn_2_load(k->g + 2 * u), u, &t);
  *delta = t.top;
  return t.at;
}

KN_KERNEL void kn_outgoing(Kn* k, u32 p) {
  const double* xy = k->xy + 2 * KN_AT(k, p, 0);
  double* q = k->q;
  for (u32 i = 0; i < 2 * k->n; i++) q[i] = 0.0 - xy[i];
}

// Row p's mirrors into column p, the gradients they move and the next vertex to move.
KN_KERNEL u32 kn_settle(Kn* k, u32 p, double* delta) {
  u32 n = k->n;
  KnTop t = {*delta, kn_bar(*delta), p};
  size_t row = KN_AT(k, p, 0);
  const double *q = k->q, *xy = k->xy + 2 * row;
  double *g = k->g, *to = k->xy + 2 * p;
  for (u32 i = 0; i < n; i++, to += 2 * (size_t)n) {
    Kn2 mirror = 0.0 - kn_2_load(xy + 2 * i), moved = kn_2_load(g + 2 * i) + (mirror - kn_2_load(q + 2 * i));
    kn_2_save(to, mirror); kn_2_save(g + 2 * i, moved);
    kn_contend(moved, i, &t);
  }
  *delta = t.top;
  return t.at;
}

static void kn_newton(Kn* k, u32 p, const double* hs) {
  double h00 = hs[0], h01 = hs[1], h10 = hs[2], h11 = hs[3];
  double gx = k->g[2 * p], gy = k->g[2 * p + 1];
  double den = h00 * h11 - h10 * h01;
  k->x[p] = k->x[p] + -((gx * h11 - gy * h01) / den);
  k->y[p] = k->y[p] + -((h00 * gy - h10 * gx) / den);
}

static int kn_cycle(double* hx, double* hy, u32 m) {
  for (u32 j = 1; j < m; j++)
    if (kn_bits(hx[j]) == kn_bits(hx[m]) && kn_bits(hy[j]) == kn_bits(hy[m])) return (int)j;
  return 0;
}

KN_KERNEL double kn_inner(Kn* k, u32 p, double delta) {
  double hx[102], hy[102], hs[4];
  kn_hessian_row(k, p, hs);
  for (u32 m = 1;; m++) {
    int ahead = !(delta < 0.25);
    kn_newton(k, p, hs);
    delta = kn_refresh_row(k, p, hs, ahead);
    hx[m] = k->x[p]; hy[m] = k->y[p];
    if (m > 100 || delta < 0.001) return delta;
    u32 j = (u32)kn_cycle(hx, hy, m);
    if (j) {
      u32 t = j + (101 - j) % (m - j);
      k->x[p] = hx[t]; k->y[p] = hy[t];
      return kn_refresh_row(k, p, hs, 0);
    }
    if (!ahead) kn_hessian_row(k, p, hs);
  }
}

KN_KERNEL void kn_run(Kn* k) {
  double delta = 0.0, last = 0.0;
  u32 p = kn_pick(k, &delta);
  for (u32 outer = 1; outer <= 100; outer++) {
    double diff = last - delta;
    if (diff < 0.0) diff = -diff;
    last = delta;
    if (diff < 0.001) return;
    kn_outgoing(k, p);
    delta = kn_inner(k, p, delta);
    p = kn_settle(k, p, &delta);
  }
}

static int kn_hops(Kn* k) {
  u32 n = k->n, *start = io_mem(calloc(n + 1, 4)), *adj = io_mem(malloc((k->arcs + 1) * 4)), *q = io_mem(malloc(n * 4 + 4)), *row = io_mem(malloc(n * 4 + 4));
  int ok = 1;
  for (u32 a = 0; a < k->arcs; a++) ok = ok && k->arc[2 * a] < n && k->arc[2 * a + 1] < n;
  if (!ok) k->arcs = 0;
  for (u32 a = 0; a < k->arcs; a++) start[k->arc[2 * a] + 1]++;
  for (u32 v = 0; v < n; v++) start[v + 1] += start[v];
  u32* at = memcpy(io_mem(malloc((n + 1) * 4)), start, (n + 1) * 4);
  for (u32 a = 0; a < k->arcs; a++) adj[at[k->arc[2 * a]]++] = k->arc[2 * a + 1];
  for (u32 s = 0; s < n; s++) {
    u32 head = 0, tail = 1;
    memset(row, 0xff, n * 4);
    row[s] = 0; q[0] = s;
    while (head < tail) {
      u32 u = q[head++];
      for (u32 j = start[u]; j < start[u + 1]; j++)
        if (row[adj[j]] == 0xffffffffu) { row[adj[j]] = row[u] + 1; q[tail++] = adj[j]; }
    }
    for (u32 v = 0; v < n; v++) { k->len[KN_AT(k, s, v)] = 10 * row[v]; ok = ok && (s || row[v] != 0xffffffffu); }
  }
  for (u32 a = 0; a < n; a++)
    for (u32 b = 0; b < a; b++) ok = ok && k->len[KN_AT(k, a, b)] == k->len[KN_AT(k, b, a)];
  free(start); free(adj); free(q); free(at); free(row);
  return ok && n;
}

KN_IN void kn_layout(Kn* k) {
  u32 n = k->n;
  if (!kn_hops(k)) return;
  for (size_t at = 0; at < (size_t)n * n; at++) { double h = (double)(k->len[at] / 10); k->ck[at] = h == 0.0 ? 0.0 : 1.0 / (h * h); }
  double unused[4];
  for (u32 m = 0; m < n; m++) kn_refresh_row(k, m, unused, 0);
  for (u32 r = 0; r <= k->left; r++) kn_run(k);
}
#if defined(__x86_64__)
__attribute__((target("avx2"))) static void kn_layout_avx2(Kn* k) { kn_layout(k); }
#define KN_LAYOUT(k) (__builtin_cpu_supports("avx2") ? kn_layout_avx2(k) : kn_layout(k))
#else
#define KN_LAYOUT(k) kn_layout(k)
#endif

static void kn_solve(Kn* k) {
  size_t nn = (size_t)k->n * k->n + 1;
  k->xy = io_mem(calloc(nn, 16));
  k->pd = io_mem(calloc((size_t)k->n + 1, 8));
  k->ck = io_mem(calloc(nn, 8));
  k->len = io_mem(calloc(nn, 4));
  k->g = io_mem(calloc(4 * (size_t)k->n + 1, 8));
  k->q = k->g + 2 * k->n;
  KN_LAYOUT(k);
  free(k->xy); free(k->pd); free(k->ck); free(k->len); free(k->g);
}

static u32 kn_next(const u32a* in, u64 len, u64* at) {
  return *at < len ? in[(*at)++] : 0;
}

static Kn* kn_read(const u32a* in, u64 len) {
  u64 at = 0;
  Kn* k = io_mem(calloc(1, sizeof(Kn)));
  k->n = kn_next(in, len, &at); k->left = kn_next(in, len, &at); k->arcs = kn_next(in, len, &at);
  k->arc = io_mem(malloc(((size_t)k->arcs * 2 + 1) * 4));
  for (u32 i = 0; i < 2 * k->arcs; i++) k->arc[i] = kn_next(in, len, &at);
  k->x = io_mem(malloc(((size_t)k->n * 2 + 1) * 8));
  k->y = k->x + k->n;
  for (u32 v = 0; v < k->n; v++) {
    uint64_t xh = kn_next(in, len, &at), xl = kn_next(in, len, &at), yh = kn_next(in, len, &at), yl = kn_next(in, len, &at);
    k->x[v] = kn_dbl(xh << 32 | xl); k->y[v] = kn_dbl(yh << 32 | yl);
  }
  return k;
}

static void kn_put(const Kn* k, u32a* out) {
  out[0] = k->n;
  for (u32 v = 0; v < k->n; v++) {
    uint64_t bx = kn_bits(k->x[v]), by = kn_bits(k->y[v]);
    out[1 + 4 * v] = (u32)(bx >> 32); out[2 + 4 * v] = (u32)bx;
    out[3 + 4 * v] = (u32)(by >> 32); out[4 + 4 * v] = (u32)by;
  }
}

static void kn_free(Kn* k) {
  free(k->x); free(k->arc); free(k);
}

// The output words of a pass from its input words, on the caller's thread (voronoi.c's effect runs it first).
static u32* native_kk_solve(const u32* in, u64 len) {
  Kn* k = kn_read(in, len);
  kn_solve(k);
  u32* out = io_mem(malloc((1 + 4 * (size_t)k->n) * 4));
  kn_put(k, out);
  kn_free(k);
  return out;
}

static void native_kk_call(IoWork* w) {
  kn_solve((Kn*)w->data);
}

static Term native_kk_pack(Env e, IoWork* w) {
  Kn* k = (Kn*)w->data;
  u32 cls = 1;
  while ((1ull << cls) < 1 + 4ull * k->n) cls++;
  u64 l = heap_alloc(e, blk_wcls(false, cls));
  if (err_seen(e.mem)) {
    kn_free(k);
    return term_blk(false, 0, l);
  }
  u32a* out = blk_ptr(e.mem, l, 0);
  memset((void*)out, 0, 4ull << cls);
  kn_put(k, out);
  kn_free(k);
  return term_blk(false, cls, l);
}

Term native_kk_run(Env e, Term* f, IoWork* w) {
  Term a = f[0];
  w->data = (char*)kn_read(blk_ptr(e.mem, blk_loc(e.mem, a), 0), 1ull << blk_cls(a));
  blk_free(e, a);
  return io_work(w, native_kk_call, native_kk_pack);
}

static void __attribute__((constructor)) native_kk_use(void) {
  io_eff(CID(native_kk), native_kk_run);
}
