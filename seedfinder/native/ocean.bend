import Base

# The ocean conversion's fast paths (ocean.c: the C the blend's and the noise's spins try first on the native and
# WebAssembly targets).

# Runs an ocean run for up to one in eight of n operand sets through the fast paths and their Bend bodies: how many end
# differently (0 on the JS target, which has no fast paths).
def native_ocean_check(n: U32) -> IO(U32):
  import "./ocean.c"
  import "./ocean.js"
