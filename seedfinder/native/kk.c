// Native KK
// =========
// worldsim/layout/kk.bend in IEEE doubles, same operation order (exact caches, cycle skipping, norm bound).
// Words in (an array, consumed): n, left, arc count, arcs (from, to), then n positions (x hi, x lo, y hi, y lo). Words
// out (a new array): n, then the n positions.
// Four lanes (AVX2 when the CPU has it, two registers each elsewhere) do the scalar pair's IEEE operations and every
// sum adds the pairs in index order. kn_4_near and the diagonal's constants (stiffness 0, length 0, distance 1, which
// add 0 to every sum) are only right in rows of finite sums, so a row with any other sum is redone by the scalar pairs.
// The matrices are symmetric: the partial of (i, p) is 0.0 minus the (p, i) one, so column p is written from row p once
// its Newton steps end. Only the sign of a zero can differ, and no sum or gradient, which are never -0, can show it. The
// hop graph must be undirected (every arc in both directions, as the Bend side builds it).
// The kernels, the inner loop and the run are exported from WebAssembly: V8 tiers a function up only for the calls after
// it got hot, and wasm-opt inlines a function with one caller, noinline or not, unless it is exported. A map preview
// makes one or two passes, so a loop inlined into the pass would run unoptimized.
// A row refresh takes the distances in one pass and the partials in a second (shorter dependency chains per lane group);
// when the gradient norm before a Newton step is at least 0.25, another step almost always follows, so that step's
// partials pass also sums the next step's Hessian, whose add chain then overlaps the divisions.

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
  k->pd[at] = d;
  k->xy[2 * at] = k->ck[at] * (dx - r * dx); k->xy[2 * at + 1] = k->ck[at] * (dy - r * dy);
  sums[0] = sums[0] + k->xy[2 * at]; sums[1] = sums[1] + k->xy[2 * at + 1];
}

static void kn_hessian_pair(const Kn* k, u32 p, u32 i, double* hs) {
  size_t at = KN_AT(k, p, i);
  double dx = k->x[p] - k->x[i], dy = k->y[p] - k->y[i], d = k->pd[at], c = k->ck[at], l = (double)k->len[at];
  double d2 = d * d, inv = 1.0 / (d2 * d), cl = c * l;
  hs[0] = hs[0] + c * (1.0 + (l * (dx * dx - d2)) * inv);
  hs[1] = hs[1] + ((cl * dx) * dy) * inv;
  hs[2] = hs[2] + ((cl * dy) * dx) * inv;
  hs[3] = hs[3] + c * (1.0 + (l * (dy * dy - d2)) * inv);
}

#define KN_IN static inline __attribute__((always_inline))
#if defined(__wasm__)
#define KN_KERNEL __attribute__((used, noinline, target("simd128")))
#else
#define KN_KERNEL KN_IN
#endif

typedef double Kn2 __attribute__((vector_size(16)));
typedef double Kn4 __attribute__((vector_size(32)));
typedef int64_t KnM __attribute__((vector_size(32)));
typedef int32_t KnS __attribute__((vector_size(16)));

KN_IN Kn2 kn_2_load(const double* p) { Kn2 v; memcpy(&v, p, sizeof v); return v; }
KN_IN void kn_2_save(double* p, Kn2 v) { memcpy(p, &v, sizeof v); }
KN_IN Kn4 kn_4_load(const double* p) { Kn4 v; memcpy(&v, p, sizeof v); return v; }
KN_IN void kn_4_save(double* p, Kn4 v) { memcpy(p, &v, sizeof v); }
KN_IN Kn4 kn_4_lens(const u32* p) { KnS v; memcpy(&v, p, sizeof v); return __builtin_convertvector(v, Kn4); }
KN_IN Kn4 kn_4_pick(KnM m, Kn4 a, Kn4 b) { return (Kn4)((m & (KnM)a) | (~m & (KnM)b)); }

// Read from memory once per kernel: V8 builds a vector constant again at every use.
KN_IN Kn4 kn_4_one(void) { static const volatile double one = 1.0; return (Kn4){} + one; }

// kn_norm for finite legs that are not both 0; with any other legs both versions leave a partial that is NaN.
KN_IN Kn4 kn_4_near(Kn4 dx, Kn4 dy, Kn4 one) {
  Kn4 x = __builtin_elementwise_abs(dx), y = __builtin_elementwise_abs(dy);
  Kn4 hi = kn_4_pick(x > y, x, y), rat = kn_4_pick(x < y, x, y) / hi;
  return hi * __builtin_elementwise_sqrt(one + rat * rat);
}

KN_IN Kn4 kn_4_hessian_add(Kn4 h, Kn4 dx, Kn4 dy, Kn4 d, Kn4 l, Kn4 c, Kn4 one) {
  Kn4 d2 = d * d, inv = one / (d2 * d), cl = c * l;
  Kn4 xx = c * (one + (l * (dx * dx - d2)) * inv), xy = ((cl * dx) * dy) * inv;
  Kn4 yx = ((cl * dy) * dx) * inv, yy = c * (one + (l * (dy * dy - d2)) * inv);
  Kn4 xeven = __builtin_shufflevector(xx, xy, 0, 4, 2, 6), xodd = __builtin_shufflevector(xx, xy, 1, 5, 3, 7);
  Kn4 yeven = __builtin_shufflevector(yx, yy, 0, 4, 2, 6), yodd = __builtin_shufflevector(yx, yy, 1, 5, 3, 7);
  h = h + __builtin_shufflevector(xeven, yeven, 0, 1, 4, 5);
  h = h + __builtin_shufflevector(xodd, yodd, 0, 1, 4, 5);
  h = h + __builtin_shufflevector(xeven, yeven, 2, 3, 6, 7);
  return h + __builtin_shufflevector(xodd, yodd, 2, 3, 6, 7);
}

// Row p's distances and partials, their sums and, `ahead`, its Hessian over the columns in whole lane groups; answers the
// first column left.
KN_IN u32 kn_4_partials(Kn* k, u32 p, double* sums, double* hs, int ahead) {
  size_t row = KN_AT(k, p, 0);
  const double *x = k->x, *y = k->y, *ck = k->ck + row;
  const u32* len = k->len + row;
  double *pd = k->pd + row, *xy = k->xy + 2 * row;
  Kn4 xp = (Kn4){} + x[p], yp = (Kn4){} + y[p], one = kn_4_one(), h = {0.0};
  Kn2 s = {0.0};
  u32 end = k->n & ~3u;
  for (u32 i = 0; i < end; i += 4) kn_4_save(pd + i, kn_4_near(xp - kn_4_load(x + i), yp - kn_4_load(y + i), one));
  pd[p] = 1.0;
  for (u32 i = 0; i < end; i += 4) {
    Kn4 dx = xp - kn_4_load(x + i), dy = yp - kn_4_load(y + i), d = kn_4_load(pd + i), c = kn_4_load(ck + i), l = kn_4_lens(len + i);
    Kn4 r = l / d, px = c * (dx - r * dx), py = c * (dy - r * dy);
    Kn4 even = __builtin_shufflevector(px, py, 0, 4, 2, 6), odd = __builtin_shufflevector(px, py, 1, 5, 3, 7);
    Kn4 lo = __builtin_shufflevector(even, odd, 0, 1, 4, 5), hi = __builtin_shufflevector(even, odd, 2, 3, 6, 7);
    kn_4_save(xy + 2 * i, lo); kn_4_save(xy + 2 * i + 4, hi);
    s = s + __builtin_shufflevector(lo, lo, 0, 1); s = s + __builtin_shufflevector(lo, lo, 2, 3);
    s = s + __builtin_shufflevector(hi, hi, 0, 1); s = s + __builtin_shufflevector(hi, hi, 2, 3);
    if (ahead) h = kn_4_hessian_add(h, dx, dy, d, l, c, one);
  }
  kn_2_save(sums, s); kn_4_save(hs, h);
  return end;
}
KN_KERNEL u32 kn_4_refresh(Kn* k, u32 p, double* sums, double* hs) { return kn_4_partials(k, p, sums, hs, 0); }
KN_KERNEL u32 kn_4_refresh_ahead(Kn* k, u32 p, double* sums, double* hs) { return kn_4_partials(k, p, sums, hs, 1); }

KN_KERNEL u32 kn_4_hessian(const Kn* k, u32 p, double* hs) {
  size_t row = KN_AT(k, p, 0);
  const double *x = k->x, *y = k->y, *ck = k->ck + row, *pd = k->pd + row;
  const u32* len = k->len + row;
  Kn4 xp = (Kn4){} + x[p], yp = (Kn4){} + y[p], one = kn_4_one(), h = {0.0};
  u32 i = 0;
  for (; i + 4 <= k->n; i += 4)
    h = kn_4_hessian_add(h, xp - kn_4_load(x + i), yp - kn_4_load(y + i), kn_4_load(pd + i), kn_4_lens(len + i), kn_4_load(ck + i), one);
  kn_4_save(hs, h);
  return i;
}

// Where the scalar pairs take over from a vector pass: its end, or column 0 with fresh sums after one that is not finite.
static u32 kn_resume(u32 end, double* sums, double* hs) {
  double nan = (sums[0] - sums[0]) + (sums[1] - sums[1]);
  for (int j = 0; j < 4; j++) nan = nan + (hs[j] - hs[j]);
  if (nan == 0.0) return end;
  memset(sums, 0, 16); memset(hs, 0, 32);
  return 0;
}

KN_IN void kn_hessian_row(const Kn* k, u32 p, double* hs) {
  double unused[2] = {0.0, 0.0};
  for (u32 i = kn_resume(kn_4_hessian(k, p, hs), unused, hs); i < k->n; i++)
    if (i != p) kn_hessian_pair(k, p, i, hs);
}

KN_IN double kn_refresh_row(Kn* k, u32 p, double* hs, int ahead) {
  double s[2];
  u32 end = ahead ? kn_4_refresh_ahead(k, p, s, hs) : kn_4_refresh(k, p, s, hs);
  k->xy[2 * KN_AT(k, p, p)] = 0.0; k->xy[2 * KN_AT(k, p, p) + 1] = 0.0;
  for (u32 i = kn_resume(end, s, hs); i < k->n; i++) {
    if (i == p) continue;
    kn_refresh_pair(k, p, i, s);
    if (ahead) kn_hessian_pair(k, p, i, hs);
  }
  kn_2_save(k->g + 2 * p, kn_2_load(s));
  return kn_norm(s[0], s[1]);
}

// A sum of squares from 2^-900 to just under the square of `delta` belongs to a norm under it.
KN_IN void kn_contend(Kn2 g, u32 u, u32* p, double* delta) {
  Kn2 square = g * g;
  double sum = square[0] + square[1], bar = *delta < 0x1p450 ? *delta * *delta * 0.99999999999 : 0.0;
  if (sum >= 0x1p-900 && sum < bar) return;
  double d = kn_norm(g[0], g[1]);
  if (d > *delta) { *p = u; *delta = d; }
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
  u32 best = 0, u = 0;
  for (; u + 8 <= k->n; u += 8) kn_sum_rows(k, u, 8);
  for (; u < k->n; u++) kn_sum_rows(k, u, 1);
  for (u = 0; u < k->n; u++) kn_contend(kn_2_load(k->g + 2 * u), u, &best, delta);
  return best;
}

KN_KERNEL void kn_outgoing(Kn* k, u32 p) {
  const double* xy = k->xy + 2 * KN_AT(k, p, 0);
  double* q = k->q;
  for (u32 i = 0; i < 2 * k->n; i++) q[i] = 0.0 - xy[i];
}

// Row p's mirrors into column p, the gradients they move and the next vertex to move.
KN_KERNEL u32 kn_settle(Kn* k, u32 p, double* delta) {
  u32 n = k->n, next = p;
  size_t row = KN_AT(k, p, 0);
  const double *q = k->q, *pd = k->pd + row, *xy = k->xy + 2 * row;
  double *g = k->g, *to = k->xy + 2 * p, *to_pd = k->pd + p, top = *delta;
  for (u32 i = 0; i < n; i++, to += 2 * (size_t)n, to_pd += n) {
    Kn2 mirror = 0.0 - kn_2_load(xy + 2 * i), moved = kn_2_load(g + 2 * i) + (mirror - kn_2_load(q + 2 * i));
    kn_2_save(to, mirror); *to_pd = pd[i]; kn_2_save(g + 2 * i, moved);
    kn_contend(moved, i, &next, &top);
  }
  *delta = top;
  return next;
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
  k->pd = io_mem(calloc(nn, 8));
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
