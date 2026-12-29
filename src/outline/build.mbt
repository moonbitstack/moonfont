// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The TrueType outline is a compact encoding of quadratic B-splines. Two of
// its rules are worth stating plainly because every other font library has to
// rediscover them: a point between two off-curve points is IMPLIED, and a
// contour may begin on an off-curve point. Emitting explicit commands here
// means every consumer downstream — a tessellator, an SDF builder, an SVG pen
// or a rasteriser — sees the same geometry without re-implementing the spec.

///|
fn midpoint(a : @model.Point, b : @model.Point) -> @model.Point {
  @model.Point::of((a.x + b.x) / 2, (a.y + b.y) / 2)
}

///|
/// One contour to commands. The command stream always starts with a MoveTo and
/// always ends with a Close, so a consumer never has to infer the start.
fn contour_commands(
  points : Array[@model.Point],
  on_curve : Array[Bool],
  from : Int32,
  to : Int32,
  out : Array[@model.PathCommand],
) -> Unit {
  let count = to - from
  if count <= 0 {
    return
  }
  let first_on = on_curve[from]
  let last_on = on_curve[to - 1]
  let mut start : @model.Point = @model.Point::of(0, 0)
  let mut begin = from
  let mut end = to
  if first_on {
    start = points[from]
    begin = from + 1
  } else if last_on {
    // The last point is on-curve and becomes the start; it must not also be
    // emitted as a final line to itself.
    start = points[to - 1]
    end = to - 1
  } else {
    // Both ends off-curve: the start is the implied point between them.
    start = midpoint(points[to - 1], points[from])
  }
  out.push(@model.MoveTo(start))
  let mut control : @model.Point? = None
  for i in begin..<end {
    let point = points[i]
    if on_curve[i] {
      match control {
        Some(c) => {
          out.push(@model.QuadTo(c, point))
          control = None
        }
        None => out.push(@model.LineTo(point))
      }
    } else {
      match control {
        Some(c) => out.push(@model.QuadTo(c, midpoint(c, point)))
        None => ()
      }
      control = Some(point)
    }
  }
  match control {
    Some(c) => out.push(@model.QuadTo(c, start))
    None => ()
  }
  out.push(@model.Close)
}

///|
/// The path of one simple glyph, with the deltas of the instance applied when
/// the caller has a location. `deltas` is one vector per point, in the glyph's
/// own order; the phantom points at its end are not drawn.
pub fn simple_outline(
  glyph : @table.SimpleGlyph,
  deltas? : Array[(Int32, Int32)],
) -> @model.Outline {
  let points : Array[@model.Point] = []
  let moved = match deltas {
    Some(list) => list.length() >= glyph.points.length()
    None => false
  }
  for i in 0..<glyph.points.length() {
    let point = glyph.points[i]
    if moved {
      let (dx, dy) = deltas.unwrap()[i]
      points.push(@model.Point::of(point.x + dx, point.y + dy))
    } else {
      points.push(point)
    }
  }
  let commands : Array[@model.PathCommand] = []
  let mut from = 0
  for i in 0..<glyph.end_points.length() {
    let to = glyph.end_points[i] + 1
    if to > points.length() {
      break
    }
    contour_commands(points, glyph.on_curve, from, to, commands)
    from = to
  }
  @model.Outline::of(
    commands,
    if moved {
      box_of(points)
    } else {
      glyph.bounds
    },
  )
}

///|
/// The box a set of points implies. A varied glyph no longer agrees with the
/// box the file declared, so the box is measured again rather than carried.
fn box_of(points : Array[@model.Point]) -> @model.Bounds {
  if points.length() == 0 {
    return @model.Bounds::empty()
  }
  let mut x_min = points[0].x
  let mut x_max = points[0].x
  let mut y_min = points[0].y
  let mut y_max = points[0].y
  for point in points {
    if point.x < x_min {
      x_min = point.x
    }
    if point.x > x_max {
      x_max = point.x
    }
    if point.y < y_min {
      y_min = point.y
    }
    if point.y > y_max {
      y_max = point.y
    }
  }
  { x_min, y_min, x_max, y_max, }
}

///|
/// Apply a composite component's F2Dot14 matrix and translation. Values are
/// held in 64 bits through the multiply so a large coordinate cannot wrap.
fn transform_point(
  point : @model.Point,
  component : @table.Component,
) -> @model.Point {
  let x = point.x.to_int64()
  let y = point.y.to_int64()
  let a = component.a.to_int64()
  let b = component.b.to_int64()
  let c = component.c.to_int64()
  let d = component.d.to_int64()
  let nx = ((x * a + y * c) >> 14).to_int() + component.dx
  let ny = ((x * b + y * d) >> 14).to_int() + component.dy
  @model.Point::of(nx, ny)
}

///|
fn transform_command(
  command : @model.PathCommand,
  component : @table.Component,
) -> @model.PathCommand {
  match command {
    MoveTo(p) => @model.MoveTo(transform_point(p, component))
    LineTo(p) => @model.LineTo(transform_point(p, component))
    QuadTo(c, e) =>
      @model.QuadTo(
        transform_point(c, component),
        transform_point(e, component),
      )
    CubicTo(c1, c2, e) =>
      @model.CubicTo(
        transform_point(c1, component),
        transform_point(c2, component),
        transform_point(e, component),
      )
    Close => @model.Close
  }
}
