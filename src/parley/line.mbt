// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Greedy real-time line breaking and Knuth-Plass (1981) dynamic programming
// optimal paragraph breaking using pure integer badness/demerits so all four
// compilation targets produce identical break points.

///|
/// Paragraph line-breaking strategy.
#derive(Eq, Debug)
pub(all) enum LineBreak {
  /// Fast single-pass greedy wrapping (default for interactive UI).
  Greedy
  /// Knuth-Plass dynamic programming minimizing total squared slack demerits.
  Optimal
}

///|
/// Break a single hard-break-delimited paragraph slice `[para_start, para_end)`
/// into visual line ranges `(start, stop, is_hard_break)`.
fn break_greedy(
  seg_ends : Array[Int32],
  seg_widths : Array[Int32],
  para_start : Int32,
  para_end : Int32,
  max_width : Int32,
) -> Array[(Int32, Int32, Bool)] {
  let out : Array[(Int32, Int32, Bool)] = []
  let mut line_start = para_start
  let mut prev_ok = para_start
  let mut cur_w = 0
  for i = 0; i < seg_ends.length(); i = i + 1 {
    let pos = seg_ends[i]
    let w = seg_widths[i]
    if cur_w + w > max_width && prev_ok > line_start {
      out.push((line_start, prev_ok, false))
      line_start = prev_ok
      cur_w = w
    } else {
      cur_w = cur_w + w
    }
    prev_ok = pos
  }
  if line_start < para_end {
    out.push((line_start, para_end, true))
  }
  out
}

///|
/// Compute integer demerit cost for a line of width `line_w` inside `max_width`.
/// The final line (`is_last`) incurs zero slack penalty to match Knuth-Plass.
fn line_demerit(line_w : Int32, max_width : Int32, is_last : Bool) -> Int64 {
  if max_width <= 0 || max_width == 2147483647 {
    return 0
  }
  if line_w <= max_width {
    if is_last {
      return 0
    }
    let slack = (max_width - line_w).to_int64()
    // Cube-like ratio approximated via integer squared slack scaled by 100
    let ratio = slack * 100 / max_width.to_int64()
    let badness = ratio * ratio * ratio / 100
    let base = 10L + badness
    base * base
  } else {
    // Severe penalty for overfull lines, still permitting forced breaks on
    // single unbreakable tokens wider than `max_width`.
    let over = (line_w - max_width).to_int64()
    1_000_000_000L + over * over
  }
}

///|
/// Knuth-Plass optimal paragraph breaking over break segments `(seg_ends, seg_widths)`.
/// Returns `(start, stop, is_hard_break)` line spans with globally minimal demerits.
pub fn break_optimal(
  seg_ends : Array[Int32],
  seg_widths : Array[Int32],
  para_start : Int32,
  para_end : Int32,
  max_width : Int32,
) -> Array[(Int32, Int32, Bool)] {
  let n = seg_ends.length()
  if n == 0 {
    return if para_start < para_end {
      [(para_start, para_end, true)]
    } else {
      []
    }
  }
  // Prefix sums of segment widths so line_w(i..j) is O(1).
  let prefix : Array[Int32] = [0]
  let mut acc = 0
  for w in seg_widths {
    acc = acc + w
    prefix.push(acc)
  }
  // Break positions: pos[0] = para_start, pos[k+1] = seg_ends[k]
  let pos : Array[Int32] = [para_start]
  for e in seg_ends {
    pos.push(e)
  }
  let inf : Int64 = 9_000_000_000_000_000L
  let dp : Array[Int64] = Array::make(n + 1, inf)
  let prev : Array[Int32] = Array::make(n + 1, 0)
  dp[0] = 0
  for j = 1; j <= n; j = j + 1 {
    let is_last = j == n
    let mut best_cost = inf
    let mut best_i = j - 1
    let mut i = j - 1
    while i >= 0 {
      let line_w = prefix[j] - prefix[i]
      let cost = dp[i] + line_demerit(line_w, max_width, is_last)
      if cost < best_cost {
        best_cost = cost
        best_i = i
      }
      // Once a line already overflows beyond a forced single-segment token,
      // adding even more preceding tokens can only increase overflow cost.
      if line_w > max_width && i < j - 1 {
        break
      }
      i = i - 1
    }
    dp[j] = best_cost
    prev[j] = best_i
  }
  // Backtrack optimal break chain.
  let rev : Array[(Int32, Int32, Bool)] = []
  let mut cur = n
  while cur > 0 {
    let p = prev[cur]
    let is_hard = cur == n
    let stop = if is_hard { para_end } else { pos[cur] }
    rev.push((pos[p], stop, is_hard))
    cur = p
  }
  rev.rev_in_place()
  rev
}

///|
/// A highlighted selection rectangle covering a contiguous visual glyph span.
#derive(Eq, Debug)
pub(all) struct SelectionRect {
  /// Left X coordinate in paragraph space.
  x : Int32
  /// Top Y coordinate in paragraph space.
  y : Int32
  /// Width of the highlighted span.
  width : Int32
  /// Height of the line box (`ascent + descent`).
  height : Int32
}

///|
/// Return visual selection rectangles for character cluster range `[start, end)`.
pub fn Paragraph::selection_rects(
  self : Paragraph,
  start : Int32,
  end : Int32,
) -> Array[SelectionRect] {
  let lo = if start < end { start } else { end }
  let hi = if start < end { end } else { start }
  let rects : Array[SelectionRect] = []
  if lo == hi {
    return rects
  }
  for line in self.lines {
    let mut x0 = 2147483647
    let mut x1 = -2147483648
    let mut found = false
    for g in line.glyphs {
      if g.cluster >= lo && g.cluster < hi {
        if g.x < x0 {
          x0 = g.x
        }
        let gx1 = g.x + g.x_advance
        if gx1 > x1 {
          x1 = gx1
        }
        found = true
      }
    }
    if found && x1 > x0 {
      rects.push({
        x: x0,
        y: line.baseline_y - line.ascent,
        width: x1 - x0,
        height: line.ascent + line.descent,
      })
    }
  }
  rects
}

///|
/// Return the caret position `(x, top_y, height)` for character `cluster`.
pub fn Paragraph::caret_at(
  self : Paragraph,
  cluster : Int32,
) -> (Int32, Int32, Int32) {
  for line in self.lines {
    for g in line.glyphs {
      if g.cluster == cluster {
        return (g.x, line.baseline_y - line.ascent, line.ascent + line.descent)
      }
    }
  }
  if !self.lines.is_empty() {
    let last = self.lines[self.lines.length() - 1]
    return (
      last.width,
      last.baseline_y - last.ascent,
      last.ascent + last.descent,
    )
  }
  (0, 0, 0)
}
