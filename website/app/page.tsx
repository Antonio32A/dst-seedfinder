import { env } from "cloudflare:workers";
import SeedFinderApp from "@/components/shell/SeedFinderApp";
import { cloudEnabled } from "@/lib/server/cloud";

export default function Home() {
    return <SeedFinderApp cloud={cloudEnabled(env)}/>;
}
