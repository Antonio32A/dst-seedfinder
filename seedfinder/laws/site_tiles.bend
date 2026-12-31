import Base
import ../worldsim/points.bend as Points
import ../worldsim/tiles/sitetiles.bend as SiteTiles

# Column x from row y on as SiteTiles.column scans it, with its float tests answered by `hits`: the checker does not
# compute F32.
def column_of(hits: List<&2, Bool>, +x: U32, +y: U32, got: U32 & List<&2, U32>) -> List<&2, U32>:
  match hits:
    case Nil{}:
      (+open, acc) = got
      SiteTiles.close_run(open, x, y, acc)
    case Con{+hit, rest}:
      (+open, acc) = got
      column_of(rest, x, (y + 1 : U32), SiteTiles.step_run(hit, open, x, y, acc))

# Two columns of a concave polygon: the first leaves the polygon and enters it again, the second ends inside it.
def notched() -> SiteTiles.Counted:
  +first = column_of([False{}, True{}, True{}, False{}, False{}, True{}, False{}], 4, 1, (0, Nil{}))
  SiteTiles.counted_reverse(column_of([True{}, True{}, True{}], 5, 2, (0, first)), Nil{}, 0)

law site_tiles_split_at_gaps:
  {notched() == SiteTiles.Counted{[SiteTiles.run_of(4, 2, 2), SiteTiles.run_of(4, 6, 1), SiteTiles.run_of(5, 2, 3)], 6} : SiteTiles.Counted}

def site_tiles_split_at_gaps():
  {==}

def notched_tiles() -> List<&2, U32>:
  [SiteTiles.pack(4, 2), SiteTiles.pack(4, 3), SiteTiles.pack(4, 6), SiteTiles.pack(5, 2), SiteTiles.pack(5, 3), SiteTiles.pack(5, 4)]

law site_tiles_in_scan_order:
  {SiteTiles.tiles_of(notched()) == notched_tiles() : List<&2, U32>}

def site_tiles_in_scan_order():
  {==}

law largest_run_keeps_its_fields:
  {(SiteTiles.run_x(SiteTiles.run_of(8191, 8191, 40)), SiteTiles.run_y(SiteTiles.run_of(8191, 8191, 40)), SiteTiles.run_count(SiteTiles.run_of(8191, 8191, 40)))
    == (8191, 8191, 40) : U32 & U32 & U32}

def largest_run_keeps_its_fields():
  {==}

law far_tile_keeps_its_fields:
  {(SiteTiles.run_x(SiteTiles.tile_run(8192, 5)), SiteTiles.run_y(SiteTiles.tile_run(8192, 5)), SiteTiles.run_y(SiteTiles.tile_run(5, 20379)), SiteTiles.run_count(SiteTiles.tile_run(5, 20379)))
    == (8192, 5, 20379, 1) : U32 & U32 & U32 & U32}

def far_tile_keeps_its_fields():
  {==}

law far_runs_split_into_tiles:
  {SiteTiles.tiles_from(List.reverse(&2, U32, SiteTiles.close_run(3, 7, 8193, Nil{}))) == [SiteTiles.pack(7, 8190), SiteTiles.pack(7, 8191), SiteTiles.pack(7, 8192)] : List<&2, U32>}

def far_runs_split_into_tiles():
  {==}

def runs() -> List<&2, U32>:
  [SiteTiles.run_of(4, 2, 2), SiteTiles.run_of(4, 6, 1)]

law centre_inside_a_run:
  {(Points.centre_of(runs(), 4, 3), Points.centre_of(runs(), 4, 6)) == ([SiteTiles.run_of(4, 3, 1)], [SiteTiles.run_of(4, 6, 1)]) : List<&2, U32> & List<&2, U32>}

def centre_inside_a_run():
  {==}

law centre_outside_the_runs:
  {(Points.centre_of(runs(), 4, 1), Points.centre_of(runs(), 4, 4), Points.centre_of(runs(), 5, 3)) == (Nil{}, Nil{}, Nil{}) : List<&2, U32> & List<&2, U32> & List<&2, U32>}

def centre_outside_the_runs():
  {==}
