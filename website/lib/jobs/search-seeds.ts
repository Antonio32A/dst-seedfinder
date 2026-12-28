import { asRecord } from "@/lib/records";
import { SEED_SPACE } from "./job-result";
import type { SearchSpeeds } from "./search-speed";

/**
 * The finder's `seeds {...}` line (`world find --mode`): the seeds decided in scan order, those of them that pass the
 * set piece rules, and the ones a faster mode dropped before generating their world.
 */
export interface SeedCounts {
    scanned: number;
    candidates: number;
    skipped: number;
}

/**
 * `possible`: the seeds of the whole range whose world has to be generated, `null` until enough worlds were.
 * `secondsLeft` is for the seeds that aren't decided yet.
 */
export interface SeedEstimate {
    possible: number | null;
    secondsLeft: number;
}

const SEEDS_LINE = /^seeds (\{.*\})$/;
const MIN_ESTIMATE_SECONDS = 45;
const MIN_ESTIMATE_SEEDS = 30;

const DURATION_UNITS = [["year", 31_557_600], ["day", 86_400], ["hour", 3600], ["minute", 60], ["second", 1]] as const;
const ROUGH_COUNT = new Intl.NumberFormat("en", { notation: "compact", maximumSignificantDigits: 2 });

export function parseSeedsLine(line: string): SeedCounts | null {
    const body = line.match(SEEDS_LINE)?.[1];
    if (body === undefined) return null;
    try {
        const { scanned, candidates, skipped } = asRecord(JSON.parse(body));
        const counts = [scanned, candidates, skipped];
        return counts.every((count) => Number.isSafeInteger(count) && (count as number) >= 0)
            ? ({ scanned, candidates, skipped } as SeedCounts)
            : null;
    } catch {
        return null;
    }
}

/** `null` until the search has run long enough and decided enough seeds that pass the set piece rules to tell. */
export function estimateSeeds({ scanned, candidates, skipped }: SeedCounts, speeds: SearchSpeeds): SeedEstimate | null {
    const generated = candidates - skipped;
    const speed = speeds.recent.total || speeds.full.total;
    const elapsedSeconds = scanned / speeds.full.total;
    if (speed <= 0 || candidates < MIN_ESTIMATE_SEEDS || elapsedSeconds < MIN_ESTIMATE_SECONDS) return null;
    return {
        possible: generated < MIN_ESTIMATE_SEEDS ? null : (SEED_SPACE * generated) / scanned,
        secondsLeft: Math.max(0, SEED_SPACE - scanned) / speed
    };
}

export const roughCount = (count: number): string => ROUGH_COUNT.format(count);

export function roughDuration(seconds: number): string {
    const [unit, unitSeconds] = DURATION_UNITS.find(([, size]) => seconds >= size) ?? (["second", 1] as const);
    return new Intl.NumberFormat("en", { style: "unit", unit, unitDisplay: "long", maximumSignificantDigits: 2 })
        .format(seconds / unitSeconds);
}
