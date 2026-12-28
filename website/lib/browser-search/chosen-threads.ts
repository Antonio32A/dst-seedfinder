/** The cores that one search thread of the multi-threaded build kept busy, with its layout threads. */
const MULTI_THREADED_CORES = 1.75;

/** `threads` is the count saved for the multi-threaded build, which was saved even when it was only the default. */
export interface StoredThreads {
    cpuThreads?: unknown;
    threads?: unknown;
}

/** The count that the visitor chose, or null for one search thread per core. */
export function chosenThreads({ cpuThreads, threads }: StoredThreads, cores: number): number | null {
    if (Number.isInteger(cpuThreads)) return cpuThreads as number;
    const converted = Number.isInteger(threads) ? Math.ceil((threads as number) * MULTI_THREADED_CORES) : cores;
    return converted < cores ? converted : null;
}
