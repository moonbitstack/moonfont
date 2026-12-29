// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The two transforms WOFF 2 applies to TrueType data. `glyf` is split into
// seven streams so that point counts, flags, coordinates and boxes compress
// separately; rebuilding it means walking a triplet encoding, then writing an
// ordinary glyph record. `loca` is not stored at all when `glyf` is
// transformed, and `hmtx` drops the side bearings that the glyph boxes already
// imply.

///|
/// One simple glyph, decoded but not yet written back.
priv struct Simple {
  contours : Array[Int32]
  xs : Array[Int32]
  ys : Array[Int32]
  on_curve : Array[Bool]
  instructions : BytesView
  bbox : Array[Int32]?
}

///|
/// One component of a composite glyph.
priv struct Component {
  glyph : Int32
  dx : Int32
  dy : Int32
  a : Int32
  b : Int32
  c : Int32
  d : Int32
}

///|
/// One composite glyph: the component bytes exactly as they arrive, plus what
/// is needed to derive a box when the transform omitted it.
priv struct Composite {
  raw : Array[Byte]
  components : Array[Component]
  bbox : Array[Int32]?
}

///|
/// A decoded glyph, before its box is known for certain.
priv enum Decoded {
  Blank
  Draw(Simple)
  Combine(Composite)
}

///|
/// Rebuild `glyf` and `loca` from the transformed table. Also returns each
/// glyph's `xMin`, which the `hmtx` transform needs.
fn rebuild_glyf(
  data : BytesView,
  limits : @model.Limits,
) -> (Bytes, Bytes, Array[Int32]) raise @model.Refused {
  let header = Stream::new(data)
  let version = header.u16()
  if version != 0 {
    raise @model.Unsupported(at=0, got="a transformed glyf version \{version}")
  }
  let option_flags = header.u16()
  let num_glyphs = header.u16()
  let index_format = header.u16()
  limits.check_glyphs(num_glyphs)
  let n_contour_size = header.u32()
  let n_points_size = header.u32()
  let flag_size = header.u32()
  let glyph_size = header.u32()
  let composite_size = header.u32()
  let bbox_size = header.u32()
  let instruction_size = header.u32()
  let mut at = 36
  let n_contour_at = at
  at += n_contour_size
  let n_points_at = at
  at += n_points_size
  let flag_at = at
  at += flag_size
  let glyph_at = at
  at += glyph_size
  let composite_at = at
  at += composite_size
  let bbox_at = at
  at += bbox_size
  let instruction_at = at
  at += instruction_size
  if at > data.length() {
    raise @model.Truncated(at=data.length(), want=at - data.length())
  }
  if (option_flags & 0x0001) != 0 {
    at += (num_glyphs + 7) / 8
  }
  if at != data.length() {
    raise @model.Malformed(
      at=data.length(),
      got="a transformed glyf of \{data.length()} bytes",
    )
  }
  let n_contour = Stream::new(
    data.clamped_view(start=n_contour_at, end=n_contour_at + n_contour_size),
  )
  let n_points = Stream::new(
    data.clamped_view(start=n_points_at, end=n_points_at + n_points_size),
  )
  let flags = Stream::new(
    data.clamped_view(start=flag_at, end=flag_at + flag_size),
  )
  let glyphs = Stream::new(
    data.clamped_view(start=glyph_at, end=glyph_at + glyph_size),
  )
  let composites = Stream::new(
    data.clamped_view(start=composite_at, end=composite_at + composite_size),
  )
  let bbox_bitmap_size = ((num_glyphs + 31) >> 5) * 4
  if bbox_bitmap_size > bbox_size {
    raise @model.Malformed(at=bbox_at, got="a short bounding-box bitmap")
  }
  let bbox_bitmap = data.clamped_view(
    start=bbox_at,
    end=bbox_at + bbox_bitmap_size,
  )
  let boxes = Stream::new(
    data.clamped_view(start=bbox_at + bbox_bitmap_size, end=bbox_at + bbox_size),
  )
  let instructions = Stream::new(
    data.clamped_view(
      start=instruction_at,
      end=instruction_at + instruction_size,
    ),
  )
  let decoded : Array[Decoded] = []
  for glyph in 0..<num_glyphs {
    let contours = n_contour.i16()
    let explicit = if has_box(bbox_bitmap, glyph) {
      Some([boxes.i16(), boxes.i16(), boxes.i16(), boxes.i16()])
    } else {
      None
    }
    if contours == 0 {
      decoded.push(Blank)
    } else if contours > 0 {
      let ends : Array[Int32] = []
      let mut points = 0
      for _ in 0..<contours {
        let count = read_255(n_points)
        points += count
        ends.push(points - 1)
      }
      limits.check_outline(points, contours)
      let xs : Array[Int32] = []
      let ys : Array[Int32] = []
      let on_curve : Array[Bool] = []
      let mut x = 0
      let mut y = 0
      for _ in 0..<points {
        let flag = flags.u8()
        on_curve.push((flag & 0x80) == 0)
        let (dx, dy) = read_triplet(flag & 0x7F, glyphs)
        x += dx
        y += dy
        xs.push(x)
        ys.push(y)
      }
      let length = read_255(glyphs)
      let body = instructions.take(length)
      decoded.push(
        Draw({
          contours: ends,
          xs,
          ys,
          on_curve,
          instructions: body,
          bbox: explicit,
        }),
      )
    } else {
      let raw : Array[Byte] = []
      let components : Array[Component] = []
      let mut more = true
      let mut wants_instructions = false
      while more {
        let record = composites
        let flags_at = record.pos
        let component_flags = record.u16()
        let glyph_index = record.u16()
        if (component_flags & 0x0100) != 0 {
          wants_instructions = true
        }
        let words = (component_flags & 0x0001) != 0
        let dx = if words { record.i16() } else { record.i8() }
        let dy = if words { record.i16() } else { record.i8() }
        let mut a = 16384
        let mut b = 0
        let mut c = 0
        let mut d = 16384
        if (component_flags & 0x0008) != 0 {
          a = record.i16()
          d = a
        } else if (component_flags & 0x0040) != 0 {
          a = record.i16()
          d = record.i16()
        } else if (component_flags & 0x0080) != 0 {
          a = record.i16()
          b = record.i16()
          c = record.i16()
          d = record.i16()
        }
        for k in flags_at..<record.pos {
          raw.push(composites.data[k])
        }
        components.push({ glyph: glyph_index, dx, dy, a, b, c, d, })
        limits.check_composites(components.length())
        more = (component_flags & 0x0020) != 0
      }
      if wants_instructions {
        let length = read_255(glyphs)
        let body = instructions.take(length)
        raw.push((length >> 8).to_byte())
        raw.push(length.to_byte())
        for k in 0..<body.length() {
          raw.push(body[k])
        }
      }
      decoded.push(Combine({ raw, components, bbox: explicit, }))
    }
  }
  let boxes = resolve_boxes(decoded, num_glyphs)
  let glyph_writer = @wire.Writer::new()
  let offsets : Array[Int32] = []
  let x_mins : Array[Int32] = []
  for glyph in 0..<num_glyphs {
    offsets.push(glyph_writer.length())
    let box = boxes[glyph]
    x_mins.push(box[0])
    match decoded[glyph] {
      Blank => ()
      Draw(simple) => write_simple(glyph_writer, simple, box)
      Combine(composite) => write_composite(glyph_writer, composite, box)
    }
    glyph_writer.align(4)
  }
  offsets.push(glyph_writer.length())
  let loca_writer = @wire.Writer::new()
  if index_format == 0 {
    for offset in offsets {
      loca_writer.u16(offset / 2)
    }
  } else {
    for offset in offsets {
      loca_writer.u32(offset)
    }
  }
  (glyph_writer.to_bytes(), loca_writer.to_bytes(), x_mins)
}
