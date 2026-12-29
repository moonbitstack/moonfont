// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The Type 2 charstring stack machine state, primitives, and subroutine runner.
// Curve drawing, flex, and CFF2 variation blending live in `ops.mbt`.

///|
/// How deep a charstring may call subroutines. The Type 2 specification's own
/// ceiling is ten; a deeper chain is a damaged file.
pub let call_depth : Int32 = 10

///|
/// The most operators one glyph may run. A charstring's bytes bound its own
/// work, but a subroutine chain can revisit them, so the ceiling is explicit
/// rather than implied by the table size.
pub let ops_per_glyph : Int32 = 65_536

///|
priv struct Interp {
  font : Font
  gsubrs : Index
  lsubrs : Index
  mut stack : Array[Int32]
  /// The current point, in 16.16.
  mut x : Int32
  mut y : Int32
  /// Whether a contour is open and must be closed before a new one starts.
  mut open : Bool
  mut stems : Int32
  mut width_seen : Bool
  is_cff2 : Bool
  /// The axis values, in the font's own axis order.
  coords : Array[Int32]
  mut vsindex : Int32
  mut steps : Int32
  out : Array[@model.PathCommand]
}

///|
fn Interp::new(
  font : Font,
  gsubrs : Index,
  lsubrs : Index,
  coords : Array[Int32],
  is_cff2 : Bool,
  vsindex : Int32,
) -> Interp {
  {
    font,
    gsubrs,
    lsubrs,
    stack: [],
    x: 0,
    y: 0,
    open: false,
    stems: 0,
    width_seen: false,
    is_cff2,
    coords,
    vsindex,
    steps: 0,
    out: [],
  }
}

///|
fn Interp::push(self : Interp, value : Int32) -> Unit {
  self.stack.push(value)
}

///|
fn Interp::pop(self : Interp) -> Int32 raise @model.Refused {
  if self.stack.length() == 0 {
    raise @model.Malformed(at=0, got="an operator with an empty operand stack")
  }
  let value = self.stack[self.stack.length() - 1]
  self.stack = take_range(self.stack, 0, self.stack.length() - 1)
  value
}

///|
fn Interp::clear(self : Interp) -> Unit {
  self.stack = []
}

///|
fn Interp::take(
  self : Interp,
  count : Int32,
) -> Array[Int32] raise @model.Refused {
  if count < 0 || count > self.stack.length() {
    raise @model.Malformed(
      at=0,
      got="an operator wanting \{count} operands and finding \{self.stack.length()}",
    )
  }
  let start = self.stack.length() - count
  let values = take_range(self.stack, start, self.stack.length())
  self.stack = take_range(self.stack, 0, start)
  values
}

///|
/// Drop the leading operand when the operator's count says it is a glyph width
/// rather than a coordinate. Only the first stack-clearing operator of a
/// CFF 1 charstring may carry one.
fn Interp::strip_width(self : Interp, expected : Int32) -> Unit {
  if !self.is_cff2 && !self.width_seen && self.stack.length() == expected + 1 {
    self.stack = take_range(self.stack, 1, self.stack.length())
  }
  self.width_seen = true
}

///|
/// The same, for a stem operator, whose operand count is unbounded: a width is
/// present exactly when the count is odd.
fn Interp::strip_stem_width(self : Interp) -> Unit {
  if !self.is_cff2 && !self.width_seen && self.stack.length() % 2 == 1 {
    self.stack = take_range(self.stack, 1, self.stack.length())
  }
  self.width_seen = true
}

///|
fn Interp::emit(self : Interp, command : @model.PathCommand) -> Unit {
  self.out.push(command)
}

///|
/// Close the contour in progress, if any. Type 2 has no explicit closepath: a
/// contour ends at the next moveto or at the end of the charstring.
fn Interp::close(self : Interp) -> Unit {
  if self.open {
    self.emit(@model.Close)
    self.open = false
  }
}

///|
fn Interp::moveto(self : Interp, dx : Int32, dy : Int32) -> Unit {
  self.close()
  self.x += dx
  self.y += dy
  self.emit(@model.MoveTo(self.point()))
  self.open = true
}

///|
fn Interp::lineto(self : Interp, dx : Int32, dy : Int32) -> Unit {
  if !self.open {
    self.moveto(0, 0)
  }
  self.x += dx
  self.y += dy
  self.emit(@model.LineTo(self.point()))
}

///|
fn Interp::curveto(
  self : Interp,
  c1x : Int32,
  c1y : Int32,
  c2x : Int32,
  c2y : Int32,
  dx : Int32,
  dy : Int32,
) -> Unit {
  if !self.open {
    self.moveto(0, 0)
  }
  let c1 = @model.Point::of(self.scale(self.x + c1x), self.scale(self.y + c1y))
  let c2 = @model.Point::of(
    self.scale(self.x + c1x + c2x),
    self.scale(self.y + c1y + c2y),
  )
  self.x += c1x + c2x + dx
  self.y += c1y + c2y + dy
  self.emit(@model.CubicTo(c1, c2, self.point()))
}

///|
fn Interp::point(self : Interp) -> @model.Point {
  @model.Point::of(self.scale(self.x), self.scale(self.y))
}

///|
/// 16.16 glyph space to whole font units, through the font matrix.
fn Interp::scale(self : Interp, value : Int32) -> Int32 {
  let matrix = self.font.matrix_scale
  if matrix == 65536 {
    @wire.div_round(value.to_int64(), 65536)
  } else {
    @wire.div_round(value.to_int64() * matrix.to_int64(), 65536 * 65536)
  }
}

///|
/// A copy of `[start, end)` of an operand array.
fn take_range(
  values : Array[Int32],
  start : Int32,
  end : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for i in start..<end {
    out.push(values[i])
  }
  out
}

///|
fn bias(count : Int32) -> Int32 {
  if count < 1240 {
    107
  } else if count < 33900 {
    1131
  } else {
    32768
  }
}

///|
/// Run one charstring, drawing into the interpreter's command list.
fn Interp::run(
  self : Interp,
  code : BytesView,
  depth : Int32,
) -> Unit raise @model.Refused {
  if depth > call_depth {
    raise @model.Recursion(depth~)
  }
  let length = code.length()
  let mut at = 0
  while at < length {
    self.steps += 1
    if self.steps > ops_per_glyph {
      raise @model.OverLimit(limit=ops_per_glyph, got=self.steps)
    }
    let b0 = code[at].to_int()
    if b0 >= 32 || b0 == 28 {
      if b0 == 28 {
        if at + 3 > length {
          raise @model.Truncated(at~, want=3)
        }
        let value = (code[at + 1].to_int() << 8) | code[at + 2].to_int()
        self.push((if value >= 0x8000 { value - 0x10000 } else { value }) << 16)
        at += 3
      } else if b0 <= 246 {
        self.push((b0 - 139) << 16)
        at += 1
      } else if b0 <= 250 {
        if at + 2 > length {
          raise @model.Truncated(at~, want=2)
        }
        self.push(((b0 - 247) * 256 + code[at + 1].to_int() + 108) << 16)
        at += 2
      } else {
        if at + 2 > length {
          raise @model.Truncated(at~, want=2)
        }
        self.push((-(b0 - 251) * 256 - code[at + 1].to_int() - 108) << 16)
        at += 2
      }
    } else {
      at += 1
      let done = self.dispatch(b0, code, length, at, depth)
      if done.1 {
        return
      }
      at = done.0
    }
  }
}
