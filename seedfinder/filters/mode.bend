import Base

# The search mode (`world find --mode`): `lossless` finds every match, `fast` drops a seed at the first attempt whose room
# positions rule every filter out (search/screen.bend), so it misses the matches of a later attempt. Unset searches like
# lossless and doesn't report the seed counts.
type Mode is Data:
  Unset{}
  Lossless{}
  Fast{}

def named(+text: String) -> Maybe<&2, Mode>:
  Bool.pick(Maybe<&2, Mode>, String.eq(text, "lossless"), Some{Lossless{}}, Bool.pick(Maybe<&2, Mode>, String.eq(text, "fast"), Some{Fast{}}, None{}))
