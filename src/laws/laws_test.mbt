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
}
