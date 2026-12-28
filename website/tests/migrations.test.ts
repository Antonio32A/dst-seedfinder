import { readdirSync, readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { expect, it } from "vitest";

const MIGRATIONS = new URL("../migrations/", import.meta.url);
const SEARCH_MODE_MIGRATION = "0005_search_mode.sql";

it("searches from before search modes are lossless", () => {
    const database = new DatabaseSync(":memory:");
    const apply = (name: string) => database.exec(readFileSync(new URL(name, MIGRATIONS), "utf8"));
    const insertJob = (id: string) => database.exec(
        `INSERT INTO jobs (id, user_id, status, config, wanted, max_cost, created_at, updated_at)
         VALUES ('${id}', 'user', 'running', '{}', 1, 100, 0, 0)`
    );
    readdirSync(MIGRATIONS).sort().filter((name) => name < SEARCH_MODE_MIGRATION).forEach(apply);
    database.exec(`INSERT INTO users (id, username, credit_units, credits_reset_day, created_at, last_login_at)
                   VALUES ('user', 'user', 100, '2026-01-01', 0, 0)`);
    insertJob("before");
    apply(SEARCH_MODE_MIGRATION);
    insertJob("from-the-old-site");
    const modes = database.prepare("SELECT id, mode, status FROM jobs ORDER BY id").all();
    expect(modes.map(({ id, mode, status }) => [id, mode, status]))
        .toEqual([["before", "lossless", "running"], ["from-the-old-site", "lossless", "running"]]);
    database.close();
});
