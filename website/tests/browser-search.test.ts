import { afterEach, describe, expect, it, vi } from "vitest";
import { chosenThreads } from "../lib/browser-search/chosen-threads";
import { type Chunk, LocalScan } from "../lib/browser-search/local-scan";
import { type LocalSearchState, startLocalSearch, type WorkerMessage } from "../lib/browser-search/local-search";
import { canRunSeedfinder } from "../lib/browser-search/seedfinder-wasm";

describe("the CPU threads of a browser search", () => {
    it("are left to the default when nothing was chosen", () => {
        expect(chosenThreads({}, 12)).toBeNull();
        expect(chosenThreads({ cpuThreads: null }, 12)).toBeNull();
        expect(chosenThreads({ cpuThreads: "4" }, 12)).toBeNull();
    });

    it("are the ones the visitor chose", () => {
        expect(chosenThreads({ cpuThreads: 4 }, 12)).toBe(4);
        expect(chosenThreads({ cpuThreads: 12 }, 12)).toBe(12);
    });

    it("are left to the default when a visitor kept the multi-threaded build's", () => {
        for (let cores = 1; cores <= 128; cores++) {
            const threads = Math.max(1, Math.floor(cores / 1.35));
            expect(chosenThreads({ threads }, cores)).toBeNull();
        }
    });

    it("keep the cores that a count chosen for the multi-threaded build used", () => {
        expect(chosenThreads({ threads: 1 }, 12)).toBe(2);
        expect(chosenThreads({ threads: 4 }, 12)).toBe(7);
    });

    it("prefer the newer count over the one for the multi-threaded build", () => {
        expect(chosenThreads({ cpuThreads: 3, threads: 5 }, 12)).toBe(3);
    });
});

describe("the check for a browser that can run the seedfinder", () => {
    it("passes with WebAssembly tail calls, without a cross-origin isolated page", () => {
        vi.stubGlobal("crossOriginIsolated", false);
        expect(canRunSeedfinder()).toBe(true);
        vi.unstubAllGlobals();
    });

    it("fails without WebAssembly", () => {
        vi.stubGlobal("WebAssembly", undefined);
        expect(canRunSeedfinder()).toBe(false);
        vi.unstubAllGlobals();
    });
});

describe("the chunks of a browser search", () => {
    const sizeOf = (chunk: Chunk | null) => (chunk === null ? 0 : chunk.to - chunk.from + 1);

    it("grow at most fourfold over the chunk that just finished", () => {
        const scan = new LocalScan(0, 10);
        const first = [scan.claim(), scan.claim()] as Chunk[];
        for (const chunk of first) scan.finish(chunk, 64, 1);
        expect(sizeOf(scan.claim())).toBe(256);
    });

    it("follow the speed of all finished chunks, not of a last one without any world", () => {
        const scan = new LocalScan(0, 10);
        const [slow, empty] = [scan.claim(), scan.claim()] as Chunk[];
        scan.finish(slow, 64, 6000);
        scan.finish(empty, 64, 400);
        expect(sizeOf(scan.claim())).toBe(100);
    });
});

describe("the workers of a browser search", () => {
    afterEach(() => vi.unstubAllGlobals());

    it("run one chunk each, and are terminated before the next one starts", async () => {
        const log: string[] = [];
        const workers: { onmessage: (event: { data: WorkerMessage }) => void }[] = [];
        vi.stubGlobal("window", globalThis);
        vi.stubGlobal("fetch", () => Promise.resolve(new Response(new Uint8Array([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0]))));
        vi.stubGlobal("Worker", class {
            id = workers.length;
            postMessage = () => log.push(`run ${this.id}`);
            terminate = () => log.push(`terminate ${this.id}`);
            onmessage = () => {
            };

            constructor() {
                workers.push(this);
            }
        });
        const config = { build: 756039, filters: [] } as unknown as LocalSearchState["request"]["config"];
        const request = { config, wanted: 1, startSeed: 0, threads: 1, mode: "lossless" as const, timings: false };
        const cancel = startLocalSearch(request, () => {
        });
        await vi.waitFor(() => expect(workers).toHaveLength(1));
        const done = JSON.stringify({ stopped: "end", scanned: 64, last_scanned: 63, next_seed: 64, hits: 0 });
        workers[0].onmessage({ data: { type: "line", line: `done ${done}`, stderr: false } });
        workers[0].onmessage({ data: { type: "exit", code: 1, error: null } });

        expect(log).toEqual(["run 0", "terminate 0", "run 1"]);
        cancel();
        expect(log.at(-1)).toBe("terminate 1");
    });
});

describe("a browser search whose instance runs out of memory", () => {
    afterEach(() => vi.unstubAllGlobals());

    it.each([
        ["bend: out of memory: run again with a bigger span", { code: 1, error: null }],
        ["bend: reservation failed", { code: 1, error: null }],
        [null, { code: -1, error: "RangeError: Out of memory: Cannot allocate Wasm memory for new instance" }]
    ])("fails with the reason and stops every worker (%s)", async (stderr, exit) => {
        const workers: { onmessage: (event: { data: WorkerMessage }) => void }[] = [];
        const terminate = vi.fn();
        vi.stubGlobal("window", globalThis);
        vi.stubGlobal("fetch", () => Promise.resolve(new Response(new Uint8Array([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0]))));
        vi.stubGlobal("Worker", class {
            postMessage = () => {
            };
            terminate = terminate;
            onmessage = () => {
            };

            constructor() {
                workers.push(this);
            }
        });
        const states: LocalSearchState[] = [];
        const config = { build: 756039, filters: [] } as unknown as LocalSearchState["request"]["config"];
        const request = { config, wanted: 1, startSeed: 0, threads: 3, mode: "lossless" as const, timings: false };
        startLocalSearch(request, (state) => states.push(state));
        await vi.waitFor(() => expect(workers).toHaveLength(3));
        if (stderr !== null) workers[1].onmessage({ data: { type: "line", line: stderr, stderr: true } });
        workers[1].onmessage({ data: { type: "exit", ...exit } });

        const last = states[states.length - 1];
        expect(last.status).toBe("failed");
        expect(last.error).toBe(`The seedfinder stopped unexpectedly: ${stderr ?? exit.error}`);
        expect(last.errorReport).toContain(`Exit: code ${exit.code}`);
        expect(terminate).toHaveBeenCalledTimes(3);
    });
});
