export const SEARCH_MODES = ["lossless", "fast", "fastest"] as const;
export type SearchMode = (typeof SEARCH_MODES)[number];
export const DEFAULT_SEARCH_MODE: SearchMode = "lossless";
export const SEARCH_MODE_LABELS: Record<SearchMode, string> = { lossless: "Lossless", fast: "Fast", fastest: "Fastest" };
