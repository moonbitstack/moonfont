// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// WOFF2 glyph bounding-box resolution, SFNT glyph record writers, triplet
// coordinate decoding, and `hmtx` reconstruction helpers.

///|
fn has_box(bitmap : BytesView, glyph : Int32) -> Bool {
  let at = (glyph >> 5) * 4 + ((glyph & 31) >> 3)
  if at < 0 || at >= bitmap.length() {
    false
  } else {
    (bitmap[at].to_int() & (0x80 >> (glyph & 7).to_int())) != 0
  }
}

///|
/// The box of a simple glyph from its points: what the transform leaves out
/// when the box is exactly what the outline implies.
fn measure(simple : Simple) -> Array[Int32] {
  let mut x_min = 0
  let mut y_min = 0
  let mut x_max = 0
  let mut y_max = 0
  if simple.xs.length() > 0 {
    x_min = simple.xs[0]
    x_max = simple.xs[0]
    y_min = simple.ys[0]
    y_max = simple.ys[0]
  }
  for i in 0..<simple.xs.length() {
    if simple.xs[i] < x_min {
      x_min = simple.xs[i]
    }
    if simple.xs[i] > x_max {
      x_max = simple.xs[i]
    }
    if simple.ys[i] < y_min {
      y_min = simple.ys[i]
    }
    if simple.ys[i] > y_max {
      y_max = simple.ys[i]
    }
  }
  [x_min, y_min, x_max, y_max]
}

///|
/// Fill in the boxes a composite glyph left out, from the boxes of the glyphs
/// it is built from. A component may name a glyph that comes later, so this
/// repeats until nothing changes.
fn resolve_boxes(
  decoded : Array[Decoded],
  num_glyphs : Int32,
) -> Array[Array[Int32]] {
  let boxes : Array[Array[Int32]?] = []
  for i in 0..<num_glyphs {
    boxes.push(
      match decoded[i] {
        Blank => Some([0, 0, 0, 0])
        Draw(simple) =>
          match simple.bbox {
            Some(box) => Some(box)
            None => Some(measure(simple))
          }
        Combine(composite) => composite.bbox
      },
    )
  }
  let mut changed = true
  let mut rounds = 0
  while changed && rounds <= num_glyphs {
    changed = false
    rounds += 1
    for i in 0..<num_glyphs {
      if boxes[i] is None {
        match decoded[i] {
          Combine(composite) => {
            let mut box : Array[Int32]? = None
            let mut complete = true
            for component in composite.components {
              if component.glyph < 0 || component.glyph >= num_glyphs {
                complete = false
              } else {
                match boxes[component.glyph] {
                  Some(child) => {
                    let candidate = place(child, component)
                    box = Some(
                      match box {
                        Some(existing) => unite(existing, candidate)
                        None => candidate
                      },
                    )
                  }
                  None => complete = false
                }
              }
            }
            if complete {
              boxes[i] = box
              changed = true
            }
          }
          _ => ()
        }
      }
    }
  }
  let out : Array[Array[Int32]] = []
  for i in 0..<num_glyphs {
    out.push(
      match boxes[i] {
        Some(box) => box
        None => [0, 0, 0, 0]
      },
    )
  }
  out
}

///|
/// One component's box in the parent glyph's coordinates.
fn place(child : Array[Int32], component : Component) -> Array[Int32] {
  let corners = [
    (child[0], child[1]),
    (child[2], child[1]),
    (child[0], child[3]),
    (child[2], child[3]),
  ]
  let mut x_min = 0
  let mut y_min = 0
  let mut x_max = 0
  let mut y_max = 0
  let mut first = true
  for corner in corners {
    let (x, y) = corner
    let nx = @wire.div_round(
        x.to_int64() * component.a.to_int64() +
        y.to_int64() * component.c.to_int64(),
        16384,
      ) +
      component.dx
    let ny = @wire.div_round(
        x.to_int64() * component.b.to_int64() +
        y.to_int64() * component.d.to_int64(),
        16384,
      ) +
      component.dy
    if first {
      x_min = nx
      x_max = nx
      y_min = ny
      y_max = ny
      first = false
    } else {
      if nx < x_min {
        x_min = nx
      }
      if nx > x_max {
        x_max = nx
      }
      if ny < y_min {
        y_min = ny
      }
      if ny > y_max {
        y_max = ny
      }
    }
  }
  [x_min, y_min, x_max, y_max]
}

///|
fn unite(a : Array[Int32], b : Array[Int32]) -> Array[Int32] {
  [
    if a[0] < b[0] {
      a[0]
    } else {
      b[0]
    },
    if a[1] < b[1] {
      a[1]
    } else {
      b[1]
    },
    if a[2] > b[2] {
      a[2]
    } else {
      b[2]
    },
    if a[3] > b[3] {
      a[3]
    } else {
      b[3]
    },
  ]
}

///|
/// One glyph record: the header, the contour ends, the instructions, then flags
/// and 16-bit coordinate deltas.
fn write_simple(
  writer : @wire.Writer,
  simple : Simple,
  box : Array[Int32],
) -> Unit {
  writer.i16(simple.contours.length())
  writer.i16(box[0])
  writer.i16(box[1])
  writer.i16(box[2])
  writer.i16(box[3])
  for end in simple.contours {
    writer.u16(end)
  }
  writer.u16(simple.instructions.length())
  writer.bytes(simple.instructions)
  for on in simple.on_curve {
    writer.byte(if on { 0x01 } else { 0x00 })
  }
  let mut previous = 0
  for x in simple.xs {
    writer.i16(x - previous)
    previous = x
  }
  previous = 0
  for y in simple.ys {
    writer.i16(y - previous)
    previous = y
  }
}

///|
fn write_composite(
  writer : @wire.Writer,
  composite : Composite,
  box : Array[Int32],
) -> Unit {
  writer.i16(-1)
  writer.i16(box[0])
  writer.i16(box[1])
  writer.i16(box[2])
  writer.i16(box[3])
  for byte in composite.raw {
    writer.byte(byte.to_int())
  }
}

///|
/// One triplet: how far this point sits from the one before, in one of the
/// seven width and sign combinations the format defines.
fn read_triplet(
  flag : Int32,
  stream : Stream,
) -> (Int32, Int32) raise @model.Refused {
  if flag < 10 {
    (0, with_sign(flag, ((flag & 14) << 7) + stream.u8()))
  } else if flag < 20 {
    (with_sign(flag, (((flag - 10) & 14) << 7) + stream.u8()), 0)
  } else if flag < 84 {
    let b0 = flag - 20
    let b1 = stream.u8()
    (
      with_sign(flag, 1 + (b0 & 0x30) + (b1 >> 4)),
      with_sign(flag >> 1, 1 + ((b0 & 0x0C) << 2) + (b1 & 0x0F)),
    )
  } else if flag < 120 {
    let b0 = flag - 84
    let x = with_sign(flag, 1 + ((b0 / 12) << 8) + stream.u8())
    let y = with_sign(flag >> 1, 1 + ((b0 % 12) >> 2 << 8) + stream.u8())
    (x, y)
  } else if flag < 124 {
    let b1 = stream.u8()
    let b2 = stream.u8()
    let b3 = stream.u8()
    (
      with_sign(flag, (b1 << 4) + (b2 >> 4)),
      with_sign(flag >> 1, ((b2 & 0x0F) << 8) + b3),
    )
  } else {
    let b1 = stream.u8()
    let b2 = stream.u8()
    let b3 = stream.u8()
    let b4 = stream.u8()
    let b5 = stream.u8()
    (
      with_sign(flag, (b1 << 12) + (b2 << 4) + (b3 >> 4)),
      with_sign(flag >> 1, ((b3 & 0x0F) << 16) + (b4 << 8) + b5),
    )
  }
}

///|
fn with_sign(flag : Int32, value : Int32) -> Int32 {
  if (flag & 1) != 0 {
    value
  } else {
    -value
  }
}

///|
/// Rebuild `hmtx`: the advance widths are stored, the side bearings are
/// re-derived from the glyph boxes the way the transform derived them.
fn rebuild_hmtx(
  data : BytesView,
  number_of_h_metrics : Int32,
  x_mins : Array[Int32],
) -> Bytes {
  let stream = Stream::new(data)
  let format = stream.u8() catch { _ => 0 }
  let metrics = if number_of_h_metrics <= 0 { 0 } else { number_of_h_metrics }
  let advances : Array[Int32] = []
  for _ in 0..<metrics {
    advances.push(stream.u16() catch { _ => 0 })
  }
  let glyph_count = x_mins.length()
  let side_bearings : Array[Int32] = []
  for i in 0..<glyph_count {
    let derived = if i < glyph_count { x_mins[i] } else { 0 }
    let value = if (format & 0x03) == 0 {
      derived
    } else if (format & 0x03) == 1 {
      stream.u8() catch {
        _ => 0
      }
    } else if (format & 0x03) == 2 {
      if i < metrics {
        stream.i16() catch {
          _ => 0
        }
      } else {
        stream.u8() catch {
          _ => 0
        }
      }
    } else {
      stream.i16() catch {
        _ => 0
      }
    }
    side_bearings.push(
      if (format & 0x03) == 1 || ((format & 0x03) == 2 && i >= metrics) {
        if value >= 0x80 {
          value - 0x100
        } else {
          value
        }
      } else {
        value
      },
    )
  }
  let writer = @wire.Writer::new()
  for i in 0..<metrics {
    writer.u16(if i < advances.length() { advances[i] } else { 0 })
    writer.i16(if i < side_bearings.length() { side_bearings[i] } else { 0 })
  }
  for i in metrics..<glyph_count {
    writer.i16(if i < side_bearings.length() { side_bearings[i] } else { 0 })
  }
  writer.to_bytes()
}
