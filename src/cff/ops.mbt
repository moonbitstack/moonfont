// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Type 2 / CFF2 charstring operator dispatch: path drawing, hint skipping,
// flex curves, escape arithmetic, and CFF2 `vsindex`/`blend` variation mixing.

///|
/// Execute one single-byte operator `b0`. Returns `(next_pos, finished)`.
fn Interp::dispatch(
  self : Interp,
  b0 : Int32,
  code : BytesView,
  length : Int32,
  start_at : Int32,
  depth : Int32,
) -> (Int32, Bool) raise @model.Refused {
  let mut at = start_at
  match b0 {
    1 | 18 => {
      self.strip_stem_width()
      self.stems += self.stack.length() / 2
      self.clear()
    }
    3 | 23 => {
      self.strip_stem_width()
      self.stems += self.stack.length() / 2
      self.clear()
    }
    19 | 20 => {
      self.strip_stem_width()
      self.stems += self.stack.length() / 2
      self.clear()
      let mask = (self.stems + 7) / 8
      if at + mask > length {
        raise @model.Truncated(at~, want=mask)
      }
      at += mask
    }
    21 => {
      self.strip_width(2)
      let args = self.take(2)
      self.moveto(args[0], args[1])
    }
    22 => {
      self.strip_width(1)
      let args = self.take(1)
      self.moveto(args[0], 0)
    }
    4 => {
      self.strip_width(1)
      let args = self.take(1)
      self.moveto(0, args[0])
    }
    5 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      while i + 1 < args.length() {
        self.lineto(args[i], args[i + 1])
        i += 2
      }
    }
    6 | 7 => {
      let vertical = b0 == 7
      let args = self.take(self.stack.length())
      for i in 0..<args.length() {
        let horizontal = if vertical { i % 2 == 1 } else { i % 2 == 0 }
        if horizontal {
          self.lineto(args[i], 0)
        } else {
          self.lineto(0, args[i])
        }
      }
    }
    8 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      while i + 5 < args.length() {
        self.curveto(
          args[i],
          args[i + 1],
          args[i + 2],
          args[i + 3],
          args[i + 4],
          args[i + 5],
        )
        i += 6
      }
    }
    24 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      while i + 5 < args.length() - 2 {
        self.curveto(
          args[i],
          args[i + 1],
          args[i + 2],
          args[i + 3],
          args[i + 4],
          args[i + 5],
        )
        i += 6
      }
      if i + 1 < args.length() {
        self.lineto(args[i], args[i + 1])
      }
    }
    25 => {
      let args = self.take(self.stack.length())
      let lines = if args.length() >= 6 { (args.length() - 6) / 2 } else { 0 }
      for k in 0..<lines {
        self.lineto(args[k * 2], args[k * 2 + 1])
      }
      let start = lines * 2
      if start + 5 < args.length() {
        self.curveto(
          args[start],
          args[start + 1],
          args[start + 2],
          args[start + 3],
          args[start + 4],
          args[start + 5],
        )
      }
    }
    26 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      let mut lead = 0
      if args.length() % 4 == 1 {
        lead = args[0]
        i = 1
      }
      while i + 3 < args.length() {
        self.curveto(lead, args[i], args[i + 1], args[i + 2], 0, args[i + 3])
        lead = 0
        i += 4
      }
    }
    27 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      let mut lead = 0
      if args.length() % 4 == 1 {
        lead = args[0]
        i = 1
      }
      while i + 3 < args.length() {
        self.curveto(args[i], lead, args[i + 1], args[i + 2], args[i + 3], 0)
        lead = 0
        i += 4
      }
    }
    30 | 31 => {
      let args = self.take(self.stack.length())
      let mut i = 0
      let mut horizontal = b0 == 31
      while i + 3 < args.length() {
        let last = i + 4 == args.length() - 1
        if horizontal {
          let dx3 = if last { args[i + 4] } else { 0 }
          self.curveto(args[i], 0, args[i + 1], args[i + 2], dx3, args[i + 3])
        } else {
          let dy3 = if last { args[i + 4] } else { 0 }
          self.curveto(0, args[i], args[i + 1], args[i + 2], args[i + 3], dy3)
        }
        i += if last { 5 } else { 4 }
        horizontal = !horizontal
      }
    }
    10 | 29 => {
      let raw = self.pop()
      let index = @wire.div_round(raw.to_int64(), 65536)
      let target = if b0 == 10 { self.lsubrs } else { self.gsubrs }
      let count = target.count()
      if count <= 0 {
        raise @model.Malformed(at~, got="a subroutine call with no subroutines")
      }
      let resolved = index + bias(count)
      if resolved < 0 || resolved >= count {
        raise @model.Malformed(at~, got="a subroutine index past the index")
      }
      self.run(target.item(resolved), depth + 1)
    }
    11 => return (at, true)
    14 => {
      if self.stack.length() >= 4 {
        raise @model.Unsupported(
          at~,
          got="a seac accent composition in endchar",
        )
      }
      self.strip_width(0)
      self.clear()
      self.close()
      return (at, true)
    }
    15 => {
      if !self.is_cff2 {
        raise @model.Unsupported(at~, got="a vsindex operator in CFF 1")
      }
      let raw = self.pop()
      self.vsindex = @wire.div_round(raw.to_int64(), 65536)
      self.clear()
    }
    16 => {
      if !self.is_cff2 {
        raise @model.Unsupported(at~, got="a blend operator in CFF 1")
      }
      self.blend(at)
    }
    12 => {
      if at >= length {
        raise @model.Truncated(at~, want=1)
      }
      let op = code[at].to_int()
      at += 1
      self.escape(op, at)
    }
    _ => raise @model.Unsupported(at=at - 1, got="charstring operator \{b0}")
  }
  (at, false)
}

///|
/// The operators behind the 12 prefix: the flex family and arithmetic.
fn Interp::escape(
  self : Interp,
  op : Int32,
  at : Int32,
) -> Unit raise @model.Refused {
  match op {
    34 => {
      let args = self.take(7)
      self.flex(args[0], 0, args[1], args[2], args[3], 0)
      self.flex(args[4], 0, args[5], -args[2], args[6], 0)
    }
    35 => {
      let args = self.take(13)
      self.flex(args[0], args[1], args[2], args[3], args[4], args[5])
      self.flex(args[6], args[7], args[8], args[9], args[10], args[11])
    }
    36 => {
      let args = self.take(9)
      self.flex(args[0], args[1], args[2], args[3], args[4], 0)
      self.flex(
        args[5],
        0,
        args[6],
        args[7],
        args[8],
        -(args[1] + args[3] + args[7]),
      )
    }
    37 => {
      let args = self.take(11)
      let dx = args[0] + args[2] + args[4] + args[6] + args[8]
      let dy = args[1] + args[3] + args[5] + args[7] + args[9]
      if (if dx < 0 { -dx } else { dx }) > (if dy < 0 { -dy } else { dy }) {
        self.flex(args[0], args[1], args[2], args[3], args[4], args[5])
        self.flex(args[6], args[7], args[8], args[9], args[10], -dy)
      } else {
        self.flex(args[0], args[1], args[2], args[3], args[4], args[5])
        self.flex(args[6], args[7], args[8], args[9], -dx, args[10])
      }
    }
    9 => {
      let a = self.pop()
      self.push(if a < 0 { -a } else { a })
    }
    10 => {
      let b = self.pop()
      let a = self.pop()
      self.push(a + b)
    }
    11 => {
      let b = self.pop()
      let a = self.pop()
      self.push(a - b)
    }
    12 => {
      let b = self.pop()
      let a = self.pop()
      if b == 0 {
        raise @model.Malformed(at~, got="a division by zero in a charstring")
      }
      self.push(@wire.div_round(a.to_int64() * 65536, b.to_int64()))
    }
    14 => {
      let a = self.pop()
      self.push(-a)
    }
    24 => {
      let b = self.pop()
      let a = self.pop()
      self.push(@wire.div_round(a.to_int64() * b.to_int64(), 65536))
    }
    18 => {
      let _ = self.pop()
    }
    27 => {
      let a = self.pop()
      self.push(a)
      self.push(a)
    }
    28 => {
      let b = self.pop()
      let a = self.pop()
      self.push(b)
      self.push(a)
    }
    0 => ()
    _ =>
      raise @model.Unsupported(
        at=at - 2,
        got="charstring escape operator \{op}",
      )
  }
}

///|
fn Interp::flex(
  self : Interp,
  ax : Int32,
  ay : Int32,
  bx : Int32,
  by : Int32,
  cx : Int32,
  cy : Int32,
) -> Unit {
  self.curveto(ax, ay, bx, by, cx, cy)
}

///|
/// `blend` replaces a run of default operands with their value at the current
/// location.
fn Interp::blend(self : Interp, at : Int32) -> Unit raise @model.Refused {
  let raw = self.pop()
  let count = @wire.div_round(raw.to_int64(), 65536)
  let store = match self.font.var_store {
    Some(store) => store
    None => raise @model.Malformed(at~, got="a blend with no variation store")
  }
  let regions = store.region_count(self.vsindex)
  if count <= 0 || count > 513 {
    raise @model.Malformed(at~, got="a blend of \{count} values")
  }
  let needed = count * (regions + 1)
  if self.stack.length() < needed {
    raise @model.Malformed(at~, got="a blend with a short operand stack")
  }
  let start = self.stack.length() - needed
  let defaults = take_range(self.stack, start, start + count)
  let blended : Array[Int32] = []
  for i in 0..<count {
    let mut value = defaults[i]
    if regions > 0 {
      let deltas = take_range(
        self.stack,
        start + count + i * regions,
        start + count + (i + 1) * regions,
      )
      value += self.delta(deltas)
    }
    blended.push(value)
  }
  self.stack = take_range(self.stack, 0, start)
  for value in blended {
    self.push(value)
  }
}

///|
fn Interp::delta(self : Interp, deltas : Array[Int32]) -> Int32 {
  let store = match self.font.var_store {
    Some(store) => store
    None => return 0
  }
  store.blend(self.vsindex, deltas, self.coords)
}
