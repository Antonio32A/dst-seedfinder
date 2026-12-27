import Base
import ../rng/pcg.bend as Pcg
import ../data/layouts.bend as Layouts
import ../worldsim/points.bend as Points
import ../storygen/graph.bend as StoryGraph
import ./counts.bend as PopulateCounts
import ./layout.bend as PopulateLayout
import ./nodes.bend as PopulateNodes
import ./place.bend as PopulatePlace
import ./state.bend as PopulateState
import ./setpiece.bend as PopulateSetpiece
import ../data/builds.bend as Builds

# Node:ConvertGround (graphnode.lua) over Graph:ConvertGround's node order: per node with terrain_contents, each
# countstaticlayouts entry (closures called with the site area) that many times, then the map tag static layouts,
# each through object_layout.Convert (LayoutForDefinition, ConvertLayoutToEntitylist, ReserveAndPlaceLayout).

def objs_of(items: List<&2, PopulateLayout.Item>) -> List<&2, PopulateState.Obj>:
  match items:
    case Nil{}:
      Nil{}
    case Con{PopulateLayout.Item{+prefab, +x, +y, _}, rest}:
      PopulateState.Obj{prefab, x, y} <> objs_of(rest)

def converted(+build: Builds.Build, got: List<&2, PopulateLayout.Item> & Pcg.Rng, +c: PopulateState.Ctx, +node: U32, +name: U32, +source: U32, +v: U32, +before: Pcg.Rng, l: PopulateState.Land) -> PopulateState.Land:
  (+items, +rng) = got
  PopulatePlace.place(build, c, node, name, source, v, items, PopulateState.noted(PopulateState.with_rng(l, rng), PopulateState.EItems{name, objs_of(items), before, rng}))

def placed_note(got: PopulateState.Land & Pcg.Rng) -> PopulateState.Land:
  (l, +after) = got
  PopulateState.noted(l, PopulateState.EPlaced{after})

# object_layout.Convert(node, name, add_fn) for layout index `layout` (from `source`, populate/setpiece.bend).
def convert(+build: Builds.Build, +c: PopulateState.Ctx, +node: U32, +name: U32, +source: U32, +layout: U32, l: PopulateState.Land) -> PopulateState.Land:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      +v = Layouts.variant(build, layout, PopulateState.swaps_of(c))
      placed_note(PopulateState.rng_of(converted(build, PopulateLayout.convert(build, PopulateState.swaps_of(c), layout, rng), c, node, name, source, v, rng,
        PopulateState.noted(PopulateState.Land{g, rng, ents, events}, PopulateState.ELayout{node, name, rng}))))

def repeat(+build: Builds.Build, n: Nat, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32, +name: U32, +source: U32, +layout: U32) -> PopulateState.Land:
  match n:
    case 0n:
      l
    case 1n+p:
      repeat(build, p, convert(build, c, node, name, source, layout, l), c, node, name, source, layout)

def counted_statics(+build: Builds.Build, got: U32 & Pcg.Rng, +c: PopulateState.Ctx, +node: U32, +name: U32, +source: U32, +layout: U32, l: PopulateState.Land) -> PopulateState.Land:
  (+n, rng) = got
  repeat(build, U32.to_nat(n), PopulateState.with_rng(l, rng), c, node, name, source, layout)

def is_piece(pieces: List<&2, PopulateNodes.Static>, +key: U32) -> Bool:
  match pieces:
    case Nil{}:
      False{}
    case Con{PopulateNodes.Static{+k, _, _, _}, rest}:
      U32.is_eq(k, key) || is_piece(rest, key)

def source_of(+build: Builds.Build, +s: StoryGraph.St, +sl: PopulateNodes.Slots, +node: U32, +key: U32) -> U32:
  +start = PopulateNodes.is_start(s, node) && U32.is_eq(key, PopulateNodes.start_key(build, s, node))
  Bool.pick(U32, start, PopulateSetpiece.start(), Bool.pick(U32, is_piece(PopulateNodes.pieces(build, sl, node), key), PopulateSetpiece.task(), PopulateSetpiece.room()))

# Where a countstaticlayouts entry comes from, when the context records the placed layouts.
def static_source(+build: Builds.Build, on: Bool, +c: PopulateState.Ctx, +node: U32, +key: U32) -> U32:
  match on:
    case False{}:
      PopulateSetpiece.room()
    case True{}:
      source_of(build, PopulateState.story_of(c), PopulateState.slots_of(c), node, key)

def statics_loop(+build: Builds.Build, xs: List<&2, PopulateNodes.Static>, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32, +area: U32) -> PopulateState.Land:
  match xs:
    case Nil{}:
      l
    case Con{PopulateNodes.Static{+key, +kind, +value, +layout}, rest}:
      match l:
        case PopulateState.Land{g, +rng, +ents, +events}:
          +source = static_source(build, PopulateState.pieces_of(c), c, node, key)
          statics_loop(build, rest, counted_statics(build, PopulateCounts.value_of(kind, value, area, PopulateState.width_of(c), rng), c, node, key, source, layout,
            PopulateState.Land{g, rng, ents, events}), c, node, area)

def extras_loop(+build: Builds.Build, xs: List<&2, U32>, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32) -> PopulateState.Land:
  match xs:
    case Nil{}:
      l
    case Con{+layout, rest}:
      extras_loop(build, rest, convert(build, c, node, Layouts.name(build, Layouts.variant(build, layout, PopulateState.swaps_of(c))), PopulateSetpiece.map_tag(), layout, l), c, node)

def ground_body(+build: Builds.Build, on: Bool, l: PopulateState.Land, +c: PopulateState.Ctx, +node: U32) -> PopulateState.Land:
  match on:
    case False{}:
      l
    case True{}:
      +s = PopulateState.story_of(c)
      +area = Points.site_area(PopulateState.sites_of(c), PopulateState.site_of(c, node))
      extras_loop(build, PopulateNodes.extra_layouts(PopulateState.slots_of(c), node), statics_loop(build, PopulateNodes.statics(build, s, PopulateState.slots_of(c), node), l, c, node, area), c, node)

def noted_node(got: PopulateState.Land & Pcg.Rng, +node: U32, +before: Pcg.Rng) -> PopulateState.Land:
  (l, +after) = got
  PopulateState.noted(l, PopulateState.EConvertNode{node, before, after})

def ground_node(+build: Builds.Build, +c: PopulateState.Ctx, +node: U32, l: PopulateState.Land) -> PopulateState.Land:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      +s = PopulateState.story_of(c)
      noted_node(PopulateState.rng_of(ground_body(build, PopulateNodes.has_contents(build, s, node), PopulateState.Land{g, rng, ents, events}, c, node)), node, rng)

def ground_loop(+build: Builds.Build, nodes: List<&2, U32>, l: PopulateState.Land, +c: PopulateState.Ctx) -> PopulateState.Land:
  match nodes:
    case Nil{}:
      l
    case Con{+node, rest}:
      ground_loop(build, rest, ground_node(build, c, node, l), c)

def noted_land(got: PopulateState.Land & Pcg.Rng, +c: PopulateState.Ctx, +before: Pcg.Rng) -> PopulateState.Land:
  (l, +after) = got
  PopulateState.digest(PopulateState.noted(l, PopulateState.ELand{False{}, before, after}), c, 0)

# Graph:ConvertGround on the root: every node of pairs(root:GetNodes(true)).
def convert_ground(+build: Builds.Build, +c: PopulateState.Ctx, l: PopulateState.Land) -> PopulateState.Land:
  match l:
    case PopulateState.Land{g, +rng, +ents, +events}:
      noted_land(PopulateState.rng_of(ground_loop(build, PopulateNodes.convert_order(PopulateState.story_of(c)), PopulateState.Land{g, rng, ents, events}, c)), c, rng)
