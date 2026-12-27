import Base
import ../f64/repr.bend as F64Repr
import ./centi.bend as Centi
import ../worldsim/grid.bend as Grid
import ../f64/arith.bend as F64Arith
import ../f32/ops.bend as F32Ops
import ../worldsim/tiles/world.bend as TileWorld
import ../ocean/ents.bend as OceanEnts
import ../populate/entities.bend as Entities
import ../populate/setpiece.bend as PopulateSetpiece
import ../populate/planned.bend as PopulatePlanned
import ../filters/world.bend as FilterWorld
import ../filters/dump.bend as FilterDump
import ../filters/rules.bend as Rules
import ../data/gen_tags.bend as GenTagsData
import ../data/search_vocab.bend as SearchVocab
import ../data/strings.bend as Strings
import ./job.bend as GenJob
import ../data/search_vocab_types.bend as SearchVocabTypes
import ../data/builds.bend as Builds

# The filters' world (filters/world.bend) of a generated world, equal to what FilterWorld.of_bytes reads from the dump of the
# same world's savedata: the dump mod writes every position with printf("%.2f") (trailing zeros cut), and
# AddWorldEntities adds the pocket dimension containers at (0, 0) when the world has none.

def insts_of(ents: List<&2, OceanEnts.Ent>, +v: U32, +index: U32, +windows: Bool) -> List<&2, FilterWorld.Inst>:
  match ents:
    case Nil{}:
      Nil{}
    case Con{OceanEnts.Ent{_, +x, +z, _, _, _}, rest}:
      FilterWorld.inst_of(v, index, Centi.centi(x, windows), Centi.centi(z, windows)) <> insts_of(rest, v, (index + 1 : U32), windows)

def is_pocket(+build: Builds.Build, +v: U32) -> Bool:
  U32.is_eq(v, GenTagsData.vocab_shadow_container(build)) || U32.is_eq(v, GenTagsData.vocab_rabbitkinghorn_container(build))

def pocket_default(pocket: Bool, +v: U32) -> List<&2, FilterWorld.Inst>:
  match pocket:
    case True{}:
      [FilterWorld.Inst{v, 0, F64Repr.zero(), F64Repr.zero(), 0, 0, 3}]
    case False{}:
      Nil{}

def group_of(+build: Builds.Build, ents: List<&2, OceanEnts.Ent>, +v: U32, +windows: Bool) -> List<&2, FilterWorld.Inst>:
  match ents:
    case Nil{}:
      pocket_default(is_pocket(build, v), v)
    case Con{+e, +rest}:
      insts_of(e <> rest, v, 0, windows)

def slot_set(fits: Bool, a: Array<U32>, +sid: U32, +v: U32) -> Array<U32>:
  match fits:
    case True{}:
      a[sid] <- v
      a
    case False{}:
      a

def sid_slots(+build: Builds.Build) -> U32:
  U32.pow(2, GenTagsData.sid_depth(build))

def lookup_fill(+build: Builds.Build, sids: List<&2, U32>, +v: U32, a: Array<U32>) -> Array<U32>:
  match sids:
    case Nil{}:
      a
    case Con{+sid, rest}:
      lookup_fill(build, rest, (v + 1 : U32), slot_set((sid < sid_slots(build) : U32), a, sid, v))

def no_vocab() -> U32:
  65535

# The catalog index of every string id (no_vocab() for the rest).
def lookup(+build: Builds.Build) -> Array<U32>:
  lookup_fill(build, GenTagsData.vocab_prefab_sids(build), 0, Array.new(U32, GenTagsData.sid_depth(build), no_vocab()))

def bucket_depth() -> Nat:
  9n

def bucket_put(known: Bool, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +v: U32, +e: OceanEnts.Ent) -> Array<List<&2, OceanEnts.Ent>>:
  match known:
    case True{}:
      (a, old) = got
      Array.set(List<&2, OceanEnts.Ent>, a, v, e <> old)
    case False{}:
      (a, old) = got
      Array.set(List<&2, OceanEnts.Ent>, a, v, old)

def bucket_add(got: Array<U32> & U32, a: Array<List<&2, OceanEnts.Ent>>, +e: OceanEnts.Ent) -> Array<U32> & Array<List<&2, OceanEnts.Ent>>:
  (ids, +v) = got
  (ids, bucket_put(U32.is_ne(v, no_vocab()), Array.swap(List<&2, OceanEnts.Ent>, a, v, Nil{}), v, e))

def bucket_step(got: Array<U32> & Array<List<&2, OceanEnts.Ent>>, +e: OceanEnts.Ent) -> Array<U32> & Array<List<&2, OceanEnts.Ent>>:
  (ids, a) = got
  bucket_add(ids[OceanEnts.prefab_of(e)], a, e)

# savedata.ents per catalog prefab, oldest first, from the newest-first entity list.
def buckets(ents: List<&2, OceanEnts.Ent>, got: Array<U32> & Array<List<&2, OceanEnts.Ent>>) -> Array<U32> & Array<List<&2, OceanEnts.Ent>>:
  match ents:
    case Nil{}:
      got
    case Con{+e, rest}:
      buckets(rest, bucket_step(got, e))

type Grouped is Type:
  Grouped{groups: List<&2, List<&2, FilterWorld.Inst>>, wormholes: List<&2, OceanEnts.Ent>}

def groups_loop(+build: Builds.Build, n: Nat, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +v: U32, +windows: Bool, +acc: List<&2, List<&2, FilterWorld.Inst>>, +wormholes: List<&2, OceanEnts.Ent>) -> Grouped:
  match n:
    case 0n:
      Grouped{List.reverse(&2, List<&2, FilterWorld.Inst>, acc), wormholes}
    case 1n+p:
      (a, +ents) = got
      groups_loop(build, p, Array.swap(List<&2, OceanEnts.Ent>, a, (v + 1 : U32), Nil{}), (v + 1 : U32), windows, group_of(build, ents, v, windows) <> acc,
        Bool.pick(List<&2, OceanEnts.Ent>, U32.is_eq(v, GenTagsData.vocab_wormhole(build)), ents, wormholes))

def ent_id(+e: OceanEnts.Ent) -> U32:
  match e:
    case OceanEnts.Ent{_, _, _, +id, _, _}:
      id

def ent_target(+e: OceanEnts.Ent) -> U32:
  match e:
    case OceanEnts.Ent{_, _, _, _, +target, _}:
      target

def last_with_id(ents: List<&2, OceanEnts.Ent>, +id: U32, +i: U32, +found: U32) -> U32:
  match ents:
    case Nil{}:
      found
    case Con{+e, rest}:
      last_with_id(rest, id, (i + 1 : U32), Bool.pick(U32, U32.is_eq(ent_id(e), id) && U32.is_ne(ent_target(e), 0), i, found))

def link_if(+exit: U32, +entry: U32, +rest: List<&2, FilterDump.Link>) -> List<&2, FilterDump.Link>:
  Bool.pick(List<&2, FilterDump.Link>, U32.is_eq(exit, no_vocab()), rest, FilterDump.Link{entry, exit} <> rest)

def links_loop(ents: List<&2, OceanEnts.Ent>, +all: List<&2, OceanEnts.Ent>, +i: U32) -> List<&2, FilterDump.Link>:
  match ents:
    case Nil{}:
      Nil{}
    case Con{+e, rest}:
      +more = links_loop(rest, all, (i + 1 : U32))
      Bool.pick(List<&2, FilterDump.Link>, U32.is_zero(ent_target(e)), more, link_if(last_with_id(all, ent_target(e), 0, no_vocab()), i, more))

# The directed wormhole links in savedata order, as wormhole indices: every wormhole with a teleporter target to the
# wormhole of that id.
def links(+wormholes: List<&2, OceanEnts.Ent>) -> List<&2, FilterDump.Link>:
  links_loop(wormholes, wormholes, 0)

def pair_word(+hold: U32, +tile: U32) -> U32:
  ((hold << 16n) .|. tile : U32)

# The packed tiles of a grid with their land bits (FilterWorld.land_bits).
type Packed is Data:
  Packed{tiles: List<&2, U32>, land: List<&2, U32>}

def prepended_if(on: Bool, +x: U32, xs: List<&2, U32>) -> List<&2, U32>:
  match on:
    case True{}:
      x <> xs
    case False{}:
      xs

# The tiles from cell c down to cell 0, two u16 per word (the even cell in the low half), prepended to acc, and their land
# bits, 32 cells to a word with the word in progress in `bits`, prepended to land.
def packed_loop(n: Nat, got: Grid.Grid & U32, +c: U32, +hold: U32, +bits: U32, acc: List<&2, U32>, land: List<&2, U32>) -> Packed:
  match n:
    case 0n:
      Packed{acc, land}
    case 1n+p:
      (g, +cell) = got
      +tile = Grid.tile_of(cell)
      +even = U32.is_zero((c .&. 1 : U32))
      +flush = U32.is_zero((c .&. 31 : U32))
      +word = (bits .|. (FilterWorld.land_flag(tile) << U32.to_nat((c .&. 31 : U32))) : U32)
      packed_loop(p, Grid.get(g, (c - 1 : U32)), (c - 1 : U32), Bool.pick(U32, even, 0, tile), Bool.pick(U32, flush, 0, word),
        prepended_if(even, pair_word(hold, tile), acc), prepended_if(flush, word, land))

def packed_land(g: Grid.Grid, +n: U32) -> Packed:
  packed_loop(U32.to_nat(n), Grid.get(g, (n - 1 : U32)), (n - 1 : U32), 0, 0, Nil{}, Nil{})

def tiles_of(+packed: Packed) -> List<&2, U32>:
  match packed:
    case Packed{+tiles, _}:
      tiles

def packed(g: Grid.Grid, +n: U32) -> List<&2, U32>:
  tiles_of(packed_land(g, n))

# The PLAN section's entries, by name.
def plan_of(+build: Builds.Build, plan: List<&2, PopulatePlanned.Planned>) -> List<&2, FilterDump.Planned>:
  match plan:
    case Nil{}:
      Nil{}
    case Con{PopulatePlanned.Planned{+task, +name, +placed}, rest}:
      FilterDump.Planned{Strings.name(build, task), Strings.name(build, name), placed} <> plan_of(build, rest)

def world_of_groups(+build: Builds.Build, gr: Grouped, +seed: U32, +w: U32, +packed: Packed, +graph: FilterDump.Graph, +plan: List<&2, PopulatePlanned.Planned>) -> FilterWorld.World:
  match gr:
    case Grouped{+groups, +wormholes}:
      match packed:
        case Packed{+tiles, +land}:
          FilterWorld.World{seed, w, w, GenTagsData.vocab_tile_ids(build), groups, FilterWorld.links_of(links(wormholes), groups, GenTagsData.vocab_wormhole(build)), tiles, Some{graph}, Some{plan_of(build, plan)}, land, None{}}

def grouped(+build: Builds.Build, got: Array<U32> & Array<List<&2, OceanEnts.Ent>>, +windows: Bool) -> Grouped:
  (_, a) = got
  +prefabs = GenTagsData.vocab_prefab_sids(build)
  groups_loop(build, List.length(&2, U32, prefabs), Array.swap(List<&2, OceanEnts.Ent>, a, 0, Nil{}), 0, windows, Nil{}, Nil{})

# The filters' world of a generated world (the seed's world attempt on the platform).
def world(+build: Builds.Build, +seed: U32, +windows: Bool, final: GenJob.Final) -> FilterWorld.World:
  match final:
    case GenJob.Final{g, _, +ents, +w, _, _, _, +graph, +plan}:
      world_of_groups(build, grouped(build, buckets(ents, (lookup(build), Array.new(List<&2, OceanEnts.Ent>, bucket_depth(), Nil{}))), windows), seed, w, packed_land(g, (w * w : U32)), graph, plan)

def sid_bucket_add(got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +sid: U32, +e: OceanEnts.Ent) -> Array<List<&2, OceanEnts.Ent>>:
  (a, +old) = got
  Array.set(List<&2, OceanEnts.Ent>, a, sid, e <> old)

# savedata.ents per string id, oldest first, from the newest-first entity list.
def sid_buckets(ents: List<&2, OceanEnts.Ent>, a: Array<List<&2, OceanEnts.Ent>>) -> Array<List<&2, OceanEnts.Ent>>:
  match ents:
    case Nil{}:
      a
    case Con{+e, rest}:
      +sid = OceanEnts.prefab_of(e)
      sid_buckets(rest, sid_bucket_add(Array.swap(List<&2, OceanEnts.Ent>, a, sid, Nil{}), sid, e))

def positions_of(ents: List<&2, OceanEnts.Ent>, +windows: Bool) -> List<&2, FilterDump.Position>:
  match ents:
    case Nil{}:
      Nil{}
    case Con{OceanEnts.Ent{_, +x, +z, _, _, _}, rest}:
      FilterDump.Position{Centi.centi(x, windows), Centi.centi(z, windows)} <> positions_of(rest, windows)

# A prefab's savedata.ents entries, oldest first.
type Named is Data:
  Named{name: String, ents: List<&2, OceanEnts.Ent>}

def named_if(+build: Builds.Build, ents: List<&2, OceanEnts.Ent>, +sid: U32, +acc: List<&2, Named>) -> List<&2, Named>:
  match ents:
    case Nil{}:
      acc
    case Con{+e, +rest}:
      Named{Strings.name(build, sid), e <> rest} <> acc

def named_loop(+build: Builds.Build, n: Nat, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +sid: U32, +acc: List<&2, Named>) -> List<&2, Named>:
  match n:
    case 0n:
      acc
    case 1n+p:
      (a, +ents) = got
      named_loop(build, p, Array.swap(List<&2, OceanEnts.Ent>, a, (sid + 1 : U32), Nil{}), (sid + 1 : U32), named_if(build, ents, sid, acc))

def has_prefab(prefabs: List<&2, Named>, +name: String) -> Bool:
  match prefabs:
    case Nil{}:
      False{}
    case Con{Named{+found, _}, rest}:
      String.eq(found, name) || has_prefab(rest, name)

def with_pocket(+build: Builds.Build, +prefabs: List<&2, Named>, +v: U32) -> List<&2, Named>:
  +name = Maybe.default(&2, String, List.get(&2, String, SearchVocab.prefabs(build), U32.to_nat(v)), "")
  +origin = {OceanEnts.Ent{0, F64Repr.zero(), F64Repr.zero(), 0, 0, 0} : OceanEnts.Ent}
  Bool.pick(List<&2, Named>, has_prefab(prefabs, name), prefabs, Named{name, [origin]} <> prefabs)

def named_le(a: Named, b: Named) -> Bool:
  match a b:
    case Named{x, _} Named{y, _}:
      String.is_le(x, y)

def prefabs_of(named: List<&2, Named>, +windows: Bool) -> List<&2, FilterDump.Prefab>:
  match named:
    case Nil{}:
      Nil{}
    case Con{Named{+name, +ents}, rest}:
      FilterDump.Prefab{name, positions_of(ents, windows)} <> prefabs_of(rest, windows)

# A set piece member with the set piece it belongs to.
type Tagged is Data:
  Tagged{piece: U32, member: FilterDump.Member}

def tagged_ents(ents: List<&2, OceanEnts.Ent>, +prefab: U32, +index: U32, +tail: List<&2, Tagged>) -> List<&2, Tagged>:
  match ents:
    case Nil{}:
      tail
    case Con{OceanEnts.Ent{_, _, _, _, _, +piece}, rest}:
      +more = tagged_ents(rest, prefab, (index + 1 : U32), tail)
      Bool.pick(List<&2, Tagged>, U32.is_zero(piece), more, Tagged{piece, FilterDump.Member{prefab, index}} <> more)

def tagged_of(named: List<&2, Named>, +prefab: U32) -> List<&2, Tagged>:
  match named:
    case Nil{}:
      Nil{}
    case Con{Named{_, +ents}, rest}:
      tagged_ents(ents, prefab, 0, tagged_of(rest, (prefab + 1 : U32)))

# A set piece's members, in ENTS order.
type Group is Data:
  Group{piece: U32, members: List<&2, FilterDump.Member>}

def tagged_ge(a: Tagged, b: Tagged) -> Bool:
  match a b:
    case Tagged{+k, FilterDump.Member{+p, +i}} Tagged{+l, FilterDump.Member{+q, +j}}:
      (k > l : U32) || (U32.is_eq(k, l) && ((p > q : U32) || (U32.is_eq(p, q) && (i >= j : U32))))

# The grouping so far: the set piece of the group in progress, its members and the finished groups.
type Run is Data:
  Run{current: U32, members: List<&2, FilterDump.Member>, groups: List<&2, Group>}

def group_step(same: Bool, +k: U32, +m: FilterDump.Member, +r: Run) -> Run:
  match same r:
    case True{} Run{+current, +members, +groups}:
      Run{current, m <> members, groups}
    case False{} Run{+current, +members, +groups}:
      Run{k, [m], Group{current, members} <> groups}

def group_loop(tagged: List<&2, Tagged>, +r: Run) -> List<&2, Group>:
  match tagged r:
    case Nil{} Run{+current, +members, +groups}:
      Group{current, members} <> groups
    case Con{Tagged{+k, +m}, rest} Run{+current, +members, +groups}:
      group_loop(rest, group_step(U32.is_eq(k, current), k, m, Run{current, members, groups}))

# The members of each set piece, by set piece number (a set piece without members has no group).
def groups_of(+tagged: List<&2, Tagged>) -> List<&2, Group>:
  group_loop(List.sort(~Tagged, ~tagged_ge, tagged), Run{0, Nil{}, Nil{}})

def group_members(groups: List<&2, Group>, +k: U32) -> List<&2, FilterDump.Member>:
  match groups:
    case Con{Group{+piece, +members}, _}:
      Bool.pick(List<&2, FilterDump.Member>, U32.is_eq(piece, k), members, Nil{})
    case Nil{}:
      Nil{}

def groups_after(groups: List<&2, Group>, +k: U32) -> List<&2, Group>:
  match groups:
    case Con{Group{+piece, +members}, +rest}:
      Bool.pick(List<&2, Group>, U32.is_eq(piece, k), rest, Group{piece, members} <> rest)
    case Nil{}:
      Nil{}

def world_centi(+t: F64Repr.F64, +w: U32, +windows: Bool) -> U32:
  Centi.centi(Entities.centred(t, w), windows)

def piece_of(+build: Builds.Build, +p: PopulateSetpiece.Piece, +members: List<&2, FilterDump.Member>, +w: U32, +windows: Bool) -> FilterDump.Piece:
  match p:
    case PopulateSetpiece.Piece{+name, +source, +turn, +cx, +cy, +half, _, _}:
      +x0 = world_centi(F64Arith.sub(cx, half), w, windows)
      +z0 = world_centi(F64Arith.sub(cy, half), w, windows)
      +x1 = world_centi(F64Arith.add(cx, half), w, windows)
      +z1 = world_centi(F64Arith.add(cy, half), w, windows)
      FilterDump.Piece{Strings.name(build, name), source, turn, world_centi(cx, w, windows), world_centi(cy, w, windows), x0, z0, x1, z1, members}

# The set pieces numbered from k, with the members of their groups.
def pieces_of(+build: Builds.Build, pieces: List<&2, PopulateSetpiece.Piece>, +groups: List<&2, Group>, +k: U32, +w: U32, +windows: Bool) -> List<&2, FilterDump.Piece>:
  match pieces:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      piece_of(build, p, group_members(groups, k), w, windows) <> pieces_of(build, rest, groups_after(groups, k), (k + 1 : U32), w, windows)

def tile_name_le(a: FilterDump.TileName, b: FilterDump.TileName) -> Bool:
  match a b:
    case FilterDump.TileName{_, x} FilterDump.TileName{_, y}:
      String.is_le(x, y)

def tile_names_of(tiles: List<&2, SearchVocabTypes.Tile>, ids: List<&2, U32>) -> List<&2, FilterDump.TileName>:
  match tiles ids:
    case Con{SearchVocabTypes.Tile{+name, _}, rest} Con{+id, more}:
      FilterDump.TileName{id, name} <> tile_names_of(rest, more)
    case _ _:
      Nil{}

# A road coordinate in the ENTS unit: 10 * floor((p - w / 2) * 4 * 10) with the game's double arithmetic (so the savedata value
# times 100).
def road_units(+t: F64Repr.F64, +half: F64Repr.F64) -> U32:
  (F64Repr.to_i32(F64Repr.floor(F64Arith.mul(F64Arith.mul(F64Arith.sub(t, half), F64Repr.from_u32(4)), F64Repr.from_u32(10)))) * 10 : U32)

def road_of(+w: U32, +p: TileWorld.Point) -> FilterDump.Position:
  match p:
    case TileWorld.Point{+x, +y}:
      +half = F64Arith.mul(F64Repr.from_u32(w), F64Repr.half())
      +xk = road_units(F32Ops.to_f64(x), half)
      +zk = road_units(F32Ops.to_f64(y), half)
      FilterDump.Position{xk, zk}

def road_positions(points: List<&2, TileWorld.Point>, +w: U32) -> List<&2, FilterDump.Position>:
  match points:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      road_of(w, p) <> road_positions(rest, w)

def roads_kept(roads: List<&2, List<&2, TileWorld.Point>>, +min_road: U32, +w: U32, +weight: U32) -> List<&2, FilterDump.Road>:
  match roads:
    case Nil{}:
      Nil{}
    case Con{+points, rest}:
      +tail = roads_kept(rest, min_road, w, 1)
      Bool.pick(List<&2, FilterDump.Road>, (min_road <= U32.from_nat(List.length(&2, TileWorld.Point, points)) : U32), FilterDump.Road{weight, road_positions(points, w)} <> tail, tail)

# The roads forest_map saves: the polylines with at least min_road points, in order; a kept first road weighs 3 whatever
# GetRoad says, the others 1.
def roads_of(roads: List<&2, List<&2, TileWorld.Point>>, +min_road: U32, +w: U32) -> List<&2, FilterDump.Road>:
  roads_kept(roads, min_road, w, 3)

def named_of(+build: Builds.Build, slots: Nat, a: Array<List<&2, OceanEnts.Ent>>) -> List<&2, Named>:
  +found = named_loop(build, slots, Array.swap(List<&2, OceanEnts.Ent>, a, 0, Nil{}), 0, Nil{})
  List.sort(~Named, ~named_le, with_pocket(build, with_pocket(build, found, GenTagsData.vocab_shadow_container(build)), GenTagsData.vocab_rabbitkinghorn_container(build)))

def dump_of(+build: Builds.Build, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +seed: U32, +windows: Bool, +w: U32, +tiles: List<&2, U32>, +pieces: List<&2, PopulateSetpiece.Piece>, +plan: List<&2, PopulatePlanned.Planned>, +roads: List<&2, FilterDump.Road>, +graph: FilterDump.Graph) -> FilterDump.Dump:
  (a, +wormholes) = got
  +named = named_of(build, U32.to_nat(sid_slots(build)), a)
  FilterDump.Generated{seed, Bool.pick(U32, windows, 1, 2), 0, Builds.number(build), w, w,
    List.sort(~FilterDump.TileName, ~tile_name_le, tile_names_of(SearchVocab.tiles(build), GenTagsData.vocab_tile_ids(build))), tiles,
    prefabs_of(named, windows), links(wormholes), [], Some{pieces_of(build, pieces, groups_of(tagged_of(named, 0)), 1, w, windows)}, Some{plan_of(build, plan)}, Some{roads}, Some{graph}}

# A tentacle pillar with a teleporter: its prefab's position in ENTS, its index in the prefab, its id and its target.
type Pil is Data:
  Pil{prefab: U32, index: U32, id: U32, target: U32}

def is_pillar(+name: String) -> Bool:
  String.eq(name, "tentacle_pillar") || String.eq(name, "tentacle_pillar_atrium")

def pillars_of_prefab(ents: List<&2, OceanEnts.Ent>, +prefab: U32, +index: U32) -> List<&2, Pil>:
  match ents:
    case Nil{}:
      Nil{}
    case Con{OceanEnts.Ent{_, _, _, +id, +target, _}, rest}:
      +tail = pillars_of_prefab(rest, prefab, (index + 1 : U32))
      Bool.pick(List<&2, Pil>, U32.is_zero(target), tail, Pil{prefab, index, id, target} <> tail)

# Every pillar with a teleporter, in savedata order (prefabs in name order, then instance order).
def pillars_named(named: List<&2, Named>, +prefab: U32) -> List<&2, Pil>:
  match named:
    case Nil{}:
      Nil{}
    case Con{Named{+name, +ents}, rest}:
      +tail = pillars_named(rest, (prefab + 1 : U32))
      Bool.pick(List<&2, Pil>, is_pillar(name), List.append(&2, Pil, pillars_of_prefab(ents, prefab, 0), tail), tail)

def pil_id(+p: Pil) -> U32:
  match p:
    case Pil{_, _, +id, _}:
      id

def exit_with_id(pils: List<&2, Pil>, +id: U32, +found: Pil) -> Pil:
  match pils:
    case Nil{}:
      found
    case Con{+p, rest}:
      exit_with_id(rest, id, Bool.pick(Pil, U32.is_eq(pil_id(p), id), p, found))

def pillar_link(+p: Pil, +exit: Pil, +more: List<&2, FilterDump.Pillar>) -> List<&2, FilterDump.Pillar>:
  match p exit:
    case Pil{+ep, +ei, _, _} Pil{+xp, +xi, +xid, _}:
      Bool.pick(List<&2, FilterDump.Pillar>, U32.is_eq(xid, no_vocab()), more, FilterDump.Pillar{ep, ei, xp, xi} <> more)

def pillar_links(pils: List<&2, Pil>, +all: List<&2, Pil>) -> List<&2, FilterDump.Pillar>:
  match pils:
    case Nil{}:
      Nil{}
    case Con{+p, rest}:
      match p:
        case Pil{_, _, _, +target}:
          pillar_link(p, exit_with_id(all, target, Pil{0, 0, no_vocab(), 0}), pillar_links(rest, all))

# The SETP section's pieces: none (no section) for a job that recorded no layouts.
def pieces_section(+build: Builds.Build, pieces: List<&2, PopulateSetpiece.Piece>, groups: List<&2, Group>, +w: U32, +windows: Bool) -> Maybe<&2, List<&2, FilterDump.Piece>>:
  match pieces:
    case Nil{}:
      None{}
    case Con{+p, +rest}:
      Some{pieces_of(build, p <> rest, groups, 1, w, windows)}

def cave_dump_of(+build: Builds.Build, a: Array<List<&2, OceanEnts.Ent>>, +seed: U32, +windows: Bool, +w: U32, +tiles: List<&2, U32>, +pieces: List<&2, PopulateSetpiece.Piece>, +graph: FilterDump.Graph) -> FilterDump.Dump:
  +named = named_of(build, U32.to_nat(U32.pow(2, GenTagsData.cave_sid_depth(build))), a)
  +pillars = pillars_named(named, 0)
  FilterDump.Generated{seed, Bool.pick(U32, windows, 1, 2), 1, Builds.number(build), w, w,
    List.sort(~FilterDump.TileName, ~tile_name_le, tile_names_of(SearchVocab.tiles(build), GenTagsData.vocab_tile_ids(build))), tiles,
    prefabs_of(named, windows), [], pillar_links(pillars, pillars), pieces_section(build, pieces, groups_of(tagged_of(named, 0)), w, windows), None{}, Some{[]}, Some{graph}}

def wormhole_sid(+build: Builds.Build) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, GenTagsData.vocab_prefab_sids(build), U32.to_nat(GenTagsData.vocab_wormhole(build))), 0)

# The world dump (docs/world-dump.md) of a generated world (the seed's world attempt on the platform): every
# savedata.ents entry whatever its prefab, and the pocket dimension containers, per prefab in name order, the
# placed layouts with their members, the level plan, the roads and the topology.
def dump(+build: Builds.Build, +seed: U32, +windows: Bool, final: GenJob.Final) -> FilterDump.Dump:
  match final:
    case GenJob.Final{g, _, +ents, +w, +pieces, +roads, +min_road, +graph, +plan}:
      +tiles = packed(g, (w * w : U32))
      dump_of(build, Array.get(List<&2, OceanEnts.Ent>, sid_buckets(ents, Array.new(List<&2, OceanEnts.Ent>, GenTagsData.sid_depth(build), Nil{})), wormhole_sid(build)),
        seed, windows, w, tiles, pieces, plan, roads_of(roads, min_road, w), graph)

# The world dump of a generated caves world: every savedata.ents entry, the tentacle pillar links, the recorded layouts
# and mazes as set pieces (none when the job did not record them), no roads and the topology.
def dump_caves(+build: Builds.Build, +seed: U32, +windows: Bool, final: GenJob.Final) -> FilterDump.Dump:
  match final:
    case GenJob.Final{g, _, +ents, +w, +pieces, _, _, +graph, _}:
      cave_dump_of(build, sid_buckets(ents, Array.new(List<&2, OceanEnts.Ent>, GenTagsData.cave_sid_depth(build), Nil{})), seed, windows, w, packed(g, (w * w : U32)), pieces, graph)

def cave_slot(+build: Builds.Build, +sid: U32) -> Bool:
  (sid < U32.pow(2, GenTagsData.cave_sid_depth(build)) : U32)

def taken(fits: Bool, a: Array<List<&2, OceanEnts.Ent>>, +sid: U32) -> Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>:
  match fits:
    case True{}:
      Array.swap(List<&2, OceanEnts.Ent>, a, sid, Nil{})
    case False{}:
      (a, Nil{})

def cave_groups(+build: Builds.Build, sids: List<&2, U32>, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +v: U32, +windows: Bool, +acc: List<&2, List<&2, FilterWorld.Inst>>) -> List<&2, List<&2, FilterWorld.Inst>>:
  match sids:
    case Nil{}:
      (_, +ents) = got
      List.reverse(&2, List<&2, FilterWorld.Inst>, group_of(build, ents, v, windows) <> acc)
    case Con{+sid, rest}:
      (a, +ents) = got
      cave_groups(build, rest, taken(cave_slot(build, sid), a, sid), (v + 1 : U32), windows, group_of(build, ents, v, windows) <> acc)

def groups_by_sid(+build: Builds.Build, sids: List<&2, U32>, a: Array<List<&2, OceanEnts.Ent>>, +windows: Bool) -> List<&2, List<&2, FilterWorld.Inst>>:
  match sids:
    case Nil{}:
      Nil{}
    case Con{+sid, rest}:
      cave_groups(build, rest, taken(cave_slot(build, sid), a, sid), 0, windows, Nil{})

def sid_ents(ents: List<&2, OceanEnts.Ent>, +sid: U32, +acc: List<&2, OceanEnts.Ent>) -> List<&2, OceanEnts.Ent>:
  match ents:
    case Nil{}:
      acc
    case Con{+e, rest}:
      sid_ents(rest, sid, Bool.pick(List<&2, OceanEnts.Ent>, U32.is_eq(OceanEnts.prefab_of(e), sid), e <> acc, acc))

def vocab_sid(+sids: List<&2, U32>, +v: U32) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, sids, U32.to_nat(v)), 4294967295)

def pillar_pils(+ents: List<&2, OceanEnts.Ent>, +sids: List<&2, U32>, +v: U32) -> List<&2, Pil>:
  pillars_of_prefab(sid_ents(ents, vocab_sid(sids, v), Nil{}), v, 0)

def cave_links(pillars: List<&2, FilterDump.Pillar>, +groups: List<&2, List<&2, FilterWorld.Inst>>) -> List<&2, FilterWorld.Link>:
  match pillars:
    case Nil{}:
      Nil{}
    case Con{FilterDump.Pillar{+entry_prefab, +entry, +exit_prefab, +exit}, rest}:
      FilterWorld.Link{FilterWorld.instance_at(groups, entry_prefab, entry), FilterWorld.instance_at(groups, exit_prefab, exit)} <> cave_links(rest, groups)

def cave_world_of(+build: Builds.Build, +seed: U32, +w: U32, +groups: List<&2, List<&2, FilterWorld.Inst>>, +links: List<&2, FilterWorld.Link>, +packed: Packed, +graph: FilterDump.Graph) -> FilterWorld.World:
  match packed:
    case Packed{+tiles, +land}:
      FilterWorld.World{seed, w, w, GenTagsData.vocab_tile_ids(build), groups, links, tiles, Some{graph}, None{}, land, None{}}

# The filters' world of a generated caves world, equal to what FilterWorld.of_bytes_in reads from its dump_caves.
def cave_world(+build: Builds.Build, +seed: U32, +windows: Bool, final: GenJob.Final) -> FilterWorld.World:
  match final:
    case GenJob.Final{g, _, +ents, +w, _, _, _, +graph, _}:
      +sids = List.append(&2, U32, GenTagsData.vocab_prefab_sids(build), GenTagsData.cave_vocab_prefab_sids(build))
      +groups = groups_by_sid(build, sids, sid_buckets(ents, Array.new(List<&2, OceanEnts.Ent>, GenTagsData.cave_sid_depth(build), Nil{})), windows)
      +pils = List.append(&2, Pil, pillar_pils(ents, sids, GenTagsData.vocab_tentacle_pillar(build)), pillar_pils(ents, sids, GenTagsData.vocab_tentacle_pillar_atrium(build)))
      cave_world_of(build, seed, w, groups, cave_links(pillar_links(pils, pils), groups), packed_land(g, (w * w : U32)), graph)

# The string ids of the ascending vocabulary ids, from vocabulary id v on.
def needed_sids(sids: List<&2, U32>, ids: List<&2, U32>, +v: U32) -> List<&2, U32>:
  match sids ids:
    case Con{+sid, rest} Con{+id, +more}:
      +hit = U32.is_eq(id, v)
      +tail = needed_sids(rest, Bool.pick(List<&2, U32>, hit, more, id <> more), (v + 1 : U32))
      Bool.pick(List<&2, U32>, hit, sid <> tail, tail)
    case _ _:
      Nil{}

def flags_of(sids: List<&2, U32>, +slots: U32, a: Array<U32>) -> Array<U32>:
  match sids:
    case Nil{}:
      a
    case Con{+sid, rest}:
      flags_of(rest, slots, slot_set((sid < slots : U32), a, sid, 1))

def flagged_add(keep: Bool, a: Array<List<&2, OceanEnts.Ent>>, +sid: U32, +e: OceanEnts.Ent) -> Array<List<&2, OceanEnts.Ent>>:
  match keep:
    case True{}:
      sid_bucket_add(Array.swap(List<&2, OceanEnts.Ent>, a, sid, Nil{}), sid, e)
    case False{}:
      a

def flagged_step(got: Array<U32> & U32, a: Array<List<&2, OceanEnts.Ent>>, +sid: U32, +e: OceanEnts.Ent) -> Array<U32> & Array<List<&2, OceanEnts.Ent>>:
  (flags, +flag) = got
  (flags, flagged_add(U32.is_ne(flag, 0), a, sid, e))

# sid_buckets of the entities whose string id is flagged.
def flagged_buckets(ents: List<&2, OceanEnts.Ent>, got: Array<U32> & Array<List<&2, OceanEnts.Ent>>) -> Array<U32> & Array<List<&2, OceanEnts.Ent>>:
  match ents:
    case Nil{}:
      got
    case Con{+e, rest}:
      (flags, a) = got
      +sid = OceanEnts.prefab_of(e)
      flagged_buckets(rest, flagged_step(flags[sid], a, sid, e))

def buckets_only(got: Array<U32> & Array<List<&2, OceanEnts.Ent>>) -> Array<List<&2, OceanEnts.Ent>>:
  (_, a) = got
  a

def taken_head(a: Array<List<&2, OceanEnts.Ent>>, sids: List<&2, U32>, +slots: U32) -> Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>:
  match sids:
    case Nil{}:
      (a, Nil{})
    case Con{+sid, _}:
      taken((sid < slots : U32), a, sid)

def found_loop(sids: List<&2, U32>, got: Array<List<&2, OceanEnts.Ent>> & List<&2, OceanEnts.Ent>, +slots: U32) -> List<&2, List<&2, OceanEnts.Ent>>:
  match sids:
    case Nil{}:
      Nil{}
    case Con{_, +rest}:
      (a, +ents) = got
      ents <> found_loop(rest, taken_head(a, rest, slots), slots)

# The entities of each of these string ids (none for one past 2^depth), oldest first; the entity list is not walked when
# there are none.
def found_ents(+sids: List<&2, U32>, ents: List<&2, OceanEnts.Ent>, +depth: Nat) -> List<&2, List<&2, OceanEnts.Ent>>:
  match sids:
    case Nil{}:
      Nil{}
    case Con{_, _}:
      +slots = U32.pow(2, depth)
      found_loop(sids, taken_head(buckets_only(flagged_buckets(ents, (flags_of(sids, slots, Array.new(U32, depth, 0)), Array.new(List<&2, OceanEnts.Ent>, depth, Nil{})))), sids, slots), slots)

def empty_groups(n: Nat, +tail: List<&2, List<&2, FilterWorld.Inst>>) -> List<&2, List<&2, FilterWorld.Inst>>:
  match n:
    case 0n:
      tail
    case 1n+p:
      empty_groups(p, Nil{} <> tail)

# The groups of the ascending vocabulary ids from their entities, from vocabulary id v up to the last of them, the
# groups between them empty.
def needed_groups(+build: Builds.Build, ids: List<&2, U32>, found: List<&2, List<&2, OceanEnts.Ent>>, +v: U32, +windows: Bool) -> List<&2, List<&2, FilterWorld.Inst>>:
  match ids found:
    case Con{+id, more} Con{+ents, rest}:
      empty_groups(U32.to_nat((id - v : U32)), group_of(build, ents, id, windows) <> needed_groups(build, more, rest, (id + 1 : U32), windows))
    case _ _:
      Nil{}

def found_of(ids: List<&2, U32>, found: List<&2, List<&2, OceanEnts.Ent>>, +v: U32) -> List<&2, OceanEnts.Ent>:
  match ids found:
    case Con{+id, more} Con{+ents, rest}:
      Bool.pick(List<&2, OceanEnts.Ent>, U32.is_eq(id, v), ents, found_of(more, rest, v))
    case _ _:
      Nil{}

# The land bits from cell c down to cell 0, as packed_loop makes them.
def land_loop(n: Nat, got: Grid.Grid & U32, +c: U32, +bits: U32, land: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      land
    case 1n+p:
      (g, +cell) = got
      +flush = U32.is_zero((c .&. 31 : U32))
      +word = (bits .|. (FilterWorld.land_flag(Grid.tile_of(cell)) << U32.to_nat((c .&. 31 : U32))) : U32)
      land_loop(p, Grid.get(g, (c - 1 : U32)), (c - 1 : U32), Bool.pick(U32, flush, 0, word), prepended_if(flush, word, land))

def land_for(walk: Bool, g: Grid.Grid, +n: U32) -> List<&2, U32>:
  match walk:
    case True{}:
      land_loop(U32.to_nat(n), Grid.get(g, (n - 1 : U32)), (n - 1 : U32), 0, Nil{})
    case False{}:
      Nil{}

def land_kept(walk: Bool, +packed: Packed) -> Packed:
  match walk packed:
    case True{} _:
      packed
    case False{} Packed{+tiles, _}:
      Packed{tiles, Nil{}}

# packed_land with the tile pairs and the land bits each left out (Nil) unless needed.
def packed_for(tiles: Bool, +walk: Bool, g: Grid.Grid, +n: U32) -> Packed:
  match tiles:
    case True{}:
      land_kept(walk, packed_land(g, n))
    case False{}:
      Packed{Nil{}, land_for(walk, g, n)}

def plan_for(needed: Bool, +build: Builds.Build, plan: List<&2, PopulatePlanned.Planned>) -> Maybe<&2, List<&2, FilterDump.Planned>>:
  match needed:
    case True{}:
      Some{plan_of(build, plan)}
    case False{}:
      None{}

def wormhole_links_for(follow: Bool, +build: Builds.Build, +ids: List<&2, U32>, +found: List<&2, List<&2, OceanEnts.Ent>>, +groups: List<&2, List<&2, FilterWorld.Inst>>) -> List<&2, FilterWorld.Link>:
  match follow:
    case True{}:
      FilterWorld.links_of(links(found_of(ids, found, GenTagsData.vocab_wormhole(build))), groups, GenTagsData.vocab_wormhole(build))
    case False{}:
      Nil{}

def found_pils(+ids: List<&2, U32>, +found: List<&2, List<&2, OceanEnts.Ent>>, +v: U32) -> List<&2, Pil>:
  pillars_of_prefab(found_of(ids, found, v), v, 0)

def pillar_links_for(follow: Bool, +build: Builds.Build, +ids: List<&2, U32>, +found: List<&2, List<&2, OceanEnts.Ent>>, +groups: List<&2, List<&2, FilterWorld.Inst>>) -> List<&2, FilterWorld.Link>:
  match follow:
    case True{}:
      +pils = List.append(&2, Pil, found_pils(ids, found, GenTagsData.vocab_tentacle_pillar(build)), found_pils(ids, found, GenTagsData.vocab_tentacle_pillar_atrium(build)))
      cave_links(pillar_links(pils, pils), groups)
    case False{}:
      Nil{}

def search_world_of(+build: Builds.Build, +seed: U32, +w: U32, +groups: List<&2, List<&2, FilterWorld.Inst>>, +links: List<&2, FilterWorld.Link>, +tiles: Bool, +packed: Packed, +graph: Maybe<&2, FilterDump.Graph>, +plan: Maybe<&2, List<&2, FilterDump.Planned>>) -> FilterWorld.World:
  match packed:
    case Packed{+pairs, +land}:
      FilterWorld.World{seed, w, w, Bool.pick(List<&2, U32>, tiles, GenTagsData.vocab_tile_ids(build), Nil{}), groups, links, pairs, graph, plan, land, None{}}

# The filters' world of a generated world as a search with these needs reads it (Rules.Needs): the world of `world`
# with the groups of the needed prefabs up to the last of them (the others empty), and the links, tile ids and pairs,
# land bits, topology and level plan only when needed, and the landmasses labelled when needed. Without needed prefabs
# the entities are not walked.
def world_for(+build: Builds.Build, +seed: U32, +windows: Bool, +needs: Rules.Needs, final: GenJob.Final) -> FilterWorld.World:
  match needs final:
    case Rules.Needs{+ids, +links, +tiles, +land, +graph, +plan, +masses} GenJob.Final{g, _, +ents, +w, _, _, _, +topology, +planned}:
      +found = found_ents(needed_sids(GenTagsData.vocab_prefab_sids(build), ids, 0), ents, GenTagsData.sid_depth(build))
      +groups = needed_groups(build, ids, found, 0, windows)
      FilterWorld.with_landmasses(search_world_of(build, seed, w, groups, wormhole_links_for(links, build, ids, found, groups), tiles, packed_for(tiles, land, g, (w * w : U32)),
        Bool.pick(Maybe<&2, FilterDump.Graph>, graph, Some{topology}, None{}), plan_for(plan, build, planned)), masses)

# cave_world as a search with these needs reads it, as world_for restricts world (the pillar links when needed).
def cave_world_for(+build: Builds.Build, +seed: U32, +windows: Bool, +needs: Rules.Needs, final: GenJob.Final) -> FilterWorld.World:
  match needs final:
    case Rules.Needs{+ids, +links, +tiles, +land, +graph, _, +masses} GenJob.Final{g, _, +ents, +w, _, _, _, +topology, _}:
      +sids = needed_sids(List.append(&2, U32, GenTagsData.vocab_prefab_sids(build), GenTagsData.cave_vocab_prefab_sids(build)), ids, 0)
      +found = found_ents(sids, ents, GenTagsData.cave_sid_depth(build))
      +groups = needed_groups(build, ids, found, 0, windows)
      FilterWorld.with_landmasses(search_world_of(build, seed, w, groups, pillar_links_for(links, build, ids, found, groups), tiles, packed_for(tiles, land, g, (w * w : U32)),
        Bool.pick(Maybe<&2, FilterDump.Graph>, graph, Some{topology}, None{}), None{}), masses)
