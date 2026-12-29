// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Chlumský MSDF edge coloring: detects sharp corners between adjacent contour
// edges and cycles RGB two-channel masks (`Yellow`, `Cyan`, `Magenta`) so that
// every sharp corner is preserved by the median of the three distance channels.

///|
fn is_corner(a : Vec2, b : Vec2, cross_threshold : Double) -> Bool {
  let na = vec_norm(a)
  let nb = vec_norm(b)
  vec_dot(na, nb) <= 0.0 || vec_cross(na, nb).abs() > cross_threshold
}

///|
fn next_color(prev : ColorMask) -> ColorMask {
  match prev {
    Cyan => Magenta
    Magenta => Yellow
    _ => Cyan
  }
}

///|
/// Assign MSDF RGB channel masks to every edge in `contours`.
/// `angle_threshold` is typically `3.0` radians (sin-based corner cutoff).
pub fn color_edges(
  contours : Array[Array[Edge]],
  cross_threshold~ : Double = 0.25,
) -> Unit {
  for contour in contours {
    let n = contour.length()
    if n == 0 {
      continue
    }
    if n == 1 {
      contour[0].color = White
      continue
    }
    let corners : Array[Int32] = []
    for i = 0; i < n; i = i + 1 {
      let prev = contour[(i + n - 1) % n]
      let cur = contour[i]
      if is_corner(prev.dir(1.0), cur.dir(0.0), cross_threshold) {
        corners.push(i)
      }
    }
    if corners.is_empty() {
      for e in contour {
        e.color = White
      }
    } else if corners.length() == 1 {
      let start = corners[0]
      let colors = [Magenta, White, Yellow]
      for k = 0; k < n; k = k + 1 {
        let c = colors[k * 3 / n]
        contour[(start + k) % n].color = c
      }
    } else {
      let mut cur_color = Cyan
      let first = corners[0]
      let mut next_idx = 1
      for k = 0; k < n; k = k + 1 {
        let idx = (first + k) % n
        if k > 0 && next_idx < corners.length() && idx == corners[next_idx] {
          cur_color = next_color(cur_color)
          next_idx = next_idx + 1
        }
        contour[idx].color = cur_color
      }
      // Ensure the wrap-around corner joins two distinct channel masks.
      let last_idx = (first + n - 1) % n
      if contour[last_idx].color == contour[first].color {
        contour[last_idx].color = next_color(contour[first].color)
      }
    }
  }
}
