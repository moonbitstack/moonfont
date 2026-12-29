// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `GDEF` glyph definition table parser: glyph classification
// (Base/Ligature/Mark/Component), mark attachment class, and mark glyph sets.

///|
/// Glyph classification stored in `GDEF.glyphClassDef`.
#derive(Eq, Debug)
pub(all) enum GlyphClass {
  Unclassified
  Base
  Ligature
  Mark
  Component
}

///|
/// Parsed OpenType `GDEF` table.
pub struct Gdef {
  classes : Map[Int32, Int32]
  mark_attach_classes : Map[Int32, Int32]
}

///|
pub fn Gdef::empty() -> Gdef {
  { classes: Map([]), mark_attach_classes: Map([]), }
}

///|
fn parse_class_table(
  cursor : @wire.Cursor,
  offset : Int32,
) -> Map[Int32, Int32] raise @model.Refused {
  let out : Map[Int32, Int32] = Map([])
  if offset == 0 {
    return out
  }
  cursor.seek(offset)
  let format = cursor.u16()
  if format == 1 {
    let start_gid = cursor.u16()
    let count = cursor.u16()
    for i = 0; i < count; i = i + 1 {
      let cls = cursor.u16()
      if cls != 0 {
        out[start_gid + i] = cls
      }
    }
  } else if format == 2 {
    let count = cursor.u16()
    for _ in 0..<count {
      let start_gid = cursor.u16()
      let end_gid = cursor.u16()
      let cls = cursor.u16()
      if cls != 0 {
        let mut gid = start_gid
        while gid <= end_gid {
          out[gid] = cls
          gid = gid + 1
        }
      }
    }
  }
  out
}

///|
/// Parse an OpenType `GDEF` table from `cursor`.
pub fn Gdef::parse(cursor : @wire.Cursor) -> Gdef raise @model.Refused {
  cursor.seek(0)
  let major = cursor.u16()
  let _minor = cursor.u16()
  if major != 1 {
    raise @model.Unsupported(at=0, got="GDEF version \{major}")
  }
  let glyph_class_off = cursor.u16()
  let _attach_list_off = cursor.u16()
  let _lig_caret_off = cursor.u16()
  let mark_attach_off = cursor.u16()
  let classes = parse_class_table(cursor, glyph_class_off)
  let mark_attach_classes = parse_class_table(cursor, mark_attach_off)
  { classes, mark_attach_classes, }
}

///|
/// Return the glyph class of `gid`.
pub fn Gdef::glyph_class(self : Gdef, gid : Int32) -> GlyphClass {
  match self.classes.get(gid) {
    Some(1) => Base
    Some(2) => Ligature
    Some(3) => Mark
    Some(4) => Component
    _ => Unclassified
  }
}

///|
/// Whether `gid` is classified as a combining mark glyph.
pub fn Gdef::is_mark(self : Gdef, gid : Int32) -> Bool {
  self.glyph_class(gid) == Mark
}

///|
/// Return the mark attachment class of `gid`, or `0` if unassigned.
pub fn Gdef::mark_attach_class(self : Gdef, gid : Int32) -> Int32 {
  self.mark_attach_classes.get(gid).unwrap_or(0)
}
