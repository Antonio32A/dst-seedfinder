"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Stepper from "@/components/ui/Stepper";
import { UNSUPPORTED_BROWSER } from "@/lib/browser-search/seedfinder-wasm";
import { type LevelCatalog, levelCatalogOf } from "@/lib/catalog/level-catalog";
import type { Generation } from "@/lib/config/seedfinder-config";
import { fromSeedfinderConfig, type SearchState, toSeedfinderConfig, validateSearch } from "@/lib/criteria/search-state";
import { SEARCH_MODE_LABELS, type SearchMode } from "@/lib/jobs/search-mode";
import { startTuning, type TuningHandle } from "@/lib/prefilter/run-tuning";
import {
    DEFAULT_ACCEPTED_LOSS,
    describeRules,
    mergeGeneration,
    type TuningOption,
    type TuningResult,
    unseenFilters
} from "@/lib/prefilter/tuning";
import { usePrefilterOdds } from "@/lib/prefilter/use-prefilter-odds";

interface PrefilterTunerProps {
    state: SearchState;
    threads: number;
    mode: SearchMode;
    onChange: (update: (state: SearchState) => SearchState) => void;
}

/** `search` is the config and the mode the run measured: its answer says nothing about others. */
interface Answer {
    search: string;
    result: TuningResult;
}

const MIN_LOSS = 5;
const MAX_LOSS = 95;
const SHOWN_MATCHES = 5;
const HINT = "Finds world generation picks that lead to matches faster in the selected mode. "
        + "Generates a few thousand worlds, so it takes minutes.";

const COUNT = new Intl.NumberFormat("en", { maximumFractionDigits: 1 });
const percent = (value: number) => `${Math.round(value)}%`;

const matchesText = (seeds: number[]) => seeds.length === 0
    ? ""
    : ` ${seeds.length} of them already match: ${seeds.slice(0, SHOWN_MATCHES).join(", ")}${seeds.length > SHOWN_MATCHES ? "..." : "."}`;

const VERDICTS: Record<TuningResult["status"], (loss: number) => string> = {
    found: () => "These picks lead to matches faster:",
    over_loss: (loss) => `No picks that help are sure to miss at most ${percent(loss)} of matches. These may miss more:`,
    no_gain: () => "No world generation picks make this search faster.",
    no_evidence: () => "Matches are too rare to tell which picks would help."
};

function Option({ option, mode, filters, catalog, onApply }: {
    option: TuningOption;
    mode: SearchMode;
    filters: string[];
    catalog: LevelCatalog;
    onApply: (() => void) | null;
}) {
    const { loss, speedup, loosened } = option;
    const unseen = filters.length > 1 ? unseenFilters(option, filters) : [];
    return (
            <li className="framed tuner__option">
                <p>
                    <strong>~{COUNT.format(speedup.likely)}x faster</strong>
                    {" "}(at least {COUNT.format(speedup.at_least)}x),
                    misses ~{percent(loss.likely)} of the matches a {SEARCH_MODE_LABELS[mode]} search finds
                    {" "}(at most {percent(loss.at_most)})
                    {option.recommended && <span className="tag tag--accent">recommended</span>}
                </p>
                <p className="small">{describeRules(option.generation, catalog).join(", ")}</p>
                {loosened > 1 && (
                        <p className="hint">
                            Measured on worlds that match when your limits are {COUNT.format(loosened)}x looser.
                        </p>
                )}
                {unseen.length > 0 && (
                        <p className="notice notice--warning">
                            Hardly any of those worlds fit {unseen.join(", ")}, so all of its matches may be missed.
                        </p>
                )}
                <button type="button" disabled={onApply === null} onClick={onApply ?? undefined}
                        title={onApply ? undefined : "Your search has too many set piece rules to add these."}>
                    Apply
                </button>
            </li>
    );
}

function Result({ result, mode, own, catalog, onApply }: {
    result: TuningResult;
    mode: SearchMode;
    own: Generation;
    catalog: LevelCatalog;
    onApply: (generation: Generation) => void;
}) {
    const { status, accepted_loss, worlds, matches, filters, options } = result;
    return (
            <div className="tuner__result" aria-live="polite">
                <p>{VERDICTS[status](accepted_loss)}</p>
                <ul>
                    {options.map((option) => {
                        const merged = mergeGeneration(own, option.generation);
                        return (
                                <Option key={JSON.stringify(option.generation)} option={option} mode={mode}
                                        filters={filters} catalog={catalog}
                                        onApply={merged && (() => onApply(merged))}/>
                        );
                    })}
                </ul>
                <p className="hint">
                    Based on {COUNT.format(worlds)} worlds.
                    {matchesText(matches)}
                </p>
            </div>
    );
}

export default function PrefilterTuner({ state, threads, mode, onChange }: PrefilterTunerProps) {
    const { supported } = usePrefilterOdds();
    const [acceptedLoss, setAcceptedLoss] = useState(DEFAULT_ACCEPTED_LOSS);
    const [progress, setProgress] = useState<number | null>(null);
    const [error, setError] = useState<string | null>(null);
    const [answer, setAnswer] = useState<Answer | null>(null);
    const handle = useRef<TuningHandle | null>(null);
    const config = useMemo(() => toSeedfinderConfig(state), [state]);
    const searchable = useMemo(
            () => config.filters !== undefined && !validateSearch(state).some((issue) => issue.severity === "error"),
            [config, state]
    );
    const search = JSON.stringify([config, mode]);

    useEffect(() => () => handle.current?.cancel(), []);

    const start = () => {
        setProgress(0);
        setError(null);
        setAnswer(null);
        handle.current = startTuning({ config, mode, acceptedLoss, threads, onProgress: setProgress });
        handle.current.result
                .then(
                        (result) => setAnswer({ search, result }),
                        (caught: unknown) => setError(caught instanceof Error ? caught.message : String(caught))
                )
                .finally(() => setProgress(null));
    };

    const cancel = () => {
        handle.current?.cancel();
        setProgress(null);
    };

    const apply = (generation: Generation) => {
        const picks = fromSeedfinderConfig({ ...config, generation }).generation;
        onChange((current) => ({ ...current, generation: picks }));
    };

    return (
            <div className="prefilter">
                <div className="prefilter__row">
                    <button type="button" disabled={!supported || progress !== null || !searchable}
                            title={supported ? HINT : UNSUPPORTED_BROWSER} onClick={start}>
                        {progress === null ? "Automatically Prefilter" : `Generating worlds... ${percent(progress * 100)}`}
                    </button>
                    <span>Matches these picks may miss (%)</span>
                    <Stepper label="Matches the picks may miss, in percent" value={acceptedLoss} min={MIN_LOSS} max={MAX_LOSS}
                             onChange={setAcceptedLoss}/>
                    {progress !== null && <button type="button" className="link-button" onClick={cancel}>Cancel</button>}
                </div>
                {error && <p className="notice notice--error" role="alert">{error}</p>}
                {answer?.search === search && (
                        <Result result={answer.result} mode={mode} own={config.generation ?? {}}
                                catalog={levelCatalogOf(state.shard, state.build)} onApply={apply}/>
                )}
            </div>
    );
}
