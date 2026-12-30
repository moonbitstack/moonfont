// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// CJK vertical shaping: `vert`/`vrt2` feature activation plus `vmtx`/`VORG`
// baseline centering.

///|
/// Return a copy of `features` with OpenType vertical features (`vert`, `vrt2`,
/// `vkrn`, `vpal`, `vhal`) enabled unless explicitly disabled by the caller.
pub fn vertical_features(
  features~ : Array[Feature] = default_features(),
) -> Array[Feature] {
  ensure_features(features, ["vert", "vrt2", "vkrn", "vpal", "vhal"])
}

///|
/// Whether `ch` is a common CJK punctuation, bracket, dash, or prolongation mark
/// that needs vertical (`vert`/`vrt2`) substitution or rotation in vertical layout.
pub fn is_vertical_punctuation(ch : Char) -> Bool {
  match ch.to_int() {
    0x3001
    | 0x3002
    | 0x3008
    | 0x3009
    | 0x300A
    | 0x300B
    | 0x300C
    | 0x300D
    | 0x300E
    | 0x300F
    | 0x3010
    | 0x3011
    | 0x3014
    | 0x3015
    | 0x3016
    | 0x3017
    | 0x301C
    | 0x3030
    | 0x30FC
    | 0x2014
    | 0x2026
    | 0xFF08
    | 0xFF09
    | 0xFF0C
    | 0xFF0E
    | 0xFF1A
    | 0xFF1B
    | 0xFF3B
    | 0xFF3D
    | 0xFF5B
    | 0xFF5D
    | 0xFF5E => true
    _ => false
  }
}

///|
/// Shape a vertical column of glyphs, activating `vert`/`vrt2` and computing
/// downward `y_advance` and centered `x_offset`/`y_offset` from `vmtx`, `vhea`,
/// and optional `VORG` vertical origin overrides.
pub fn shape_vertical(
  glyphs : Array[@model.GlyphId],
  clusters : Array[Int32],
  h_advances : Array[Int32],
  vmtx? : @table.Metrics,
  vhea? : @table.Vhea,
  vorg? : Map[Int32, Int32],
  default_vert_origin_y? : Int32,
  units_per_em~ : Int32 = 1000,
  gsub? : Gsub,
  gpos? : Gpos,
  features~ : Array[Feature] = default_features(),
  stages~ : Array[&ShapeStage] = [],
) -> Array[ShapedGlyph] {
  let vfeats = vertical_features(features~)
  let mut run = init_run(glyphs, clusters, h_advances)
  match gsub {
    Some(table) => run = table.apply(run, vfeats)
    None => ()
  }
  match gpos {
    Some(table) => run = table.apply(run, vfeats)
    None => ()
  }
  let fallback_origin = match default_vert_origin_y {
    Some(y) => y
    None =>
      match vhea {
        Some(v) => v.ascender
        None => units_per_em * 88 / 100
      }
  }
  for i = 0; i < run.length(); i = i + 1 {
    let g = run[i]
    let gid = g.glyph_id
    let h_adv = if g.x_advance > 0 { g.x_advance } else { units_per_em }
    let (adv_h, tsb) = match vmtx {
      Some(m) => m.metrics(gid.index)
      None => (units_per_em, 0)
    }
    let origin_y = match vorg {
      Some(map) => map.get(gid.index).unwrap_or(fallback_origin)
      None => fallback_origin
    }
    run[i] = {
      ..g,
      x_advance: 0,
      y_advance: g.y_advance - adv_h,
      x_offset: g.x_offset - h_adv / 2,
      y_offset: g.y_offset - (origin_y - tsb),
    }
  }
  for stage in stages {
    run = stage.apply(run)
  }
  run
}
