// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Writing direction of a shaped run.
#derive(Eq, Debug)
pub(all) enum Direction {
  /// Left-to-right visual and logical order.
  Ltr
  /// Right-to-left visual order.
  Rtl
}

///|
/// OpenType feature toggle identified by a four-character tag such as `"liga"` or `"kern"`.
#derive(Eq, Debug)
pub(all) struct Feature {
  /// Four-character OpenType feature tag.
  tag : String
  /// Whether this feature is active during shaping.
  enabled : Bool
}

///|
/// Construct an OpenType feature toggle.
pub fn Feature::new(tag : String, enabled~ : Bool = true) -> Feature {
  { tag, enabled, }
}

///|
/// A shaped glyph with cluster mapping and positioning adjustments in font design units.
#derive(Eq, Debug)
pub(all) struct ShapedGlyph {
  /// Glyph identifier in the font.
  glyph_id : @model.GlyphId
  /// Character cluster index into the input text.
  cluster : Int32
  /// Horizontal advance after applying positioning.
  x_advance : Int32
  /// Vertical advance after applying positioning.
  y_advance : Int32
  /// Horizontal drawing offset from the current pen position.
  x_offset : Int32
  /// Vertical drawing offset from the current pen position.
  y_offset : Int32
}

///|
/// Open shaping hook allowing third-party callers to register custom post-GSUB/GPOS stages.
pub(open) trait ShapeStage {
  ///|
  /// Short identifier of this shaping stage.
  fn tag(Self) -> String
  ///|
  /// Transform a sequence of shaped glyphs.
  fn apply(Self, Array[ShapedGlyph]) -> Array[ShapedGlyph]
}

///|
/// Open full-run shaper contract allowing custom complex-script or layout engines.
pub(open) trait Shaper {
  ///|
  /// Shape logical `glyphs` with parallel `clusters` and nominal `advances`.
  fn shape(Self, Array[@model.GlyphId], Array[Int32], Array[Int32], Direction) -> Array[
    ShapedGlyph,
  ]
}
