"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import CriteriaEditor from "@/components/criteria/CriteriaEditor";
import JobsList from "@/components/results/JobsList";
import LocalSearch from "@/components/results/LocalSearch";
import { PrefilterOddsProvider } from "@/lib/prefilter/use-prefilter-odds";
import SearchPanel from "@/components/search/SearchPanel";
import ConfirmDialog from "@/components/ui/ConfirmDialog";
import Toast, { type ToastMessage } from "@/components/ui/Toast";
import { chosenThreads, type StoredThreads } from "@/lib/browser-search/chosen-threads";
import { DEFAULT_SEARCH_TARGET, SEARCH_TARGETS, type SearchTarget } from "@/lib/browser-search/local-search";
import { canRunSeedfinder } from "@/lib/browser-search/seedfinder-wasm";
import { useLocalSearch } from "@/lib/browser-search/use-local-search";
import { copyText } from "@/lib/client/clipboard";
import { rememberMapOrigin } from "@/lib/client/map-origin";
import { useAccount } from "@/lib/client/use-account";
import { buildLabel } from "@/lib/config/builds";
import type { GameBuild } from "@/lib/config/game-builds";
import { type Shard, SHARD_LABELS } from "@/lib/config/seedfinder-config";
import {
    decodeShareParam,
    DEFAULT_WANTED,
    defaultState,
    droppedNotice,
    fromSeedfinderConfig,
    isEmptySearch,
    type Preset,
    type SearchState,
    STORAGE_KEY,
    switchBuild,
    switchShard,
    toSeedfinderConfig,
    validateSearch,
    WANTED_OPTIONS
} from "@/lib/criteria/search-state";
import { clamp } from "@/lib/criteria/state-helpers";
import { DEFAULT_MAX_COST, isValidMaxCost } from "@/lib/jobs/credits";
import { DEFAULT_SEARCH_MODE, SEARCH_MODES, type SearchMode } from "@/lib/jobs/search-mode";
import Intro from "./Intro";
import Presets from "./Presets";
import SiteHeader from "./SiteHeader";
import ToolsPanel from "./ToolsPanel";
import WorldSwitch from "./WorldSwitch";

interface StoredSearch extends StoredThreads {
    config: unknown;
    wanted: unknown;
    maxCost: unknown;
    target?: unknown;
    mode?: unknown;
}

interface RestoredSearch {
    config: unknown;
    wanted: number;
    maxCost: number;
    target: SearchTarget;
    mode: SearchMode;
    cpuThreads: number | null;
}

function readStored(cores: number): RestoredSearch | null {
    try {
        const raw = window.localStorage.getItem(STORAGE_KEY);
        if (!raw) return null;
        const stored = JSON.parse(raw) as StoredSearch;
        const wanted = WANTED_OPTIONS.find((option) => option === stored.wanted) ?? DEFAULT_WANTED;
        const maxCost = isValidMaxCost(stored.maxCost) ? stored.maxCost : DEFAULT_MAX_COST;
        const target = SEARCH_TARGETS.find((option) => option === stored.target) ?? DEFAULT_SEARCH_TARGET;
        const mode = SEARCH_MODES.find((option) => option === stored.mode) ?? DEFAULT_SEARCH_MODE;
        return { config: stored.config, wanted, maxCost, target, mode, cpuThreads: chosenThreads(stored, cores) };
    } catch {
        return null;
    }
}

export default function SeedFinderApp({ cloud }: { cloud: boolean }) {
    const [state, setState] = useState<SearchState>(defaultState);
    const [wanted, setWanted] = useState(DEFAULT_WANTED);
    const [maxCost, setMaxCost] = useState(DEFAULT_MAX_COST);
    const [target, setTarget] = useState<SearchTarget>(DEFAULT_SEARCH_TARGET);
    const [mode, setMode] = useState<SearchMode>(DEFAULT_SEARCH_MODE);
    const [cores, setCores] = useState(1);
    const [cpuThreads, setCpuThreads] = useState<number | null>(null);
    const [browserSupported, setBrowserSupported] = useState<boolean | null>(null);
    const [restored, setRestored] = useState(false);
    const [pendingPreset, setPendingPreset] = useState<Preset | null>(null);
    const [toast, setToast] = useState<ToastMessage | null>(null);
    const account = useAccount(cloud);
    const localSearch = useLocalSearch();
    const threads = clamp(cpuThreads ?? cores, 1, cores);

    const config = useMemo(() => toSeedfinderConfig(state), [state]);
    const issues = useMemo(() => validateSearch(state), [state]);

    const notify = useCallback((text: string) => setToast({ id: Date.now(), text }), []);
    const dismissToast = useCallback(() => setToast(null), []);
    const copy = useCallback(
            async (text: string, what: string) => notify((await copyText(text)) ? `${what} copied.` : "Couldn't copy. Select the text instead."),
            [notify]
    );

    useEffect(() => rememberMapOrigin("/"), []);

    useEffect(() => {
        const url = new URL(window.location.href);
        const shared = url.searchParams.get("c");
        const logicalCores = Math.max(1, navigator.hardwareConcurrency || 1);
        const stored = readStored(logicalCores);
        const initial = (shared ? decodeShareParam(shared) : null) ?? stored?.config;
        if (initial) setState(fromSeedfinderConfig(initial)); // eslint-disable-line react-hooks/set-state-in-effect
        const dropped = droppedNotice(initial);
        if (dropped) notify(`Search loaded. ${dropped}`);
        const supported = canRunSeedfinder();
        setCores(logicalCores);
        setBrowserSupported(supported);
        setTarget(supported ? (stored?.target ?? DEFAULT_SEARCH_TARGET) : "cloud");
        if (stored) {
            setWanted(stored.wanted);
            setMaxCost(stored.maxCost);
            setMode(stored.mode);
            setCpuThreads(stored.cpuThreads);
        }
        if (shared !== null) {
            url.searchParams.delete("c");
            window.history.replaceState(null, "", url);
        }
        setRestored(true);
    }, [notify]);

    useEffect(() => {
        if (!restored) return;
        try {
            const stored = { config, wanted, maxCost, target, mode, cpuThreads };
            window.localStorage.setItem(STORAGE_KEY, JSON.stringify(stored));
        } catch {
        }
    }, [config, wanted, maxCost, target, mode, cpuThreads, restored]);

    const changeShard = (shard: Shard) => {
        const switched = switchShard(state, shard);
        setState(switched.state);
        if (switched.dropped > 0) {
            notify(`Switched to the ${SHARD_LABELS[shard].toLowerCase()}. Dropped ${switched.dropped} pick${switched.dropped === 1 ? "" : "s"} that only exist in the other shard.`);
        }
    };

    const changeBuild = (build: GameBuild) => {
        const switched = switchBuild(state, build);
        setState(switched.state);
        if (switched.dropped > 0) {
            notify(`Switched to build ${buildLabel(build)}. Dropped ${switched.dropped} pick${switched.dropped === 1 ? "" : "s"} that it doesn't have.`);
        }
    };

    const presetSearch = (preset: Preset): SearchState => ({
        ...switchBuild(preset.build(), state.build).state,
        platform: state.platform
    });

    const pickPreset = (preset: Preset) => {
        if (isEmptySearch(state)) setState(presetSearch(preset));
        else setPendingPreset(preset);
    };

    return (
            <>
                <SiteHeader account={cloud ? account : null}/>
                <main className="content">
                    <Intro cloud={cloud}/>
                    <WorldSwitch
                            shard={state.shard}
                            onShardChange={changeShard}
                            build={state.build}
                            onBuildChange={changeBuild}
                    />
                    <Presets shard={state.shard} onPick={pickPreset}/>
                    <PrefilterOddsProvider config={config} threads={threads} supported={browserSupported === true}>
                        <CriteriaEditor state={state} threads={threads} mode={mode} onChange={setState}/>
                    </PrefilterOddsProvider>
                    <SearchPanel
                            config={config}
                            issues={issues}
                            platform={state.platform}
                            onPlatformChange={(platform) => setState((current) => ({ ...current, platform }))}
                            wanted={wanted}
                            onWantedChange={setWanted}
                            cloud={cloud}
                            target={cloud ? target : "browser"}
                            onTargetChange={setTarget}
                            mode={mode}
                            onModeChange={setMode}
                            maxCost={maxCost}
                            onMaxCostChange={setMaxCost}
                            browser={{
                                supported: browserSupported,
                                cores,
                                threads,
                                onThreadsChange: setCpuThreads,
                                running: localSearch.active,
                                onStart: localSearch.start
                            }}
                            account={account}
                            onNotify={notify}
                    />
                    {localSearch.state && (
                            <LocalSearch
                                    state={localSearch.state}
                                    onStop={localSearch.stop}
                                    onSearchFurther={(startSeed) => localSearch.state && localSearch.start({
                                        ...localSearch.state.request,
                                        startSeed
                                    })}
                                    onCopy={copy}
                            />
                    )}
                    {account.user && <JobsList account={account} onCopy={copy} onNotify={notify}/>}
                    <ToolsPanel config={config} onImport={setState} onReset={() => setState(defaultState())}
                                onCopy={copy} onNotify={notify}/>
                </main>
                <ConfirmDialog
                        open={pendingPreset !== null}
                        title="Replace your search?"
                        message={`Loading "${pendingPreset?.name ?? ""}" replaces everything you've picked.`}
                        confirmLabel="Replace"
                        onConfirm={() => {
                            if (pendingPreset) setState(presetSearch(pendingPreset));
                            setPendingPreset(null);
                        }}
                        onCancel={() => setPendingPreset(null)}
                />
                <Toast message={toast} onDismiss={dismissToast}/>
            </>
    );
}
