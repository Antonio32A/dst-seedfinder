import Base
import ../lawkit/route_row.bend as RouteRow
import ../filters/rules.bend as Rules

# The start and end of a route may be one instance, and every stop takes an instance of its own (docs/config.md
# section 4 E), on the row of lawkit/route_row.bend. Golden values: brute force over every choice of instances.

# From prefab 3 through prefab 3 to prefab 3: the stop is the other instance, and the route ends where it started.
law route_ends_on_its_start:
  {RouteRow.route([3], [Rules.Among{[3]}], Some{[3]}, True{}) == RouteRow.walked(14, [301, 300, 301]) : Maybe<&2, RouteRow.Found>}

def route_ends_on_its_start():
  {==}

# Two stops on prefab 4, which has one instance.
law route_needs_an_instance_per_stop:
  {RouteRow.route([0], [Rules.Among{[4]}, Rules.Among{[4]}], None{}, True{}) == None{} : Maybe<&2, RouteRow.Found>}

def route_needs_an_instance_per_stop():
  {==}
