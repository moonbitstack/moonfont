// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Composite glyph resolution, affine transformation, and `gvar` phantom point
// helpers. Keeping the table-level glyph source separate from contour command
// construction keeps both files focused and well under the module limit.

///|
/// Everything needed to turn a glyph id into an outline, without owning the
/// font: the glyf bytes, the glyph boundaries and the caller's ceilings.
pub(all) struct GlyphSource {
  glyf : BytesView
  loca : @table.Loca
  limits : @model.Limits
}

///|
pub fn GlyphSource::of(
  glyf : BytesView,
  loca : @table.Loca,
  limits : @model.Limits,
) -> GlyphSource {
  { glyf, loca, limits, }
}

///|
/// How many points a glyph has, phantom points excluded. A caller that needs
/// the count without the outline — measurement, or a delta request — asks here
/// rather than parsing the glyph twice.
pub fn GlyphSource::points(
  self : GlyphSource,
  glyph : @model.GlyphId,
) -> Int32 raise @model.Refused {
  let data = self.data(glyph)
  match data {
    @table.GlyphData::Empty => 0
    @table.GlyphData::Simple(simple) => simple.points.length()
    @table.GlyphData::Composite(composite) => composite.components.length()
  }
}

///|
/// The contour ends of a simple glyph, or one end per component of a composite.
/// `gvar` interpolates inside a contour, so it needs this to know where a
/// contour stops.
pub fn GlyphSource::ends(
  self : GlyphSource,
  glyph : @model.GlyphId,
) -> Array[Int32] raise @model.Refused {
  let data = self.data(glyph)
  match data {
    @table.GlyphData::Empty => []
    @table.GlyphData::Simple(simple) => simple.end_points
    @table.GlyphData::Composite(composite) => {
      let ends : Array[Int32] = []
      for i in 0..<composite.components.length() {
        ends.push(i)
      }
      ends
    }
  }
}

///|
/// The points of a glyph as they stand in the file, phantom points excluded.
/// A composite glyph's "points" are its component offsets, which is what a
/// `gvar` tuple names.
pub fn GlyphSource::coordinates(
  self : GlyphSource,
  glyph : @model.GlyphId,
) -> Array[(Int32, Int32)] raise @model.Refused {
  let data = self.data(glyph)
  match data {
    @table.GlyphData::Empty => []
    @table.GlyphData::Simple(simple) => {
      let out : Array[(Int32, Int32)] = []
      for point in simple.points {
        out.push((point.x, point.y))
      }
      out
    }
    @table.GlyphData::Composite(composite) => {
      let out : Array[(Int32, Int32)] = []
      for component in composite.components {
        out.push((component.dx, component.dy))
      }
      out
    }
  }
}

///|
fn GlyphSource::data(
  self : GlyphSource,
  glyph : @model.GlyphId,
) -> @table.GlyphData raise @model.Refused {
  let index = glyph.to_int()
  let range = match self.loca.range(index) {
    Some(value) => value
    None => raise @model.MissingGlyph(glyph=index)
  }
  let (begin, end) = range
  if begin < 0 || end < begin || end > self.glyf.length() {
    raise @model.Truncated(at=begin, want=end - begin)
  }
  if begin == end {
    return @table.GlyphData::Empty
  }
  let view = self.glyf.clamped_view(start=begin, end~)
  @table.GlyphData::parse(view, self.limits)
}

///|
/// The outline of one glyph. Composite components are resolved recursively;
/// the depth ceiling is checked before each descent, so a cyclic component
/// chain is refused rather than looping.
///
/// `variation` and `coords` come as a pair: a normalised location without a
/// `gvar` table moves nothing, and a table without a location is the default
/// instance.
pub fn GlyphSource::outline(
  self : GlyphSource,
  glyph : @model.GlyphId,
  depth? : Int32,
  variation? : @variations.Gvar,
  coords? : Array[Int32],
) -> @model.Outline raise @model.Refused {
  let level = depth.unwrap_or(0)
  self.limits.check_depth(level)
  let index = glyph.to_int()
  let data = self.data(glyph)
  let location = match coords {
    Some(values) => values
    None => []
  }
  match data {
    @table.GlyphData::Empty => @model.Outline::of([], @model.Bounds::empty())
    @table.GlyphData::Simple(simple) => {
      let deltas = match variation {
        Some(table) if location.length() > 0 => {
          let points = simple.points.length()
          let anchors = self.anchors(glyph, points)
          let ends = simple.end_points
          Some(table.deltas(index, points + 4, ends, anchors, location))
        }
        _ => None
      }
      match deltas {
        Some(list) => simple_outline(simple, deltas=list)
        None => simple_outline(simple)
      }
    }
    @table.GlyphData::Composite(composite) => {
      let moved = match variation {
        Some(table) if location.length() > 0 => {
          let count = composite.components.length()
          let anchors : Array[(Int32, Int32)] = []
          for component in composite.components {
            anchors.push((component.dx, component.dy))
          }
          for _ in 0..<4 {
            anchors.push((0, 0))
          }
          let ends : Array[Int32] = []
          for i in 0..<count {
            ends.push(i)
          }
          Some(table.deltas(index, count + 4, ends, anchors, location))
        }
        _ => None
      }
      let commands : Array[@model.PathCommand] = []
      for i in 0..<composite.components.length() {
        let source = composite.components[i]
        let component = match moved {
          Some(deltas) if i < deltas.length() => {
            let (dx, dy) = deltas[i]
            let moved : @table.Component = {
              glyph_index: source.glyph_index,
              dx: source.dx + dx,
              dy: source.dy + dy,
              a: source.a,
              b: source.b,
              c: source.c,
              d: source.d,
            }
            moved
          }
          _ => source
        }
        let child = self.outline(
          @model.GlyphId::of(component.glyph_index),
          depth=level + 1,
          variation?,
          coords?,
        )
        let inner = child.commands()
        for j in 0..<inner.length() {
          commands.push(transform_command(inner[j], component))
        }
      }
      @model.Outline::of(commands, composite.bounds)
    }
  }
}

///|
/// The point coordinates `gvar` interpolates with, followed by the four
/// phantom points. The phantom points have no drawing position of their own in
/// this reader, and every one of them is a contour of one point, so a zero
/// coordinate is exact rather than approximate.
fn GlyphSource::anchors(
  self : GlyphSource,
  glyph : @model.GlyphId,
  points : Int32,
) -> Array[(Int32, Int32)] {
  let anchors = self.coordinates(glyph) catch { _ => [] }
  let out : Array[(Int32, Int32)] = []
  for i in 0..<points {
    if i < anchors.length() {
      out.push(anchors[i])
    } else {
      out.push((0, 0))
    }
  }
  for _ in 0..<4 {
    out.push((0, 0))
  }
  out
}

///|
/// How far a location moves this glyph's side bearing and advance, from the
/// four phantom points. A font with `HVAR` states the advance itself; this is
/// for the fonts that leave it to `gvar`.
pub fn GlyphSource::phantom_deltas(
  self : GlyphSource,
  glyph : @model.GlyphId,
  variation : @variations.Gvar,
  coords : Array[Int32],
) -> (Int32, Int32) raise @model.Refused {
  if coords.length() == 0 {
    return (0, 0)
  }
  let index = glyph.to_int()
  let data = self.data(glyph)
  let (count, ends) = match data {
    @table.GlyphData::Empty => (0, [])
    @table.GlyphData::Simple(simple) =>
      (simple.points.length(), simple.end_points)
    @table.GlyphData::Composite(composite) => {
      let ends : Array[Int32] = []
      for i in 0..<composite.components.length() {
        ends.push(i)
      }
      (composite.components.length(), ends)
    }
  }
  let anchors = self.anchors(glyph, count)
  let deltas = variation.deltas(index, count + 4, ends, anchors, coords)
  let mut bearing = 0
  let mut advance = 0
  if deltas.length() >= count + 4 {
    bearing = deltas[count].0
    advance = deltas[count + 1].0
  }
  (bearing, advance)
}
