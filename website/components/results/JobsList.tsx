"use client";

import { useMemo, useState } from "react";
import ConfirmDialog from "@/components/ui/ConfirmDialog";
import { cancelJob, createJob } from "@/lib/client/api-client";
import type { Account } from "@/lib/client/use-account";
import { liveJobOf, useJobStream } from "@/lib/client/use-job-stream";
import { creditsToUnits, formatCredits, STARTING_FEE } from "@/lib/jobs/credits";
import { isActiveStatus, type JobStatus, type JobView, MAX_ACTIVE_SEARCHES } from "@/lib/jobs/job-events";
import { DEFAULT_SEARCH_MODE, SEARCH_MODE_LABELS } from "@/lib/jobs/search-mode";
import { parseJobResult } from "@/lib/jobs/job-result";
import JobResults, { type JobResultsProps } from "./JobResults";
import LiveSearch from "./LiveSearch";

const STATUS_LABELS: Partial<Record<JobStatus, string>> = {
    queued: "Queued",
    starting: "Starting...",
    running: "Searching...",
    done: "Done",
    failed: "Failed",
    cancelled: "Stopped"
};

const STOP_NOTES: Partial<Record<JobStatus, string>> = {
    queued: "You'll lose your place in line. Nothing has been charged.",
    starting: `If a server has already started, the ${STARTING_FEE} credit start fee is charged.`,
    running: `Seeds found so far are kept. You pay the ${STARTING_FEE} credit start fee plus the time it ran.`
};

const DATE_FORMAT = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });

interface Continuation {
    job: JobView;
    startSeed: number;
}

interface StopRequest {
    jobId: string;
    status: JobStatus;
}

interface JobItemProps extends Omit<JobResultsProps, "job"> {
    job: JobView;
    onEnded: (job: JobView) => void;
    onLost: () => void;
    stopping: boolean;
    onStop: (request: StopRequest) => void;
    failure?: string;
}

function JobMeta({ job, status, found }: { job: JobView; status: JobStatus; found: number | null }) {
    return (
            <summary className="job__meta">
                <span className={`job__status job__status--${status}`}>{STATUS_LABELS[status] ?? status}</span>
                {found !== null && <span>{found === 1 ? "1 seed" : `${found} seeds`} found</span>}
                {job.mode !== DEFAULT_SEARCH_MODE && <span>{SEARCH_MODE_LABELS[job.mode]} mode</span>}
                {job.cost !== null && <span>cost {formatCredits(job.cost)} credits</span>}
                <time dateTime={job.createdAt}>{DATE_FORMAT.format(new Date(job.createdAt))}</time>
            </summary>
    );
}

function JobItem({ job, onEnded, onLost, stopping, onStop, failure, ...results }: JobItemProps) {
    const active = isActiveStatus(job.status);
    const live = useJobStream(active ? job.id : null, { onEnd: onEnded, onLost });
    const current = active ? (live ?? liveJobOf(job)) : null;
    const status = current?.status ?? job.status;
    const [openAtFirst] = useState(active);
    const found = useMemo(() => {
        const parsed = active ? null : parseJobResult(job.result);
        return parsed?.kind === "search" ? parsed.search.hits.length : null;
    }, [active, job.result]);
    return (
            <li className="job" id={`job-${job.id}`}>
                <details className="job__details" open={openAtFirst}>
                    <JobMeta job={job} status={status} found={found}/>
                    {job.error && <p className="notice notice--error">{job.error}</p>}
                    {current ? (
                            <LiveSearch job={job} live={current} stopping={stopping}
                                        onStop={() => onStop({ jobId: job.id, status })} {...results} />
                    ) : (
                            <JobResults job={job} {...results} />
                    )}
                </details>
                {failure && (
                        <p className="notice notice--error" role="alert">
                            {failure}
                        </p>
                )}
            </li>
    );
}

interface JobsListProps {
    account: Account;
    onCopy: JobResultsProps["onCopy"];
    onNotify: (text: string) => void;
}

export default function JobsList({ account, onCopy, onNotify }: JobsListProps) {
    const { jobs, user, atLimit } = account;
    const [pending, setPending] = useState<Continuation | null>(null);
    const [stopRequest, setStopRequest] = useState<StopRequest | null>(null);
    const [busyJobId, setBusyJobId] = useState<string | null>(null);
    const [failure, setFailure] = useState<{ jobId: string; message: string } | null>(null);

    const runFor = async (jobId: string, action: () => Promise<string | void>) => {
        setBusyJobId(jobId);
        setFailure(null);
        try {
            const message = await action();
            if (message) onNotify(message);
        } catch (caught) {
            setFailure({
                jobId,
                message: caught instanceof Error ? caught.message : "Something went wrong. Try again."
            });
        } finally {
            setBusyJobId(null);
            await account.refresh();
        }
    };

    const searchFurther = ({ job, startSeed }: Continuation) => {
        setPending(null);
        void runFor(job.id, async () => {
            const { config, wanted, mode, maxCost } = job;
            await createJob({ config, wanted, mode, maxCost, startSeed });
        });
    };

    const stop = ({ jobId }: StopRequest) => {
        setStopRequest(null);
        void runFor(jobId, async () => {
            await cancelJob(jobId);
            return "Search stopped.";
        });
    };

    const blockedReason = (job: JobView) => {
        if (atLimit) return `up to ${MAX_ACTIVE_SEARCHES} searches at once, wait for one to finish`;
        return user && creditsToUnits(user.credits) < creditsToUnits(job.maxCost)
                ? `needs ${formatCredits(job.maxCost)} credits, you have ${formatCredits(user.credits)}`
                : undefined;
    };

    return (
            <section className="section" aria-labelledby="jobs">
                <h2 id="jobs" className="section-title">
                    Your searches
                </h2>
                {jobs.length === 0 && <p className="muted">No searches yet.</p>}
                <ul className="jobs">
                    {jobs.map((job) => (
                            <JobItem
                                    key={job.id}
                                    job={job}
                                    onEnded={account.jobEnded}
                                    onLost={() => void account.refresh()}
                                    stopping={busyJobId === job.id}
                                    onStop={setStopRequest}
                                    onCopy={onCopy}
                                    further={{
                                        busy: busyJobId === job.id,
                                        blocked: blockedReason(job),
                                        onStart: (startSeed) => setPending({ job, startSeed })
                                    }}
                                    failure={failure?.jobId === job.id ? failure.message : undefined}
                            />
                    ))}
                </ul>
                <ConfirmDialog
                        open={pending !== null}
                        title="Search further?"
                        message={
                            pending
                                    ? `Same search, starting at seed ${pending.startSeed}, for up to ${pending.job.wanted} more ${pending.job.wanted === 1 ? "seed" : "seeds"}. Reserves ${formatCredits(pending.job.maxCost)} credits, unused ones are refunded.`
                                    : ""
                        }
                        confirmLabel="Search further"
                        onConfirm={() => pending && searchFurther(pending)}
                        onCancel={() => setPending(null)}
                />
                <ConfirmDialog
                        open={stopRequest !== null}
                        title="Stop this search?"
                        message={(stopRequest && STOP_NOTES[stopRequest.status]) ?? ""}
                        confirmLabel="Stop search"
                        danger
                        onConfirm={() => stopRequest && stop(stopRequest)}
                        onCancel={() => setStopRequest(null)}
                />
            </section>
    );
}
