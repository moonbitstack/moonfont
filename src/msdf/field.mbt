// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Single-channel SDF, three-channel MSDF, and four-channel MTSDF grid
// generation with median reconstruction and 8-bit quantization.

///|
/// Return the median of three numbers (the core MSDF reconstruction operator).
pub fn median3(r : Double, g : Double, b : Double) -> Double {
  let lo = if r < g { r } else { g }
  let hi = if r > g { r } else { g }
  if b < lo {
    lo
  } else if b > hi {
    hi
  } else {
    b
  }
}

///|
/// Quantize a signed distance normalized by `range` into `[0, 255]`.
fn encode_dist(dist : Double, range : Double) -> Byte {
  let norm = if range <= 1.0e-12 { 0.5 } else { dist / range + 0.5 }
  let clamped = if norm < 0.0 { 0.0 } else if norm > 1.0 { 1.0 } else { norm }
  (clamped * 255.0 + 0.5).to_int().to_byte()
}

///|
/// A single-channel signed distance field (`SDF`), row-major `width * height`.
pub struct SdfGrid {
  width : Int32
  height : Int32
  range : Double
  samples : FixedArray[Byte]
}

///|
pub fn SdfGrid::at(self : SdfGrid, x : Int32, y : Int32) -> Int32 {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    0
  } else {
    self.samples[y * self.width + x].to_int()
  }
}

///|
/// A three-channel multi-channel signed distance field (`MSDF`), RGB interleaved.
pub struct MsdfGrid {
  width : Int32
  height : Int32
  range : Double
  samples : FixedArray[Byte]
}

///|
/// Sample `(r, g, b)` channels at `(x, y)` as integers in `0..255`.
pub fn MsdfGrid::rgb(
  self : MsdfGrid,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32) {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return (0, 0, 0)
  }
  let base = (y * self.width + x) * 3
  (
    self.samples[base].to_int(),
    self.samples[base + 1].to_int(),
    self.samples[base + 2].to_int(),
  )
}

///|
/// Reconstruct the effective coverage distance via `median3(r, g, b)`.
pub fn MsdfGrid::median_at(self : MsdfGrid, x : Int32, y : Int32) -> Int32 {
  let (r, g, b) = self.rgb(x, y)
  median3(r.to_double(), g.to_double(), b.to_double()).to_int()
}

///|
/// A four-channel `MTSDF` field (`R, G, B` MSDF + `A` true SDF).
pub struct MtsdfGrid {
  width : Int32
  height : Int32
  range : Double
  samples : FixedArray[Byte]
}

///|
/// Sample `(r, g, b, a)` channels at `(x, y)`.
pub fn MtsdfGrid::rgba(
  self : MtsdfGrid,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32, Int32) {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return (0, 0, 0, 0)
  }
  let base = (y * self.width + x) * 4
  (
    self.samples[base].to_int(),
    self.samples[base + 1].to_int(),
    self.samples[base + 2].to_int(),
    self.samples[base + 3].to_int(),
  )
}

///|
fn closest_distances(
  contours : Array[Array[Edge]],
  pt : Vec2,
) -> (Double, Double, Double, Double) {
  let mut min_r = 1.0e30
  let mut min_g = 1.0e30
  let mut min_b = 1.0e30
  let mut min_all = 1.0e30
  let mut best_r = -1.0e30
  let mut best_g = -1.0e30
  let mut best_b = -1.0e30
  let mut best_all = -1.0e30
  for contour in contours {
    for edge in contour {
      let (sd, _) = edge.signed_distance(pt)
      let ad = sd.abs()
      if ad < min_all {
        min_all = ad
        best_all = sd
      }
      if edge.color.has_r() && ad < min_r {
        min_r = ad
        best_r = sd
      }
      if edge.color.has_g() && ad < min_g {
        min_g = ad
        best_g = sd
      }
      if edge.color.has_b() && ad < min_b {
        min_b = ad
        best_b = sd
      }
    }
  }
  if best_r == -1.0e30 {
    best_r = best_all
  }
  if best_g == -1.0e30 {
    best_g = best_all
  }
  if best_b == -1.0e30 {
    best_b = best_all
  }
  (best_r, best_g, best_b, best_all)
}

///|
/// Generate a single-channel `SdfGrid` for `outline` mapped to `width x height`.
pub fn generate_sdf(
  outline : @model.Outline,
  width : Int32,
  height : Int32,
  range~ : Double = 4.0,
) -> SdfGrid {
  let contours = contours_of(outline)
  let samples = FixedArray::make(width * height, b'\x00')
  let b = outline.bounds()
  let bw = if b.width() > 0 { b.width().to_double() } else { 1.0 }
  let bh = if b.height() > 0 { b.height().to_double() } else { 1.0 }
  let ox = b.x_min.to_double()
  let oy = b.y_min.to_double()
  let dist_range = range *
    (if bw > bh { bw } else { bh }) /
    (if width > height { width } else { height }).to_double()
  for y = 0; y < height; y = y + 1 {
    let py = oy + (y.to_double() + 0.5) / height.to_double() * bh
    for x = 0; x < width; x = x + 1 {
      let px = ox + (x.to_double() + 0.5) / width.to_double() * bw
      let (_, _, _, sd) = closest_distances(contours, Vec2::of(px, py))
      samples[y * width + x] = encode_dist(sd, dist_range)
    }
  }
  { width, height, range, samples, }
}

///|
/// Generate a three-channel `MsdfGrid` preserving sharp corners via Chlumský coloring.
pub fn generate_msdf(
  outline : @model.Outline,
  width : Int32,
  height : Int32,
  range~ : Double = 4.0,
) -> MsdfGrid {
  let contours = contours_of(outline)
  color_edges(contours)
  let samples = FixedArray::make(width * height * 3, b'\x00')
  let b = outline.bounds()
  let bw = if b.width() > 0 { b.width().to_double() } else { 1.0 }
  let bh = if b.height() > 0 { b.height().to_double() } else { 1.0 }
  let ox = b.x_min.to_double()
  let oy = b.y_min.to_double()
  let dist_range = range *
    (if bw > bh { bw } else { bh }) /
    (if width > height { width } else { height }).to_double()
  for y = 0; y < height; y = y + 1 {
    let py = oy + (y.to_double() + 0.5) / height.to_double() * bh
    for x = 0; x < width; x = x + 1 {
      let px = ox + (x.to_double() + 0.5) / width.to_double() * bw
      let (r, g, bl, _) = closest_distances(contours, Vec2::of(px, py))
      let base = (y * width + x) * 3
      samples[base] = encode_dist(r, dist_range)
      samples[base + 1] = encode_dist(g, dist_range)
      samples[base + 2] = encode_dist(bl, dist_range)
    }
  }
  { width, height, range, samples, }
}

///|
/// Generate a four-channel `MtsdfGrid` (`RGB` MSDF + `A` true SDF).
pub fn generate_mtsdf(
  outline : @model.Outline,
  width : Int32,
  height : Int32,
  range~ : Double = 4.0,
) -> MtsdfGrid {
  let contours = contours_of(outline)
  color_edges(contours)
  let samples = FixedArray::make(width * height * 4, b'\x00')
  let b = outline.bounds()
  let bw = if b.width() > 0 { b.width().to_double() } else { 1.0 }
  let bh = if b.height() > 0 { b.height().to_double() } else { 1.0 }
  let ox = b.x_min.to_double()
  let oy = b.y_min.to_double()
  let dist_range = range *
    (if bw > bh { bw } else { bh }) /
    (if width > height { width } else { height }).to_double()
  for y = 0; y < height; y = y + 1 {
    let py = oy + (y.to_double() + 0.5) / height.to_double() * bh
    for x = 0; x < width; x = x + 1 {
      let px = ox + (x.to_double() + 0.5) / width.to_double() * bw
      let (r, g, bl, sd) = closest_distances(contours, Vec2::of(px, py))
      let base = (y * width + x) * 4
      samples[base] = encode_dist(r, dist_range)
      samples[base + 1] = encode_dist(g, dist_range)
      samples[base + 2] = encode_dist(bl, dist_range)
      samples[base + 3] = encode_dist(sd, dist_range)
    }
  }
  { width, height, range, samples, }
}
