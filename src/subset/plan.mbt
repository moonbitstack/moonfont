// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Compact TrueType/SFNT binary subsetter (`subset_font`) producing a valid
// standalone SFNT byte stream with `head`, `hhea`, `maxp`, `hmtx`, `cmap`
// (Format 4 BMP + Format 12 fallback), `loca`, and `glyf` tables.

///|
fn sfnt_checksum(data : BytesView) -> Int32 {
  let mut sum : UInt32 = 0
  let len = data.length()
  let mut i = 0
  while i + 3 < len {
    let word = (data[i].to_uint() << 24) |
      (data[i + 1].to_uint() << 16) |
      (data[i + 2].to_uint() << 8) |
      data[i + 3].to_uint()
    sum = sum + word
    i = i + 4
  }
  if i < len {
    let mut rem : UInt32 = 0
    if i < len {
      rem = rem | (data[i].to_uint() << 24)
    }
    if i + 1 < len {
      rem = rem | (data[i + 1].to_uint() << 16)
    }
    if i + 2 < len {
      rem = rem | (data[i + 2].to_uint() << 8)
    }
    sum = sum + rem
  }
  sum.reinterpret_as_int()
}

///|
fn write_sfnt_file(tables : Array[(Int32, Bytes)]) -> Bytes {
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
  // TrueType sfnt version 1.0
  writer.u32(0x00010000)
  writer.u16(n)
  writer.u16(search_range)
  writer.u16(entry_selector)
  writer.u16(range_shift)
  let mut offset = header_size
  for entry in sorted {
    let (tag, body) = entry
    let sum = sfnt_checksum(body[:])
    writer.u32(tag)
    writer.u32(sum)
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
/// Build a minimal Format 12 `cmap` subtable mapping sorted `(codepoint, new_gid)`.
fn build_cmap_fmt12(mappings : Array[(Int32, Int32)]) -> Bytes {
  let sub = @wire.Writer::new()
  // Group contiguous (codepoint, gid) runs.
  let groups : Array[(Int32, Int32, Int32)] = []
  for m in mappings {
    let (cp, gid) = m
    let n = groups.length()
    if n > 0 {
      let (s, e, start_gid) = groups[n - 1]
      if cp == e + 1 && gid == start_gid + (e - s) + 1 {
        groups[n - 1] = (s, cp, start_gid)
        continue
      }
    }
    groups.push((cp, cp, gid))
  }
  let sub_len = 16 + groups.length() * 12
  sub.u16(12)
  sub.u16(0)
  sub.u32(sub_len)
  sub.u32(0)
  sub.u32(groups.length())
  for g in groups {
    sub.u32(g.0)
    sub.u32(g.1)
    sub.u32(g.2)
  }
  let out = @wire.Writer::new()
  out.u16(0)
  out.u16(1)
  // Platform 3 (Windows), Encoding 10 (Unicode full repertoire)
  out.u16(3)
  out.u16(10)
  out.u32(12)
  out.bytes(sub.to_bytes()[:])
  out.to_bytes()
}

///|
/// Subset a TrueType SFNT font to retain only `codepoints` (plus `.notdef` and
/// transitive composite glyph dependencies). Returns a self-contained SFNT `Bytes`.
pub fn subset_font(
  bytes : BytesView,
  codepoints : Array[Int32],
  limits~ : @model.Limits = @model.limits,
  retain_gids~ : Bool = false,
) -> Bytes raise @model.Refused {
  let container : &@sfnt.Container = @sfnt.Sfnt::new()
  let faces = container.open(bytes, limits)
  let src = faces[0]
  let head_raw = src.table_bytes(@sfnt.tag_head(), limits)
  let hhea_raw = src.table_bytes(@sfnt.tag_hhea(), limits)
  let maxp_raw = src.table_bytes(@sfnt.tag_maxp(), limits)
  let hmtx_raw = src.table_bytes(@sfnt.tag_hmtx(), limits)
  let glyf_raw = src.table_bytes(@sfnt.tag_glyf(), limits)
  let head = @table.Head::parse(@wire.Cursor::new(head_raw))
  let hhea = @table.Hhea::parse(@wire.Cursor::new(hhea_raw))
  let maxp = @table.Maxp::parse(@wire.Cursor::new(maxp_raw), limits)
  let hmtx = @table.Metrics::parse(
    @wire.Cursor::new(hmtx_raw),
    maxp.num_glyphs,
    hhea.number_of_h_metrics,
    limits,
  )
  let cmap = @table.Cmap::parse(
    @sfnt.table_cursor(src, @sfnt.tag_cmap(), limits),
    limits,
  )
  let loca = @table.Loca::parse(
    @sfnt.table_cursor(src, @sfnt.tag_loca(), limits),
    maxp.num_glyphs,
    head.index_to_loc_format,
    limits,
  )
  let (retained, remap) = glyph_closure(
    cmap,
    glyf_raw,
    loca,
    maxp.num_glyphs,
    codepoints,
    limits~,
    retain_gids~,
  )
  // Build new glyf and long loca tables.
  let new_glyf = @wire.Writer::new()
  let offsets : Array[Int32] = []
  let new_hmtx = @wire.Writer::new()
  for old_gid in retained {
    offsets.push(new_glyf.length())
    match loca.range(old_gid) {
      Some((begin, end)) if end > begin &&
        begin >= 0 &&
        end <= glyf_raw.length() => {
        new_glyf.bytes(glyf_raw.clamped_view(start=begin, end~))
        new_glyf.align(4)
      }
      _ => ()
    }
    let (adv, lsb) = hmtx.metrics(old_gid)
    new_hmtx.u16(adv)
    new_hmtx.i16(lsb)
  }
  offsets.push(new_glyf.length())
  let new_loca = @wire.Writer::new()
  for off in offsets {
    new_loca.u32(off)
  }
  // Build patched head (indexToLocFormat = 1 for long loca).
  let head_out = @wire.Writer::new()
  head_out.bytes(head_raw.clamped_view(start=0, end=50))
  head_out.i16(1)
  if head_raw.length() > 52 {
    head_out.bytes(head_raw.clamped_view(start=52, end=head_raw.length()))
  }
  // Build patched hhea (numberOfHMetrics = retained.length()).
  let hhea_out = @wire.Writer::new()
  hhea_out.bytes(hhea_raw.clamped_view(start=0, end=34))
  hhea_out.u16(retained.length())
  // Build patched maxp (numGlyphs = retained.length()).
  let maxp_out = @wire.Writer::new()
  maxp_out.bytes(maxp_raw.clamped_view(start=0, end=4))
  maxp_out.u16(retained.length())
  if maxp_raw.length() > 6 {
    maxp_out.bytes(maxp_raw.clamped_view(start=6, end=maxp_raw.length()))
  }
  // Build new cmap mapping requested codepoints to remapped gids.
  let mappings : Array[(Int32, Int32)] = []
  let seen_cp : Map[Int32, Bool] = Map([])
  for cp in codepoints {
    if seen_cp.contains(cp) {
      continue
    }
    seen_cp[cp] = true
    match cmap.glyph_index(cp) {
      Some(old_g) =>
        match remap.get(old_g.to_int()) {
          Some(new_g) => mappings.push((cp, new_g))
          None => ()
        }
      None => ()
    }
  }
  mappings.sort_by(fn(a, b) { a.0.compare(b.0) })
  let new_cmap = build_cmap_fmt12(mappings)
  write_sfnt_file([
    (@sfnt.tag_head(), head_out.to_bytes()),
    (@sfnt.tag_hhea(), hhea_out.to_bytes()),
    (@sfnt.tag_maxp(), maxp_out.to_bytes()),
    (@sfnt.tag_hmtx(), new_hmtx.to_bytes()),
    (@sfnt.tag_cmap(), new_cmap),
    (@sfnt.tag_loca(), new_loca.to_bytes()),
    (@sfnt.tag_glyf(), new_glyf.to_bytes()),
  ])
}
