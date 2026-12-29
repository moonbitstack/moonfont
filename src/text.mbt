// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Rasterisation, legacy kerning, single-line measurement, and OpenType shaping
// methods on `Face`.

///|
/// Eight-bit coverage of one glyph at a pixel size.
pub fn Face::rasterise(
  self : Face,
  glyph : @model.GlyphId,
  pixels_per_em : Int32,
  location? : @variations.Location,
) -> @model.CoverageMask raise @model.Refused {
  let outline = self.outline(glyph, location?)
  @raster.rasterise(outline, self.scale(pixels_per_em), self.limits)
}

///|
/// The legacy kern adjustment between two glyphs, in font units.
pub fn Face::kern_between(
  self : Face,
  left : @model.GlyphId,
  right : @model.GlyphId,
) -> Int32 {
  self.kern.between(left.to_int(), right.to_int())
}

///|
/// Measure a run of text at a pixel size.
pub fn Face::measure(
  self : Face,
  text : String,
  pixels_per_em : Int32,
  letter_spacing? : Int32,
  location? : @variations.Location,
) -> @model.TextMetrics {
  let glyphs : Array[@model.GlyphId] = []
  for character in text {
    match self.cmap.glyph_index(character.to_int()) {
      Some(glyph) => glyphs.push(glyph)
      None => ()
    }
  }
  let at = location
  @layout.measure(
    glyphs,
    index => {
      match at {
        Some(point) => self.advance(@model.GlyphId::of(index), location=point)
        None => self.advance(@model.GlyphId::of(index))
      }
    },
    self.font_metrics(),
    self.scale(pixels_per_em),
    self.kern,
    letter_spacing=letter_spacing.unwrap_or(0),
  )
}

///|
/// Shape `text` into positioned glyphs using this face's `cmap`, `hmtx`,
/// `GSUB`, `GPOS`, legacy `kern`, and optional custom `ShapeStage` hooks.
pub fn Face::shape(
  self : Face,
  text : StringView,
  features~ : Array[@shape.Feature] = @shape.default_features(),
  direction~ : @shape.Direction = Ltr,
  stages~ : Array[&@shape.ShapeStage] = [],
) -> Array[@shape.ShapedGlyph] {
  let glyphs : Array[@model.GlyphId] = []
  let clusters : Array[Int32] = []
  let advances : Array[Int32] = []
  let mut idx = 0
  let len = text.length()
  while idx < len {
    let code = text.at(idx).to_int()
    let step = if code >= 0xD800 && code <= 0xDBFF && idx + 1 < len {
      let lo = text.at(idx + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        2
      } else {
        1
      }
    } else {
      1
    }
    let scalar = if step == 2 {
      let hi = code - 0xD800
      let lo = text.at(idx + 1).to_int() - 0xDC00
      0x10000 + (hi << 10) + lo
    } else {
      code
    }
    let gid = self.cmap.glyph_index(scalar).unwrap_or(@model.GlyphId::of(0))
    glyphs.push(gid)
    clusters.push(idx)
    advances.push(self.advance(gid))
    idx = idx + step
  }
  match (self.gsub, self.gpos) {
    (Some(gsub), Some(gpos)) =>
      @shape.shape_run(
        glyphs,
        clusters,
        advances,
        gsub~,
        gpos~,
        kern=self.kern,
        features~,
        direction~,
        stages~,
      )
    (Some(gsub), None) =>
      @shape.shape_run(
        glyphs,
        clusters,
        advances,
        gsub~,
        kern=self.kern,
        features~,
        direction~,
        stages~,
      )
    (None, Some(gpos)) =>
      @shape.shape_run(
        glyphs,
        clusters,
        advances,
        gpos~,
        kern=self.kern,
        features~,
        direction~,
        stages~,
      )
    (None, None) =>
      @shape.shape_run(
        glyphs,
        clusters,
        advances,
        kern=self.kern,
        features~,
        direction~,
        stages~,
      )
  }
}
