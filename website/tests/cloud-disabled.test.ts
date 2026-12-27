import { randomUUID } from "node:crypto";
import { describe, expect, it } from "vitest";
import { endpointKey, endpointPath, ENDPOINTS, jsonBody } from "./endpoints";
import { api, db, loadJob, randomToken, until, useWorker, worker } from "./harness";

useWorker({ DISABLE_CLOUD: "true" });

const TURNED_OFF = { error: "Cloud features are turned off." };

describe("with DISABLE_CLOUD on", () => {
    it.each(ENDPOINTS.map((endpoint) => ({ ...endpoint, key: endpointKey(endpoint) })))(
        "$key is 404",
        async (endpoint) => {
            const response = await api(endpointPath(endpoint, randomUUID()), {
                method: endpoint.method,
                headers: { Authorization: `Bearer ${randomToken()}` }
            });
            expect(response.status).toBe(404);
            expect(response.headers.getSetCookie()).toEqual([]);
            expect(response.headers.get("X-Frame-Options")).toBe("DENY");
            expect(await jsonBody(response)).toEqual(endpoint.method === "HEAD" ? null : TURNED_OFF);
        }
    );

    it.each(["/%61pi/me", "/api/%6de", "/api//me", "/api/me/", "/api/me.rsc", "/api/me?x=1", "/x/%2e%2e/api/me"])(
        "%s doesn't reach the account endpoint",
        async (path) => {
            const response = await api(path);
            expect(await response.text()).not.toContain('"user"');
        }
    );

    it("the page only offers the browser search", async () => {
        const response = await api("/");
        expect(response.status).toBe(200);
        const page = await response.text();
        expect(page).toContain("Runs on your computer in the browser and stops if you close the tab.");
        expect(page).toContain("CPU threads");
        expect(page).not.toMatch(/Cloud server|Search with|What are credits|Log in/);
    });

    it("the map still works", async () => {
        expect((await api("/map/windows/1")).status).toBe(200);
    });

    it("the cron sweep cancels a search that was already going", async () => {
        const id = randomUUID();
        const userId = "1";
        const now = Date.now();
        await db().batch([
            db().prepare("INSERT INTO users (id, username, credit_units, credits_reset_day, created_at, last_login_at) VALUES (?, 'user', 0, '2026-01-01', ?, ?)")
                .bind(userId, now, now),
            db().prepare(
                `INSERT INTO jobs (id, user_id, status, config, wanted, max_cost, created_at, updated_at)
                 VALUES (?, ?, 'queued', '{}', 1, 20000, ?, ?)`
            ).bind(id, userId, now, now)
        ]);
        const { JOB_ROOM } = await worker().getEnv();
        await JOB_ROOM.get(JOB_ROOM.idFromName(id)).start({
            id,
            userId,
            maxCost: 200,
            maxCostUnits: 20000,
            wanted: 1,
            startSeed: 1,
            config: "{}",
            platform: "windows",
            origin: "https://seedfinder.test"
        });
        await until(async () => (await loadJob(id))?.instance_id);
        const result = await worker().scheduled({ cron: "*/5 * * * *", scheduledTime: new Date() });
        expect(result.outcome).toBe("ok");
        expect(await loadJob(id)).toMatchObject({ status: "cancelled" });
    });
});
