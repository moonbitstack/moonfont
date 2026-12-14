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
  let mut run : Array[ShapedGlyph] = []
  for i = 0; i < glyphs.length(); i = i + 1 {
    let cluster = if i < clusters.length() { clusters[i] } else { i }
    let x_advance = if i < advances.length() { advances[i] } else { 0 }
    run.push({
      glyph_id: glyphs[i],
      cluster,
      x_advance,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    })
  }
  match gsub {
    Some(table) => run = table.apply(run, features)
    None => ()
  }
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
