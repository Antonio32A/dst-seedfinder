import { describe, expect, it } from "vitest";
import { fixedCount, sampleCounts } from "@/lib/catalog/prefab-sets";
import { MAX_ROUTE_STOPS } from "@/lib/config/seedfinder-config";
import { validateConfig } from "@/lib/config/validate-config";
import {
    emptyFilter,
    emptyGeneration,
    fromSeedfinderConfig,
    type SearchState,
    switchShard,
    toSeedfinderConfig,
    validateSearch
} from "@/lib/criteria/search-state";
import {
    canAddReturn,
    hasReturn,
    NEW_WORLD_ROW,
    newRouteStop,
    returnTargets,
    type RouteRow,
    type RouteStop,
    SLOW_IN_MORE_PLACES,
    SLOW_IN_TWO_PLACES,
    withoutStop,
    withReturn,
    worldIssues
} from "@/lib/criteria/world-rules";

const FOREST = { shard: "forest", build: 756039 } as const;
const PATH = "filters[0].routes[0]";

const configWith = (route: Record<string, unknown>) => ({ version: 3, build: 756039, filters: [{ routes: [route] }] });

const errorOf = (route: Record<string, unknown>) => {
    const checked = validateConfig(configWith(route));
    return checked.ok ? undefined : checked.error;
};

const fixed = (visit: unknown[], more: Record<string, unknown> = {}) =>
    ({ from: "multiplayer_portal", visit, max: 2000, order: "fixed", ...more });

describe("a route's stops in a config", () => {
    it("may share a prefab with each other and with the start and end", () => {
        const swords = fixed(Array(5).fill("nightsword"), { to: "cave_entrance" });
        expect(errorOf(swords)).toBeUndefined();
        expect(errorOf({ from: "pighouse", visit: ["pighouse", ["pighouse", "beefalo"]], to: "pighouse", max: 100 })).toBeUndefined();
        expect(errorOf({ from: "multiplayer_portal", visit: ["pigking", ["pigking", "beefalo"]], max: 100 })).toBeUndefined();
    });

    it("may go back to an earlier stop, and come out of the validation as written", () => {
        const route = fixed(["beequeenhive", "cane", { back_to: 0 }]);
        const checked = validateConfig(configWith(route));
        expect(checked.ok && checked.value.filters?.[0].routes).toEqual([route]);
        expect(errorOf(fixed(["beequeenhive", "cane", "pigking", { back_to: 1 }, "beefalo"], { to: "cave_entrance" }))).toBeUndefined();
    });

    it("reads a back_to stop's shape like the finder", () => {
        const stop = (last: unknown) => errorOf(fixed(["beequeenhive", "cane", last]));
        expect(stop({ back_to: 0, extra: 1 })).toBe(`config: unknown key "extra" in ${PATH}.visit[2]`);
        expect(stop({})).toBe(`config: ${PATH}.visit[2].back_to is required`);
        for (const target of [1.5, -1, "0", null, 4_294_967_296])
            expect(stop({ back_to: target })).toBe(`config: ${PATH}.visit[2].back_to must be an integer in 0..4294967295`);
        expect(stop(7)).toBe(`config: ${PATH}.visit[2] must be a prefab id or a list of prefab ids`);
        expect(stop(null)).toBe(`config: ${PATH}.visit[2] must be a prefab id or a list of prefab ids`);
    });

    it("allows one back_to per route", () => {
        expect(errorOf(fixed(["beequeenhive", "cane", { back_to: 0 }, "pigking", { back_to: 0 }])))
            .toBe(`config: ${PATH}: visit[2] and visit[4] are both back_to (at most one per route)`);
        expect(errorOf({ ...fixed([{ back_to: 0 }, "cane", { back_to: 9 }, { back_to: 0 }]), order: "any" }))
            .toBe(`config: ${PATH}: visit[0] and visit[2] are both back_to (at most one per route)`);
    });

    it("needs a fixed order for a back_to", () => {
        const { order: _order, ...unordered } = fixed(["beequeenhive", "cane", { back_to: 0 }]);
        expect(errorOf(unordered)).toBe(`config: ${PATH}: back_to needs "order": "fixed"`);
        expect(errorOf({ ...unordered, order: "any" })).toBe(`config: ${PATH}: back_to needs "order": "fixed"`);
        expect(errorOf({ ...unordered, visit: ["beequeenhive", { back_to: 0 }] })).toBe(`config: ${PATH}: back_to needs "order": "fixed"`);
    });

    it("needs a back_to to name a stop at least two stops earlier", () => {
        const misplaced = (visit: unknown[], at: number, target: number) =>
            expect(errorOf(fixed(visit))).toBe(`config: ${PATH}.visit[${at}]: back_to ${target} must be at least two stops earlier`);
        misplaced(["beequeenhive", { back_to: 0 }], 1, 0);
        misplaced([{ back_to: 0 }, "cane"], 0, 0);
        misplaced(["beequeenhive", "cane", { back_to: 1 }], 2, 1);
        misplaced(["beequeenhive", "cane", { back_to: 2 }], 2, 2);
        misplaced(["beequeenhive", "cane", { back_to: 5 }], 2, 5);
        misplaced([{ back_to: 0 }], 0, 0);
    });

    it("still caps the stops and rejects an empty visit", () => {
        expect(errorOf(fixed(Array(MAX_ROUTE_STOPS + 1).fill("nightsword"))))
            .toBe(`config: ${PATH}.visit has 7 stops (at most 6)`);
        expect(errorOf(fixed([]))).toBe(`config: ${PATH}.visit must not be empty`);
    });
});

const stop = (key: string, ...prefabs: string[]): RouteStop => ({ key, prefabs });
const goingBack = (key: string, backTo: string): RouteStop => ({ key, prefabs: [], backTo });

const route = (stops: RouteStop[], more: Partial<RouteRow> = {}): RouteRow =>
    ({ ...NEW_WORLD_ROW.routes(FOREST), roundTrip: false, order: "fixed", stops, ...more });

const searchOf = (...routes: RouteRow[]): SearchState => ({
    build: 756039,
    shard: "forest",
    platform: "windows",
    generation: emptyGeneration(),
    filters: [{ ...emptyFilter(), routes }]
});

const visitOf = (row: RouteRow) => toSeedfinderConfig(searchOf(row)).filters?.[0].routes?.[0].visit;
const errorsOf = (row: RouteRow) =>
    validateSearch(searchOf(row)).filter((issue) => issue.severity === "error").map((issue) => issue.message);

const QUEEN = stop("queen", "beequeenhive");
const CANE = stop("cane", "cane");
const KING = stop("king", "pigking");
const BACK = goingBack("back", "queen");

describe("a route's stops in the editor", () => {
    it("writes a stop that returns to an earlier one as that stop's place in the route", () => {
        const row = route([QUEEN, CANE, BACK]);
        expect(toSeedfinderConfig(searchOf(row)).filters?.[0].routes).toEqual([
            { from: "multiplayer_portal", visit: ["beequeenhive", "cane", { back_to: 0 }], max: 2000, order: "fixed" }
        ]);
        expect(errorsOf(row)).toEqual([]);
    });

    it("reads a saved route back with its return, and writes the same config again", () => {
        const config = toSeedfinderConfig(searchOf(route([KING, QUEEN, CANE, BACK, stop("swords", "nightsword")])));
        expect(config.filters?.[0].routes?.[0].visit).toEqual(["pigking", "beequeenhive", "cane", { back_to: 1 }, "nightsword"]);
        const back = fromSeedfinderConfig(JSON.parse(JSON.stringify(config)));
        const [row] = back.filters[0].routes;
        expect(row.stops.map(({ prefabs }) => prefabs)).toEqual([["pigking"], ["beequeenhive"], ["cane"], [], ["nightsword"]]);
        expect(row.stops[3].backTo).toBe(row.stops[1].key);
        expect(row.stops.filter(({ backTo }) => backTo !== undefined)).toHaveLength(1);
        expect(toSeedfinderConfig(back)).toEqual(config);
    });

    it("drops a saved route whose return names no stop", () => {
        const saved = (visit: unknown[]) =>
            fromSeedfinderConfig({ ...configWith(fixed(visit)), shard: "forest" }).filters.flatMap(({ routes }) => routes);
        expect(saved(["beequeenhive", "cane", { back_to: 0 }])).toHaveLength(1);
        expect(saved(["beequeenhive", "cane", { back_to: 7 }])).toEqual([]);
        expect(saved(["beequeenhive", "cane", { back_to: "0" }])).toEqual([]);
        expect(saved(["beequeenhive", "cane", {}])).toEqual([]);
    });

    it("keeps a return on its stop when the stops move", () => {
        expect(visitOf(route([KING, QUEEN, CANE, BACK]))).toEqual(["pigking", "beequeenhive", "cane", { back_to: 1 }]);
        expect(visitOf(route([QUEEN, KING, CANE, BACK]))).toEqual(["beequeenhive", "pigking", "cane", { back_to: 0 }]);
        expect(errorsOf(route([QUEEN, KING, CANE, BACK]))).toEqual([]);
    });

    it("says when a moved return no longer has a stop in between", () => {
        const moved = route([QUEEN, BACK, CANE]);
        expect(visitOf(moved)).toEqual(["beequeenhive", { back_to: 0 }, "cane"]);
        expect(errorsOf(moved)).toEqual(["Route 1: stop 2 can only return to an earlier stop with another stop in between."]);
        expect(errorsOf(route([BACK, QUEEN, CANE]))).toEqual(["Route 1: stop 1 can only return to an earlier stop with another stop in between."]);
        expect(errorsOf(route([CANE, KING, BACK, QUEEN]))).toEqual(["Route 1: stop 3 can only return to an earlier stop with another stop in between."]);
        expect(validateConfig(toSeedfinderConfig(searchOf(moved)))).toEqual({
            ok: false,
            error: `config: ${PATH}.visit[1]: back_to 0 must be at least two stops earlier`
        });
    });

    it("removes a return together with the stop it returns to", () => {
        const row = route([QUEEN, CANE, BACK, KING]);
        expect(withoutStop(row, "queen").stops).toEqual([CANE, KING]);
        expect(withoutStop(row, "back").stops).toEqual([QUEEN, CANE, KING]);
        expect(withoutStop(row, "king").stops).toEqual([QUEEN, CANE, BACK]);
        expect(withoutStop(route([QUEEN, BACK]), "queen").stops).toEqual([]);
        const between = { ...row, ...withoutStop(row, "cane") };
        expect(visitOf(between)).toEqual(["beequeenhive", { back_to: 0 }, "pigking"]);
        expect(errorsOf(between)).toEqual(["Route 1: stop 2 can only return to an earlier stop with another stop in between."]);
    });

    it("goes back to the order it had before the return when the return goes away", () => {
        const free = withReturn(route([QUEEN, CANE], { order: "any" }));
        const added = free.stops.at(-1)!.key;
        expect(free.order).toBe("fixed");
        expect(withoutStop(free, added)).toEqual({ stops: [QUEEN, CANE], order: "any" });
        expect(withoutStop(free, "queen")).toEqual({ stops: [CANE], order: "any" });
        expect(withoutStop(free, "cane").order).toBe("fixed");
        expect(hasReturn({ ...free, ...withoutStop(free, "cane") })).toBe(true);
        const listed = withReturn(route([QUEEN, CANE], { order: "fixed" }));
        expect(withoutStop(listed, listed.stops.at(-1)!.key).order).toBe("fixed");
    });

    it("keeps the listed order of a saved route when its return goes away, since it never had another", () => {
        const [saved] = fromSeedfinderConfig({ ...configWith(fixed(["beequeenhive", "cane", { back_to: 0 }])), shard: "forest" })
            .filters[0].routes;
        expect(withoutStop(saved, saved.stops[2].key).order).toBe("fixed");
    });

    it("writes nothing about the earlier order into the config", () => {
        const config = toSeedfinderConfig(searchOf(withReturn(route([QUEEN, CANE], { order: "any" }))));
        expect(JSON.stringify(config)).not.toContain("orderBefore");
        expect(config.filters?.[0].routes).toEqual([
            { from: "multiplayer_portal", visit: ["beequeenhive", "cane", { back_to: 0 }], max: 2000, order: "fixed" }
        ]);
    });

    it("leaves a route with a return it can't place out of the config", () => {
        expect(toSeedfinderConfig(searchOf(route([QUEEN, CANE, goingBack("back", "gone")]))).filters).toBeUndefined();
        expect(errorsOf(route([QUEEN, CANE, goingBack("back", "gone")])))
            .toEqual(["Route 1: stop 3 can only return to an earlier stop with another stop in between."]);
    });

    it("offers a return only as a third or later stop, to a stop with another in between, once per route", () => {
        const three = route([QUEEN, CANE, KING]);
        expect(returnTargets(three, 0)).toEqual([]);
        expect(returnTargets(three, 1)).toEqual([]);
        expect(returnTargets(three, 2)).toEqual([QUEEN]);
        expect(returnTargets(three, 3)).toEqual([QUEEN, CANE]);
        expect(returnTargets(route([QUEEN, CANE, BACK, KING]), 4)).toEqual([QUEEN, CANE]);
        expect(canAddReturn(route([QUEEN]))).toBe(false);
        expect(canAddReturn(route([QUEEN, CANE]))).toBe(true);
        expect(canAddReturn(route([QUEEN, CANE, BACK]))).toBe(false);
        expect(canAddReturn(route(Array.from({ length: MAX_ROUTE_STOPS }, (_, index) => stop(`s${index}`, "cane"))))).toBe(false);
    });

    it("adds a return to the first stop and has the stops visited in the listed order from then on", () => {
        const row = withReturn(route([QUEEN, CANE], { order: "any" }));
        expect(row.order).toBe("fixed");
        expect(hasReturn(row)).toBe(true);
        expect(row.stops.at(-1)).toMatchObject({ prefabs: [], backTo: "queen" });
        expect(visitOf(row)).toEqual(["beequeenhive", "cane", { back_to: 0 }]);
        expect(errorsOf(row)).toEqual([]);
    });

    it("says when a route with a return isn't in the listed order, or has two returns", () => {
        expect(errorsOf(route([QUEEN, CANE, BACK], { order: "any" })))
            .toEqual(["Route 1 returns to an earlier stop, so its stops have to be visited in the listed order."]);
        expect(errorsOf(route([QUEEN, CANE, BACK, KING, goingBack("again", "cane")])))
            .toEqual(["Route 1 can return to an earlier stop only once."]);
    });

    it("counts a stop without a pick as empty, but not a return", () => {
        expect(errorsOf(route([QUEEN, newRouteStop(), BACK]))).toEqual(["Route 1 has an empty stop."]);
        expect(toSeedfinderConfig(searchOf(route([QUEEN, newRouteStop(), BACK]))).filters).toBeUndefined();
    });

    it("lets several stops, the start and the end pick the same thing", () => {
        const swords = Array.from({ length: 5 }, (_, index) => stop(`sword${index}`, "nightsword"));
        const row = route(swords, { to: ["cave_entrance"] });
        expect(visitOf(row)).toEqual(Array(5).fill("nightsword"));
        expect(errorsOf(row)).toEqual([]);
        expect(errorsOf(route([stop("a", "pighouse"), stop("b", "pighouse", "beefalo")], { from: ["pighouse"], to: ["pighouse"] }))).toEqual([]);
    });
});

const issuesOf = (row: RouteRow) => worldIssues({ ...emptyFilter(), routes: [row] }, FOREST);
const messagesOf = (row: RouteRow) => issuesOf(row).map((issue) => issue.message);
const most = (id: string) => sampleCounts([id], "forest", 756039)[2];
const times = (count: number, id: string) => Array.from({ length: count }, (_, index) => stop(`${id}${index}`, id));

describe("a route through more of something than a world has", () => {
    const needs = (count: number, name: string, has: number) =>
        `route 1 needs ${count} different ones of ${name}, but a world has exactly ${has}.`;

    it("can never match when the spawn is the start and a stop", () => {
        const row = route([stop("a", "multiplayer_portal")]);
        expect(fixedCount(["multiplayer_portal"], "forest", 756039)).toBe(1);
        expect(issuesOf(row)).toEqual([{ severity: "error", message: needs(2, "Spawn (Florid Postern)", 1) }]);
        expect(errorsOf(row)).toEqual(["Route 1 needs 2 different ones of Spawn (Florid Postern), but a world has exactly 1."]);
        expect(messagesOf(route([stop("a", "multiplayer_portal")], { roundTrip: true }))).toEqual([needs(2, "Spawn (Florid Postern)", 1)]);
        expect(messagesOf(route([stop("a", "multiplayer_portal")], { to: ["multiplayer_portal"] }))).toEqual([needs(2, "Spawn (Florid Postern)", 1)]);
    });

    it("lets the route end where it started, as one and the same", () => {
        expect(messagesOf(route([CANE], { roundTrip: true }))).toEqual([]);
        expect(messagesOf(route([CANE], { to: ["multiplayer_portal"] }))).toEqual([]);
        expect(messagesOf(route([KING], { from: ["pigking"], roundTrip: true }))).toEqual([needs(2, "Pig King", 1)]);
        expect(messagesOf(route([CANE], { from: ["pigking"], to: ["pigking"] }))).toEqual([]);
    });

    it("counts every stop that picks it, and nothing for a return", () => {
        expect(messagesOf(route([KING, stop("again", "pigking")]))).toEqual([needs(2, "Pig King", 1)]);
        expect(messagesOf(route([KING, CANE, stop("again", "pigking"), stop("third", "pigking")]))).toEqual([needs(3, "Pig King", 1)]);
        expect(messagesOf(route([KING, CANE, goingBack("back", "king")]))).toEqual([]);
    });

    it("says nothing about a rare find such as two Dark Swords, which sample worlds can't rule out", () => {
        expect(most("nightsword")).toBeLessThan(2);
        expect(fixedCount(["nightsword"], "forest", 756039)).toBeUndefined();
        expect(issuesOf(route(times(2, "nightsword")))).toEqual([]);
        expect(issuesOf(route(times(5, "nightsword"), { to: ["cave_entrance"] }))).toEqual([]);
    });

    it("counts a set of several things only when a world has exactly one of each", () => {
        const either = stop("either", "pigking", "beequeenhive");
        expect(messagesOf(route([either, KING, QUEEN]))).toEqual([needs(3, "Pig King, Bee Queen (Gigantic Beehive)", 2)]);
        expect(messagesOf(route([either, KING]))).toEqual([]);
        expect(messagesOf(route([stop("mixed", "pigking", "nightsword"), KING]))).toEqual([]);
        expect(messagesOf(route([stop("mixed", "pigking", "nightsword"), KING, stop("again", "pigking")]))).toEqual([needs(2, "Pig King", 1)]);
    });

    it("leaves alone what every sample world has several of, which a rare world could have more of", () => {
        expect(fixedCount(["insanityrock"], "forest", 756039)).toBe(4);
        expect(issuesOf(route(times(6, "insanityrock")))).toEqual([]);
    });
});

describe("a route that uses something a world has a lot of in several places", () => {
    const slow = (name: string, places: number, around: string) =>
        `route 1 uses ${name} in ${places} places, and a world can have around ${around} of them, so every world will take a long time to check.`;

    it("warns from two places on when a world can have hundreds of them", () => {
        expect(most("fireflies")).toBeGreaterThanOrEqual(SLOW_IN_TWO_PLACES);
        expect(most("marsh_tree")).toBeLessThan(SLOW_IN_TWO_PLACES);
        expect(issuesOf(route(times(2, "fireflies")))).toEqual([{ severity: "warning", message: slow("Fireflies", 2, "580") }]);
        expect(issuesOf(route(times(2, "marsh_tree")))).toEqual([]);
        expect(issuesOf(route(times(1, "evergreen")))).toEqual([]);
        expect(messagesOf(route(times(2, "evergreen")))).toEqual([slow("Evergreen", 2, "6,400")]);
    });

    it("warns sooner from three places on", () => {
        expect(most("marsh_tree")).toBeGreaterThanOrEqual(SLOW_IN_MORE_PLACES);
        expect(most("beefalo")).toBeLessThan(SLOW_IN_MORE_PLACES);
        expect(messagesOf(route(times(3, "marsh_tree")))).toEqual([slow("Spiky Tree", 3, "450")]);
        expect(messagesOf(route(times(4, "beehive")))).toEqual([slow("Beehive", 4, "130")]);
        expect(messagesOf(route(times(6, "beefalo")))).toEqual([]);
    });

    it("counts the start and the end as one place", () => {
        const start = { from: ["marsh_tree"] };
        expect(messagesOf(route(times(1, "marsh_tree"), { ...start, roundTrip: true }))).toEqual([]);
        expect(messagesOf(route(times(1, "marsh_tree"), { ...start, to: ["marsh_tree"] }))).toEqual([]);
        expect(messagesOf(route(times(2, "marsh_tree"), { ...start, roundTrip: true }))).toEqual([slow("Spiky Tree", 3, "450")]);
        expect(messagesOf(route([CANE], { from: ["evergreen"], to: ["evergreen"] }))).toEqual([]);
        expect(messagesOf(route(times(1, "evergreen"), { to: ["evergreen"] }))).toEqual([slow("Evergreen", 2, "6,400")]);
    });

    it("doesn't count a return as a place", () => {
        const [first, second] = times(2, "marsh_tree");
        expect(messagesOf(route([first, second, goingBack("back", first.key)]))).toEqual([]);
    });

    it("names the most numerous one, once per route, and doesn't stop the search", () => {
        const row = route([...times(2, "fireflies"), ...times(2, "evergreen"), stop("both", "fireflies", "evergreen")]);
        expect(messagesOf(row)).toEqual([slow("Evergreen", 3, "6,400")]);
        expect(errorsOf(row)).toEqual([]);
        expect(validateSearch(searchOf(row)).map((issue) => issue.message))
            .toContain("Route 1 uses Evergreen in 3 places, and a world can have around 6,400 of them, so every world will take a long time to check.");
        expect(validateConfig(toSeedfinderConfig(searchOf(row))).ok).toBe(true);
    });

    it("stays quiet for rare things in many places", () => {
        expect(issuesOf(route(times(5, "nightsword"), { to: ["cave_entrance"] }))).toEqual([]);
        expect(issuesOf(route([QUEEN, CANE, BACK]))).toEqual([]);
    });
});

describe("a route with a return on the other shard", () => {
    it("keeps the return on its stop when every stop exists there", () => {
        const moved = switchShard(searchOf(route([stop("bat", "bat"), CANE, goingBack("back", "bat")])), "caves");
        const [row] = moved.state.filters[0].routes;
        expect(moved.dropped).toBe(0);
        expect(row.from).toEqual(["cave_exit"]);
        expect(row.stops).toEqual([stop("bat", "bat"), CANE, goingBack("back", "bat")]);
        expect(validateConfig(toSeedfinderConfig(moved.state)).ok).toBe(true);
        expect(toSeedfinderConfig(moved.state).filters?.[0].routes?.[0].visit).toEqual(["bat", "cane", { back_to: 0 }]);
    });

    it("drops the whole route when a stop doesn't exist there, the return with it", () => {
        const moved = switchShard(searchOf(route([QUEEN, CANE, BACK])), "caves");
        expect(moved.state.filters[0].routes).toEqual([]);
        expect(moved.dropped).toBe(1);
    });
});
