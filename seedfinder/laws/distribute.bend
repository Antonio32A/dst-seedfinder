import Base
import ../rng/pcg.bend as Pcg
import ../worldsim/points.bend as Points
import ../populate/voronoi.bend as PopulateVoronoi

# The points PopulateVoronoi's search stops at and the RNG at the end, against one math.random() per point.

type Hits is Data:
  Hits{pts: List<&2, Points.Pt>, rng: Pcg.Rng}

def with_hit(+hit: Bool, +pt: Points.Pt, hits: Hits) -> Hits:
  match hits:
    case Hits{+pts, +rng}:
      Hits{Bool.pick(List<&2, Points.Pt>, hit, pt <> pts, pts), rng}

def drawn(pts: List<&2, Points.Pt>, got: U32 & Pcg.Rng, +rng: Pcg.Rng, +threshold: U32) -> Hits:
  match pts:
    case Nil{}:
      Hits{Nil{}, rng}
    case Con{+pt, rest}:
      (+x, +next) = got
      with_hit((x < threshold : U32), pt, drawn(rest, Pcg.draw(next), next, threshold))

def sought(n: Nat, sk: PopulateVoronoi.Seek, +threshold: U32) -> Hits:
  match n sk:
    case 0n PopulateVoronoi.Seek{_, _, _, +rng}:
      Hits{Nil{}, rng}
    case 1n+_ PopulateVoronoi.Seek{+hit, +pt, Nil{}, +rng}:
      with_hit(hit, pt, Hits{Nil{}, rng})
    case 1n+p PopulateVoronoi.Seek{+hit, +pt, Con{+next, +rest}, +rng}:
      with_hit(hit, pt, sought(p, PopulateVoronoi.seek_from(next, rest, rng, threshold), threshold))

def points(+n: Nat) -> List<&2, Points.Pt>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      Points.Pt{U32.from_nat(p), 7, 9} <> points(p)

def rng() -> Pcg.Rng:
  Pcg.at_counter(1, 100)

def found(+threshold: U32) -> Hits:
  sought(13n, PopulateVoronoi.seek_from(Points.Pt{12, 7, 9}, points(12n), rng(), threshold), threshold)

def expected(+threshold: U32) -> Hits:
  drawn(Points.Pt{12, 7, 9} <> points(12n), Pcg.draw(rng()), rng(), threshold)

law seek_threshold_none:
  {found(0) == expected(0) : Hits}

def seek_threshold_none():
  {==}

law seek_threshold_half:
  {found(2147483648) == expected(2147483648) : Hits}

def seek_threshold_half():
  {==}

law seek_threshold_all:
  {found(4294967295) == expected(4294967295) : Hits}

def seek_threshold_all():
  {==}
