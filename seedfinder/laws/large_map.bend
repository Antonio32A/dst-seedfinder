import Base
import ../rng/pcg.bend as Pcg
import ../worldsim/grid.bend as Grid
import ../worldsim/points.bend as Points
import ../worldsim/tiles/sitetiles.bend as SiteTiles

# A failed attempt can lay out a map far wider than the usual 425 tiles: windows forest 440560 tries one of 1210.

law far_point_survives_shuffle:
  {Pair.fst(List<&2, U32>, Pcg.Rng, Points.listed(Points.shuffled(True{}, [SiteTiles.run_of(697, 1086, 1)], Pcg.at_counter(440560, 0)))) == [SiteTiles.pack(697, 1086)] : List<&2, U32>}

def far_point_survives_shuffle():
  {==}

# The blend array of a 1210 x 1210 map: three maps, four bit planes, the kernel and the tile table.
law large_blend_fits_a_flat_block:
  {Grid.depth(4640000) == 23n : Nat}

def large_blend_fits_a_flat_block():
  {==}

# The same for the windows forest of 2570352, which tries a map of 8440 x 8440.
law largest_blend_fits_a_flat_block:
  {Grid.depth(222700000) == 28n : Nat}

def largest_blend_fits_a_flat_block():
  {==}

def last_word(got: Array<U32> & U32) -> U32:
  (_, +v) = got
  v

def after_write(a: Array<U32>, +far: U32) -> U32:
  a[0] <- 1
  a[far] <- 2
  last_word(a[0])

law large_blocks_do_not_wrap:
  {after_write(Grid.alloc(23n, 0), 4194304) == 1 : U32}

def large_blocks_do_not_wrap():
  {==}
