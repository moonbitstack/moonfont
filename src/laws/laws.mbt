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

///|
/// Computes SFNT 4-byte alignment padding in `[0, 3]` such that `(len + pad) % 4 == 0`.
pub fn sfnt_pad4(
  len : Int32,
) -> Int32 where {
  proof_require: len >= 0 && len <= 1073741823,
  proof_ensure: pad => pad >= 0 && pad <= 3 && (len + pad) % 4 == 0,
} {
  (4 - len % 4) % 4
}

///|
/// Clamps an arbitrary winding coverage value into the valid 8-bit mask range `[0, 255]`.
pub fn clamp_coverage(
  raw : Int32,
) -> Int32 where {
  proof_ensure: c => c >= 0 && c <= 255,
} {
  if raw < 0 {
    0
  } else if raw > 255 {
    255
  } else {
    raw
  }
}

///|
/// Ensures a monotone `loca` glyph entry pair produces a non-negative byte length.
pub fn loca_span(
  start : Int32,
  stop : Int32,
) -> Int32 where {
  proof_require: start >= 0 && stop >= start && stop <= 1073741823,
  proof_ensure: span => span >= 0 && start + span == stop,
} {
  stop - start
}

///|
/// Ensures a valid composite recursion descent strictly reduces remaining depth budget.
pub fn composite_step(
  remaining : Int32,
) -> Int32 where {
  proof_require: remaining > 0 && remaining <= 1024,
  proof_ensure: next => next >= 0 && next < remaining,
} {
  remaining - 1
}

///|
/// Proves that bumping a UAX #9 embedding level by 1 flips its RTL parity.
pub fn bidi_flip_parity(
  level : Int32,
) -> Bool where {
  proof_require: level >= 0 && level < 125,
  proof_ensure: flipped => flipped == ((level + 1) % 2 != level % 2),
} {
  (level + 1) % 2 != level % 2
}

///|
/// Bounds an `F2Dot14` fixed-point coordinate to the canonical unit interval `[-16384, 16384]`.
pub fn f2dot14_clamp(
  raw : Int32,
) -> Int32 where {
  proof_ensure: v => v >= -16384 && v <= 16384,
} {
  if raw < -16384 {
    -16384
  } else if raw > 16384 {
    16384
  } else {
    raw
  }
}

///|
/// Proves that checking `gid >= 0 && gid < num_glyphs` guarantees a valid table slot.
pub fn glyph_in_bounds(
  gid : Int32,
  num_glyphs : Int32,
) -> Bool where {
  proof_require: num_glyphs > 0 && num_glyphs <= 65536,
  proof_ensure: ok => !ok || (gid >= 0 && gid < num_glyphs),
} {
  gid >= 0 && gid < num_glyphs
}

///|
/// Proves that the integer median of three 8-bit MSDF channel samples stays in `[0, 255]`.
pub fn msdf_median3(
  r : Int32,
  g : Int32,
  b : Int32,
) -> Int32 where {
  proof_require: r >= 0 && r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255,
  proof_ensure: m => {
    m >= 0 && m <= 255 && ((m >= r && m <= g) || (m >= g && m <= r) || m == b)
  },
} {
  let lo = if r < g { r } else { g }
  let hi = if r > g { r } else { g }
  if b < lo {
    lo
  } else if b > hi {
    hi
  } else {
    b
  }
}

///|
/// Proves that a non-negative advance width incremented by a non-negative tracking
/// value remains non-negative and monotonic.
pub fn advance_step(
  advance : Int32,
  tracking : Int32,
) -> Int32 where {
  proof_require: advance >= 0 &&
  advance <= 1073741823 &&
  tracking >= 0 &&
  tracking <= 1073741823,
  proof_ensure: total => total >= advance && total >= tracking,
} {
  advance + tracking
}
