import { DEFAULT_SEARCH_MODE, type SearchMode } from "@/lib/jobs/search-mode";
import { estimateSeeds, roughCount, roughDuration, type SeedCounts } from "@/lib/jobs/search-seeds";
import type { SearchSpeeds } from "@/lib/jobs/search-speed";
import type { LiveRow } from "./LiveStats";

const COMPACT = new Intl.NumberFormat("en", { notation: "compact", maximumSignificantDigits: 3 });

export const skippedSeeds = (skipped: number) => `${COMPACT.format(skipped)} ${skipped === 1 ? "seed" : "seeds"}`;

function estimateRows(mode: SearchMode, seeds: SeedCounts, speeds: SearchSpeeds): LiveRow[] {
    const estimate = estimateSeeds(seeds, speeds);
    if (estimate === null) return [];
    const checks = mode === DEFAULT_SEARCH_MODE ? "" : ", plus the early checks";
    return [
        ...(estimate.possible === null
            ? []
            : [{
                label: "Possible",
                value: `~${roughCount(estimate.possible)} seeds`,
                note: `estimate of all seeds that pass biomes, resources and set pieces${checks}`
            }]),
        {
            label: "Full search",
            value: `~${roughDuration(estimate.secondsLeft)}`,
            note: "to check all seeds left at the current speed"
        }
    ];
}

interface SeedRowsInput {
    mode: SearchMode;
    skipped: number | undefined;
    seeds: SeedCounts | null | undefined;
    speeds: SearchSpeeds | null | undefined;
}

/** `skipped` belongs to the seeds shown as checked, `seeds` may also count the ones checked ahead of them. */
export function seedRows({ mode, skipped, seeds, speeds }: SeedRowsInput): LiveRow[] {
    return [
        ...(mode !== DEFAULT_SEARCH_MODE && skipped !== undefined
            ? [{ label: "Skipped", value: skippedSeeds(skipped), note: "ruled out early, some of them could match" }]
            : []),
        ...(seeds && speeds ? estimateRows(mode, seeds, speeds) : [])
    ];
}
