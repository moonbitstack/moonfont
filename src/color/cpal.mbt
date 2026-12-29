// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `CPAL` v0/v1 color palette table parser.

///|
/// An sRGBA color record stored in a `CPAL` palette (`r, g, b, a` in `0..255`).
#derive(Eq, Debug)
pub(all) struct Rgba {
  r : Int32
  g : Int32
  b : Int32
  a : Int32
}

///|
pub fn Rgba::of(r : Int32, g : Int32, b : Int32, a : Int32) -> Rgba {
  { r, g, b, a, }
}

///|
/// Parsed OpenType `CPAL` palette table.
pub struct Cpal {
  version : Int32
  num_palette_entries : Int32
  palettes : Array[Array[Rgba]]
}

///|
pub fn Cpal::empty() -> Cpal {
  { version: 0, num_palette_entries: 0, palettes: [], }
}

///|
/// Parse a `CPAL` table from `cursor`.
pub fn Cpal::parse(
  cursor : @wire.Cursor,
  limits : @model.Limits,
) -> Cpal raise @model.Refused {
  ignore(limits)
  cursor.seek(0)
  let version = cursor.u16()
  if version != 0 && version != 1 {
    raise @model.Unsupported(at=0, got="CPAL version \{version}")
  }
  let num_palette_entries = cursor.u16()
  let num_palettes = cursor.u16()
  let _num_color_records = cursor.u16()
  let color_records_offset = cursor.u32()
  let first_indices : Array[Int32] = []
  for _ in 0..<num_palettes {
    first_indices.push(cursor.u16())
  }
  let palettes : Array[Array[Rgba]] = []
  for p = 0; p < num_palettes; p = p + 1 {
    let start_idx = first_indices[p]
    let colors : Array[Rgba] = []
    for e = 0; e < num_palette_entries; e = e + 1 {
      let at = color_records_offset + (start_idx + e) * 4
      cursor.seek(at)
      let b = cursor.u8()
      let g = cursor.u8()
      let r = cursor.u8()
      let a = cursor.u8()
      colors.push({ r, g, b, a, })
    }
    palettes.push(colors)
  }
  { version, num_palette_entries, palettes, }
}

///|
/// Return the number of palettes declared in this `CPAL` table.
pub fn Cpal::palette_count(self : Cpal) -> Int32 {
  self.palettes.length()
}

///|
/// Lookup a color by `palette` and `entry` index.
pub fn Cpal::color(self : Cpal, palette : Int32, entry : Int32) -> Rgba? {
  if palette < 0 || palette >= self.palettes.length() {
    return None
  }
  let row = self.palettes[palette]
  if entry < 0 || entry >= row.length() {
    return None
  }
  Some(row[entry])
}
