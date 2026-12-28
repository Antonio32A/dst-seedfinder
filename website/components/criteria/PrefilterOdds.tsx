"use client";

import { UNSUPPORTED_BROWSER } from "@/lib/browser-search/seedfinder-wasm";
import { formatApplicableSeeds } from "@/lib/prefilter/odds";
import { usePrefilterOdds } from "@/lib/prefilter/use-prefilter-odds";

export default function PrefilterOdds() {
    const { supported, status, progress, error, latest, calculate } = usePrefilterOdds();
    const running = status === "running";
    return (
            <div className="prefilter">
                <div className="prefilter__row">
                    <button type="button" disabled={!supported || running || latest !== null}
                            title={supported ? undefined : UNSUPPORTED_BROWSER}
                            onClick={calculate}>
                        {running && latest === null ? `Calculating... ${Math.round(progress * 100)}%` : "Estimate Seeds"}
                    </button>
                    {latest !== null && (
                            <p className="prefilter__total" aria-live="polite">
                                <strong>Total applicable seeds:</strong> {formatApplicableSeeds(latest)}
                                {running && <span className="hint"> updating...</span>}
                            </p>
                    )}
                </div>
                {error && <p className="notice notice--error" role="alert">{error}</p>}
            </div>
    );
}
