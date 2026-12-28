import type { LevelCatalog } from "@/lib/catalog/level-catalog";
import {
    type Generation,
    MAX_RULES_PER_SECTION,
    type SetPieceBound,
    type SetPieceItem
} from "@/lib/config/seedfinder-config";
import { isRecord } from "@/lib/records";
import type { SeedRange } from "./odds";

/** How many worlds a run generates (`--samples`). */
export const TUNING_WORLDS = 4000;
export const DEFAULT_ACCEPTED_LOSS = 50;

interface Estimate {
    likely: number;
}

/** Rules that `world prefilter` checked (docs/config.md section 10). */
export interface TuningOption {
    generation: Generation;
    recommended: boolean;
    loss: Estimate & { at_most: number };
    speedup: Estimate & { at_least: number };
    seeds: number;
    loosened: number;
    /** How many worlds each filter held on where the loss was measured. */
    near: number[];
}

export interface TuningResult {
    status: "found" | "over_loss" | "no_gain" | "no_evidence";
    accepted_loss: number;
    worlds: number;
    /** Seeds that match the config as written. */
    matches: number[];
    filters: string[];
    options: TuningOption[];
}

/** What `world prefilter next` prints. `line` goes before the draws of a round. */
export type TuningStep =
    | { kind: "measure" }
    | { kind: "survey"; range: SeedRange }
    | { kind: "time"; range: SeedRange; cut: string[] }
    | { kind: "round"; range: SeedRange; line: string; grade: string[] }
    | { kind: "answer"; result: TuningResult };

const SURVEY_LINE = /^survey (\d+) (\d+)$/;
const ROUND_LINE = /^round [01] (\d+(?: \d+){8}) (\d+) (\d+)$/;
const TIME_LINE = /^time (\d+(?: \d+){7}) (\d+) (\d+)$/;
const ANSWER_LINE = /^prefilter (\{.*\})$/;

const isResult = (value: unknown): value is TuningResult =>
    isRecord(value) && typeof value.status === "string" && Array.isArray(value.matches) && Array.isArray(value.options);

function answerOf(body: string): TuningStep | null {
    try {
        const result: unknown = JSON.parse(body);
        return isResult(result) ? { kind: "answer", result } : null;
    } catch {
        return null;
    }
}

export function parseTuningStep(line: string): TuningStep | null {
    if (line === "measure") return { kind: "measure" };
    const survey = SURVEY_LINE.exec(line);
    if (survey) return { kind: "survey", range: { from: Number(survey[1]), to: Number(survey[2]) } };
    const round = ROUND_LINE.exec(line);
    if (round) {
        const range = { from: Number(round[2]), to: Number(round[3]) };
        return { kind: "round", range, line, grade: round[1].split(" ") };
    }
    const time = TIME_LINE.exec(line);
    if (time) return { kind: "time", range: { from: Number(time[2]), to: Number(time[3]) }, cut: time[1].split(" ") };
    const answer = ANSWER_LINE.exec(line);
    return answer && answerOf(answer[1]);
}

/** Splits a range into at most `slices` consecutive ones of nearly the same size. */
export function splitRange({ from, to }: SeedRange, slices: number): SeedRange[] {
    const size = to - from + 1;
    const count = Math.min(Math.max(1, slices), size);
    return Array.from({ length: count }, (_, index) => ({
        from: from + Math.floor((index * size) / count),
        to: from + Math.floor(((index + 1) * size) / count) - 1
    }));
}

const union = (first: string[] = [], second: string[] = []) => [...new Set([...first, ...second])];

/** Both generations' rules at once, or null when that is more set piece rules than a config can have. */
export function mergeGeneration(own: Generation, added: Generation): Generation | null {
    const setpieces = [...(own.setpieces ?? []), ...(added.setpieces ?? [])];
    if (setpieces.length > MAX_RULES_PER_SECTION) return null;
    return {
        tasks: {
            required: union(own.tasks?.required, added.tasks?.required),
            excluded: union(own.tasks?.excluded, added.tasks?.excluded)
        },
        prefab_swaps: { ...own.prefab_swaps, ...added.prefab_swaps },
        setpieces
    };
}

const isNone = (bound: SetPieceBound) => Array.isArray(bound) && bound[1] === 0;

const requiredPieces = (item: SetPieceItem): [string, SetPieceBound][] =>
    "required" in item && item.required ? Object.entries(item.required) : [];

/** An option's rules in words. */
export function describeRules({ tasks, prefab_swaps, setpieces = [] }: Generation, catalog: LevelCatalog): string[] {
    const taskName = (id: string) => catalog.taskById.get(id)?.name ?? id;
    const pieceName = (id: string) => catalog.setPieceById.get(id)?.name ?? id;
    const swaps = catalog.swaps
        .flatMap((swap) => swap.options.filter((option) => option.id === prefab_swaps?.[swap.id]));
    return [
        ...(tasks?.required ?? []).map((id) => `With ${taskName(id)}`),
        ...(tasks?.excluded ?? []).map((id) => `Without ${taskName(id)}`),
        ...swaps.map((option) => `With ${option.name}`),
        ...setpieces.flatMap(requiredPieces)
            .map(([id, bound]) => `${isNone(bound) ? "Without" : "With"} ${pieceName(id)}`)
    ];
}

const FEWEST_NEAR = 4;

/** The filters that hardly any near match belongs to, so an option may lose all of their matches unnoticed. */
export const unseenFilters = ({ near }: TuningOption, names: string[]): string[] =>
    names.flatMap((name, index) => near[index] < FEWEST_NEAR ? [name || `Option ${index + 1}`] : []);
