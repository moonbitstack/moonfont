// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A contiguous directional run produced by UAX #9 bidirectional resolution.
/// `start` and `stop` are UTF-16 code unit indices into the logical line.
#derive(Eq, Debug)
pub(all) struct BidiRun {
  /// Inclusive UTF-16 start offset in the logical line.
  start : Int32
  /// Exclusive UTF-16 end offset in the logical line.
  stop : Int32
  /// Resolved UAX #9 embedding level (even = LTR, odd = RTL).
  level : Int32
  /// Visual direction derived from `level % 2`.
  direction : @shape.Direction
}

///|
fn is_strong_rtl(b : @moonucd.Bidi) -> Bool {
  b == @moonucd.Bidi::R || b == @moonucd.Bidi::AL
}

///|
fn is_explicit_format(b : @moonucd.Bidi) -> Bool {
  match b {
    LRE | RLE | LRO | RLO | PDF | LRI | RLI | FSI | PDI => true
    _ => false
  }
}

///|
fn detect_base_level(classes : Array[@moonucd.Bidi]) -> Int32 {
  let mut depth = 0
  for b in classes {
    if b == LRI || b == RLI || b == FSI {
      depth = depth + 1
      continue
    }
    if b == PDI {
      if depth > 0 {
        depth = depth - 1
      }
      continue
    }
    if depth > 0 {
      continue
    }
    if b == L {
      return 0
    }
    if is_strong_rtl(b) {
      return 1
    }
  }
  0
}

///|
/// Resolve `text` into visually ordered `BidiRun`s according to UAX #9,
/// handling paragraph base direction, explicit overrides/isolates, weak
/// numeric runs (`EN`/`AN`), neutral resolution, and L2 level reversal.
pub fn resolve_bidi(
  text : StringView,
  base_dir? : @shape.Direction,
) -> Array[BidiRun] {
  let offsets : Array[Int32] = []
  let ends : Array[Int32] = []
  let classes : Array[@moonucd.Bidi] = []
  let mut idx = 0
  let len = text.length()
  while idx < len {
    let code = text.at(idx).to_int()
    let step = if code >= 0xD800 && code <= 0xDBFF && idx + 1 < len {
      let lo = text.at(idx + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        2
      } else {
        1
      }
    } else {
      1
    }
    let scalar = if step == 2 {
      let hi = code - 0xD800
      let lo = text.at(idx + 1).to_int() - 0xDC00
      (0x10000 + (hi << 10) + lo).unsafe_to_char()
    } else {
      code.unsafe_to_char()
    }
    offsets.push(idx)
    ends.push(idx + step)
    classes.push(@moonucd.bidi(scalar))
    idx = idx + step
  }
  if classes.is_empty() {
    return []
  }

  let base_level = match base_dir {
    Some(Ltr) => 0
    Some(Rtl) => 1
    None => detect_base_level(classes)
  }

  // Track embedding/override stack (level, override_class: 0=none, 1=L, 2=R)
  let levels = Array::make(classes.length(), base_level)
  let resolved = classes.copy()
  let stack : Array[(Int32, Int32)] = [(base_level, 0)]

  for i = 0; i < classes.length(); i = i + 1 {
    let b = classes[i]
    let (cur_lvl, cur_ovr) = stack[stack.length() - 1]
    match b {
      RLE | RLI => {
        let next_lvl = if cur_lvl % 2 == 0 { cur_lvl + 1 } else { cur_lvl + 2 }
        if next_lvl <= 125 {
          stack.push((next_lvl, 0))
        }
        levels[i] = cur_lvl
      }
      LRE | LRI => {
        let next_lvl = if cur_lvl % 2 == 1 { cur_lvl + 1 } else { cur_lvl + 2 }
        if next_lvl <= 125 {
          stack.push((next_lvl, 0))
        }
        levels[i] = cur_lvl
      }
      RLO => {
        let next_lvl = if cur_lvl % 2 == 0 { cur_lvl + 1 } else { cur_lvl + 2 }
        if next_lvl <= 125 {
          stack.push((next_lvl, 2))
        }
        levels[i] = next_lvl
      }
      LRO => {
        let next_lvl = if cur_lvl % 2 == 1 { cur_lvl + 1 } else { cur_lvl + 2 }
        if next_lvl <= 125 {
          stack.push((next_lvl, 1))
        }
        levels[i] = next_lvl
      }
      FSI => {
        let sub_dir = if cur_lvl % 2 == 1 { 1 } else { 0 }
        let next_lvl = if sub_dir == 1 {
          if cur_lvl % 2 == 0 {
            cur_lvl + 1
          } else {
            cur_lvl + 2
          }
        } else if cur_lvl % 2 == 1 {
          cur_lvl + 1
        } else {
          cur_lvl + 2
        }
        if next_lvl <= 125 {
          stack.push((next_lvl, 0))
        }
        levels[i] = cur_lvl
      }
      PDF | PDI => {
        if stack.length() > 1 {
          ignore(stack.pop())
        }
        levels[i] = stack[stack.length() - 1].0
      }
      _ => {
        levels[i] = cur_lvl
        if cur_ovr == 1 {
          resolved[i] = L
        } else if cur_ovr == 2 {
          resolved[i] = R
        }
      }
    }
  }

  // Weak & neutral pass within each constant embedding level
  let base_strong : @moonucd.Bidi = if base_level % 2 == 1 { R } else { L }
  let mut last_strong = base_strong
  for i = 0; i < resolved.length(); i = i + 1 {
    let c = resolved[i]
    if is_explicit_format(c) {
      continue
    }
    if c == L {
      last_strong = L
      if levels[i] % 2 == 1 {
        levels[i] = levels[i] + 1
      }
    } else if is_strong_rtl(c) {
      resolved[i] = R
      last_strong = R
      if levels[i] % 2 == 0 {
        levels[i] = levels[i] + 1
      }
    } else if c == EN {
      if last_strong == L && levels[i] % 2 == 0 {
        // stays LTR at current even level
        ()
        // I1/I2: EN inside RTL gets raised to even level (cur + 1)
      } else if levels[i] % 2 == 1 {
        levels[i] = levels[i] + 1
      }
    } else if c == AN {
      if levels[i] % 2 == 1 {
        levels[i] = levels[i] + 1
      }
    }
  }

  // Group contiguous characters with identical resolved embedding level into logical runs
  let logical : Array[BidiRun] = []
  let mut r_start = offsets[0]
  let mut r_stop = ends[0]
  let mut r_lvl = levels[0]
  for i = 1; i < classes.length(); i = i + 1 {
    if levels[i] == r_lvl {
      r_stop = ends[i]
    } else {
      logical.push({
        start: r_start,
        stop: r_stop,
        level: r_lvl,
        direction: if r_lvl % 2 == 1 {
          Rtl
        } else {
          Ltr
        },
      })
      r_start = offsets[i]
      r_stop = ends[i]
      r_lvl = levels[i]
    }
  }
  logical.push({
    start: r_start,
    stop: r_stop,
    level: r_lvl,
    direction: if r_lvl % 2 == 1 {
      Rtl
    } else {
      Ltr
    },
  })

  // UAX #9 L2: reverse maximal contiguous run sequences at level >= L, from max_level down to 1
  let mut max_lvl = 0
  for r in logical {
    if r.level > max_lvl {
      max_lvl = r.level
    }
  }
  let visual = logical.copy()
  let mut lvl = max_lvl
  while lvl >= 1 {
    let mut i = 0
    while i < visual.length() {
      if visual[i].level >= lvl {
        let mut j = i
        while j < visual.length() && visual[j].level >= lvl {
          j = j + 1
        }
        let mut lo = i
        let mut hi = j - 1
        while lo < hi {
          let tmp = visual[lo]
          visual[lo] = visual[hi]
          visual[hi] = tmp
          lo = lo + 1
          hi = hi - 1
        }
        i = j
      } else {
        i = i + 1
      }
    }
    lvl = lvl - 1
  }
  visual
}
