// usage: draft_limits RUNS SEEDS < samples (seedfinder/draft_samples.bend) -> one shard's limits as JSON
// (scripts/gen/calibrate_drafts.sh).
// Of every attempt and pair of room types it takes the nearest pair of rooms in the end, the fewest hops and the nearest
// pair on the draft. For every distance the attempts whose rooms end up at most that far apart give the hops and the
// draft distance that KEPT of them stay within; a floor is the largest distance whose limit is still below the entry's
// hops or draft distance. Pairs of types that are near in at least one of COMMON attempts all weigh the same: only the
// first SEEDS / COMMON attempts of a pair count.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <string>
#include <vector>

namespace {

constexpr int GRAINS = 32, STEP = 2, FIRST = 10, LAST = 150, COMMON = 120, UNREACHED = 1 << 20;
constexpr int HOP_ENTRIES = 64, DRAFT_ENTRIES = 128;
constexpr double KEPT = 0.98;
constexpr long NO_ROOM = 4294967295;

struct Point { double x = 0, y = 0; };
struct Nearest { double end = 1e9, draft = 1e9; int hops = UNREACHED; };
using Pair = std::pair<long, long>;

double between(Point a, Point b) { return std::hypot(a.x - b.x, a.y - b.y) / GRAINS; }

std::vector<long> numbers(const char* text) {
  std::vector<long> found;
  char* end;
  for (long value = strtol(text, &end, 10); end != text; value = strtol(text, &end, 10)) {
    found.push_back(value);
    text = end;
  }
  return found;
}

struct Attempt {
  std::vector<long> nodes, rooms;
  std::vector<std::vector<int>> neighbours;
  std::vector<Point> draft;
  std::map<long, Point> sites;

  std::vector<int> hops_from(int start) const {
    std::vector<int> hops(nodes.size(), UNREACHED), queue{start};
    hops[start] = 0;
    for (size_t head = 0; head < queue.size(); head++) {
      int from = queue[head];
      for (int next : neighbours[from])
        if (hops[next] == UNREACHED) {
          hops[next] = hops[from] + 1;
          queue.push_back(next);
        }
    }
    return hops;
  }

  bool usable(size_t v) const { return rooms[v] != NO_ROOM && sites.count(nodes[v]); }

  std::map<Pair, Nearest> nearest() const {
    std::map<Pair, Nearest> found;
    for (size_t a = 0; a < nodes.size(); a++) {
      if (!usable(a)) continue;
      std::vector<int> hops = hops_from(a);
      for (size_t b = 0; b < nodes.size(); b++) {
        if (a == b || !usable(b) || rooms[a] > rooms[b]) continue;
        Nearest& near = found[{rooms[a], rooms[b]}];
        near.end = std::min(near.end, between(sites.at(nodes[a]), sites.at(nodes[b])));
        near.draft = std::min(near.draft, between(draft[a], draft[b]));
        near.hops = std::min(near.hops, hops[b]);
      }
    }
    return found;
  }
};

struct Pool {
  long per_pair;
  std::map<Pair, long> taken;
  std::vector<double> hops, drafts;

  void add(const Pair& pair, const Nearest& near) {
    if (taken[pair]++ >= per_pair) return;
    hops.push_back(near.hops);
    drafts.push_back(near.draft);
  }
};

double limit(std::vector<double>& values) {
  size_t at = std::min(values.size() - 1, size_t(KEPT * values.size()));
  std::nth_element(values.begin(), values.begin() + at, values.end());
  return values[at];
}

void print_floors(const char* name, std::vector<double> limits, int entries, int step) {
  for (size_t i = 1; i < limits.size(); i++) limits[i] = std::max(limits[i], limits[i - 1]);
  printf("\"%s\": [", name);
  for (int i = 0; i < entries; i++) {
    int below = std::lower_bound(limits.begin(), limits.end(), double(i * step)) - limits.begin();
    printf("%s%d", i ? ", " : "", below ? (FIRST + (below - 1) * STEP) * GRAINS : 0);
  }
  printf("]");
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: draft_limits RUNS SEEDS < samples\n");
    return 2;
  }
  std::vector<Pool> pools((LAST - FIRST) / STEP + 1, Pool{std::max(1L, atol(argv[2]) / COMMON), {}, {}, {}});
  Attempt attempt;
  char* line = nullptr;
  size_t size = 0;
  long attempts = 0;
  while (getline(&line, &size, stdin) > 0) {
    std::vector<long> values = numbers(line + 1);
    if (line[0] == 's' || (line[0] == 'v' && !attempt.neighbours.empty())) attempt = Attempt();
    if (line[0] == 'v') {
      attempt.nodes.push_back(values.at(0));
      attempt.rooms.push_back(values.at(1));
    } else if (line[0] == 'a') {
      attempt.neighbours.resize(attempt.nodes.size());
      for (size_t i = 0; i + 1 < values.size(); i += 2) attempt.neighbours.at(values[i]).push_back(values[i + 1]);
    } else if (line[0] == 'q') {
      for (size_t i = 0; i + 1 < values.size(); i += 2) attempt.draft.push_back({double(values[i]), double(values[i + 1])});
    } else if (line[0] == 'r') {
      attempt.sites[values.at(0)] = {double(values.at(1)), double(values.at(2))};
    } else if (line[0] == 'e') {
      attempts++;
      for (const auto& [pair, near] : attempt.nearest())
        for (size_t i = 0; i < pools.size(); i++)
          if (near.end <= FIRST + int(i) * STEP) pools[i].add(pair, near);
    }
  }
  std::vector<double> hops, drafts;
  for (Pool& pool : pools) {
    if (pool.hops.empty()) {
      fprintf(stderr, "draft_limits: too few samples (%ld attempts)\n", attempts);
      return 1;
    }
    hops.push_back(limit(pool.hops));
    drafts.push_back(limit(pool.drafts));
  }
  printf("{\"runs\": %d, \"attempts\": %ld, ", atoi(argv[1]), attempts);
  print_floors("hop_floors", hops, HOP_ENTRIES, 1);
  printf(", ");
  print_floors("draft_floors", drafts, DRAFT_ENTRIES, STEP);
  printf("}\n");
}
