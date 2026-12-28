import { runSeedfinder } from "@/lib/browser-search/seedfinder-instance";

export interface TuningRun {
    module: WebAssembly.Module;
    args: string[];
    files: Record<string, string>;
}

/** The lines that one run printed, or why it failed. */
export type TuningMessage = { lines: string[] } | { failure: string };

onmessage = async ({ data }: MessageEvent<TuningRun>) => {
    const lines: string[] = [];
    const errors: string[] = [];
    const { code, error } = await runSeedfinder({
        ...data,
        print: (line) => lines.push(line),
        printErr: (line) => errors.push(line)
    });
    const failure = errors.at(-1) ?? error ?? `The seedfinder exited with code ${code}.`;
    const message: TuningMessage = code === 0 ? { lines } : { failure };
    postMessage(message);
};
