// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `GSUB` glyph substitution table supporting Types 1–8:
// Single, Multiple, Alternate, Ligature, Contextual (Format 3),
// Chaining Contextual (Format 3), Extension (Type 7), and Reverse Chaining
// Contextual Single (Type 8).

///|
priv enum GsubSubtable {
  Single(Map[Int32, Int32])
  Multiple(Map[Int32, Array[Int32]])
  Alternate(Map[Int32, Array[Int32]])
  Ligature(Map[Int32, Array[(Array[Int32], Int32)]])
  ChainContext(ChainRule)
  ReverseChain(
    Map[Int32, Int32],
    Array[Map[Int32, Int32]],
    Array[Map[Int32, Int32]],
  )
}

///|
priv struct GsubLookup {
  subtables : Array[GsubSubtable]
}

///|
/// Parsed OpenType `GSUB` glyph substitution table.
struct Gsub {
  features : Map[String, Array[Int32]]
  lookups : Array[GsubLookup]
}

///|
pub fn Gsub::empty() -> Gsub {
  { features: Map([]), lookups: [], }
}

///|
pub fn Gsub::parse_bytes(
  bytes : BytesView,
  limits~ : @model.Limits = @model.limits,
) -> Gsub raise @model.Refused {
  Gsub::parse(@wire.Cursor::new(bytes), limits)
}

///|
fn parse_gsub_single(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GsubSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  let cov_off = cursor.u16()
  let map : Map[Int32, Int32] = Map([])
  if format == 1 {
    let delta = cursor.i16()
    let cov = parse_coverage(cursor, sub_off + cov_off)
    for gid, _ in cov {
      map[gid] = (gid + delta) & 0xFFFF
    }
  } else if format == 2 {
    let count = cursor.u16()
    let subs : Array[Int32] = []
    for _i = 0; _i < count; _i = _i + 1 {
      subs.push(cursor.u16())
    }
    let cov = parse_coverage(cursor, sub_off + cov_off)
    for gid, idx in cov {
      if idx >= 0 && idx < subs.length() {
        map[gid] = subs[idx]
      }
    }
  } else {
    raise @model.Unsupported(at=sub_off, got="GSUB Single format \{format}")
  }
  Single(map)
}

///|
fn parse_gsub_multi_alt(
  cursor : @wire.Cursor,
  sub_off : Int32,
  is_alt : Bool,
) -> GsubSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  if format != 1 {
    raise @model.Unsupported(at=sub_off, got="GSUB Seq/Alt format \{format}")
  }
  let cov_off = cursor.u16()
  let count = cursor.u16()
  let set_offs : Array[Int32] = []
  for _i = 0; _i < count; _i = _i + 1 {
    set_offs.push(cursor.u16())
  }
  let cov = parse_coverage(cursor, sub_off + cov_off)
  let map : Map[Int32, Array[Int32]] = Map([])
  for gid, idx in cov {
    if idx >= 0 && idx < set_offs.length() {
      cursor.seek(sub_off + set_offs[idx])
      let n = cursor.u16()
      let arr : Array[Int32] = []
      for _k = 0; _k < n; _k = _k + 1 {
        arr.push(cursor.u16())
      }
      map[gid] = arr
    }
  }
  if is_alt {
    Alternate(map)
  } else {
    Multiple(map)
  }
}

///|
fn parse_gsub_ligature(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GsubSubtable raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  if format != 1 {
    raise @model.Unsupported(at=sub_off, got="GSUB Ligature format \{format}")
  }
  let cov_off = cursor.u16()
  let set_count = cursor.u16()
  let set_offs : Array[Int32] = []
  for _i = 0; _i < set_count; _i = _i + 1 {
    set_offs.push(cursor.u16())
  }
  let cov = parse_coverage(cursor, sub_off + cov_off)
  let map : Map[Int32, Array[(Array[Int32], Int32)]] = Map([])
  for first_gid, idx in cov {
    if idx < 0 || idx >= set_offs.length() {
      continue
    }
    let set_base = sub_off + set_offs[idx]
    cursor.seek(set_base)
    let lig_count = cursor.u16()
    let lig_offs : Array[Int32] = []
    for _j = 0; _j < lig_count; _j = _j + 1 {
      lig_offs.push(cursor.u16())
    }
    let entries : Array[(Array[Int32], Int32)] = []
    for loff in lig_offs {
      cursor.seek(set_base + loff)
      let lig_glyph = cursor.u16()
      let comp_count = cursor.u16()
      let tail : Array[Int32] = []
      for _c = 1; _c < comp_count; _c = _c + 1 {
        tail.push(cursor.u16())
      }
      entries.push((tail, lig_glyph))
    }
    entries.sort_by(fn(a, b) { b.0.length().compare(a.0.length()) })
    map[first_gid] = entries
  }
  Ligature(map)
}

///|
fn parse_gsub_context_fmt3(
  cursor : @wire.Cursor,
  sub_off : Int32,
  chaining : Bool,
) -> GsubSubtable? raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  if format != 3 {
    return None
  }
  let bt_offs : Array[Int32] = []
  let in_offs : Array[Int32] = []
  let la_offs : Array[Int32] = []
  let seq_count : Int32 = if chaining {
    let bt_n = cursor.u16()
    for _ in 0..<bt_n {
      bt_offs.push(cursor.u16())
    }
    let in_n = cursor.u16()
    for _ in 0..<in_n {
      in_offs.push(cursor.u16())
    }
    let la_n = cursor.u16()
    for _ in 0..<la_n {
      la_offs.push(cursor.u16())
    }
    cursor.u16()
  } else {
    let in_n = cursor.u16()
    let sc = cursor.u16()
    for _ in 0..<in_n {
      in_offs.push(cursor.u16())
    }
    sc
  }
  let actions = read_seq_records(cursor, seq_count)
  let backtrack : Array[Map[Int32, Int32]] = []
  for o in bt_offs {
    backtrack.push(parse_coverage(cursor, sub_off + o))
  }
  let input : Array[Map[Int32, Int32]] = []
  for o in in_offs {
    input.push(parse_coverage(cursor, sub_off + o))
  }
  let lookahead : Array[Map[Int32, Int32]] = []
  for o in la_offs {
    lookahead.push(parse_coverage(cursor, sub_off + o))
  }
  Some(ChainContext({ backtrack, input, lookahead, actions, }))
}

///|
fn parse_gsub_reverse(
  cursor : @wire.Cursor,
  sub_off : Int32,
) -> GsubSubtable? raise @model.Refused {
  cursor.seek(sub_off)
  let format = cursor.u16()
  if format != 1 {
    return None
  }
  let cov_off = cursor.u16()
  let bt_n = cursor.u16()
  let bt_offs : Array[Int32] = []
  for _ in 0..<bt_n {
    bt_offs.push(cursor.u16())
  }
  let la_n = cursor.u16()
  let la_offs : Array[Int32] = []
  for _ in 0..<la_n {
    la_offs.push(cursor.u16())
  }
  let sub_n = cursor.u16()
  let subs : Array[Int32] = []
  for _ in 0..<sub_n {
    subs.push(cursor.u16())
  }
  let cov = parse_coverage(cursor, sub_off + cov_off)
  let map : Map[Int32, Int32] = Map([])
  for gid, idx in cov {
    if idx >= 0 && idx < subs.length() {
      map[gid] = subs[idx]
    }
  }
  let backtrack : Array[Map[Int32, Int32]] = []
  for o in bt_offs {
    backtrack.push(parse_coverage(cursor, sub_off + o))
  }
  let lookahead : Array[Map[Int32, Int32]] = []
  for o in la_offs {
    lookahead.push(parse_coverage(cursor, sub_off + o))
  }
  Some(ReverseChain(map, backtrack, lookahead))
}

///|
fn parse_gsub_subtable(
  cursor : @wire.Cursor,
  ltype : Int32,
  abs_sub : Int32,
) -> GsubSubtable? raise @model.Refused {
  if ltype == 1 {
    Some(parse_gsub_single(cursor, abs_sub))
  } else if ltype == 2 {
    Some(parse_gsub_multi_alt(cursor, abs_sub, false))
  } else if ltype == 3 {
    Some(parse_gsub_multi_alt(cursor, abs_sub, true))
  } else if ltype == 4 {
    Some(parse_gsub_ligature(cursor, abs_sub))
  } else if ltype == 5 {
    parse_gsub_context_fmt3(cursor, abs_sub, false)
  } else if ltype == 6 {
    parse_gsub_context_fmt3(cursor, abs_sub, true)
  } else if ltype == 7 {
    cursor.seek(abs_sub)
    let fmt = cursor.u16()
    if fmt == 1 {
      let ext_type = cursor.u16()
      let ext_off = cursor.u32()
      if ext_type != 7 {
        parse_gsub_subtable(cursor, ext_type, abs_sub + ext_off)
      } else {
        None
      }
    } else {
      None
    }
  } else if ltype == 8 {
    parse_gsub_reverse(cursor, abs_sub)
  } else {
    None
  }
}

///|
pub fn Gsub::parse(
  cursor : @wire.Cursor,
  limits : @model.Limits,
) -> Gsub raise @model.Refused {
  ignore(limits)
  cursor.seek(0)
  let major = cursor.u16()
  let minor = cursor.u16()
  if major != 1 || (minor != 0 && minor != 1) {
    raise @model.Unsupported(at=0, got="GSUB version \{major}.\{minor}")
  }
  let _script_list_off = cursor.u16()
  let feature_list_off = cursor.u16()
  let lookup_list_off = cursor.u16()
  let features = parse_feature_list(cursor, feature_list_off)
  let lookups : Array[GsubLookup] = []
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
      let subtables : Array[GsubSubtable] = []
      for soff in sub_offs {
        match parse_gsub_subtable(cursor, ltype, lbase + soff) {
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
pub fn Gsub::feature_tags(self : Gsub) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.features {
    out.push(tag)
  }
  out.sort()
  out
}
