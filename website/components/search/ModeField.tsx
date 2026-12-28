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
                <p className="hint">Fast and Fastest find matches sooner when distances are short, but skip seeds, so they miss some, Fastest the most.</p>
            </div>
    );
}
