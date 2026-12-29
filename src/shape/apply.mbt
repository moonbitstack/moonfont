// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Runtime application of parsed `GSUB` and `GPOS` lookup subtables.

///|
fn Gsub::apply_lookup(
  self : Gsub,
  lookup_idx : Int32,
  glyphs : Array[ShapedGlyph],
  depth : Int32,
) -> Array[ShapedGlyph] {
  if depth > 8 || lookup_idx < 0 || lookup_idx >= self.lookups.length() {
    return glyphs
  }
  let lookup = self.lookups[lookup_idx]
  let mut cur = glyphs
  for sub in lookup.subtables {
    cur = apply_gsub_sub(self, sub, cur, depth)
  }
  cur
}

///|
fn apply_gsub_sub(
  table : Gsub,
  sub : GsubSubtable,
  cur : Array[ShapedGlyph],
  depth : Int32,
) -> Array[ShapedGlyph] {
  match sub {
    ReverseChain(map, bt, la) => {
      let out = cur.copy()
      let mut i = out.length() - 1
      while i >= 0 {
        let gid = out[i].glyph_id.index
        match map.get(gid) {
          Some(rep) =>
            if match_backtrack(out, i, bt) && match_cov_seq(out, i + 1, la) {
              out[i] = { ..out[i], glyph_id: @model.GlyphId::of(rep), }
            }
          None => ()
        }
        i = i - 1
      }
      out
    }
    ChainContext(rule) => {
      let mut out = cur.copy()
      let mut i = 0
      while i + rule.input.length() <= out.length() {
        if match_backtrack(out, i, rule.backtrack) &&
          match_cov_seq(out, i, rule.input) &&
          match_cov_seq(out, i + rule.input.length(), rule.lookahead) {
          for act in rule.actions {
            let at = i + act.seq_index
            if at >= 0 && at < out.length() {
              let slice : Array[ShapedGlyph] = []
              for k = at; k < out.length(); k = k + 1 {
                slice.push(out[k])
              }
              let updated = table.apply_lookup(
                act.lookup_index,
                slice,
                depth + 1,
              )
              let merged : Array[ShapedGlyph] = []
              for k = 0; k < at; k = k + 1 {
                merged.push(out[k])
              }
              for g in updated {
                merged.push(g)
              }
              out = merged
            }
          }
          i = i +
            (if rule.input.length() > 0 { rule.input.length() } else { 1 })
        } else {
          i = i + 1
        }
      }
      out
    }
    _ => {
      let next : Array[ShapedGlyph] = []
      let mut i = 0
      while i < cur.length() {
        let g = cur[i]
        let gid = g.glyph_id.index
        match sub {
          Single(map) => {
            match map.get(gid) {
              Some(rep) =>
                next.push({ ..g, glyph_id: @model.GlyphId::of(rep), })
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
          _ => {
            next.push(g)
            i = i + 1
          }
        }
      }
      next
    }
  }
}

///|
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
    cur = self.apply_lookup(idx, cur, 0)
  }
  cur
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
    for sub in self.lookups[lookup_idx].subtables {
      apply_gpos_sub(sub, out)
    }
  }
  out
}

///|
fn apply_gpos_sub(sub : GposSubtable, out : Array[ShapedGlyph]) -> Unit {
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
    CursivePos(map) =>
      for i = 0; i + 1 < out.length(); i = i + 1 {
        match
          (map.get(out[i].glyph_id.index), map.get(out[i + 1].glyph_id.index)) {
          (Some((_, Some(exit))), Some((Some(entry), _))) => {
            let dy = exit.y - entry.y
            out[i + 1] = { ..out[i + 1], y_offset: out[i + 1].y_offset + dy, }
          }
          _ => ()
        }
      }
    MarkToBase(marks, bases) | MarkToMark(marks, bases) =>
      for i = 1; i < out.length(); i = i + 1 {
        match marks.get(out[i].glyph_id.index) {
          Some(m) =>
            match bases.get(out[i - 1].glyph_id.index) {
              Some(anchors) if m.mark_class >= 0 &&
                m.mark_class < anchors.length() =>
                match anchors[m.mark_class] {
                  Some(base_anchor) => {
                    let dx = base_anchor.x - m.anchor.x - out[i - 1].x_advance
                    let dy = base_anchor.y - m.anchor.y
                    out[i] = {
                      ..out[i],
                      x_offset: out[i].x_offset + dx,
                      y_offset: out[i].y_offset + dy,
                    }
                  }
                  None => ()
                }
              _ => ()
            }
          None => ()
        }
      }
  }
}
