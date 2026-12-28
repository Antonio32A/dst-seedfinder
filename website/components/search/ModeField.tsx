"use client";

import SegmentedControl from "@/components/ui/SegmentedControl";
import { SEARCH_MODE_LABELS, SEARCH_MODES, type SearchMode } from "@/lib/jobs/search-mode";

interface ModeFieldProps {
    mode: SearchMode;
    onChange: (mode: SearchMode) => void;
}

export default function ModeField({ mode, onChange }: ModeFieldProps) {
    return (
            <div>
                <SegmentedControl
                        legend="Mode"
                        options={SEARCH_MODES.map((value) => ({ value, label: SEARCH_MODE_LABELS[value] }))}
                        value={mode}
                        onChange={onChange}
                />
                <p className="hint">
                    Fast and Fastest skip some seeds that are unlikely to match your filters. This is great when you
                    have millions of potential seeds, but should not be used if you want to search the entire seed
                    range, or if your set piece prefiltering already narrows down the search to a small amount of seeds.
                </p>
            </div>
    );
}
