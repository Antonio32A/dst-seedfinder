#!/usr/bin/env python3
"""usage: draft_trials.py SAMPLES_DIR (scripts/gen/calibrate_drafts.sh)
Prints a build's scripts/gen/draft_limits/<build>.json: the limits of SAMPLES_DIR/<shard>.json (draft_limits.cpp) and, for
seedfinder/search/trial.bend, the attempts of the first TRIALS seeds in <shard>-1.txt (seedfinder/draft_samples.bend) as
rows of data/draft_trials.bend."""
import json
import sys
from pathlib import Path

TRIALS = 16
NO_ROOM = (1 << 20) - 1
ROOM, MAZE = 0, 1
ORIGIN, STEP, CELLS = 65536, 64, 1024


def attempts(path):
    """Per seed the lines of its last attempt, by their letter."""
    lines = {}
    for line in path.read_text().splitlines():
        letter, values = line[0], [int(v) for v in line[1:].split()]
        if letter == "s" or (letter in "mv" and "a" in lines):
            lines = {}
        lines.setdefault(letter, []).append(values)
        if letter == "e":
            yield lines


def packed(a, b):
    assert 0 <= a < CELLS and 0 <= b < CELLS, (a, b)
    return a << 10 | b


def cell(grains):
    return min(max((grains - ORIGIN) // STEP + CELLS // 2, 0), CELLS - 1)


def trial(number, lines, holders):
    """The row of the attempt's vertices and graph; adds its rooms to those that hold each kind of room or maze."""
    vertex = {values[0]: v for v, values in enumerate(lines["v"])}
    for node, row, *held in lines["v"]:
        holders.setdefault((ROOM, min(row, NO_ROOM), *held), []).append(packed(number, vertex[node]))
    for task, *nodes in lines.get("m", []):
        holders.setdefault((MAZE, task), []).extend(packed(number, vertex[node]) for node in nodes)
    ends, spots = lines["a"][0], lines["q"][0]
    return {
        "places": [packed(cell(x), cell(y)) for x, y in zip(spots[::2], spots[1::2])],
        "edges": sorted({packed(*sorted(edge)) for edge in zip(ends[::2], ends[1::2])}),
    }


def main():
    samples, document = Path(sys.argv[1]), {}
    for shard in ("forest", "caves"):
        holders = {}
        trials = [trial(i, lines, holders) for lines, i in zip(attempts(samples / f"{shard}-1.txt"), range(TRIALS))]
        document[shard] = {**json.loads((samples / f"{shard}.json").read_text()), "kinds": list(holders),
                           "holders": list(holders.values()), "trials": trials}
    print(json.dumps(document, separators=(",", ":")))


if __name__ == "__main__":
    main()
