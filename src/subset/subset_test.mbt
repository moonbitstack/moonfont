// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn test_sfnt_file(tables : Array[(Int32, Bytes)]) -> Bytes {
  let sorted = tables.copy()
  sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
  let n = sorted.length()
  let header_size = 12 + n * 16
  let mut entry_selector = 0
  let mut max_pow = 1
  while max_pow * 2 <= n {
    max_pow = max_pow * 2
    entry_selector = entry_selector + 1
  }
  let search_range = max_pow * 16
  let range_shift = n * 16 - search_range
  let writer = @wire.Writer::new()
  writer.u32(0x00010000)
  writer.u16(n)
  writer.u16(search_range)
  writer.u16(entry_selector)
  writer.u16(range_shift)
  let mut offset = header_size
  for entry in sorted {
    let (tag, body) = entry
    writer.u32(tag)
    writer.u32(0)
    writer.u32(offset)
    writer.u32(body.length())
    let pad = (4 - body.length() % 4) % 4
    offset = offset + body.length() + pad
  }
  for entry in sorted {
    let (_, body) = entry
    writer.bytes(body[:])
    writer.align(4)
  }
  writer.to_bytes()
}

///|
fn build_minimal_sfnt() -> Bytes {
  let head = @wire.Writer::new()
  head.u32(0x00010000)
  head.u32(0x00010000)
  head.u32(0)
  head.u32(0x5F0F3CF5)
  head.u16(0)
  head.u16(1000)
  head.u32(0)
  head.u32(0)
  head.u32(0)
  head.u32(0)
  head.i16(0)
  head.i16(0)
  head.i16(500)
  head.i16(700)
  head.u16(0)
  head.u16(8)
  head.i16(2)
  head.i16(1)
  head.i16(0)

  let hhea = @wire.Writer::new()
  hhea.u32(0x00010000)
  hhea.i16(800)
  hhea.i16(-200)
  hhea.i16(0)
  hhea.u16(600)
  for _ in 0..<11 {
    hhea.i16(0)
  }
  hhea.u16(3)

  let maxp = @wire.Writer::new()
  maxp.u32(0x00010000)
  maxp.u16(3)
  for _ in 0..<13 {
    maxp.u16(0)
  }

  let hmtx = @wire.Writer::new()
  hmtx.u16(500)
  hmtx.i16(0)
  hmtx.u16(600)
  hmtx.i16(10)
  hmtx.u16(550)
  hmtx.i16(20)

  let glyf = @wire.Writer::new()
  let off0 = 0
  let off1 = glyf.length()
  glyf.i16(1)
  glyf.i16(0)
  glyf.i16(0)
  glyf.i16(100)
  glyf.i16(100)
  glyf.u16(2)
  glyf.u16(0)
  glyf.byte(1)
  glyf.byte(1)
  glyf.byte(1)
  glyf.i16(0)
  glyf.i16(100)
  glyf.i16(-50)
  glyf.i16(0)
  glyf.i16(0)
  glyf.i16(100)
  glyf.align(4)
  let off2 = glyf.length()
  glyf.i16(1)
  glyf.i16(0)
  glyf.i16(0)
  glyf.i16(80)
  glyf.i16(80)
  glyf.u16(2)
  glyf.u16(0)
  glyf.byte(1)
  glyf.byte(1)
  glyf.byte(1)
  glyf.i16(0)
  glyf.i16(80)
  glyf.i16(-40)
  glyf.i16(0)
  glyf.i16(0)
  glyf.i16(80)
  glyf.align(4)
  let off3 = glyf.length()

  let loca = @wire.Writer::new()
  loca.u32(off0)
  loca.u32(off1)
  loca.u32(off2)
  loca.u32(off3)

  let sub = @wire.Writer::new()
  sub.u16(12)
  sub.u16(0)
  sub.u32(16 + 12)
  sub.u32(0)
  sub.u32(1)
  sub.u32(65)
  sub.u32(66)
  sub.u32(1)
  let cmap = @wire.Writer::new()
  cmap.u16(0)
  cmap.u16(1)
  cmap.u16(3)
  cmap.u16(10)
  cmap.u32(12)
  cmap.bytes(sub.to_bytes()[:])

  test_sfnt_file([
    (@sfnt.tag_head(), head.to_bytes()),
    (@sfnt.tag_hhea(), hhea.to_bytes()),
    (@sfnt.tag_maxp(), maxp.to_bytes()),
    (@sfnt.tag_hmtx(), hmtx.to_bytes()),
    (@sfnt.tag_cmap(), cmap.to_bytes()),
    (@sfnt.tag_loca(), loca.to_bytes()),
    (@sfnt.tag_glyf(), glyf.to_bytes()),
  ])
}

///|
test "subset_font shrinks glyph count and preserves requested codepoints" {
  let raw = build_minimal_sfnt()
  let sub = @subset.subset_font(raw[:], [66])
  let container : &@sfnt.Container = @sfnt.Sfnt::new()
  let faces = container.open(sub[:], @model.limits)
  let f = faces[0]
  let maxp = @table.Maxp::parse(
    @sfnt.table_cursor(f, @sfnt.tag_maxp(), @model.limits),
    @model.limits,
  )
  assert_eq(maxp.num_glyphs, 2)
  let cmap = @table.Cmap::parse(
    @sfnt.table_cursor(f, @sfnt.tag_cmap(), @model.limits),
    @model.limits,
  )
  assert_eq(cmap.glyph_index(65), None)
  assert_eq(cmap.glyph_index(66), Some(@model.GlyphId::of(1)))
}
