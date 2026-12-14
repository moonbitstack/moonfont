///|
/// Checks whether a UAX #9 embedding level represents a right-to-left run.
pub fn bidi_is_rtl(
  level : Int32,
) -> Bool where {
  proof_require: level >= 0 && level <= 125,
  proof_ensure: rtl => rtl == (level % 2 == 1),
} {
  level % 2 == 1
}

///|
/// Computes a safe binary-search midpoint within `[lo, hi)`.
pub fn coverage_mid(
  lo : Int32,
  hi : Int32,
) -> Int32 where {
  proof_require: lo >= 0 && lo < hi && hi <= 1073741823,
  proof_ensure: mid => mid >= lo && mid < hi,
} {
  lo + (hi - lo) / 2
}

///|
/// Computes horizontal alignment offset within `[0, max_w - line_w]` for
/// `mode` (`0` = start, `1` = center, `2` = end).
pub fn align_offset(
  max_w : Int32,
  line_w : Int32,
  mode : Int32,
) -> Int32 where {
  proof_require: max_w >= line_w && line_w >= 0 && max_w <= 1073741823,
  proof_ensure: r => r >= 0 && r <= max_w - line_w,
} {
  let extra = max_w - line_w
  if mode == 1 {
    extra / 2
  } else if mode == 2 {
    extra
  } else {
    0
  }
}
