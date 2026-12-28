import { compileSeedfinder } from "@/lib/browser-search/seedfinder-wasm";
import type { SeedfinderConfig } from "@/lib/config/seedfinder-config";
import type { SearchMode } from "@/lib/jobs/search-mode";
import { parseTuningStep, splitRange, TUNING_WORLDS, type TuningResult, type TuningStep } from "./tuning";
import type { TuningMessage, TuningRun } from "./tuning-worker";
import type { SeedRange } from "./odds";

/** Worlds take very different times, so each thread gets several small pieces of a round. */
const PIECES_PER_THREAD = 6;
const CONFIG_PATH = "/config.json";
const SEEN_PATH = "/seen.txt";

/** Runs the seedfinder once with the arguments after `world prefilter` and returns the lines it printed. */
export type RunPrefilter = (args: string[], files: Record<string, string>) => Promise<string[]>;

interface TuningOptions {
    config: SeedfinderConfig;
    /** The mode the config will be searched with: its speed and its matches are what counts. */
    mode: SearchMode;
    acceptedLoss: number;
    threads: number;
    run: RunPrefilter;
    /** Gets the share of the worlds that are generated. */
    onProgress: (done: number) => void;
}

const isDraw = (line: string) => line.startsWith("draw ");

/**
 * Carries out the steps that `world prefilter next` asks for until it answers. The seeds of a step are split over
 * `threads` runs at a time.
 */
export async function tunePrefilter(options: TuningOptions): Promise<TuningResult> {
    const { config, mode, acceptedLoss, threads, run, onProgress } = options;
    const files = { [CONFIG_PATH]: JSON.stringify(config) };
    const search = ["--config", CONFIG_PATH, "--mode", mode];
    const seen: string[] = [];
    let worlds = 0;

    const nextStep = async (): Promise<TuningStep> => {
        const goal = ["--loss", String(acceptedLoss), "--samples", String(TUNING_WORLDS)];
        const lines = await run(["next", "--seen", SEEN_PATH, ...goal, ...search], { ...files, [SEEN_PATH]: `${seen.join("\n")}\n` });
        const step = lines.map(parseTuningStep).find((parsed) => parsed !== null);
        if (!step) throw new Error("The seedfinder didn't say what to do next.");
        return step;
    };

    const runPieces = async (command: string[], range: SeedRange) => {
        const pieces = splitRange(range, threads * PIECES_PER_THREAD);
        const printed: string[][] = [];
        let claimed = 0;
        const work = async () => {
            while (claimed < pieces.length) {
                const index = claimed++;
                const { from, to } = pieces[index];
                printed[index] = await run([...command, String(from), String(to), ...search], files);
                worlds += printed[index].filter(isDraw).length;
                onProgress(Math.min(1, worlds / TUNING_WORLDS));
            }
        };
        await Promise.all(Array.from({ length: threads }, work));
        return printed.flat();
    };

    const carryOut = async (step: Exclude<TuningStep, { kind: "answer" }>): Promise<string[]> => {
        if (step.kind === "measure") return run(["measure", ...search], files);
        if (step.kind === "survey") return runPieces(["survey"], step.range);
        if (step.kind === "time") return runPieces(["time", ...step.cut], step.range);
        return [step.line, ...(await runPieces(["grade", ...step.grade], step.range))];
    };

    let step = await nextStep();
    while (step.kind !== "answer") {
        for (const line of await carryOut(step)) seen.push(line);
        step = await nextStep();
    }
    return step.result;
}

export interface TuningHandle {
    /** Never settles once the run is cancelled. */
    result: Promise<TuningResult>;
    cancel: () => void;
}

/** Finds a prefilter for the config on `threads` workers. */
export function startTuning(options: Omit<TuningOptions, "run">): TuningHandle {
    const workers: Worker[] = [];
    const idle: Worker[] = [];
    let cancelled = false;

    const stop = () => {
        for (const worker of workers) worker.terminate();
    };

    const claimWorker = () => {
        const waiting = idle.pop();
        if (waiting) return waiting;
        const worker = new Worker(new URL("./tuning-worker.ts", import.meta.url), { type: "module" });
        workers.push(worker);
        return worker;
    };

    const run: RunPrefilter = async (args, files) => {
        const module = await compileSeedfinder();
        return new Promise((resolve, reject) => {
            if (cancelled) return;
            const worker = claimWorker();
            worker.onmessage = ({ data }: MessageEvent<TuningMessage>) => {
                idle.push(worker);
                if ("failure" in data) reject(new Error(data.failure));
                else resolve(data.lines);
            };
            worker.onerror = (event) => {
                event.preventDefault();
                reject(new Error("The seedfinder couldn't load in this browser."));
            };
            const message: TuningRun = { module, args: ["world", "prefilter", ...args], files };
            worker.postMessage(message);
        });
    };

    return {
        result: tunePrefilter({ ...options, run }).finally(stop),
        cancel: () => {
            cancelled = true;
            stop();
        }
    };
}
