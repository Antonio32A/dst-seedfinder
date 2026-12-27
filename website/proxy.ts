import { env } from "cloudflare:workers";
import { NextResponse } from "next/server";
import { cloudEnabled } from "@/lib/server/cloud";
import { jsonError } from "@/lib/server/http";

export const config = { matcher: "/api/:path*" };

export function proxy(): Response {
    return cloudEnabled(env) ? NextResponse.next() : jsonError(404, "Cloud features are turned off.");
}
