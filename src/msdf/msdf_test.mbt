// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn make_square_outline() -> @model.Outline {
  let p0 = @model.Point::of(0, 0)
  let p1 = @model.Point::of(100, 0)
  let p2 = @model.Point::of(100, 100)
  let p3 = @model.Point::of(0, 100)
  let cmds : Array[@model.PathCommand] = [
    MoveTo(p0),
    LineTo(p1),
    LineTo(p2),
    LineTo(p3),
    Close,
  ]
  @model.Outline::of(cmds, { x_min: 0, y_min: 0, x_max: 100, y_max: 100, })
}

///|
test "msdf colors sharp corners with distinct channel masks" {
  let contours = @msdf.contours_of(make_square_outline())
  assert_eq(contours.length(), 1)
  assert_eq(contours[0].length(), 4)
  @msdf.color_edges(contours)
  let c = contours[0]
  for i = 0; i < 4; i = i + 1 {
    let cur = c[i].color
    let next = c[(i + 1) % 4].color
    assert_true(cur != next)
  }
}

///|
test "sdf, msdf, and mtsdf produce interior distance above 128" {
  let sq = make_square_outline()
  let sdf = @msdf.generate_sdf(sq, 16, 16, range=4.0)
  let msdf = @msdf.generate_msdf(sq, 16, 16, range=4.0)
  let mtsdf = @msdf.generate_mtsdf(sq, 16, 16, range=4.0)
  assert_true(sdf.at(8, 8) > 128)
  assert_true(msdf.median_at(8, 8) > 128)
  let (_, _, _, a) = mtsdf.rgba(8, 8)
  assert_true(a > 128)
  assert_eq(a, sdf.at(8, 8))
}

///|
test "median3 returns middle value across permutations" {
  assert_eq(@msdf.median3(1.0, 2.0, 3.0), 2.0)
  assert_eq(@msdf.median3(3.0, 1.0, 2.0), 2.0)
  assert_eq(@msdf.median3(2.0, 3.0, 1.0), 2.0)
  assert_eq(@msdf.median3(5.0, 5.0, 1.0), 5.0)
}
