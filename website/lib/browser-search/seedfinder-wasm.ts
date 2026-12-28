const WASM_URL = "/wasm/seedfinder.wasm";

let compiled: Promise<WebAssembly.Module> | null = null;

/** Downloads and compiles the seedfinder once per page load; every run then instantiates the same module. */
export const compileSeedfinder = () => {
    compiled ??= fetch(WASM_URL)
        .then((response) => {
            if (!response.ok) throw new Error(`HTTP ${response.status}`);
            return response.arrayBuffer();
        })
        .then((bytes) => WebAssembly.compile(bytes));
    compiled.catch(() => (compiled = null));
    return compiled;
};

/** A module whose only function is `return_call 0`. */
const TAIL_CALL_MODULE = new Uint8Array([
    0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
    0x01, 0x04, 0x01, 0x60, 0x00, 0x00,
    0x03, 0x02, 0x01, 0x00,
    0x0a, 0x06, 0x01, 0x04, 0x00, 0x12, 0x00, 0x0b
]);

export const UNSUPPORTED_BROWSER = "This browser can't run the seedfinder: it needs WebAssembly tail calls.";

/** Tail calls are the newest WebAssembly feature that the seedfinder uses. */
export const canRunSeedfinder = () => typeof WebAssembly === "object" && WebAssembly.validate(TAIL_CALL_MODULE);
