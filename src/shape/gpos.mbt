// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `GPOS` glyph positioning table supporting Types 1–6 and 9:
// Single, Pair (Formats 1 & 2), Cursive Attachment, Mark-to-Base,
// Mark-to-Mark, and Extension Positioning.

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
priv enum GposSubtable {
  SinglePos(Map[Int32, ValueRecord])
  PairPosFormat1(Map[Int32, Map[Int32, (ValueRecord, ValueRecord)]])
  PairPosFormat2(
    Map[Int32, Int32],
    Map[Int32, Int32],
    Map[Int32, Int32],
    Array[Array[(ValueRecord, ValueRecord)]],
  )
  CursivePos(Map[Int32, (Anchor?, Anchor?)])
  MarkToBase(Map[Int32, MarkRecord], Map[Int32, Array[Anchor?]])
  MarkToMark(Map[Int32, MarkRecord], Map[Int32, Array[Anchor?]])
}

///|
priv struct GposLookup {
  subtables : Array[GposSubtable]
}

///|
/// Parsed OpenType `GPOS` glyph positioning table.
struct Gpos {
  features : Map[String, Array[Int32]]
  lookups : Array[GposLookup]
}

///|
pub fn Gpos::empty() -> Gpos {
  { features: Map([]), lookups: [], }
}

///|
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
fn parse_gpos_cursive(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GposSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let _format = cursor.u16()
  let cov_off = cursor.u16()
  let count = cursor.u16()
  let raw : Array[(Int32, Int32)] = []
  for _ in 0..<count {
    let entry_off = cursor.u16()
    let exit_off = cursor.u16()
    raw.push((entry_off, exit_off))
  }
  let cov = parse_coverage(cursor, sub_off + cov_off)
  let map : Map[Int32, (Anchor?, Anchor?)] = Map([])
  for gid, idx in cov {
    if idx >= 0 && idx < raw.length() {
      let entry = parse_anchor(
        cursor,
        if raw[idx].0 > 0 {
          sub_off + raw[idx].0
        } else {
          0
        },
      )
      let exit = parse_anchor(
        cursor,
        if raw[idx].1 > 0 {
          sub_off + raw[idx].1
        } else {
          0
        },
      )
      map[gid] = (entry, exit)
    }
  }
  CursivePos(map)
}

///|
fn parse_gpos_mark(
  cursor : @wire.Cursor,
  sub_off : Int32,
  is_mark_to_mark : Bool,
) -> GposSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let _format = cursor.u16()
  let mark_cov_off = cursor.u16()
  let base_cov_off = cursor.u16()
  let class_count = cursor.u16()
  let mark_array_off = cursor.u16()
  let base_array_off = cursor.u16()
  let mark_cov = parse_coverage(cursor, sub_off + mark_cov_off)
  let base_cov = parse_coverage(cursor, sub_off + base_cov_off)
  let mark_recs = parse_mark_array(cursor, sub_off + mark_array_off)
  let marks : Map[Int32, MarkRecord] = Map([])
  for gid, idx in mark_cov {
    if idx >= 0 && idx < mark_recs.length() {
      marks[gid] = mark_recs[idx]
    }
  }
  let base_base = sub_off + base_array_off
  cursor.seek(base_base)
  let base_count = cursor.u16()
  let raw_offs : Array[Array[Int32]] = []
  for _b in 0..<base_count {
    let row : Array[Int32] = []
    for _c in 0..<class_count {
      row.push(cursor.u16())
    }
    raw_offs.push(row)
  }
  let bases : Map[Int32, Array[Anchor?]] = Map([])
  for gid, idx in base_cov {
    if idx >= 0 && idx < raw_offs.length() {
      let anchors : Array[Anchor?] = []
      for o in raw_offs[idx] {
        anchors.push(
          parse_anchor(cursor, if o > 0 { base_base + o } else { 0 }),
        )
      }
      bases[gid] = anchors
    }
  }
  if is_mark_to_mark {
    MarkToMark(marks, bases)
  } else {
    MarkToBase(marks, bases)
  }
}

///|
fn parse_gpos_subtable(
  cursor : @wire.Cursor,
  ltype : Int32,
  abs_sub : Int32,
) -> GposSubtable? raise @model.Refused {
  if ltype == 1 {
    Some(parse_gpos_single(cursor, abs_sub))
  } else if ltype == 2 {
    Some(parse_gpos_pair(cursor, abs_sub))
  } else if ltype == 3 {
    Some(parse_gpos_cursive(cursor, abs_sub))
  } else if ltype == 4 {
    Some(parse_gpos_mark(cursor, abs_sub, false))
  } else if ltype == 6 {
    Some(parse_gpos_mark(cursor, abs_sub, true))
  } else if ltype == 9 {
    cursor.seek(abs_sub)
    let fmt = cursor.u16()
    if fmt == 1 {
      let ext_type = cursor.u16()
      let ext_off = cursor.u32()
      if ext_type != 9 {
        parse_gpos_subtable(cursor, ext_type, abs_sub + ext_off)
      } else {
        None
      }
    } else {
      None
    }
  } else {
    None
  }
}

///|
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
        match parse_gpos_subtable(cursor, ltype, lbase + soff) {
          Some(st) => subtables.push(st)
          None => ()
        }
      }
      lookups.push({ subtables, })
    }
  }
  { features, lookups, }
}

///|
pub fn Gpos::feature_tags(self : Gpos) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.features {
    out.push(tag)
  }
  out.sort()
  out
}

///|
pub fn Gpos::has_feature(self : Gpos, tag : String) -> Bool {
  self.features.contains(tag)
}
