// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `COLR` v0 layer and `COLR` v1 paint graph data types.

///|
/// One flat layer in a `COLRv0` glyph (`0xFFFF` means foreground color).
#derive(Eq, Debug)
pub(all) struct Layer {
  glyph_id : Int32
  palette_index : Int32
}

///|
/// A color stop along a `COLRv1` gradient line (`stop_offset` in F2Dot14).
#derive(Eq, Debug)
pub(all) struct ColorStop {
  stop_offset : Int32
  palette_index : Int32
  alpha : Int32
}

///|
/// Gradient spread mode for `COLRv1` gradients.
#derive(Eq, Debug)
pub(all) enum Extend {
  Pad
  Repeat
  Reflect
}

///|
/// Subset of `COLRv1` paint graph operators decoded into a cycle-safe tree.
#derive(Eq, Debug)
pub(all) enum Paint {
  ColrLayers(Array[Paint])
  Solid(palette_index~ : Int32, alpha~ : Int32)
  LinearGradient(
    x0~ : Int32,
    y0~ : Int32,
    x1~ : Int32,
    y1~ : Int32,
    x2~ : Int32,
    y2~ : Int32,
    spread~ : Extend,
    stops~ : Array[ColorStop],
  )
  RadialGradient(
    x0~ : Int32,
    y0~ : Int32,
    r0~ : Int32,
    x1~ : Int32,
    y1~ : Int32,
    r1~ : Int32,
    spread~ : Extend,
    stops~ : Array[ColorStop],
  )
  SweepGradient(
    cx~ : Int32,
    cy~ : Int32,
    start_angle~ : Int32,
    end_angle~ : Int32,
    spread~ : Extend,
    stops~ : Array[ColorStop],
  )
  Glyph(glyph_id~ : Int32, paint~ : Paint)
  ColrGlyph(glyph_id~ : Int32)
  Transform(
    xx~ : Int32,
    yx~ : Int32,
    xy~ : Int32,
    yy~ : Int32,
    dx~ : Int32,
    dy~ : Int32,
    paint~ : Paint,
  )
  Translate(dx~ : Int32, dy~ : Int32, paint~ : Paint)
  Scale(sx~ : Int32, sy~ : Int32, paint~ : Paint)
  Rotate(angle~ : Int32, paint~ : Paint)
  Skew(x_skew~ : Int32, y_skew~ : Int32, paint~ : Paint)
  Composite(mode~ : Int32, source~ : Paint, backdrop~ : Paint)
  Unsupported(format~ : Int32)
}
