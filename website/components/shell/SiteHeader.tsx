"use client";

import { loginUrl } from "@/lib/client/api-client";
import type { Account } from "@/lib/client/use-account";
import { creditsPerSecond, DAILY_CREDITS, formatCredits, MAX_DOLLARS_PER_HOUR, STARTING_FEE } from "@/lib/jobs/credits";
import Brand from "./Brand";

const CREDITS_HINT = `Credits are topped up to ${DAILY_CREDITS} daily at 00:00 UTC. A search costs ${STARTING_FEE} credits to start a server, then ${creditsPerSecond(MAX_DOLLARS_PER_HOUR)} credits a second on a $${MAX_DOLLARS_PER_HOUR}/h server, less on cheaper ones.`;

export default function SiteHeader({ account }: { account: Account | null }) {
    return (
            <header className="header">
                <Brand/>
                {account && !account.loading && (
                        <nav className="account" aria-label="Account">
                            {account.user ? (
                                    <>
                                        <span className="account__name">{account.user.globalName ?? account.user.username}</span>
                                        <span className="account__credits" title={CREDITS_HINT} tabIndex={0}>
                {formatCredits(account.user.credits)}/{formatCredits(account.user.dailyCredits)} credits
              </span>
                                        <button type="button" className="link-button"
                                                onClick={() => void account.logOut()}>
                                            log out
                                        </button>
                                    </>
                            ) : (
                                    <a className="button" href={loginUrl()}>
                                        Log in with Discord
                                    </a>
                            )}
                        </nav>
                )}
            </header>
    );
}
