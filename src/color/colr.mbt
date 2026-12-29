// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `COLR` v0 layer list and `COLR` v1 DAG paint graph parser with
// cycle-guarded traversal preventing malicious self-referencing paint nodes.

///|
/// Parsed OpenType `COLR` table supporting both v0 layer stacks and v1 paint DAGs.
pub struct Colr {
  version : Int32
  data : BytesView
  v0_bases : Map[Int32, (Int32, Int32)]
  v0_layers : Array[Layer]
  v1_bases : Map[Int32, Int32]
  v1_layers_offset : Int32
  v1_layers_count : Int32
}

///|
pub fn Colr::empty() -> Colr {
  {
    version: 0,
    data: b""[:],
    v0_bases: Map([]),
    v0_layers: [],
    v1_bases: Map([]),
    v1_layers_offset: 0,
    v1_layers_count: 0,
  }
}

///|
fn extend_of(raw : Int32) -> Extend {
  if raw == 1 {
    Repeat
  } else if raw == 2 {
    Reflect
  } else {
    Pad
  }
}

///|
fn read_offset24(cursor : @wire.Cursor) -> Int32 raise @model.Refused {
  let b0 = cursor.u8()
  let b1 = cursor.u8()
  let b2 = cursor.u8()
  (b0 << 16) | (b1 << 8) | b2
}

///|
/// Parse a `COLR` v0 or v1 table from `cursor`.
pub fn Colr::parse(
  cursor : @wire.Cursor,
  limits : @model.Limits,
) -> Colr raise @model.Refused {
  ignore(limits)
  let data = cursor.all()
  cursor.seek(0)
  let version = cursor.u16()
  if version != 0 && version != 1 {
    raise @model.Unsupported(at=0, got="COLR version \{version}")
  }
  let num_base_v0 = cursor.u16()
  let base_v0_off = cursor.u32()
  let layer_v0_off = cursor.u32()
  let num_layers_v0 = cursor.u16()
  let v0_bases : Map[Int32, (Int32, Int32)] = Map([])
  if num_base_v0 > 0 && base_v0_off > 0 {
    cursor.seek(base_v0_off)
    for _ in 0..<num_base_v0 {
      let gid = cursor.u16()
      let first = cursor.u16()
      let count = cursor.u16()
      v0_bases[gid] = (first, count)
    }
  }
  let v0_layers : Array[Layer] = []
  if num_layers_v0 > 0 && layer_v0_off > 0 {
    cursor.seek(layer_v0_off)
    for _ in 0..<num_layers_v0 {
      let glyph_id = cursor.u16()
      let palette_index = cursor.u16()
      v0_layers.push({ glyph_id, palette_index, })
    }
  }
  let v1_bases : Map[Int32, Int32] = Map([])
  let mut v1_layers_offset = 0
  let mut v1_layers_count = 0
  if version == 1 && data.length() >= 34 {
    cursor.seek(14)
    let base_v1_off = cursor.u32()
    let layer_v1_off = cursor.u32()
    if base_v1_off > 0 {
      cursor.seek(base_v1_off)
      let num_records = cursor.u32()
      for _ in 0..<num_records {
        let gid = cursor.u16()
        let paint_off = cursor.u32()
        if paint_off > 0 {
          v1_bases[gid] = base_v1_off + paint_off
        }
      }
    }
    if layer_v1_off > 0 && layer_v1_off + 4 <= data.length() {
      cursor.seek(layer_v1_off)
      v1_layers_count = cursor.u32()
      v1_layers_offset = layer_v1_off + 4
    }
  }
  {
    version,
    data,
    v0_bases,
    v0_layers,
    v1_bases,
    v1_layers_offset,
    v1_layers_count,
  }
}

///|
/// Return `COLRv0` flat color layers for `glyph_id`.
pub fn Colr::layers_v0(self : Colr, glyph_id : Int32) -> Array[Layer] {
  match self.v0_bases.get(glyph_id) {
    Some((first, count)) => {
      let out : Array[Layer] = []
      for i = 0; i < count; i = i + 1 {
        let idx = first + i
        if idx >= 0 && idx < self.v0_layers.length() {
          out.push(self.v0_layers[idx])
        }
      }
      out
    }
    None => []
  }
}

///|
fn parse_color_line(
  data : BytesView,
  at : Int32,
) -> (Extend, Array[ColorStop]) raise @model.Refused {
  let cursor = @wire.Cursor::at(data, at)
  let spread = extend_of(cursor.u8())
  let count = cursor.u16()
  let stops : Array[ColorStop] = []
  for _ in 0..<count {
    let stop_offset = cursor.i16()
    let palette_index = cursor.u16()
    let alpha = cursor.i16()
    stops.push({ stop_offset, palette_index, alpha, })
  }
  (spread, stops)
}

///|
/// Decode a `COLRv1` paint graph starting at `glyph_id`, raising
/// `Refused::Recursion` if a cycle or excessive depth is detected.
pub fn Colr::paint_v1(
  self : Colr,
  glyph_id : Int32,
  max_depth~ : Int32 = 32,
) -> Paint? raise @model.Refused {
  match self.v1_bases.get(glyph_id) {
    Some(off) => {
      let visited : Map[Int32, Bool] = Map([])
      Some(self.decode_paint(off, 0, max_depth, visited))
    }
    None => None
  }
}

///|
fn Colr::decode_paint(
  self : Colr,
  offset : Int32,
  depth : Int32,
  max_depth : Int32,
  visited : Map[Int32, Bool],
) -> Paint raise @model.Refused {
  if depth > max_depth || visited.contains(offset) {
    raise @model.Recursion(depth~)
  }
  visited[offset] = true
  let cursor = @wire.Cursor::at(self.data, offset)
  let fmt = cursor.u8()
  let result : Paint = match fmt {
    1 => {
      let num = cursor.u8()
      let first = cursor.u32()
      let children : Array[Paint] = []
      for i = 0; i < num; i = i + 1 {
        let idx = first + i
        if idx >= 0 && idx < self.v1_layers_count {
          let lc = @wire.Cursor::at(self.data, self.v1_layers_offset + idx * 4)
          let p_off = lc.u32()
          children.push(
            self.decode_paint(
              self.v1_layers_offset - 4 + p_off,
              depth + 1,
              max_depth,
              visited,
            ),
          )
        }
      }
      ColrLayers(children)
    }
    2 => {
      let palette_index = cursor.u16()
      let alpha = cursor.i16()
      Solid(palette_index~, alpha~)
    }
    4 => {
      let cl_off = read_offset24(cursor)
      let x0 = cursor.i16()
      let y0 = cursor.i16()
      let x1 = cursor.i16()
      let y1 = cursor.i16()
      let x2 = cursor.i16()
      let y2 = cursor.i16()
      let (spread, stops) = parse_color_line(self.data, offset + cl_off)
      LinearGradient(x0~, y0~, x1~, y1~, x2~, y2~, spread~, stops~)
    }
    6 => {
      let cl_off = read_offset24(cursor)
      let x0 = cursor.i16()
      let y0 = cursor.i16()
      let r0 = cursor.u16()
      let x1 = cursor.i16()
      let y1 = cursor.i16()
      let r1 = cursor.u16()
      let (spread, stops) = parse_color_line(self.data, offset + cl_off)
      RadialGradient(x0~, y0~, r0~, x1~, y1~, r1~, spread~, stops~)
    }
    8 => {
      let cl_off = read_offset24(cursor)
      let cx = cursor.i16()
      let cy = cursor.i16()
      let start_angle = cursor.i16()
      let end_angle = cursor.i16()
      let (spread, stops) = parse_color_line(self.data, offset + cl_off)
      SweepGradient(cx~, cy~, start_angle~, end_angle~, spread~, stops~)
    }
    10 => {
      let p_off = read_offset24(cursor)
      let gid = cursor.u16()
      Glyph(
        glyph_id=gid,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    11 => {
      let gid = cursor.u16()
      ColrGlyph(glyph_id=gid)
    }
    12 => {
      let p_off = read_offset24(cursor)
      let mat_off = read_offset24(cursor)
      let mc = @wire.Cursor::at(self.data, offset + mat_off)
      let xx = mc.u32()
      let yx = mc.u32()
      let xy = mc.u32()
      let yy = mc.u32()
      let dx = mc.u32()
      let dy = mc.u32()
      Transform(
        xx~,
        yx~,
        xy~,
        yy~,
        dx~,
        dy~,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    14 => {
      let p_off = read_offset24(cursor)
      let dx = cursor.i16()
      let dy = cursor.i16()
      Translate(
        dx~,
        dy~,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    16 => {
      let p_off = read_offset24(cursor)
      let sx = cursor.i16()
      let sy = cursor.i16()
      Scale(
        sx~,
        sy~,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    24 => {
      let p_off = read_offset24(cursor)
      let angle = cursor.i16()
      Rotate(
        angle~,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    28 => {
      let p_off = read_offset24(cursor)
      let x_skew = cursor.i16()
      let y_skew = cursor.i16()
      Skew(
        x_skew~,
        y_skew~,
        paint=self.decode_paint(offset + p_off, depth + 1, max_depth, visited),
      )
    }
    32 => {
      let src_off = read_offset24(cursor)
      let mode = cursor.u8()
      let dst_off = read_offset24(cursor)
      let source = self.decode_paint(
        offset + src_off,
        depth + 1,
        max_depth,
        visited,
      )
      let backdrop = self.decode_paint(
        offset + dst_off,
        depth + 1,
        max_depth,
        visited,
      )
      Composite(mode~, source~, backdrop~)
    }
    _ => Unsupported(format=fmt)
  }
  visited.remove(offset)
  result
}
