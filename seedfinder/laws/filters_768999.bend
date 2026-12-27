import Base
import ../rng/pcg.bend as Pcg
import ../populate/counts.bend as PopulateCounts
import ../data/strings.bend as Strings
import ../data/builds.bend as Builds

# Build 768999's terrain.lua lets mushrooms grow on DIRT and MARSH, grass on the dirts and molehills on ROCKY. Goldens:
# entities of the real worlds in build/groundtruth/768999, whose saved offsets fix the draw that picked them. Under the
# older filters the same draw picks another prefab.
def picked(+build: Builds.Build, +variant: U32, +tile: U32, +seed: U32, +counter: U32) -> String:
  Strings.name(build, Pair.fst(U32, Pcg.Rng, PopulateCounts.pickspawnprefab(build, variant, tile, Pcg.at_counter(seed, counter))))

# Forest seed 1, node Befriend the pigs:1:Marsh: the pick on a MARSH tile at (-122.15, -93.77).
law forest_768999_marsh_grows_a_green_mushroom:
  {picked(Builds.Build{768999}, 424, 8, 1, 205152) == "green_mushroom" : String}

def forest_768999_marsh_grows_a_green_mushroom():
  {==}

law forest_762172_marsh_filters_the_mushroom:
  {picked(Builds.Build{762172}, 424, 8, 1, 205152) == "tentacle" : String}

def forest_762172_marsh_filters_the_mushroom():
  {==}

# Caves seed 2, node FungalNoiseForest:BG_47:FungusNoiseMeadow: the pick on a DIRT tile.
law cave_768999_dirt_grows_a_green_mushroom:
  {picked(Builds.Build{768999}, 594, 4, 2, 311064) == "green_mushroom" : String}

def cave_768999_dirt_grows_a_green_mushroom():
  {==}

law cave_762172_dirt_filters_the_mushroom:
  {picked(Builds.Build{762172}, 594, 4, 2, 311064) == "flower_cave_double" : String}

def cave_762172_dirt_filters_the_mushroom():
  {==}
