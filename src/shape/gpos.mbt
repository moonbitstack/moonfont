// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct ValueRecord {
  x_placement : Int32
  y_placement : Int32
  x_advance : Int32
  y_advance : Int32
}

///|
fn read_value_record(
  cursor : @wire.Cursor,
  format : Int32,
) -> ValueRecord raise @model.Refused {
  let x_placement = if (format & 0x0001) != 0 { cursor.i16() } else { 0 }
  let y_placement = if (format & 0x0002) != 0 { cursor.i16() } else { 0 }
  let x_advance = if (format & 0x0004) != 0 { cursor.i16() } else { 0 }
  let y_advance = if (format & 0x0008) != 0 { cursor.i16() } else { 0 }
  if (format & 0x0010) != 0 {
    ignore(cursor.u16())
  }
  if (format & 0x0020) != 0 {
    ignore(cursor.u16())
  }
  if (format & 0x0040) != 0 {
    ignore(cursor.u16())
  }
  if (format & 0x0080) != 0 {
    ignore(cursor.u16())
  }
  { x_placement, y_placement, x_advance, y_advance, }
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
priv enum GposSubtable {
  SinglePos(Map[Int32, ValueRecord])
  PairPosFormat1(Map[Int32, Map[Int32, (ValueRecord, ValueRecord)]])
  PairPosFormat2(
    Map[Int32, Int32],
    Map[Int32, Int32],
    Map[Int32, Int32],
    Array[Array[(ValueRecord, ValueRecord)]],
  )
}

///|
priv struct GposLookup {
  subtables : Array[GposSubtable]
}

///|
/// Parsed OpenType `GPOS` glyph positioning table supporting Single Adjustment
/// (Type 1) and Pair Adjustment / Kerning (Type 2 Formats 1 and 2).
pub struct Gpos {
  priv features : Map[String, Array[Int32]]
  priv lookups : Array[GposLookup]
}

///|
/// Create an empty `GPOS` table with no positioning adjustments.
pub fn Gpos::empty() -> Gpos {
  { features: Map([]), lookups: [], }
}

///|
/// Parse a `GPOS` table from raw bytes.
pub fn Gpos::parse_bytes(
  bytes : BytesView,
  limits~ : @model.Limits = @model.limits,
) -> Gpos raise @model.Refused {
  Gpos::parse(@wire.Cursor::new(bytes), limits)
}

///|
fn parse_gpos_single(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GposSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  let cov_off = cursor.u16()
  let value_format = cursor.u16()
  let map : Map[Int32, ValueRecord] = Map([])
  if format == 1 {
    let val = read_value_record(cursor, value_format)
    let cov = parse_coverage(cursor, sub_off + cov_off)
    for gid, _ in cov {
      map[gid] = val
    }
  } else if format == 2 {
    let count = cursor.u16()
    let vals : Array[ValueRecord] = []
    for _i = 0; _i < count; _i = _i + 1 {
      vals.push(read_value_record(cursor, value_format))
    }
    let cov = parse_coverage(cursor, sub_off + cov_off)
    for gid, idx in cov {
      if idx >= 0 && idx < vals.length() {
        map[gid] = vals[idx]
      }
    }
  } else {
    raise @model.Unsupported(at=sub_off, got="GPOS Single format \{format}")
  }
  SinglePos(map)
}

///|
fn parse_gpos_pair(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GposSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  let cov_off = cursor.u16()
  let vf1 = cursor.u16()
  let vf2 = cursor.u16()
  if format == 1 {
    let pair_set_count = cursor.u16()
    let pair_set_offs : Array[Int32] = []
    for _i = 0; _i < pair_set_count; _i = _i + 1 {
      pair_set_offs.push(cursor.u16())
    }
    let cov = parse_coverage(cursor, sub_off + cov_off)
    let map : Map[Int32, Map[Int32, (ValueRecord, ValueRecord)]] = Map([])
    for first_gid, idx in cov {
      if idx < 0 || idx >= pair_set_offs.length() {
        continue
      }
      cursor.seek(sub_off + pair_set_offs[idx])
      let pcount = cursor.u16()
      let inner : Map[Int32, (ValueRecord, ValueRecord)] = Map([])
      for _j = 0; _j < pcount; _j = _j + 1 {
        let second_gid = cursor.u16()
        let v1 = read_value_record(cursor, vf1)
        let v2 = read_value_record(cursor, vf2)
        inner[second_gid] = (v1, v2)
      }
      map[first_gid] = inner
    }
    PairPosFormat1(map)
  } else if format == 2 {
    let class1_off = cursor.u16()
    let class2_off = cursor.u16()
    let class1_count = cursor.u16()
    let class2_count = cursor.u16()
    let matrix : Array[Array[(ValueRecord, ValueRecord)]] = []
    for _c1 = 0; _c1 < class1_count; _c1 = _c1 + 1 {
      let row : Array[(ValueRecord, ValueRecord)] = []
      for _c2 = 0; _c2 < class2_count; _c2 = _c2 + 1 {
        let v1 = read_value_record(cursor, vf1)
        let v2 = read_value_record(cursor, vf2)
        row.push((v1, v2))
      }
      matrix.push(row)
    }
    let cov = parse_coverage(cursor, sub_off + cov_off)
    let class1 = parse_class_def(cursor, sub_off + class1_off)
    let class2 = parse_class_def(cursor, sub_off + class2_off)
    PairPosFormat2(cov, class1, class2, matrix)
  } else {
    raise @model.Unsupported(at=sub_off, got="GPOS Pair format \{format}")
  }
}

///|
/// Parse an OpenType `GPOS` table from `cursor` within `limits`.
pub fn Gpos::parse(
  cursor : @wire.Cursor,
  limits : @model.Limits,
) -> Gpos raise @model.Refused {
  ignore(limits)
  cursor.seek(0)
  let major = cursor.u16()
  let minor = cursor.u16()
  if major != 1 || (minor != 0 && minor != 1) {
    raise @model.Unsupported(at=0, got="GPOS version \{major}.\{minor}")
  }
  let _script_list_off = cursor.u16()
  let feature_list_off = cursor.u16()
  let lookup_list_off = cursor.u16()
  let features = parse_feature_list(cursor, feature_list_off)
  let lookups : Array[GposLookup] = []
  if lookup_list_off > 0 {
    cursor.seek(lookup_list_off)
    let lookup_count = cursor.u16()
    let lookup_offs : Array[Int32] = []
    for _i = 0; _i < lookup_count; _i = _i + 1 {
      lookup_offs.push(cursor.u16())
    }
    for loff in lookup_offs {
      let lbase = lookup_list_off + loff
      cursor.seek(lbase)
      let ltype = cursor.u16()
      let _lflag = cursor.u16()
      let sub_count = cursor.u16()
      let sub_offs : Array[Int32] = []
      for _s = 0; _s < sub_count; _s = _s + 1 {
        sub_offs.push(cursor.u16())
      }
      let subtables : Array[GposSubtable] = []
      for soff in sub_offs {
        let abs_sub = lbase + soff
        if ltype == 1 {
          subtables.push(parse_gpos_single(cursor, abs_sub))
        } else if ltype == 2 {
          subtables.push(parse_gpos_pair(cursor, abs_sub))
        }
      }
      lookups.push({ subtables, })
    }
  }
  { features, lookups, }
}

///|
/// Return the four-character tags of all features defined in this `GPOS` table.
pub fn Gpos::feature_tags(self : Gpos) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.features {
    out.push(tag)
  }
  out.sort()
  out
}

///|
/// Whether `tag` is present in this `GPOS` table.
pub fn Gpos::has_feature(self : Gpos, tag : String) -> Bool {
  self.features.contains(tag)
}

///|
fn add_value(g : ShapedGlyph, v : ValueRecord) -> ShapedGlyph {
  {
    ..g,
    x_advance: g.x_advance + v.x_advance,
    y_advance: g.y_advance + v.y_advance,
    x_offset: g.x_offset + v.x_placement,
    y_offset: g.y_offset + v.y_placement,
  }
}

///|
/// Apply all enabled `GPOS` features in lookup order to `glyphs`.
pub fn Gpos::apply(
  self : Gpos,
  glyphs : Array[ShapedGlyph],
  features : Array[Feature],
) -> Array[ShapedGlyph] {
  if self.lookups.is_empty() {
    return glyphs
  }
  let active : Map[Int32, Bool] = Map([])
  for feat in features {
    if feat.enabled {
      match self.features.get(feat.tag) {
        Some(indices) =>
          for idx in indices {
            active[idx] = true
          }
        None => ()
      }
    }
  }
  let sorted_indices : Array[Int32] = []
  for idx, _ in active {
    sorted_indices.push(idx)
  }
  sorted_indices.sort()
  let out = glyphs.copy()
  for lookup_idx in sorted_indices {
    if lookup_idx < 0 || lookup_idx >= self.lookups.length() {
      continue
    }
    let lookup = self.lookups[lookup_idx]
    for sub in lookup.subtables {
      match sub {
        SinglePos(map) =>
          for i = 0; i < out.length(); i = i + 1 {
            match map.get(out[i].glyph_id.index) {
              Some(v) => out[i] = add_value(out[i], v)
              None => ()
            }
          }
        PairPosFormat1(map) =>
          for i = 0; i + 1 < out.length(); i = i + 1 {
            match map.get(out[i].glyph_id.index) {
              Some(inner) =>
                match inner.get(out[i + 1].glyph_id.index) {
                  Some((v1, v2)) => {
                    out[i] = add_value(out[i], v1)
                    out[i + 1] = add_value(out[i + 1], v2)
                  }
                  None => ()
                }
              None => ()
            }
          }
        PairPosFormat2(cov, class1, class2, matrix) =>
          for i = 0; i + 1 < out.length(); i = i + 1 {
            let g1 = out[i].glyph_id.index
            if !cov.contains(g1) {
              continue
            }
            let c1 = class1.get(g1).unwrap_or(0)
            let c2 = class2.get(out[i + 1].glyph_id.index).unwrap_or(0)
            if c1 >= 0 &&
              c1 < matrix.length() &&
              c2 >= 0 &&
              c2 < matrix[c1].length() {
              let (v1, v2) = matrix[c1][c2]
              out[i] = add_value(out[i], v1)
              out[i + 1] = add_value(out[i + 1], v2)
            }
          }
      }
    }
  }
  out
}
