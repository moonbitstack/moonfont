// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Default OpenType feature set (`ccmp`, `locl`, `liga`, `clig`, `calt`, `kern`, `mark`, `mkmk`).
pub fn default_features() -> Array[Feature] {
  [
    Feature::new("ccmp"),
    Feature::new("locl"),
    Feature::new("liga"),
    Feature::new("clig"),
    Feature::new("calt"),
    Feature::new("kern"),
    Feature::new("mark"),
    Feature::new("mkmk"),
  ]
}

///|
fn in_spans(cp : Int32, spans : ReadOnlyArray[Int32]) -> Bool {
  let mut i = 0
  while i + 1 < spans.length() {
    if cp >= spans[i] && cp <= spans[i + 1] {
      return true
    }
    i = i + 2
  }
  false
}

///|
fn decode_chars_with_offsets(text : StringView) -> Array[(Int32, Int32, Char)] {
  let out : Array[(Int32, Int32, Char)] = []
  let len = text.length()
  let mut idx = 0
  while idx < len {
    let hi = text.at(idx).to_int()
    if hi >= 0xD800 && hi <= 0xDBFF && idx + 1 < len {
      let lo = text.at(idx + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00)
        out.push((idx, idx + 2, cp.unsafe_to_char()))
        idx = idx + 2
        continue
      }
    }
    out.push((idx, idx + 1, hi.unsafe_to_char()))
    idx = idx + 1
  }
  out
}

///|
fn ensure_features(
  base : Array[Feature],
  tags : Array[String],
) -> Array[Feature] {
  let out = base.copy()
  for tag in tags {
    if !out.iter().any(f => f.tag == tag) {
      out.push(Feature::new(tag))
    }
  }
  out
}

///|
fn init_run(
  glyphs : Array[@model.GlyphId],
  clusters : Array[Int32],
  advances : Array[Int32],
) -> Array[ShapedGlyph] {
  let run : Array[ShapedGlyph] = []
  for i = 0; i < glyphs.length(); i = i + 1 {
    run.push({
      glyph_id: glyphs[i],
      cluster: if i < clusters.length() {
        clusters[i]
      } else {
        i
      },
      x_advance: if i < advances.length() {
        advances[i]
      } else {
        0
      },
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    })
  }
  run
}

///|
fn finish_run(
  initial : Array[ShapedGlyph],
  gpos : Gpos?,
  kern : @table.Kern?,
  features : Array[Feature],
  direction : Direction,
  stages : Array[&ShapeStage],
) -> Array[ShapedGlyph] {
  let mut run = initial
  let kern_enabled = features.iter().any(f => f.tag == "kern" && f.enabled)
  let mut used_gpos_kern = false
  match gpos {
    Some(table) => {
      used_gpos_kern = table.has_feature("kern")
      run = table.apply(run, features)
    }
    None => ()
  }
  if kern_enabled && !used_gpos_kern {
    match kern {
      Some(k) => {
        let pair_map : Map[(Int32, Int32), Int32] = Map([])
        for entry in k.pairs {
          pair_map[(entry.0, entry.1)] = entry.2
        }
        for i = 0; i + 1 < run.length(); i = i + 1 {
          match
            pair_map.get((run[i].glyph_id.index, run[i + 1].glyph_id.index)) {
            Some(delta) if delta != 0 =>
              run[i] = { ..run[i], x_advance: run[i].x_advance + delta, }
            _ => ()
          }
        }
      }
      None => ()
    }
  }
  for stage in stages {
    run = stage.apply(run)
  }
  if direction == Rtl {
    run.rev_in_place()
  }
  run
}

///|
/// Shape a logical run of `glyphs` (with parallel `clusters` and nominal `advances`)
/// through optional `GSUB`, `GPOS`, legacy `kern`, and custom `stages`, reversing
/// visual glyph order when `direction` is `Rtl`.
pub fn shape_run(
  glyphs : Array[@model.GlyphId],
  clusters : Array[Int32],
  advances : Array[Int32],
  gsub? : Gsub,
  gpos? : Gpos,
  kern? : @table.Kern,
  features~ : Array[Feature] = default_features(),
  direction~ : Direction = Ltr,
  stages~ : Array[&ShapeStage] = [],
) -> Array[ShapedGlyph] {
  let mut run = init_run(glyphs, clusters, advances)
  match gsub {
    Some(table) => run = table.apply(run, features)
    None => ()
  }
  finish_run(run, gpos, kern, features, direction, stages)
}
