// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `post` table parser for italic angle, underline metrics, fixed-pitch
// flag, and optional version 2.0 glyph names.

///|
/// Parsed OpenType `post` table header and optional glyph names.
pub struct Post {
  version : Int32
  italic_angle : Int32
  underline_position : Int32
  underline_thickness : Int32
  is_fixed_pitch : Bool
  glyph_names : Array[String]
}

///|
pub fn Post::empty() -> Post {
  {
    version: 0x00030000,
    italic_angle: 0,
    underline_position: 0,
    underline_thickness: 0,
    is_fixed_pitch: false,
    glyph_names: [],
  }
}

///|
/// Parse an OpenType `post` table from `cursor`.
pub fn Post::parse(cursor : @wire.Cursor) -> Post raise @model.Refused {
  let data = cursor.all()
  cursor.seek(0)
  let version = cursor.u32()
  let italic_angle = cursor.u32()
  let underline_position = cursor.i16()
  let underline_thickness = cursor.i16()
  let is_fixed_pitch = cursor.u32() != 0
  cursor.skip(16)
  let glyph_names : Array[String] = []
  if version == 0x00020000 && cursor.position() + 2 <= data.length() {
    let num_glyphs = cursor.u16()
    let indices : Array[Int32] = []
    for _ in 0..<num_glyphs {
      if cursor.position() + 2 > data.length() {
        break
      }
      indices.push(cursor.u16())
    }
    let extra : Array[String] = []
    while cursor.position() < data.length() {
      let slen = cursor.u8()
      if cursor.position() + slen > data.length() {
        break
      }
      let sb = StringBuilder()
      for _ in 0..<slen {
        let b = cursor.u8()
        if b >= 0 && b < 128 {
          sb.write_char(b.unsafe_to_char())
        } else {
          sb.write_char('?')
        }
      }
      extra.push(sb.to_string())
    }
    for idx in indices {
      if idx >= 258 && idx - 258 < extra.length() {
        glyph_names.push(extra[idx - 258])
      } else {
        glyph_names.push("")
      }
    }
  }
  {
    version,
    italic_angle,
    underline_position,
    underline_thickness,
    is_fixed_pitch,
    glyph_names,
  }
}

///|
/// Return the stored PostScript name for `glyph`, if present (version 2.0).
pub fn Post::glyph_name(self : Post, glyph : Int32) -> String? {
  if glyph < 0 || glyph >= self.glyph_names.length() {
    return None
  }
  let name = self.glyph_names[glyph]
  if name.length() == 0 {
    None
  } else {
    Some(name)
  }
}
