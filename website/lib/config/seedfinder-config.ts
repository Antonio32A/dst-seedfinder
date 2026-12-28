import type { SwapCategory } from "@/lib/catalog/level-types";
import type { SearchMode } from "@/lib/jobs/search-mode";
import type { GameBuild } from "./game-builds";

export const CONFIG_VERSION = 3;
/** The format versions written before builds: the finder refuses them, the site upgrades them. */
export const LEGACY_CONFIG_VERSIONS: readonly unknown[] = [1, 2];
/** The build every config of a legacy format version was written for. */
export const LEGACY_CONFIG_BUILD: GameBuild = 756039;

export const MAX_UINT32 = 4_294_967_295;
export const MAX_DISTANCE = 1_000_000;
export const WORLD_UNITS_PER_TILE = 4;

export const MAX_FILTERS = 25;
export const MAX_RULES_PER_SECTION = 16;
export const MAX_PREFAB_IDS = 16;
export const MAX_SET_PIECES_PER_RULE = 16;
export const MAX_TASKS_PER_LIST = 25;
export const MIN_ROUTE_STOPS = 1;
export const MAX_ROUTE_STOPS = 6;
export const MAX_TILE_NAMES = 16;
export const MAX_FILTER_NAME_LENGTH = 40;

export const MIN_WANTED = 1;
export const MAX_WANTED = 100;
export const DEFAULT_START_SEED = 0;

export const METRICS = ["straight", "walk"] as const;
export type Metric = (typeof METRICS)[number];
export const DEFAULT_METRIC: Metric = "straight";
export const DEFAULT_LINKS = false;

export const ROUTE_ORDERS = ["any", "fixed"] as const;
export type RouteOrder = (typeof ROUTE_ORDERS)[number];
export const DEFAULT_ROUTE_ORDER: RouteOrder = "any";

export const SHARDS = ["forest", "caves"] as const;
export type Shard = (typeof SHARDS)[number];
export const DEFAULT_SHARD: Shard = "forest";
export const SHARD_LABELS: Record<Shard, string> = { forest: "Forest", caves: "Caves" };
/**
 * The key of the flag that lets a distance use the shard's teleporter links: the forest's wormholes, the caves'
 * tentacle pillars.
 */
export const LINKS_KEY = { forest: "wormholes", caves: "pillars" } as const satisfies Record<Shard, string>;

export const PLATFORMS = ["windows", "linux"] as const;
export type Platform = (typeof PLATFORMS)[number];
export const DEFAULT_PLATFORM: Platform = "windows";
export const PLATFORM_LABELS: Record<Platform, string> = { windows: "Windows", linux: "Linux" };


export type PrefabSet = string | string[];
export type TileSet = string | string[];
export type SetPieceBound = number | [number, number];

export interface TaskFilter {
    required?: string[];
    excluded?: string[];
}

export type PrefabSwaps = Partial<Record<SwapCategory, string>>;

export interface SetPieceRule {
    tasks?: string[];
    required?: Record<string, SetPieceBound>;
    /** Names of `required` counted only where the generated world placed them (forest only). */
    placed?: string[];
}

/** Holds when any of its rules holds and, with `total`, the counts of all its rules' set pieces add up to it. */
export interface SetPieceGroup {
    any: SetPieceRule[];
    total?: SetPieceBound;
}

export type SetPieceItem = SetPieceRule | SetPieceGroup;

/** The rules of set piece items, with each group's rules in its place. */
export const setPieceRules = (items: SetPieceItem[]): SetPieceRule[] =>
    items.flatMap((item) => ("any" in item ? item.any : [item]));

/**
 * A rule's travel options: its metric and whether it may use the links, as `wormholes` in the forest and `pillars`
 * in the caves.
 */
export interface TravelFields {
    metric?: Metric;
    wormholes?: boolean;
    pillars?: boolean;
}

export interface Near extends TravelFields {
    prefab: PrefabSet;
    within: number;
}

export interface CountRule {
    prefab: PrefabSet;
    min?: number;
    max?: number;
    near?: Near;
}

export interface DistanceRule extends TravelFields {
    from: PrefabSet;
    to: PrefabSet;
    min?: number;
    max?: number;
}

export interface TileRule {
    from: TileSet;
    to: TileSet;
    max: number;
}

export interface BridgeRule {
    min?: number;
    max?: number;
}

/** A route stop that goes back to the one picked for the `visit` stop at this index. */
export interface BackTo {
    back_to: number;
}

export type RouteVisit = PrefabSet | BackTo;

/**
 * No instance is used twice: stops, and a stop and the start or end, that share a prefab are different ones of it.
 * Only `to` may be the instance the route started from.
 */
export interface RouteRule extends TravelFields {
    from: PrefabSet;
    visit: RouteVisit[];
    to?: PrefabSet;
    max: number;
    order?: RouteOrder;
}

/**
 * Bounds the land tiles an instance of `at` can walk to (the smallest over its instances), adding the land reached
 * through the links with `wormholes` in the forest and `pillars` in the caves.
 */
export interface IslandRule extends Omit<TravelFields, "metric"> {
    at: PrefabSet;
    min?: number;
    max?: number;
}

/** The level table: only the worlds of the seeds it accepts are generated. */
export interface Generation {
    tasks?: TaskFilter;
    prefab_swaps?: PrefabSwaps;
    setpieces?: SetPieceItem[];
}

/** Rules checked on a generated world. */
export interface Filter {
    /** Labels the filter and its hits. */
    name?: string;
    counts?: CountRule[];
    distances?: DistanceRule[];
    tiles?: TileRule[];
    bridges?: BridgeRule[];
    routes?: RouteRule[];
    islands?: IslandRule[];
}

/** What a filter is called: its name, or its place among the filters. */
export const optionName = (filter: { name?: string } | undefined, index: number): string =>
    filter?.name?.trim() || `Option ${index + 1}`;

/** A seed matches when `generation` holds and, with filters, any of them holds on its world. */
export interface SeedfinderConfig {
    version: typeof CONFIG_VERSION;
    build: GameBuild;
    shard?: Shard;
    platform?: Platform;
    generation?: Generation;
    filters?: Filter[];
}

/** `mode` is lossless when it's left out, `timings` runs the search with `--verbose-timings`. */
export interface JobRequest {
    config: SeedfinderConfig;
    wanted: number;
    maxCost: number;
    startSeed?: number;
    mode?: SearchMode;
    timings?: boolean;
}
