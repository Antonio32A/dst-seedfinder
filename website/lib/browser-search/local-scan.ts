import { type SearchHit, type SearchOutput, SEED_SPACE, type StopReason } from "@/lib/jobs/job-result";
import { scanPosition } from "@/lib/jobs/runner-output";
import type { SeedCounts } from "@/lib/jobs/search-seeds";
import type { SpeedCounts } from "@/lib/jobs/search-speed";
import { type SearchTimings, sumTimings } from "@/lib/jobs/search-timings";

const FIRST_CHUNK = 64;
const MIN_CHUNK = 16;
const MAX_CHUNK = 1 << 24;
const MAX_GROWTH = 4;
const TARGET_CHUNK_MS = 5000;

/** `prefiltered` and `generated` count the seeds whose level table was checked and the worlds generated. */
export interface Chunk {
    position: number;
    from: number;
    to: number;
    scanned: number;
    prefiltered: number;
    generated: number;
    seeds: SeedCounts | null;
    timings: SearchTimings | null;
    hits: SearchHit[];
    finished: boolean;
    /** Part of a chunk whose instance ran out of memory: too small to size the next chunks by. */
    retried: boolean;
}

const newChunk = (position: number, from: number, to: number, retried: boolean): Chunk => ({
    position,
    from,
    to,
    scanned: 0,
    prefiltered: 0,
    generated: 0,
    seeds: null,
    timings: null,
    hits: [],
    finished: false,
    retried
});

/**
 * Seeds are decided up to the first unfinished chunk's progress; the search is done once that decided prefix holds
 * `wanted` hits or covers every seed. A chunk is sized by the speed of all the finished ones: a single early chunk may
 * hold no world to generate, and sized by its speed, the next one would hold up the decided prefix for a long time.
 */
export class LocalScan {
    private readonly chunks: Chunk[] = [];
    private readonly retries: Chunk[] = [];
    private readonly unchecked: number[] = [];
    private claimed = 0;
    private chunkSize = FIRST_CHUNK;
    private finishedSeeds = 0;
    private finishedMs = 0;

    constructor(
        readonly startSeed: number,
        readonly wanted: number
    ) {
    }

    claim(): Chunk | null {
        const retry = this.retries.shift();
        if (retry) return retry;
        if (this.claimed >= SEED_SPACE) return null;
        const from = (this.startSeed + this.claimed) % SEED_SPACE;
        const size = Math.min(this.chunkSize, SEED_SPACE - this.claimed, SEED_SPACE - from);
        const chunk = newChunk(this.claimed, from, from + size - 1, false);
        this.chunks.push(chunk);
        this.claimed += size;
        return chunk;
    }

    finish(chunk: Chunk, scanned: number, elapsedMs: number): void {
        chunk.scanned = scanned;
        chunk.prefiltered = Math.max(chunk.prefiltered, scanned);
        chunk.finished = true;
        if (chunk.retried || scanned <= 0 || elapsedMs <= 0) return;
        this.finishedSeeds += scanned;
        this.finishedMs += elapsedMs;
        const fitted = Math.round((this.finishedSeeds * TARGET_CHUNK_MS) / this.finishedMs);
        this.chunkSize = Math.max(MIN_CHUNK, Math.min(fitted, scanned * MAX_GROWTH, MAX_CHUNK));
    }

    /**
     * Takes back a chunk whose instance ran out of memory. The seeds it decided stay, the others are claimed again in
     * halves, until the seed that doesn't fit is alone: that one is left unchecked.
     */
    outOfMemory(chunk: Chunk): void {
        const { position, from, to, scanned } = chunk;
        if (from === to) {
            this.unchecked.push(from);
            this.finish(chunk, 1, 0);
            return;
        }
        const next = from + scanned;
        const middle = next + Math.floor((to - next) / 2);
        const halves = [[next, middle], [middle + 1, to]]
            .filter(([first, last]) => first <= last)
            .map(([first, last]) => newChunk(position + first - from, first, last, true));
        const decided: Chunk = {
            ...chunk,
            to: next - 1,
            prefiltered: scanned,
            hits: chunk.hits.filter(({ seed }) => seed < next),
            finished: true
        };
        this.chunks.splice(this.chunks.indexOf(chunk), 1, ...(scanned > 0 ? [decided] : []), ...halves);
        this.retries.push(...halves);
    }

    uncheckedSeeds(): number[] {
        return this.unchecked;
    }

    counts(): SpeedCounts {
        return this.chunks.reduce((total, chunk) => ({
            prefiltered: total.prefiltered + chunk.prefiltered,
            generated: total.generated + chunk.generated,
            decided: total.decided + chunk.scanned
        }), { prefiltered: 0, generated: 0, decided: 0 });
    }

    /**
     * The seed counts of the first `scanned` seeds, `null` before the first ones are in. The chunk that the last wanted
     * hit cuts short counts for the share of it before the hit.
     */
    seedCounts(scanned = SEED_SPACE): SeedCounts | null {
        const counted = this.chunks.flatMap(({ position, seeds }) => {
            if (seeds === null || position >= scanned) return [];
            const share = Math.min(1, (scanned - position) / Math.max(1, seeds.scanned));
            return [{
                scanned: Math.round(seeds.scanned * share),
                candidates: Math.round(seeds.candidates * share),
                skipped: Math.round(seeds.skipped * share)
            }];
        });
        if (counted.length === 0) return null;
        return counted.reduce((total, next) => ({
            scanned: total.scanned + next.scanned,
            candidates: total.candidates + next.candidates,
            skipped: total.skipped + next.skipped
        }));
    }

    timings(): SearchTimings | null {
        return sumTimings(this.chunks.flatMap((chunk) => (chunk.timings ? [chunk.timings] : [])));
    }

    stopReason(): StopReason | null {
        const { hits, scanned } = this.decided();
        if (hits.length >= this.wanted) return "limit";
        return scanned >= SEED_SPACE ? "end" : null;
    }

    output(): SearchOutput {
        const decided = this.decided();
        const reason = this.stopReason();
        if (reason === "limit") {
            const hits = decided.hits.slice(0, this.wanted);
            const last = hits[hits.length - 1].seed;
            const position = (last - this.startSeed + SEED_SPACE) % SEED_SPACE;
            return { hits, ...this.position(position + 1), stopped: reason };
        }
        const hits = this.chunks.flatMap((chunk) => chunk.hits);
        return { hits, ...this.position(decided.scanned), ...(reason ? { stopped: reason } : {}) };
    }

    private position(scanned: number): Omit<SearchOutput, "hits" | "stopped"> {
        const seeds = this.seedCounts(scanned);
        const unchecked = this.unchecked
            .filter((seed) => (seed - this.startSeed + SEED_SPACE) % SEED_SPACE < scanned)
            .sort((a, b) => a - b);
        return {
            ...scanPosition(this.startSeed, scanned),
            ...(seeds ? { candidates: seeds.candidates, skipped: seeds.skipped } : {}),
            ...(unchecked.length > 0 ? { unchecked } : {})
        };
    }

    private decided(): { hits: SearchHit[]; scanned: number } {
        const unfinished = this.chunks.findIndex((chunk) => !chunk.finished);
        const prefix = unfinished === -1 ? this.chunks : this.chunks.slice(0, unfinished + 1);
        return {
            hits: prefix.flatMap((chunk) => chunk.hits),
            scanned: prefix.reduce((total, chunk) => total + chunk.scanned, 0)
        };
    }
}
