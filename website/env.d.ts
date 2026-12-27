declare namespace Cloudflare {
    interface Env {
        DISCORD_REDIRECT_URI?: string;
        VAST_API_KEY?: string;
        GHCR_USER?: string;
        GHCR_PULL_TOKEN?: string;
        PUBLIC_ORIGIN?: string;
        RUNNER_IMAGE?: string;
        MAX_INSTANCES?: string;
        EVENTS_SESSION_CHECK_MS?: string;
        DISABLE_CLOUD?: string;
    }
}
