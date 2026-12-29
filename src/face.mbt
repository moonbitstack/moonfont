// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The loaded `Face` handle and its metrics, outline, shaping, and rasterisation
// methods. Container probing and table assembly live in `decode.mbt`.

///|
/// A loaded font face. Parsing is lazy for glyph outlines, so loading a large
/// font costs a table directory and a few small tables, not every glyph.
pub struct Face {
  head : @table.Head
  hhea : @table.Hhea
  maxp : @table.Maxp
  hmtx : @table.Metrics
  vhea : @table.Vhea?
  vmtx : @table.Metrics?
  cmap : @table.Cmap
  kern : @table.Kern
  os2 : @table.Os2
  source : @outline.GlyphSource?
  cff : @cff.Font?
  fvar : @variations.Fvar?
  avar : @variations.Avar?
  gvar : @variations.Gvar?
  hvar : @variations.MetricDeltas?
  vvar : @variations.MetricDeltas?
  mvar : @variations.Mvar?
  cvar : @variations.Cvar?
  cvt : @table.Cvt?
  gsub : @shape.Gsub?
  gpos : @shape.Gpos?
  limits : @model.Limits
}

///|
/// How many glyphs the font declares.
pub fn Face::num_glyphs(self : Face) -> Int32 {
  self.maxp.num_glyphs
}

///|
/// The units in which outlines and advances are measured.
pub fn Face::units_per_em(self : Face) -> Int32 {
  self.head.units_per_em
}

///|
/// Whether the outlines are PostScript (`CFF` or `CFF2`) rather than TrueType.
pub fn Face::is_postscript(self : Face) -> Bool {
  self.cff is Some(_)
}

///|
/// Whether the font varies along `fvar` axes.
pub fn Face::is_variable(self : Face) -> Bool {
  self.fvar is Some(_)
}

///|
/// The axes a caller may set. Empty for a font that does not vary.
pub fn Face::axes(self : Face) -> Array[@variations.Axis] {
  match self.fvar {
    Some(table) => table.axes
    None => []
  }
}

///|
/// The named instances the font offers, in `fvar` order.
pub fn Face::instances(self : Face) -> Array[@variations.Instance] {
  match self.fvar {
    Some(table) => table.instances
    None => []
  }
}

///|
/// The default instance location.
pub fn Face::location(self : Face) -> @variations.Location {
  match self.fvar {
    Some(table) => @variations.Location::default(table)
    None => { coords: [], }
  }
}

///|
/// A location on this face, from user-space axis values in 16.16 fixed point.
pub fn Face::at(
  self : Face,
  values : Array[(Int32, Int32)],
) -> @variations.Location {
  match self.fvar {
    Some(table) => @variations.Location::of(table, values)
    None => { coords: [], }
  }
}

///|
/// Font-wide metrics, in font units, adjusted by `MVAR` at `location`.
pub fn Face::font_metrics(
  self : Face,
  location? : @variations.Location,
) -> @model.FontMetrics {
  let coords = self.normalise(location?)
  let mvar = self.mvar
  let shift = fn(tag : Int32) -> Int32 {
    if coords.length() == 0 {
      return 0
    }
    match mvar {
      Some(table) => table.delta(tag, coords)
      None => 0
    }
  }
  {
    units_per_em: self.head.units_per_em,
    ascent: self.hhea.ascender + shift(@sfnt.tag_hasc()),
    descent: self.hhea.descender + shift(@sfnt.tag_hdsc()),
    line_gap: self.hhea.line_gap + shift(@sfnt.tag_hlgp()),
    cap_height: self.os2.cap_height + shift(@sfnt.tag_cpht()),
    x_height: self.os2.x_height + shift(@sfnt.tag_xhgt()),
    num_glyphs: self.maxp.num_glyphs,
    bounding_box: self.head.bounding_box,
  }
}

///|
/// The measurements of a column, in font units.
pub fn Face::vertical_metrics(
  self : Face,
  location? : @variations.Location,
) -> @model.VerticalMetrics {
  let coords = self.normalise(location?)
  let shift = fn(tag : Int32) -> Int32 {
    if coords.length() == 0 {
      return 0
    }
    match mvar_of(self) {
      Some(table) => table.delta(tag, coords)
      None => 0
    }
  }
  match self.vhea {
    Some(header) =>
      {
        ascent: header.ascender + shift(@sfnt.tag_vasc()),
        descent: header.descender + shift(@sfnt.tag_vdsc()),
        line_gap: header.line_gap + shift(@sfnt.tag_vlgp()),
      }
    None =>
      {
        ascent: self.hhea.ascender,
        descent: self.hhea.descender,
        line_gap: self.hhea.line_gap,
      }
  }
}

///|
fn mvar_of(face : Face) -> @variations.Mvar? {
  face.mvar
}

///|
/// Whether the font carries vertical metrics of its own.
pub fn Face::has_vertical_metrics(self : Face) -> Bool {
  self.vhea is Some(_)
}

///|
/// The advance height of one glyph in font units, at a location.
pub fn Face::advance_height(
  self : Face,
  glyph : @model.GlyphId,
  location? : @variations.Location,
) -> Int32 {
  let index = glyph.to_int()
  let base = match self.vmtx {
    Some(table) => table.metrics(index).0
    None => self.head.units_per_em
  }
  let coords = self.normalise(location?)
  if coords.length() == 0 {
    return base
  }
  match self.vvar {
    Some(table) => base + table.advance_delta(index, coords)
    None => base
  }
}

///|
/// The top side bearing of one glyph, in font units.
pub fn Face::top_side_bearing(
  self : Face,
  glyph : @model.GlyphId,
  location? : @variations.Location,
) -> Int32 {
  let index = glyph.to_int()
  let (_, bearing) = match self.vmtx {
    Some(table) => table.metrics(index)
    None => (0, 0)
  }
  let coords = self.normalise(location?)
  if coords.length() == 0 {
    return bearing
  }
  match self.vvar {
    Some(table) => bearing + table.bearing_delta(index, coords)
    None => bearing
  }
}

///|
/// The control values of the font, in font units, moved to a location by `cvar`.
pub fn Face::cvt(
  self : Face,
  location? : @variations.Location,
) -> Array[Int32] raise @model.Refused {
  let values = match self.cvt {
    Some(table) => table.values.copy()
    None => []
  }
  if values.length() == 0 {
    return values
  }
  let coords = self.normalise(location?)
  if coords.length() == 0 {
    return values
  }
  match self.cvar {
    Some(table) => {
      let deltas = table.deltas(values.length(), coords)
      for i in 0..<values.length() {
        if i < deltas.length() {
          values[i] += deltas[i]
        }
      }
      values
    }
    None => values
  }
}

///|
/// The `MVAR` value tags this face varies.
pub fn Face::metric_tags(self : Face) -> Array[Int32] {
  match self.mvar {
    Some(table) => table.tags()
    None => []
  }
}

///|
/// The scale for a pixel size.
pub fn Face::scale(self : Face, pixels_per_em : Int32) -> @model.Scale {
  @model.Scale::of(pixels_per_em, self.head.units_per_em)
}

///|
/// Translate a Unicode codepoint to a glyph id.
pub fn Face::glyph_index(self : Face, codepoint : Int32) -> @model.GlyphId? {
  self.cmap.glyph_index(codepoint)
}

///|
/// Translate a character to a glyph id.
pub fn Face::glyph_for(self : Face, character : Char) -> @model.GlyphId? {
  self.cmap.glyph_index(character.to_int())
}

///|
fn Face::normalise(
  self : Face,
  location? : @variations.Location,
) -> Array[Int32] {
  match (self.fvar, location) {
    (Some(table), Some(at)) =>
      match self.avar {
        Some(mapping) => at.normalise(table, avar=mapping)
        None => at.normalise(table)
      }
    _ => []
  }
}

///|
/// The outline of one glyph, in font units, as path commands.
pub fn Face::outline(
  self : Face,
  glyph : @model.GlyphId,
  location? : @variations.Location,
) -> @model.Outline raise @model.Refused {
  let coords = self.normalise(location?)
  match self.cff {
    Some(font) => font.outline(glyph.to_int(), coords)
    None =>
      match (self.source, self.gvar) {
        (Some(source), Some(table)) if coords.length() > 0 =>
          source.outline(glyph, variation=table, coords~)
        (Some(source), _) => source.outline(glyph)
        (None, _) => raise @model.MissingTable(tag="glyf or CFF")
      }
  }
}

///|
/// The advance width of one glyph in font units, at a location.
pub fn Face::advance(
  self : Face,
  glyph : @model.GlyphId,
  location? : @variations.Location,
) -> Int32 {
  let index = glyph.to_int()
  let (width, _) = self.hmtx.metrics(index)
  let coords = self.normalise(location?)
  if coords.length() == 0 {
    return width
  }
  match self.hvar {
    Some(table) => width + table.advance_delta(index, coords)
    None =>
      match (self.gvar, self.source) {
        (Some(table), Some(source)) => {
          let (_, delta) = source.phantom_deltas(glyph, table, coords) catch {
            _ => (0, 0)
          }
          width + delta
        }
        _ => width
      }
  }
}

///|
/// Horizontal metrics of one glyph, in font units.
pub fn Face::metrics(
  self : Face,
  glyph : @model.GlyphId,
  location? : @variations.Location,
) -> @model.GlyphMetrics raise @model.Refused {
  let index = glyph.to_int()
  if index < 0 || index >= self.maxp.num_glyphs {
    raise @model.MissingGlyph(glyph=index)
  }
  let (_, bearing) = self.hmtx.metrics(index)
  let coords = self.normalise(location?)
  let mut offset = 0
  if coords.length() > 0 {
    match self.hvar {
      Some(table) => offset = table.bearing_delta(index, coords)
      None =>
        match (self.gvar, self.source) {
          (Some(table), Some(source)) =>
            offset = (source.phantom_deltas(glyph, table, coords) catch {
                _ => (0, 0)
              }).0
          _ => ()
        }
    }
  }
  let outline = self.outline(glyph, location?)
  {
    advance: self.advance(glyph, location?),
    left_side_bearing: bearing + offset,
    bounds: outline.bounds(),
  }
}
