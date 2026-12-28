#!/usr/bin/env bash
# usage: [JOBS=N] [SEEDS=N] calibrate_drafts.sh BUILD...
# Measures how near two rooms of a world end up by what an attempt shows before its layout is done, for `world find
# --mode fastest`, and writes scripts/gen/draft_limits/<build>.json, which gen_draft_limits.py turns into
# seedfinder/data/draft_limits.bend and draft_trials.bend: run scripts/gen/regen.sh afterwards. It generates the first
# SEEDS seeds of each shard (3000 by default) with the build's own data up to their tiles (seedfinder/draft_samples.bend,
# which it compiles), JOBS at a time (all threads by default), and keeps the attempts of the first 16. The same data gives
# the same result. The samples stay in build/gen/draft_samples/<build>/.
set -euo pipefail

root="$(cd "$(dirname "$(realpath "$0")")/../.." && pwd)"
cd "$root"
[[ $# -gt 0 ]] || { sed -n 2p "$0" >&2; exit 2; }

jobs="${JOBS:-$(nproc)}"
seeds="${SEEDS:-3000}"
chunk=100
declare -A runs=([forest]=30 [caves]=30)

scripts/build.sh seedfinder/draft_samples.bend build/draft_samples
mkdir -p build/gen scripts/gen/draft_limits
clang++ -O2 -std=c++17 -o build/gen/draft_limits scripts/gen/draft_limits.cpp

for build in "$@"; do
    samples="build/gen/draft_samples/$build"
    mkdir -p "$samples"
    for shard in forest caves; do
        starts="$(seq 1 "$chunk" "$seeds")"
        xargs -P "$jobs" -I{} bash -c '
            to=$(($1 + $2 - 1)); (( to <= $3 )) || to=$3
            build/draft_samples +RTS --threads 1 -RTS "$1" "$to" "$4" --shard "$5" --build "$6" > "$7/$5-$1.txt"
        ' _ {} "$chunk" "$seeds" "${runs[$shard]}" "$shard" "$build" "$samples" <<< "$starts"
        for start in $starts; do
            cat "$samples/$shard-$start.txt"
        done | build/gen/draft_limits "${runs[$shard]}" "$seeds" > "$samples/$shard.json"
    done
    python3 scripts/gen/draft_trials.py "$samples" > "scripts/gen/draft_limits/$build.json"
    echo "wrote   scripts/gen/draft_limits/$build.json"
done
