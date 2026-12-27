/** False when the `DISABLE_CLOUD` flag turns off the API, logging in and cloud searches. */
export function cloudEnabled(env: Cloudflare.Env): boolean {
    return env.DISABLE_CLOUD !== "true";
}
