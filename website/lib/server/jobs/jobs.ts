import type { SeedfinderConfig } from "@/lib/config/seedfinder-config";
import { upgradeConfig } from "@/lib/config/upgrade-config";
import { unitsToCredits } from "@/lib/jobs/credits";
import type { SearchMode } from "@/lib/jobs/search-mode";
import {
    ACTIVE_JOB_STATUSES,
    type ActiveJobStatus,
    type FinishedJobStatus,
    type JobStatus,
    type JobView,
    type Machine,
    MAX_ACTIVE_SEARCHES
} from "@/lib/jobs/job-events";

export const ACTIVE_STATUS_SQL = ACTIVE_JOB_STATUSES.map((status) => `'${status}'`).join(", ");

/** The `crypto.randomUUID()` form every job id has. */
export const JOB_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export interface JobRow {
    id: string;
    user_id: string;
    status: JobStatus;
    config: string;
    wanted: number;
    mode: SearchMode;
    max_cost: number;
    cost: number | null;
    created_at: number;
    updated_at: number;
    result: string | null;
    error: string | null;
    instance_id: string | null;
    machine: string | null;
    started_at: number | null;
    finished_at: number | null;
}

export interface JobSettlement {
    status: FinishedJobStatus;
    costUnits: number;
    result: string | null;
    error: string | null;
}

export interface ActiveJobUpdate {
    status: ActiveJobStatus;
    instanceId?: string;
    machine?: Machine;
    startedAt?: number;
}

export function toJobView(row: JobRow): JobView {
    return {
        id: row.id,
        status: row.status,
        config: upgradeConfig(JSON.parse(row.config)) as SeedfinderConfig,
        wanted: row.wanted,
        mode: row.mode,
        maxCost: unitsToCredits(row.max_cost),
        cost: row.cost === null ? null : unitsToCredits(row.cost),
        createdAt: new Date(row.created_at).toISOString(),
        updatedAt: new Date(row.updated_at).toISOString(),
        startedAt: row.started_at === null ? null : new Date(row.started_at).toISOString(),
        machine: row.machine === null ? null : (JSON.parse(row.machine) as Machine),
        result: row.result === null ? null : JSON.parse(row.result),
        error: row.error
    };
}

export async function loadJob(db: D1Database, id: string): Promise<JobRow | null> {
    return db.prepare("SELECT * FROM jobs WHERE id = ?").bind(id).first<JobRow>();
}

export async function loadUserJob(db: D1Database, id: string, userId: string): Promise<JobRow | null> {
    return db.prepare("SELECT * FROM jobs WHERE id = ? AND user_id = ?").bind(id, userId).first<JobRow>();
}

export async function updateActiveJob(db: D1Database, id: string, update: ActiveJobUpdate): Promise<void> {
    await db
        .prepare(
            `UPDATE jobs
             SET status = ?,
                 instance_id = COALESCE(?, instance_id),
                 machine = COALESCE(?, machine),
                 started_at  = COALESCE(?, started_at),
                 updated_at  = ?
             WHERE id = ?
               AND cost IS NULL`
        )
        .bind(
            update.status,
            update.instanceId ?? null,
            update.machine ? JSON.stringify(update.machine) : null,
            update.startedAt ?? null,
            Date.now(),
            id
        )
        .run();
}

/**
 * Refunds the unused reservation, records the outcome and prunes old searches in one D1 batch. A repeated call is a
 * no-op.
 */
export async function settleJob(
    db: D1Database,
    job: Pick<JobRow, "id" | "user_id" | "max_cost">,
    settlement: JobSettlement
): Promise<void> {
    const now = Date.now();
    await db.batch([
        db
            .prepare(
                "UPDATE users SET credit_units = credit_units + ? WHERE id = ? AND EXISTS (SELECT 1 FROM jobs WHERE id = ? AND cost IS NULL)"
            )
            .bind(job.max_cost - settlement.costUnits, job.user_id, job.id),
        db
            .prepare(
                "UPDATE jobs SET status = ?, cost = ?, result = ?, error = ?, updated_at = ?, finished_at = ? WHERE id = ? AND cost IS NULL"
            )
            .bind(settlement.status, settlement.costUnits, settlement.result, settlement.error, now, now, job.id),
        db
            .prepare(
                `DELETE
                 FROM jobs
                 WHERE user_id = ?1
                   AND cost IS NOT NULL
                   AND id NOT IN
                       (SELECT id FROM jobs WHERE user_id = ?1 AND cost IS NOT NULL ORDER BY finished_at DESC LIMIT ?2)`
            )
            .bind(job.user_id, MAX_ACTIVE_SEARCHES)
    ]);
}
