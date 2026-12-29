// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "cpal parses palette colors in bgra order" {
  let w = @wire.Writer::new()
  w.u16(0)
  w.u16(2)
  w.u16(1)
  w.u16(2)
  w.u32(14)
  w.u16(0)
  w.byte(0)
  w.byte(128)
  w.byte(255)
  w.byte(255)
  w.byte(200)
  w.byte(100)
  w.byte(50)
  w.byte(180)
  let cpal = @color.Cpal::parse(
    @wire.Cursor::new(w.to_bytes()[:]),
    @model.limits,
  )
  assert_eq(cpal.palette_count(), 1)
  assert_eq(cpal.color(0, 0), Some(@color.Rgba::of(255, 128, 0, 255)))
  assert_eq(cpal.color(0, 1), Some(@color.Rgba::of(50, 100, 200, 180)))
  assert_eq(cpal.color(0, 2), None)
}

///|
test "colr v0 parses base records and layers" {
  let w = @wire.Writer::new()
  w.u16(0)
  w.u16(1)
  w.u32(14)
  w.u32(20)
  w.u16(2)
  w.u16(5)
  w.u16(0)
  w.u16(2)
  w.u16(6)
  w.u16(0)
  w.u16(7)
  w.u16(1)
  let colr = @color.Colr::parse(
    @wire.Cursor::new(w.to_bytes()[:]),
    @model.limits,
  )
  let layers = colr.layers_v0(5)
  assert_eq(layers.length(), 2)
  assert_eq(layers[0], { glyph_id: 6, palette_index: 0, })
  assert_eq(layers[1], { glyph_id: 7, palette_index: 1, })
}

///|
test "colr v1 decodes solid paint and rejects self-referencing cycles" {
  let w = @wire.Writer::new()
  w.u16(1)
  w.u16(0)
  w.u32(0)
  w.u32(0)
  w.u16(0)
  w.u32(34)
  w.u32(0)
  w.u32(0)
  w.u32(0)
  w.u32(0)
  w.u32(1)
  w.u16(3)
  w.u32(10)
  w.byte(14)
  w.byte(0)
  w.byte(0)
  w.byte(8)
  w.i16(10)
  w.i16(-5)
  w.byte(2)
  w.u16(2)
  w.i16(16384)
  let colr = @color.Colr::parse(
    @wire.Cursor::new(w.to_bytes()[:]),
    @model.limits,
  )
  let paint = colr.paint_v1(3)
  assert_eq(
    paint,
    Some(
      @color.Translate(
        dx=10,
        dy=-5,
        paint=@color.Solid(palette_index=2, alpha=16384),
      ),
    ),
  )

  let bad = @wire.Writer::new()
  bad.u16(1)
  bad.u16(0)
  bad.u32(0)
  bad.u32(0)
  bad.u16(0)
  bad.u32(34)
  bad.u32(0)
  bad.u32(0)
  bad.u32(0)
  bad.u32(0)
  bad.u32(1)
  bad.u16(1)
  bad.u32(10)
  bad.byte(10)
  bad.byte(0)
  bad.byte(0)
  bad.byte(0)
  bad.u16(1)
  let bad_colr = @color.Colr::parse(
    @wire.Cursor::new(bad.to_bytes()[:]),
    @model.limits,
  )
  let mut caught = false
  let _ = bad_colr.paint_v1(1) catch {
    @model.Recursion(..) => {
      caught = true
      None
    }
    _ => None
  }
  assert_true(caught)
}
