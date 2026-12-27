import Base
import ../lawkit/route_row.bend as RouteRow
import ../filters/rules.bend as Rules

# A back_to stop takes the instance of an earlier stop again (docs/config.md section 4 E), on the row of
# lawkit/route_row.bend. Golden values: brute force over every choice of instances.

# From prefab 0 (tile 13) to prefab 3, prefab 4 (tile 5), and back: tiles 13 -> 10 -> 5 -> 10. The other instance of
# prefab 3, on tile 3, is nearer prefab 4: ending on it would take 10 tiles, and going through it 14.
law route_returns_to_its_stop:
  {RouteRow.route([0], [Rules.Among{[3]}, Rules.Among{[4]}, Rules.Back{0}], None{}, True{}) == RouteRow.walked(13, [0, 300, 400, 300]) : Maybe<&2, RouteRow.Found>}

def route_returns_to_its_stop():
  {==}
