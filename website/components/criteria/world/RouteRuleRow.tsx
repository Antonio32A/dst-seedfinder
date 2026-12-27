"use client";

import { useRef } from "react";
import Select from "@/components/ui/Select";
import Toggle from "@/components/ui/Toggle";
import { setLabel } from "@/lib/catalog/prefab-sets";
import { MAX_ROUTE_STOPS } from "@/lib/config/seedfinder-config";
import { replaceByKey } from "@/lib/criteria/state-helpers";
import {
    canAddReturn,
    hasReturn,
    newRouteStop,
    returnTargets,
    type RouteRow,
    withoutStop,
    withReturn
} from "@/lib/criteria/world-rules";
import PrefabSetField from "./PrefabSetField";
import RuleFrame from "./RuleFrame";
import TileDistance from "./TileDistance";
import TravelOptions from "./TravelOptions";
import { useWorldKind } from "./WorldKind";

type Update = (patch: Partial<RouteRow>) => void;

function StopActions({ row, index, update, onRemove }: {
    row: RouteRow;
    index: number;
    update: Update;
    onRemove: () => void;
}) {
    const stop = row.stops[index];
    const move = (offset: number) => {
        const stops = [...row.stops];
        stops.splice(index + offset, 0, ...stops.splice(index, 1));
        update({ stops });
        const target = index + offset === 0 || index + offset === row.stops.length - 1 ? -offset : offset;
        setTimeout(() => document.getElementById(`${stop.key}-${target}`)?.focus());
    };
    return (
            <span className="route-stop__actions">
      <button id={`${stop.key}--1`} type="button" className="link-button" aria-label={`Move stop ${index + 1} earlier`}
              disabled={index === 0} onClick={() => move(-1)}>
        ↑
      </button>
      <button id={`${stop.key}-1`} type="button" className="link-button" aria-label={`Move stop ${index + 1} later`}
              disabled={index === row.stops.length - 1} onClick={() => move(1)}>
        ↓
      </button>
      <button
              type="button"
              className="link-button link-button--danger"
              aria-label={`Remove stop ${index + 1}`}
              disabled={withoutStop(row, stop.key).stops.length === 0}
              onClick={onRemove}
      >
        ×
      </button>
    </span>
    );
}

function ReturnStop({ row, index, update }: { row: RouteRow; index: number; update: Update }) {
    const { shard, build } = useWorldKind();
    const stop = row.stops[index];
    const allowed = returnTargets(row, index);
    const targets = row.stops.filter((other) => allowed.includes(other) || other.key === stop.backTo);
    return (
            <span className="route-stop__return">
                <Select label={`Stop ${index + 1}: return to`}
                        options={targets.map((target) => ({
                            id: target.key,
                            label: `stop ${row.stops.indexOf(target) + 1}: ${setLabel(target.prefabs, shard, build)}`
                        }))}
                        value={stop.backTo ?? ""}
                        onChange={(backTo) => update({ stops: replaceByKey(row.stops, { ...stop, backTo }) })}/>
            </span>
    );
}

function Stops({ row, update }: { row: RouteRow; update: Update }) {
    const addStop = useRef<HTMLButtonElement>(null);
    const removeStop = (key: string) => {
        update(withoutStop(row, key));
        setTimeout(() => addStop.current?.focus());
    };
    return (
            <fieldset className="seg route-stops">
                <legend className="field-label">
                    Stops ({row.stops.length}/{MAX_ROUTE_STOPS})
                </legend>
                <ol>
                    {row.stops.map((stop, index) => (
                            <li key={stop.key} className="route-stop">
                                {stop.backTo === undefined
                                    ? <PrefabSetField label={`Stop ${index + 1}`} ids={stop.prefabs}
                                                      onChange={(prefabs) => update({
                                                          stops: replaceByKey(row.stops, {
                                                              ...stop,
                                                              prefabs
                                                          })
                                                      })}
                                                      autoOpen/>
                                    : <ReturnStop row={row} index={index} update={update}/>}
                                <StopActions row={row} index={index} update={update}
                                             onRemove={() => removeStop(stop.key)}/>
                            </li>
                    ))}
                </ol>
                <div className="route-stops__add">
                    <button ref={addStop} type="button" className="link-button"
                            disabled={row.stops.length >= MAX_ROUTE_STOPS}
                            onClick={() => update({ stops: [...row.stops, newRouteStop()] })}>
                        Add stop
                    </button>
                    <button type="button" className="link-button" disabled={!canAddReturn(row)}
                            onClick={() => update(withReturn(row))}>
                        Add a return to an earlier stop
                    </button>
                </div>
                <p className="hint">The same thing in two stops means two different ones of it.</p>
            </fieldset>
    );
}

interface RouteRuleRowProps {
    row: RouteRow;
    index: number;
    onChange: (row: RouteRow) => void;
    onRemove: () => void;
}

export default function RouteRuleRow({ row, index, onChange, onRemove }: RouteRuleRowProps) {
    const update: Update = (patch) => onChange({ ...row, ...patch });
    const ordered = row.order === "fixed";

    return (
            <RuleFrame title={`Route ${index + 1}`} onRemove={onRemove}>
                <PrefabSetField label="Start at" ids={row.from} onChange={(from) => update({ from })}/>
                <Stops row={row} update={update}/>
                <div className="rule__scope chips">
                    <Toggle checked={row.roundTrip} onChange={(roundTrip) => update({ roundTrip })}>
                        return to the start
                    </Toggle>
                    <Toggle checked={ordered} disabled={ordered && hasReturn(row)}
                            title={hasReturn(row) ? "A route that returns to an earlier stop is visited in this order." : undefined}
                            onChange={(fixed) => update({ order: fixed ? "fixed" : "any" })}>
                        visit the stops in this order
                    </Toggle>
                </div>
                {!row.roundTrip &&
                        <PrefabSetField label="End at (optional)" ids={row.to} onChange={(to) => update({ to })}/>}
                <div className="rule__controls">
                    <span className="field-label">Whole route at most</span>
                    <TileDistance label="Route length" units={row.max} onChange={(max) => update({ max })}/>
                </div>
                {!ordered &&
                        <p className="hint">The stops can be visited in whichever order is shortest.</p>}
                <TravelOptions travel={row} onChange={(travel) => update(travel)}/>
            </RuleFrame>
    );
}
