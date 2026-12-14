// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
priv enum GsubSubtable {
  Single(Map[Int32, Int32])
  Multiple(Map[Int32, Array[Int32]])
  Alternate(Map[Int32, Array[Int32]])
  Ligature(Map[Int32, Array[(Array[Int32], Int32)]])
}

///|
priv struct GsubLookup {
  subtables : Array[GsubSubtable]
}

///|
/// Parsed OpenType `GSUB` glyph substitution table supporting Single (Type 1),
/// Multiple (Type 2), Alternate (Type 3), and Ligature (Type 4) lookups.
pub struct Gsub {
  priv features : Map[String, Array[Int32]]
  priv lookups : Array[GsubLookup]
}

///|
/// Create an empty `GSUB` table with no substitutions.
pub fn Gsub::empty() -> Gsub {
  { features: Map([]), lookups: [], }
}

///|
/// Parse a `GSUB` table from raw bytes.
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
/// Parse an OpenType `GSUB` table from `cursor` within `limits`.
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
        let abs_sub = lbase + soff
        if ltype == 1 {
          subtables.push(parse_gsub_single(cursor, abs_sub))
        } else if ltype == 2 {
          subtables.push(parse_gsub_multi_alt(cursor, abs_sub, false))
        } else if ltype == 3 {
          subtables.push(parse_gsub_multi_alt(cursor, abs_sub, true))
        } else if ltype == 4 {
          subtables.push(parse_gsub_ligature(cursor, abs_sub))
        }
      }
      lookups.push({ subtables, })
    }
  }
  { features, lookups, }
}

///|
/// Return the four-character tags of all features defined in this `GSUB` table.
pub fn Gsub::feature_tags(self : Gsub) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.features {
    out.push(tag)
  }
  out.sort()
  out
}

///|
fn Gsub::apply_lookup(
  self : Gsub,
  lookup_idx : Int32,
  glyphs : Array[ShapedGlyph],
) -> Array[ShapedGlyph] {
  if lookup_idx < 0 || lookup_idx >= self.lookups.length() {
    return glyphs
  }
  let lookup = self.lookups[lookup_idx]
  let mut cur = glyphs
  for sub in lookup.subtables {
    let next : Array[ShapedGlyph] = []
    let mut i = 0
    while i < cur.length() {
      let g = cur[i]
      let gid = g.glyph_id.index
      match sub {
        Single(map) => {
          match map.get(gid) {
            Some(rep) => next.push({ ..g, glyph_id: @model.GlyphId::of(rep), })
            None => next.push(g)
          }
          i = i + 1
        }
        Multiple(map) => {
          match map.get(gid) {
            Some(reps) if !reps.is_empty() =>
              for rep in reps {
                next.push({ ..g, glyph_id: @model.GlyphId::of(rep), })
              }
            _ => next.push(g)
          }
          i = i + 1
        }
        Alternate(map) => {
          match map.get(gid) {
            Some(alts) if !alts.is_empty() =>
              next.push({ ..g, glyph_id: @model.GlyphId::of(alts[0]), })
            _ => next.push(g)
          }
          i = i + 1
        }
        Ligature(map) => {
          let mut matched = false
          match map.get(gid) {
            Some(cands) =>
              for cand in cands {
                let (tail, lig_gid) = cand
                if i + 1 + tail.length() <= cur.length() {
                  let mut ok = true
                  for k = 0; k < tail.length(); k = k + 1 {
                    if cur[i + 1 + k].glyph_id.index != tail[k] {
                      ok = false
                      break
                    }
                  }
                  if ok {
                    let mut sum_adv = g.x_advance
                    for k = 0; k < tail.length(); k = k + 1 {
                      sum_adv = sum_adv + cur[i + 1 + k].x_advance
                    }
                    next.push({
                      ..g,
                      glyph_id: @model.GlyphId::of(lig_gid),
                      x_advance: sum_adv,
                    })
                    i = i + 1 + tail.length()
                    matched = true
                    break
                  }
                }
              }
            None => ()
          }
          if !matched {
            next.push(g)
            i = i + 1
          }
        }
      }
    }
    cur = next
  }
  cur
}

///|
/// Apply all enabled `GSUB` features in lookup order to `glyphs`.
pub fn Gsub::apply(
  self : Gsub,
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
  let mut cur = glyphs
  for idx in sorted_indices {
    cur = self.apply_lookup(idx, cur)
  }
  cur
}
