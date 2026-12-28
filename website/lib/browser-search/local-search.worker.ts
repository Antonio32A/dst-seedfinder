import type { LocalRun, WorkerMessage } from "./local-search";
import { runSeedfinder } from "./seedfinder-instance";

const post = (message: WorkerMessage) => postMessage(message);

onmessage = async ({ data: { module, from, to, limit, config, mode, timings } }: MessageEvent<LocalRun>) => {
    const find = ["world", "find", String(from), String(to), "--limit", String(limit), "--config", "/config.json", "--mode", mode];
    const { code, error } = await runSeedfinder({
        module,
        args: [...find, ...(timings ? ["--verbose-timings"] : [])],
        files: { "/config.json": config },
        print: (line) => post({ type: "line", line, stderr: false }),
        printErr: (line) => post({ type: "line", line, stderr: true })
    });
    post({ type: "exit", code, error });
};
