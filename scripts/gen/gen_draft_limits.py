#!/usr/bin/env python3
"""Generates data/draft_limits.bend and data/draft_trials.bend from scripts/gen/draft_limits/<build>.json, which
scripts/gen/calibrate_drafts.sh measures with the build's own world generation. A build without that file has no limits (`farthest` is 0)."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
import blob  # noqa: E402

SHARDS = ("forest", "caves")


def limits():
    path = blob.GEN / "draft_limits" / f"{blob.build()}.json"
    document = json.loads(path.read_text()) if path.exists() else {}
    return [document.get(shard, {"runs": 0, "hop_floors": [], "draft_floors": [], "kinds": [], "holders": [], "trials": []}) for shard in SHARDS]


def farthest(shard):
    return max(shard["hop_floors"] + shard["draft_floors"], default=0)


def emit_trials(shards):
    forest, caves = shards
    m = blob.Module("draft_trials", "scripts/gen/gen_draft_limits.py",
                    "Attempts of a few seeds, on which a fastest search tries its early looks (search/trial.bend).")
    m.comment("Shard: 0 the forest, 1 the caves, whose rows come last in every table.")
    for name, rows in (("trial", "trials"), ("kind", "kinds")):
        m.code(f"""
def {rows}_of(+shard: U32) -> U32:
  Bool.pick(U32, U32.is_zero(shard), {len(forest[rows])}, {len(caves[rows])})

def first_{name}(+shard: U32) -> U32:
  Bool.pick(U32, U32.is_zero(shard), 0, {len(forest[rows])})
""")
    m.table("kinds", [kind for shard in shards for kind in shard["kinds"]],
            "Row kind: 0, a row of rooms.bend, the number of layouts, the layouts and the map tag items of a kind of room, or 1 and the"
            " caves task of a maze.")
    m.table("holders", [rooms for shard in shards for rooms in shard["holders"]],
            "Row kind: the rooms of that kind or maze, the number of the trial and the vertex in the story's graph, 10 bits each.")
    trials = [trial for shard in shards for trial in shard["trials"]]
    m.table("places", [t["places"] for t in trials], "Row trial: every vertex's place on the draft, x and y in 2 tiles, 10 bits each.")
    m.table("edges", [t["edges"] for t in trials], "Row trial: the graph's edges, two vertices of 10 bits each.")
    m.emit()


def main():
    shards = limits()
    emit_trials(shards)
    forest, caves = shards
    m = blob.Module("draft_limits", "scripts/gen/gen_draft_limits.py",
                    "How near two rooms can end up, by what a world attempt shows before its layout is done.")
    m.comment("Shard: 0 the forest, 1 the caves. The runs of KK pass 1 a draft stops after (0: this build is not calibrated).")
    m.code(f"""
def runs(+shard: U32) -> U32:
  Bool.pick(U32, U32.is_zero(shard), {forest["runs"]}, {caves["runs"]})
""")
    m.comment("The largest floor of both tables below, in grains (1/32 tile).")
    m.code(f"""
def farthest(+shard: U32) -> U32:
  Bool.pick(U32, U32.is_zero(shard), {farthest(forest)}, {farthest(caves)})
""")
    m.comment("Distances in grains (1/32 tile) that nearly all pairs of rooms keep to once the layout is done.")
    m.table("hop_floors", [forest["hop_floors"], caves["hop_floors"]],
            "Row shard: by the hops between the two rooms in the story's graph; more hops count as the last entry.")
    m.table("draft_floors", [forest["draft_floors"], caves["draft_floors"]],
            "Row shard: by the distance of the two rooms' sites after `runs` runs, an entry for every 2 tiles.")
    m.emit()


if __name__ == "__main__":
    main()
