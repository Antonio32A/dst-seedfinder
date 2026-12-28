import { afterEach, describe, expect, it, vi } from "vitest";
import { seedRows } from "../components/results/seed-rows";
import { type Chunk, LocalScan } from "../lib/browser-search/local-scan";
import { type LocalRun, type LocalSearchState, startLocalSearch, type WorkerMessage } from "../lib/browser-search/local-search";
import { parseJobResult, type SearchHit, SEED_SPACE } from "../lib/jobs/job-result";
import { parseOutputLine } from "../lib/jobs/runner-output";
import { SEARCH_MODES, type SearchMode } from "../lib/jobs/search-mode";
import { estimateSeeds, parseSeedsLine, roughCount, roughDuration, type SeedCounts } from "../lib/jobs/search-seeds";
import type { SearchSpeeds } from "../lib/jobs/search-speed";

const seedsLine = ({ scanned, candidates, skipped }: SeedCounts) =>
    `seeds {"scanned":${scanned},"candidates":${candidates},"skipped":${skipped}}`;

const speedsOf = (recent: number, full = recent): SearchSpeeds => ({
    recent: { prefilter: 0, generation: 0, total: recent },
    full: { prefilter: 0, generation: 0, total: full }
});

const hitOf = (seed: number) => ({ seed, entry: 0, results: [] }) as unknown as SearchHit;

describe("the finder's seeds line", () => {
    it("is read", () => {
        const seeds = { scanned: 65536, candidates: 222, skipped: 180 };
        expect(parseSeedsLine(seedsLine(seeds))).toEqual(seeds);
        expect(parseOutputLine(seedsLine(seeds))).toEqual({ kind: "seeds", seeds });
    });

    it.each(["seeds {nope", "seeds {}", 'seeds {"scanned":1,"candidates":-1,"skipped":0}', 'seeds {"scanned":1,"candidates":1}'])(
        "is ignored when it's broken: %s",
        (line) => expect(parseOutputLine(line)).toBeNull()
    );
});

describe("the estimate of the possible seeds", () => {
    const counts = { scanned: 1_000_000, candidates: 1000, skipped: 0 };

    it("scales the seeds that pass to every seed, and the seeds left by the current speed", () => {
        expect(estimateSeeds(counts, speedsOf(20_000, 10_000))).toEqual({
            possible: SEED_SPACE / 1000,
            secondsLeft: (SEED_SPACE - 1_000_000) / 20_000
        });
    });

    it("leaves out the skipped seeds", () => {
        expect(estimateSeeds({ ...counts, skipped: 900 }, speedsOf(10_000))?.possible).toBe(SEED_SPACE / 10_000);
    });

    it("waits for enough time and enough seeds, and for the possible seeds also for enough worlds", () => {
        expect(estimateSeeds(counts, speedsOf(1_000_000 / 44))).toBeNull();
        expect(estimateSeeds(counts, speedsOf(1_000_000 / 46))).not.toBeNull();
        expect(estimateSeeds({ ...counts, candidates: 29 }, speedsOf(1000))).toBeNull();
        expect(estimateSeeds({ ...counts, skipped: 980 }, speedsOf(1000)))
            .toEqual({ possible: null, secondsLeft: (SEED_SPACE - 1_000_000) / 1000 });
    });

    it("uses the whole run's speed while no seed was decided lately, and none without any speed", () => {
        expect(estimateSeeds(counts, speedsOf(0, 1000))?.secondsLeft).toBe((SEED_SPACE - 1_000_000) / 1000);
        expect(estimateSeeds(counts, speedsOf(0))).toBeNull();
        expect(estimateSeeds({ scanned: 0, candidates: 0, skipped: 0 }, speedsOf(0))).toBeNull();
    });

    it("is rounded to two digits in a fitting unit", () => {
        expect([42, 90, 5400, 200_000, 86_400 * 123, 31_557_600 * 2345].map(roughDuration))
            .toEqual(["42 seconds", "1.5 minutes", "1.5 hours", "2.3 days", "120 days", "2,300 years"]);
        expect(roughDuration(0.2)).toBe("0.2 seconds");
        expect([SEED_SPACE, 123_456, 42].map(roughCount)).toEqual(["4.3B", "120K", "42"]);
    });
});

describe("the live rows about the seeds", () => {
    const seeds = { scanned: 1_000_000, candidates: 1000, skipped: 500 };

    it("tell how many a faster mode skipped, from the start", () => {
        const none = { scanned: 10, candidates: 0, skipped: 0 };
        const rows = seedRows({ mode: "fast", skipped: 0, seeds: none, speeds: speedsOf(10) });
        expect(rows).toEqual([expect.objectContaining({ label: "Skipped", value: "0 seeds" })]);
    });

    it("leave out the possible seeds while nearly every seed is skipped", () => {
        const rows = seedRows({ mode: "fast", skipped: 990, seeds: { ...seeds, skipped: 990 }, speeds: speedsOf(10_000) });
        expect(rows.map(({ label }) => label)).toEqual(["Skipped", "Full search"]);
    });

    it("add the estimate in every mode", () => {
        const labelsOf = (mode: SearchMode) =>
            seedRows({ mode, skipped: 500, seeds, speeds: speedsOf(10_000) }).map(({ label }) => label);
        expect(labelsOf("fast")).toEqual(["Skipped", "Possible", "Full search"]);
        expect(labelsOf("fastest")).toEqual(["Skipped", "Possible", "Full search"]);
        expect(labelsOf("lossless")).toEqual(["Possible", "Full search"]);
    });

    it("are left out without counts", () => {
        expect(seedRows({ mode: "fast", skipped: undefined, seeds: null, speeds: speedsOf(10) })).toEqual([]);
    });
});

describe("the seed counts of a browser search", () => {
    const withSeeds = (chunk: Chunk, scanned: number, candidates: number, skipped: number) => {
        Object.assign(chunk, { scanned, seeds: { scanned, candidates, skipped } });
        return chunk;
    };

    it("add up over finished and running chunks, and match the seeds checked in the output", () => {
        const scan = new LocalScan(0, 10);
        const [first, second, third] = [scan.claim(), scan.claim(), scan.claim()] as Chunk[];
        expect(scan.seedCounts()).toBeNull();
        expect(scan.output()).not.toHaveProperty("skipped");
        scan.finish(withSeeds(first, 64, 8, 4), 64, 1000);
        withSeeds(second, 32, 4, 3);
        scan.finish(withSeeds(third, 64, 6, 5), 64, 1000);
        expect(scan.seedCounts()).toEqual({ scanned: 160, candidates: 18, skipped: 12 });
        expect(scan.output()).toMatchObject({ scanned: 96, candidates: 12, skipped: 7 });
    });

    it("start over from a resumed search's next seed, past the last one", () => {
        const scan = new LocalScan(SEED_SPACE - 32, 10);
        const [last, wrapped] = [scan.claim(), scan.claim()] as Chunk[];
        expect([last.from, last.to, wrapped.from]).toEqual([SEED_SPACE - 32, SEED_SPACE - 1, 0]);
        scan.finish(withSeeds(last, 32, 4, 2), 32, 1000);
        withSeeds(wrapped, 16, 2, 1);
        expect(scan.output()).toMatchObject({ scanned: 48, next_seed: 16, candidates: 6, skipped: 3 });
    });

    it("count the share of the chunk before the last wanted hit", () => {
        const scan = new LocalScan(0, 1);
        const chunk = withSeeds(scan.claim()!, 64, 32, 16);
        chunk.hits.push(hitOf(31), hitOf(63));
        scan.finish(chunk, 64, 1000);
        expect(scan.output()).toMatchObject({ scanned: 32, stopped: "limit", candidates: 16, skipped: 8 });
    });

    it("stay with the result", () => {
        const position = { scanned: 10, last_scanned: 9, next_seed: 10 };
        const parsed = parseJobResult({ hits: [], ...position, candidates: 4, skipped: 3 });
        expect(parsed?.kind === "search" && parsed.search).toMatchObject({ candidates: 4, skipped: 3 });
    });
});

describe("the mode of a browser search", () => {
    afterEach(() => {
        vi.unstubAllGlobals();
        vi.resetModules();
    });

    it("reaches every worker, and stays with the search and its counts", async () => {
        const runs: LocalRun[] = [];
        const workers: { onmessage: (event: { data: WorkerMessage }) => void }[] = [];
        vi.stubGlobal("window", globalThis);
        vi.stubGlobal("fetch", () => Promise.resolve(new Response(new Uint8Array([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0]))));
        vi.stubGlobal("Worker", class {
            postMessage = (run: LocalRun) => runs.push(run);
            terminate = () => {
            };
            onmessage = () => {
            };

            constructor() {
                workers.push(this);
            }
        });
        const states: LocalSearchState[] = [];
        const config = { build: 756039, filters: [] } as unknown as LocalSearchState["request"]["config"];
        const request = { config, wanted: 1, startSeed: 0, threads: 2, mode: "fast" as const, timings: false };
        const stop = startLocalSearch(request, (state) => states.push(state));
        await vi.waitFor(() => expect(runs).toHaveLength(2));
        expect(runs.map(({ mode }) => mode)).toEqual(["fast", "fast"]);

        const lines = ["search: scanned 32, levels 64, worlds 4, generating 1, hits 0", seedsLine({ scanned: 32, candidates: 4, skipped: 3 })];
        for (const line of lines) workers[0].onmessage({ data: { type: "line", line, stderr: true } });
        stop();
        const last = states[states.length - 1];
        expect(last).toMatchObject({ status: "cancelled", request: { mode: "fast" }, seeds: { candidates: 4, skipped: 3 } });
        expect(last.search).toMatchObject({ scanned: 32, skipped: 3 });
    });

    it.each(SEARCH_MODES)("is given to the finder: %s", async (mode) => {
        const runSeedfinder = vi.fn(() => Promise.resolve({ code: 1, error: null, fs: null }));
        vi.doMock("../lib/browser-search/seedfinder-instance", () => ({ runSeedfinder }));
        vi.stubGlobal("onmessage", null);
        vi.stubGlobal("postMessage", vi.fn());
        await import("../lib/browser-search/local-search.worker");
        const scope = globalThis as unknown as { onmessage: (event: { data: object }) => Promise<void> };
        await scope.onmessage({ data: { module: null, from: 5, to: 9, limit: 1, config: "{}", mode, timings: false } });
        const args = ["world", "find", "5", "9", "--limit", "1", "--config", "/config.json", "--mode", mode];
        expect(runSeedfinder).toHaveBeenCalledWith(expect.objectContaining({ args }));
    });
});
