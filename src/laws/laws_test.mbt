// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "font law invariants" {
  assert_true(@laws.bidi_is_rtl(1))
  assert_false(@laws.bidi_is_rtl(2))
  assert_eq(@laws.coverage_mid(2, 10), 6)
  assert_eq(@laws.align_offset(100, 40, 0), 0)
  assert_eq(@laws.align_offset(100, 40, 1), 30)
  assert_eq(@laws.align_offset(100, 40, 2), 60)
  assert_eq(@laws.sfnt_pad4(0), 0)
  assert_eq(@laws.sfnt_pad4(1), 3)
  assert_eq(@laws.sfnt_pad4(2), 2)
  assert_eq(@laws.sfnt_pad4(3), 1)
  assert_eq(@laws.clamp_coverage(-5), 0)
  assert_eq(@laws.clamp_coverage(300), 255)
  assert_eq(@laws.loca_span(10, 42), 32)
  assert_eq(@laws.composite_step(4), 3)
  assert_true(@laws.bidi_flip_parity(1))
  assert_eq(@laws.f2dot14_clamp(20000), 16384)
  assert_true(@laws.glyph_in_bounds(0, 10))
  assert_false(@laws.glyph_in_bounds(10, 10))
  assert_eq(@laws.msdf_median3(20, 200, 100), 100)
  assert_eq(@laws.advance_step(500, 25), 525)
}
