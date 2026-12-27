import Base
import ../lawkit/route_row.bend as RouteRow
import ../filters/rules.bend as Rules

# Stops that share a prefab take different instances of it (docs/config.md section 4 E), on the row of
# lawkit/route_row.bend. Golden values: brute force over every choice of instances.

# From prefab 0 (tile 13), two stops on prefab 1 take its instances on tiles 12 and 11, not the one on tile 12 twice
# (1 tile).
law route_stops_take_different_instances:
  {RouteRow.route([0], [Rules.Among{[1]}, Rules.Among{[1]}], None{}, True{}) == RouteRow.walked(2, [0, 100, 101]) : Maybe<&2, RouteRow.Found>}

def route_stops_take_different_instances():
  {==}
