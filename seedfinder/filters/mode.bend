import Base

# The search mode (`world find --mode`): `lossless` finds every match, `fast` drops a seed at the first attempt whose room
# positions rule every filter out (search/screen.bend), so it misses the matches of a later attempt. `fastest` also drops one
# whose story, or whose layout after the first runs of KK pass 1, makes every filter unlikely (data/draft_limits.bend), so
# it misses a few matches more. Unset searches like lossless and doesn't report the seed counts.
type Mode is Data:
  Unset{}
  Lossless{}
  Fast{}
  Fastest{}

def named(+text: String) -> Maybe<&2, Mode>:
  Bool.pick(Maybe<&2, Mode>, String.eq(text, "lossless"), Some{Lossless{}}, Bool.pick(Maybe<&2, Mode>, String.eq(text, "fast"), Some{Fast{}},
    Bool.pick(Maybe<&2, Mode>, String.eq(text, "fastest"), Some{Fastest{}}, None{})))
