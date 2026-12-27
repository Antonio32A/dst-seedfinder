import Base
import ../lawkit/route_row.bend as RouteRow
import ../filters/rules.bend as Rules

# Several stops on one prefab relax a row per instance, once for the route, instead of every class of paths
# (docs/config.md section 4 E), on the row of lawkit/route_row.bend. Golden values: brute force over every choice of
# instances.

# From prefab 0 (tile 13), three stops on prefab 1, then prefab 2: tiles 13 -> 15 -> 12 -> 11 -> 9. The cheapest way to
# two instances that ends on tile 11 comes from tile 12, which the third stop then needs: keeping only the cheapest way
# to each instance gives 10 tiles.
law route_rows_serve_every_repeat:
  {RouteRow.route([0], [Rules.Among{[1]}, Rules.Among{[1]}, Rules.Among{[1]}], Some{[2]}, True{}) == RouteRow.walked(8, [0, 102, 100, 101, 200]) : Maybe<&2, RouteRow.Found>}

def route_rows_serve_every_repeat():
  {==}
