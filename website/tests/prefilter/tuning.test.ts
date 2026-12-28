import { describe, expect, it } from "vitest";
import { levelCatalogOf } from "@/lib/catalog/level-catalog";
import { LATEST_BUILD } from "@/lib/config/game-builds";
import { SEARCH_MODES } from "@/lib/jobs/search-mode";
import { type RunPrefilter, tunePrefilter } from "@/lib/prefilter/run-tuning";
import {
    describeRules,
    mergeGeneration,
    parseTuningStep,
    splitRange,
    type TuningOption,
    unseenFilters
} from "@/lib/prefilter/tuning";

const ANSWER = { status: "no_gain", accepted_loss: 50, worlds: 3, matches: [7], filters: ["a"], options: [] };
const ROUND = "round 1 7 1 2 3 4 5 6 7 8 100 199";

describe("parseTuningStep", () => {
    it("reads each kind of step", () => {
        expect(parseTuningStep("measure")).toEqual({ kind: "measure" });
        expect(parseTuningStep("survey 0 32767")).toEqual({ kind: "survey", range: { from: 0, to: 32767 } });
        expect(parseTuningStep(ROUND)).toEqual({
            kind: "round",
            range: { from: 100, to: 199 },
            line: ROUND,
            grade: ["7", "1", "2", "3", "4", "5", "6", "7", "8"]
        });
        expect(parseTuningStep("time 1 2 3 4 5 6 7 8 100 199")).toEqual({
            kind: "time",
            range: { from: 100, to: 199 },
            cut: ["1", "2", "3", "4", "5", "6", "7", "8"]
        });
        expect(parseTuningStep(`prefilter ${JSON.stringify(ANSWER)}`)).toEqual({ kind: "answer", result: ANSWER });
    });

    it.each(["graded 1/2", "round 1 7 1 2", "time 1 2 100 199", "prefilter {nope}", "prefilter {}"])("rejects %s", (line) =>
        expect(parseTuningStep(line)).toBeNull());
});

describe("splitRange", () => {
    it.each([1, 3, 200])("covers the range once with %i slices", (slices) => {
        const pieces = splitRange({ from: 100, to: 199 }, slices);
        expect(pieces).toHaveLength(Math.min(slices, 100));
        expect(pieces[0].from).toBe(100);
        expect(pieces.at(-1)?.to).toBe(199);
        pieces.slice(1).forEach((piece, index) => expect(piece.from).toBe(pieces[index].to + 1));
    });
});

describe("mergeGeneration", () => {
    it("keeps the rules of both", () => {
        const merged = mergeGeneration(
            { tasks: { excluded: ["RabbitTown"] }, setpieces: [{ required: { MiscBoon: 2 } }] },
            {
                tasks: { required: ["CaveJungle"], excluded: ["RabbitTown", "RabbitCity"] },
                setpieces: [{ required: { Level4Boon: [0, 0] } }]
            }
        );
        expect(merged).toEqual({
            tasks: { required: ["CaveJungle"], excluded: ["RabbitTown", "RabbitCity"] },
            prefab_swaps: {},
            setpieces: [{ required: { MiscBoon: 2 } }, { required: { Level4Boon: [0, 0] } }]
        });
    });

    it("refuses more set piece rules than a config can have", () => {
        const rules = Array.from({ length: 16 }, () => ({ required: { MiscBoon: 1 } }));
        expect(mergeGeneration({ setpieces: rules }, { setpieces: [{ required: { Level4Boon: 1 } }] })).toBeNull();
    });
});

describe("options", () => {
    it("describes the rules with the catalog's names", () => {
        const catalog = levelCatalogOf("caves", LATEST_BUILD);
        const name = (id: string) => catalog.taskById.get(id)?.name;
        const boon = catalog.setPieceById.get("MiscBoon")?.name;
        expect(describeRules({
            tasks: { required: ["CaveJungle"], excluded: ["RabbitTown"] },
            setpieces: [{ required: { MiscBoon: 1 } }, { required: { MiscBoon: [0, 0] } }]
        }, catalog)).toEqual([
            `With ${name("CaveJungle")}`, `Without ${name("RabbitTown")}`, `With ${boon}`, `Without ${boon}`
        ]);
    });

    it("names the filters without evidence", () => {
        expect(unseenFilters({ near: [40, 0, 3] } as TuningOption, ["a", "", "c"])).toEqual(["Option 2", "c"]);
    });
});

describe("tunePrefilter", () => {
    it.each(SEARCH_MODES)("carries out the steps of a %s search and shows each the lines before it", async (mode) => {
        const seen: string[] = [];
        const modes = new Set<string | undefined>();
        const steps = ["measure", "survey 0 9", ROUND, "time 1 2 3 4 5 6 7 8 0 5", `prefilter ${JSON.stringify(ANSWER)}`];
        const run: RunPrefilter = ([command, ...args], files) => {
            modes.add(args.at(args.indexOf("--mode") + 1));
            const from = args.at(args.indexOf("--config") - 2);
            const printed: Record<string, () => string[]> = {
                next: () => {
                    seen.push(files["/seen.txt"]);
                    return [steps[seen.length - 1]];
                },
                measure: () => ["cost 5000"],
                survey: () => ["surveyed 5", `atoms ${from} 0 0 0`],
                grade: () => [`draw ${from} 1 2 3 4 5`],
                time: () => [`timed ${args.slice(0, 8).join(" ")} 1 20`]
            };
            return Promise.resolve(printed[command]());
        };
        const progress: number[] = [];
        const result = await tunePrefilter({
            config: { version: 3, build: LATEST_BUILD },
            mode,
            acceptedLoss: 50,
            threads: 1,
            run,
            onProgress: (done) => progress.push(done)
        });
        expect(result).toEqual(ANSWER);
        expect([...modes]).toEqual([mode]);
        expect(seen[0]).toBe("\n");
        expect(seen[1]).toBe("cost 5000\n");
        expect(seen[2].match(/^atoms \d 0 0 0$/gm)).toHaveLength(6);
        expect(seen[3]).toContain(`${ROUND}\ndraw 100 1 2 3 4 5\n`);
        expect(seen[4].match(/^timed 1 2 3 4 5 6 7 8 1 20$/gm)).toHaveLength(6);
        expect(progress.at(-1)).toBeGreaterThan(0);
    });
});
