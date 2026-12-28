#!/usr/bin/env python3
"""Writes data/prefab_places.bend: where a world can put each vocabulary prefab (data/search_vocab.bend order), for the
bounds the fast search checks once an attempt's room positions are known.

A source is a room or a layout that can hold the prefab, a map tag item, or a maze that places its layouts, with how far
from the source the prefab can end up. A prefab the ocean stage, the docks or the bunch spawner place, or without any
source, can be anywhere on that shard. `-` prints the module instead."""
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "lib"))
import blob  # noqa: E402
import ids  # noqa: E402

FOREST, CAVES, LATE = 1, 2, 4
KIND_ROOM, KIND_ROOM_CENTRE, KIND_LAYOUT, KIND_LAYOUT_CENTRE, KIND_ITEM, KIND_MAZE = range(6)
LABYRINTH = blob.NONE
CENTRE_POSITION = 1
REACH_SCALE = 4
OFFSET_TILES = 0.25
LAYOUT_SNAP_TILES = 1
CENTRE_SNAP_TILES = 2
MAZE_SNAP_TILES = 1.5
LABYRINTH_CHEST_TILES = 1.5
DEFAULT_MAZE_TILE_SIZE = 8
GRID_WIDTH = 3


def lua_values(table):
    return list((table or {}).values())


def area_prefabs(value, literals):
    if isinstance(value, dict) and "closure" in value:
        return set(literals.get(value["closure"], []))
    if isinstance(value, dict) and "list" in value:
        return {item["prefab"] if isinstance(item, dict) else item for item in value["list"]}
    return set()


def object_extent(obj):
    return max(abs(obj["x"]) + (obj.get("width") or 0), abs(obj["y"]) + (obj.get("height") or 0))


def scale_of(state):
    return 1.0 if state.get("scale") is None else state["scale"]


def counted_extent(state):
    """How far object_layout.lua puts counted objects from the centre: a grid three wide, the edge of a 3 x 3 square or
    a circle of radius 1."""
    total = sum(entry["value"] for entry in state.get("count") or [])
    return max(GRID_WIDTH, math.ceil(total / GRID_WIDTH)) / 2 if total else 0


def widest_extent(state):
    fixed = max((object_extent(obj) for entry in state["layout"] for obj in entry["value"]), default=0)
    return max(fixed, counted_extent(state)) * scale_of(state)


def state_reaches(state, literals):
    """{prefab: how many tiles from the layout's centre it can be on one axis} for one swap state of a layout."""
    reaches = {}
    for entry in state["layout"]:
        for obj in entry["value"]:
            reaches[entry["key"]] = max(reaches.get(entry["key"], 0), object_extent(obj) * scale_of(state))
    spread = {entry["key"] for entry in state.get("count") or []}
    for area in state.get("areas") or []:
        spread |= {area["key"]} | area_prefabs(area["value"], literals)
    for definition in state.get("defs") or []:
        spread |= {definition["key"]} | set(definition["value"])
    return {**reaches, **{prefab: widest_extent(state) for prefab in spread}}


class Layouts:
    def __init__(self, document):
        self.reaches, self.centred, self.half = {}, {}, {}
        literals = {entry["closure"]: entry["literals"] for entry in document.get("area_literals", [])}
        for layout in document["layouts"]:
            merged = {}
            for state in layout["states"]:
                for prefab, reach in state_reaches(state, literals).items():
                    merged[prefab] = max(merged.get(prefab, 0), reach)
            name = layout["name"]
            self.reaches[name] = merged
            self.centred[name] = all(state.get("layout_position") == CENTRE_POSITION for state in layout["states"])
            self.half[name] = max(max(widest_extent(state), len(state.get("ground") or []) / 2)
                                  for state in layout["states"])

    def placed(self, name):
        """[(prefab, tiles from the room's tiles or, for a centred layout, from its site, centred)]"""
        snap = CENTRE_SNAP_TILES if self.centred[name] else LAYOUT_SNAP_TILES
        return [(prefab, reach + snap, self.centred[name]) for prefab, reach in self.reaches[name].items()]


def room_prefabs(room):
    found = set()
    for view in room["contents"].values():
        for field in ("countprefabs", "distributeprefabs"):
            for entry in ((view or {}).get(field) or {}).get("entries", []):
                found.add(entry["key"])
                if isinstance(entry["value"], dict) and "prefabs" in entry["value"]:
                    found.update(entry["value"]["prefabs"].values())
    return found


def distributed_prefabs(distribute):
    """{room: every prefab its distribute tables can pick under any swap state}"""
    return {room["name"]: {entry["key"] for depth in room["depths"] for case in depth["cases"]
                           for entry in distribute["variants"][case["variant"]]["entries"]}
            for room in distribute["rooms"]}


def room_layouts(room):
    return {entry["key"] for view in room["contents"].values()
            for entry in ((view or {}).get("countstaticlayouts") or {}).get("entries", [])}


class Places:
    """The sources of every raw prefab name of one shard, {prefab: {(kind, key): reach in tiles}}, and the prefabs that
    can be anywhere."""

    def __init__(self):
        self.sources, self.anywhere = {}, set()

    def add(self, prefab, kind, key, reach):
        held = self.sources.setdefault(prefab, {})
        held[kind, key] = max(held.get((kind, key), 0), reach)

    def add_room(self, room, layouts, distributed):
        row = ids.room_index(room["name"])
        for prefab in room_prefabs(room) | distributed.get(room["name"], set()):
            self.add(prefab, KIND_ROOM, row, OFFSET_TILES)
        for name in room_layouts(room):
            for prefab, reach, centred in layouts.placed(name):
                self.add(prefab, KIND_ROOM_CENTRE if centred else KIND_ROOM, row, reach)

    def add_layouts(self, layouts):
        for name in layouts.reaches:
            for prefab, reach, centred in layouts.placed(name):
                self.add(prefab, KIND_LAYOUT_CENTRE if centred else KIND_LAYOUT, ids.layout_index(name), reach)

    def add_items(self, maptags):
        for tag in maptags:
            for result in tag["results"]:
                for call in (result["first"], result["second"]):
                    if call.get("kind") == "ITEM":
                        self.add(call["value"], KIND_ITEM, ids.sid(call["value"]), OFFSET_TILES)

    def add_mazes(self, tasks, mazes, layouts):
        shapes = {maze["choice"]: [shape["name"] for shape in maze["shapes"]] for maze in mazes}
        for row, task in enumerate(tasks):
            tiles = task.get("maze_tiles") or {}
            size = task.get("maze_tile_size") or DEFAULT_MAZE_TILE_SIZE
            special, archive = tiles.get("special") or {}, tiles.get("archive") or {}
            tables = (tiles.get("rooms"), tiles.get("bosses"), special.get("start"), special.get("finish"),
                      archive.get("keyroom"))
            for name in {shape for table in tables for choice in lua_values(table) for shape in shapes[choice]}:
                past = max(0, layouts.half[name] + 1 - size) + MAZE_SNAP_TILES
                for prefab, reach in layouts.reaches[name].items():
                    self.add(prefab, KIND_MAZE, row, reach + past)
        self.add("pandoraschest", KIND_MAZE, LABYRINTH, LABYRINTH_CHEST_TILES + LAYOUT_SNAP_TILES)

    def held(self, prefab):
        return len(self.sources.get(prefab, {})), prefab in self.anywhere

    def move(self, source, target):
        before = self.held(target)
        for (kind, key), reach in list(self.sources.get(source, {}).items()):
            self.add(target, kind, key, reach)
        if source in self.anywhere:
            self.anywhere.add(target)
        return self.held(target) != before

    def relabel(self, moves):
        """Gives every target of a relabelling step the sources of the prefabs it can come from."""
        while any([self.move(source, target) for source, target in moves]):
            pass


def task_rooms(task):
    return [task["background_room"], *(choice["key"] for choice in task["room_choices"])]


def keys_of(kinds, indices):
    return {(kind, index) for kind in kinds for index in indices}


def late_keys(story):
    """The rooms and layouts of the tasks the story adds only after KK pass 1 (Story:AddRegionsToMainland)."""
    tasks = [task for task in story["tasks"] if task.get("region_id")]
    names = {task["id"] for task in tasks}
    rooms = {ids.room_index(room) for task in tasks for room in task_rooms(task)}
    layouts = {ids.layout_index(piece["name"]) for piece in story["taskset"]["set_pieces"] if names & set(piece["tasks"])}
    return keys_of((KIND_ROOM, KIND_ROOM_CENTRE), rooms) | keys_of((KIND_LAYOUT, KIND_LAYOUT_CENTRE), layouts)


def bunch_prefabs():
    found = set()
    for bunch in blob.sidecar("ocean.json")["bunches"]:
        found.update([bunch["name"], bunch.get("prefab"), *(bunch.get("prefab_results") or [])])
    return found - {None}


def dock_prefabs(post):
    docks = post["docks"]
    return {"dock_woodposts", "dock_tile_registrator", "monkeyisland_docksafearea"} | {
        entry["prefab"] for entry in docks["dock_prefabs"] + docks["endpoint_prefabs"]}


def proxy_moves(post):
    return [(row["proxy"], real) for table in ("customization_proxies", "randomization_proxies")
            for row in post[table] for real in row["real"]]


def forest_places(post):
    story, document, distribute = (blob.sidecar(name) for name in ("story.json", "layouts.json", "distribute.json"))
    layouts, distributed = Layouts(document), distributed_prefabs(distribute)
    ocean_rooms = set(story["taskset"]["ocean_population"]) | set(story["level"]["ocean_population"])
    places = Places()
    for room in story["rooms"]:
        if room["name"] in ocean_rooms:
            places.anywhere |= room_prefabs(room) | distributed.get(room["name"], set())
            places.anywhere |= {prefab for name in room_layouts(room) for prefab in layouts.reaches[name]}
        else:
            places.add_room(room, layouts, distributed)
    for piece in story["taskset"]["ocean_prefill_setpieces"]:
        places.anywhere |= set(layouts.reaches[piece["name"]])
    places.anywhere |= dock_prefabs(post) | bunch_prefabs()
    places.add_layouts(layouts)
    places.add_items(document["maptags"])
    places.relabel(proxy_moves(post) + [("wormhole_MARKER", post["wormhole_prefab"])])
    return places


def cave_places(post):
    story, document = blob.sidecar("story_caves.json"), blob.sidecar("layouts_caves.json")
    layouts, distributed = Layouts(document), distributed_prefabs(blob.sidecar("distribute_caves.json"))
    caves = blob.sidecar("caves.json")
    places = Places()
    for room in story["rooms"]:
        places.add_room(room, layouts, distributed)
    for room in caves["story"]["rooms"]:
        tiles = room.get("ca") or {}
        for layer in tiles.get("translate", []) + ([tiles["centroid"]] if tiles.get("centroid") else []):
            places.add(layer["item"], KIND_ROOM, ids.room_index(room["name"]), LAYOUT_SNAP_TILES + OFFSET_TILES)
    places.anywhere |= bunch_prefabs()
    places.add_layouts(layouts)
    places.add_items(document["maptags"])
    places.add_mazes(story["tasks"], document["mazes"], layouts)
    places.relabel(proxy_moves(post) + [("wormhole_MARKER", caves["level"]["overrides"]["wormhole_prefab"]),
                                        ("archive_lockbox_dispencer_temp", "archive_lockbox_dispencer")])
    return places


def row_of(prefab, shards, late):
    flags, merged = 0, {}
    for places, flag in shards:
        held = places.sources.get(prefab, {})
        flags |= flag if prefab in places.anywhere or not held else 0
        for key, reach in held.items():
            merged[key] = max(merged.get(key, 0), reach)
    if flags == FOREST | CAVES:
        return [flags]
    flags |= LATE if late & merged.keys() else 0
    groups = {}
    for (kind, key), reach in merged.items():
        groups.setdefault((kind, math.ceil(reach * REACH_SCALE)), []).append(key)
    return [flags] + [unit for (kind, reach), keys in sorted(groups.items())
                      for unit in (kind, reach, len(keys), *sorted(keys))]


def main():
    prefabs = [prefab["id"] for prefab in blob.catalog("forest")["prefabs"]]
    vocabulary = prefabs + [p["id"] for p in blob.catalog("caves")["prefabs"] if p["id"] not in set(prefabs)]
    post = blob.sidecar("ocean_post.json")
    late = late_keys(blob.sidecar("story.json"))
    shards = ((forest_places(post), FOREST), (cave_places(post), CAVES))
    m = blob.Module("prefab_places", "scripts/gen/gen_prefab_places.py",
                    "Where a world can put each vocabulary prefab, relative to its rooms.")
    m.const("anywhere_forest", FOREST)
    m.const("anywhere_caves", CAVES)
    m.const("late_forest", LATE)
    m.comment("Source kinds: a room (data/rooms.bend row) or a layout (data/layouts.bend row) whose prefab is within `reach`",
              "of the room's tiles, the same within `reach` of the room's site, a map tag item (its string id), and a maze",
              "(caves task row) within `reach` of its rooms' tiles or, for labyrinth_task, the Labyrinths' chests, of the box",
              "of its rooms.")
    for name, value in (("room", KIND_ROOM), ("room_centre", KIND_ROOM_CENTRE), ("layout", KIND_LAYOUT),
                        ("layout_centre", KIND_LAYOUT_CENTRE), ("item", KIND_ITEM), ("maze", KIND_MAZE)):
        m.const(f"kind_{name}", value)
    m.const("labyrinth_task", LABYRINTH)
    m.comment("Reaches are in 1/reach_scale tiles.")
    m.const("reach_scale", REACH_SCALE)
    m.table("places", [row_of(prefab, shards, late) for prefab in vocabulary],
            "Row vocabulary id: the shards on which the prefab can be anywhere (anywhere_ bits) and whether the forest's "
            "late rooms can hold it (late_forest), then groups of sources: kind, reach, n, n keys.")
    m.emit()


if __name__ == "__main__":
    main()
