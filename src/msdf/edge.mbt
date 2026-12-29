// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Outline contour extraction into signed-distance edge segments (Line, Quad,
// Cubic) with exact analytical distance for line segments and adaptive
// piecewise evaluation for curves.

///|
/// A 2D floating-point coordinate used during distance-field evaluation.
#derive(Eq, Debug)
pub(all) struct Vec2 {
  x : Double
  y : Double
}

///|
pub fn Vec2::of(x : Double, y : Double) -> Vec2 {
  { x, y, }
}

///|
fn vec_sub(a : Vec2, b : Vec2) -> Vec2 {
  { x: a.x - b.x, y: a.y - b.y, }
}

///|
fn vec_dot(a : Vec2, b : Vec2) -> Double {
  a.x * b.x + a.y * b.y
}

///|
fn vec_cross(a : Vec2, b : Vec2) -> Double {
  a.x * b.y - a.y * b.x
}

///|
fn vec_len(v : Vec2) -> Double {
  (v.x * v.x + v.y * v.y).sqrt()
}

///|
fn vec_norm(v : Vec2) -> Vec2 {
  let l = vec_len(v)
  if l <= 1.0e-12 {
    { x: 0.0, y: 0.0, }
  } else {
    { x: v.x / l, y: v.y / l, }
  }
}

///|
/// Bitmask channel assignment used by Chlumský MSDF edge coloring.
/// Bit 0 = Red, Bit 1 = Green, Bit 2 = Blue.
#derive(Eq, Debug)
pub(all) enum ColorMask {
  Black
  Red
  Green
  Yellow
  Blue
  Magenta
  Cyan
  White
}

///|
pub fn ColorMask::has_r(self : ColorMask) -> Bool {
  match self {
    Red | Yellow | Magenta | White => true
    _ => false
  }
}

///|
pub fn ColorMask::has_g(self : ColorMask) -> Bool {
  match self {
    Green | Yellow | Cyan | White => true
    _ => false
  }
}

///|
pub fn ColorMask::has_b(self : ColorMask) -> Bool {
  match self {
    Blue | Magenta | Cyan | White => true
    _ => false
  }
}

///|
/// One geometric edge segment with its assigned RGB channel mask.
pub struct Edge {
  p0 : Vec2
  p1 : Vec2
  p2 : Vec2
  p3 : Vec2
  kind : Int32
  mut color : ColorMask
}

///|
/// Create a line edge (`kind = 1`).
pub fn Edge::line(a : Vec2, b : Vec2) -> Edge {
  { p0: a, p1: b, p2: b, p3: b, kind: 1, color: White, }
}

///|
/// Create a quadratic Bézier edge (`kind = 2`).
pub fn Edge::quad(a : Vec2, c : Vec2, b : Vec2) -> Edge {
  { p0: a, p1: c, p2: b, p3: b, kind: 2, color: White, }
}

///|
/// Create a cubic Bézier edge (`kind = 3`).
pub fn Edge::cubic(a : Vec2, c1 : Vec2, c2 : Vec2, b : Vec2) -> Edge {
  { p0: a, p1: c1, p2: c2, p3: b, kind: 3, color: White, }
}

///|
/// Evaluate edge position at parameter `t` in `[0, 1]`.
pub fn Edge::point(self : Edge, t : Double) -> Vec2 {
  let u = 1.0 - t
  if self.kind == 1 {
    { x: self.p0.x * u + self.p1.x * t, y: self.p0.y * u + self.p1.y * t, }
  } else if self.kind == 2 {
    {
      x: u * u * self.p0.x + 2.0 * u * t * self.p1.x + t * t * self.p2.x,
      y: u * u * self.p0.y + 2.0 * u * t * self.p1.y + t * t * self.p2.y,
    }
  } else {
    {
      x: u * u * u * self.p0.x +
      3.0 * u * u * t * self.p1.x +
      3.0 * u * t * t * self.p2.x +
      t * t * t * self.p3.x,
      y: u * u * u * self.p0.y +
      3.0 * u * u * t * self.p1.y +
      3.0 * u * t * t * self.p2.y +
      t * t * t * self.p3.y,
    }
  }
}

///|
/// Evaluate edge direction tangent at `t` in `[0, 1]`.
pub fn Edge::dir(self : Edge, t : Double) -> Vec2 {
  if self.kind == 1 {
    vec_sub(self.p1, self.p0)
  } else if self.kind == 2 {
    let u = 1.0 - t
    {
      x: 2.0 * u * (self.p1.x - self.p0.x) + 2.0 * t * (self.p2.x - self.p1.x),
      y: 2.0 * u * (self.p1.y - self.p0.y) + 2.0 * t * (self.p2.y - self.p1.y),
    }
  } else {
    let u = 1.0 - t
    {
      x: 3.0 * u * u * (self.p1.x - self.p0.x) +
      6.0 * u * t * (self.p2.x - self.p1.x) +
      3.0 * t * t * (self.p3.x - self.p2.x),
      y: 3.0 * u * u * (self.p1.y - self.p0.y) +
      6.0 * u * t * (self.p2.y - self.p1.y) +
      3.0 * t * t * (self.p3.y - self.p2.y),
    }
  }
}

///|
/// Compute `(signed_distance, param_t)` from `pt` to this edge.
pub fn Edge::signed_distance(self : Edge, pt : Vec2) -> (Double, Double) {
  if self.kind == 1 {
    let ab = vec_sub(self.p1, self.p0)
    let ap = vec_sub(pt, self.p0)
    let denom = vec_dot(ab, ab)
    let t = if denom <= 1.0e-12 {
      0.0
    } else {
      let raw = vec_dot(ap, ab) / denom
      if raw < 0.0 {
        0.0
      } else if raw > 1.0 {
        1.0
      } else {
        raw
      }
    }
    let proj = self.point(t)
    let diff = vec_sub(pt, proj)
    let dist = vec_len(diff)
    let sign = if vec_cross(ab, ap) >= 0.0 { 1.0 } else { -1.0 }
    (dist * sign, t)
  } else {
    // Coarse-to-fine deterministic sampling for quadratic/cubic curves.
    let samples = 16
    let mut best_t = 0.0
    let mut best_d2 = 1.0e30
    for i = 0; i <= samples; i = i + 1 {
      let t = i.to_double() / samples.to_double()
      let p = self.point(t)
      let d = vec_sub(pt, p)
      let d2 = vec_dot(d, d)
      if d2 < best_d2 {
        best_d2 = d2
        best_t = t
      }
    }
    let mut step = 1.0 / samples.to_double()
    for _ in 0..<8 {
      let t_lo = if best_t - step < 0.0 { 0.0 } else { best_t - step }
      let t_hi = if best_t + step > 1.0 { 1.0 } else { best_t + step }
      let p_lo = self.point(t_lo)
      let d_lo = vec_sub(pt, p_lo)
      let d2_lo = vec_dot(d_lo, d_lo)
      if d2_lo < best_d2 {
        best_d2 = d2_lo
        best_t = t_lo
      }
      let p_hi = self.point(t_hi)
      let d_hi = vec_sub(pt, p_hi)
      let d2_hi = vec_dot(d_hi, d_hi)
      if d2_hi < best_d2 {
        best_d2 = d2_hi
        best_t = t_hi
      }
      step = step * 0.5
    }
    let nearest = self.point(best_t)
    let tang = self.dir(best_t)
    let rel = vec_sub(pt, nearest)
    let sign = if vec_cross(tang, rel) >= 0.0 { 1.0 } else { -1.0 }
    (best_d2.sqrt() * sign, best_t)
  }
}

///|
/// Extract closed edge contours from a `@model.Outline`.
pub fn contours_of(outline : @model.Outline) -> Array[Array[Edge]] {
  let contours : Array[Array[Edge]] = []
  let mut current : Array[Edge] = []
  let mut start = Vec2::of(0.0, 0.0)
  let mut pen = Vec2::of(0.0, 0.0)
  for cmd in outline.commands() {
    match cmd {
      MoveTo(p) => {
        if !current.is_empty() {
          contours.push(current)
          current = []
        }
        start = Vec2::of(p.x.to_double(), p.y.to_double())
        pen = start
      }
      LineTo(p) => {
        let next = Vec2::of(p.x.to_double(), p.y.to_double())
        if vec_len(vec_sub(next, pen)) > 1.0e-6 {
          current.push(Edge::line(pen, next))
        }
        pen = next
      }
      QuadTo(c, p) => {
        let ctrl = Vec2::of(c.x.to_double(), c.y.to_double())
        let next = Vec2::of(p.x.to_double(), p.y.to_double())
        current.push(Edge::quad(pen, ctrl, next))
        pen = next
      }
      CubicTo(c1, c2, p) => {
        let k1 = Vec2::of(c1.x.to_double(), c1.y.to_double())
        let k2 = Vec2::of(c2.x.to_double(), c2.y.to_double())
        let next = Vec2::of(p.x.to_double(), p.y.to_double())
        current.push(Edge::cubic(pen, k1, k2, next))
        pen = next
      }
      Close => {
        if vec_len(vec_sub(start, pen)) > 1.0e-6 {
          current.push(Edge::line(pen, start))
        }
        if !current.is_empty() {
          contours.push(current)
          current = []
        }
        pen = start
      }
    }
  }
  if !current.is_empty() {
    contours.push(current)
  }
  contours
}
