// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Shared OpenType Layout parsing primitives: four-byte tags, Coverage,
// ClassDef, FeatureList, Anchor tables, and lookup sequence records.

///|
fn tag_to_string(tag : Int32) -> String {
  let b0 = ((tag >> 24) & 0xFF).unsafe_to_char()
  let b1 = ((tag >> 16) & 0xFF).unsafe_to_char()
  let b2 = ((tag >> 8) & 0xFF).unsafe_to_char()
  let b3 = (tag & 0xFF).unsafe_to_char()
  let sb = StringBuilder()
  sb.write_char(b0)
  sb.write_char(b1)
  sb.write_char(b2)
  sb.write_char(b3)
  sb.to_string()
}

///|
fn parse_coverage(
  cursor : @wire.Cursor,
  offset : Int32,
) -> Map[Int32, Int32] raise @model.Refused {
  let out : Map[Int32, Int32] = Map([])
  cursor.seek(offset)
  let format = cursor.u16()
  if format == 1 {
    let count = cursor.u16()
    for i = 0; i < count; i = i + 1 {
      out[cursor.u16()] = i
    }
  } else if format == 2 {
    let count = cursor.u16()
    for _i = 0; _i < count; _i = _i + 1 {
      let start_gid = cursor.u16()
      let end_gid = cursor.u16()
      let start_cov = cursor.u16()
      let mut gid = start_gid
      let mut cov = start_cov
      while gid <= end_gid {
        out[gid] = cov
        gid = gid + 1
        cov = cov + 1
      }
    }
  } else {
    raise @model.Unsupported(at=offset, got="Coverage format \{format}")
  }
  out
}

///|
fn parse_class_def(
  cursor : @wire.Cursor,
  offset : Int32,
) -> Map[Int32, Int32] raise @model.Refused {
  let out : Map[Int32, Int32] = Map([])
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
    for _i = 0; _i < count; _i = _i + 1 {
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
  } else {
    raise @model.Unsupported(at=offset, got="ClassDef format \{format}")
  }
  out
}

///|
fn parse_feature_list(
  cursor : @wire.Cursor,
  feature_list_offset : Int32,
) -> Map[String, Array[Int32]] raise @model.Refused {
  let out : Map[String, Array[Int32]] = Map([])
  if feature_list_offset == 0 {
    return out
  }
  cursor.seek(feature_list_offset)
  let count = cursor.u16()
  let records : Array[(String, Int32)] = []
  for _i = 0; _i < count; _i = _i + 1 {
    let tag = tag_to_string(cursor.tag())
    let off = cursor.u16()
    records.push((tag, feature_list_offset + off))
  }
  for rec in records {
    let (tag, off) = rec
    cursor.seek(off)
    let _feature_params = cursor.u16()
    let lookup_count = cursor.u16()
    let indices : Array[Int32] = match out.get(tag) {
      Some(existing) => existing
      None => []
    }
    for _j = 0; _j < lookup_count; _j = _j + 1 {
      indices.push(cursor.u16())
    }
    out[tag] = indices
  }
  out
}

///|
priv struct Anchor {
  x : Int32
  y : Int32
}

///|
fn parse_anchor(
  cursor : @wire.Cursor,
  offset : Int32,
) -> Anchor? raise @model.Refused {
  if offset == 0 {
    return None
  }
  cursor.seek(offset)
  let format = cursor.u16()
  if format < 1 || format > 3 {
    return None
  }
  let x = cursor.i16()
  let y = cursor.i16()
  Some({ x, y, })
}

///|
priv struct MarkRecord {
  mark_class : Int32
  anchor : Anchor
}

///|
fn parse_mark_array(
  cursor : @wire.Cursor,
  array_off : Int32,
) -> Array[MarkRecord] raise @model.Refused {
  cursor.seek(array_off)
  let count = cursor.u16()
  let raw : Array[(Int32, Int32)] = []
  for _ in 0..<count {
    let mark_class = cursor.u16()
    let anchor_off = cursor.u16()
    raw.push((mark_class, anchor_off))
  }
  let out : Array[MarkRecord] = []
  for entry in raw {
    let anchor = parse_anchor(cursor, array_off + entry.1).unwrap_or({
      x: 0,
      y: 0,
    })
    out.push({ mark_class: entry.0, anchor, })
  }
  out
}

///|
priv struct SeqLookupRecord {
  seq_index : Int32
  lookup_index : Int32
}

///|
fn read_seq_records(
  cursor : @wire.Cursor,
  count : Int32,
) -> Array[SeqLookupRecord] raise @model.Refused {
  let out : Array[SeqLookupRecord] = []
  for _ in 0..<count {
    let seq_index = cursor.u16()
    let lookup_index = cursor.u16()
    out.push({ seq_index, lookup_index, })
  }
  out
}

///|
priv struct ChainRule {
  backtrack : Array[Map[Int32, Int32]]
  input : Array[Map[Int32, Int32]]
  lookahead : Array[Map[Int32, Int32]]
  actions : Array[SeqLookupRecord]
}

///|
fn match_cov_seq(
  glyphs : Array[ShapedGlyph],
  start : Int32,
  covs : Array[Map[Int32, Int32]],
) -> Bool {
  if start < 0 || start + covs.length() > glyphs.length() {
    return false
  }
  for k = 0; k < covs.length(); k = k + 1 {
    if !covs[k].contains(glyphs[start + k].glyph_id.index) {
      return false
    }
  }
  true
}

///|
fn match_backtrack(
  glyphs : Array[ShapedGlyph],
  pos : Int32,
  covs : Array[Map[Int32, Int32]],
) -> Bool {
  if pos < covs.length() {
    return false
  }
  for k = 0; k < covs.length(); k = k + 1 {
    if !covs[k].contains(glyphs[pos - 1 - k].glyph_id.index) {
      return false
    }
  }
  true
}
