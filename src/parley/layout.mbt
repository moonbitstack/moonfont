// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Horizontal line alignment mode for paragraph layout.
#derive(Eq, Debug)
pub(all) enum Align {
  /// Align to the visual start edge (left in LTR).
  Start
  /// Center horizontally within `max_width`.
  Center
  /// Align to the visual end edge (right in LTR).
  End
  /// Expand spaces on wrapped lines to fill `max_width`.
  Justify
}

///|
/// Inline text styling applied to a `TextSpan`.
#derive(Eq, Debug)
pub(all) struct TextStyle {
  /// Caller-defined font identifier passed to `FontResolver`.
  font_id : Int32
  /// Nominal font size in layout units.
  font_size : Int32
  /// Additional tracking added after each shaped glyph.
  letter_spacing : Int32
}

///|
/// A styled slice of text inside a paragraph.
#derive(Eq, Debug)
pub(all) struct TextSpan {
  /// UTF-16 text content of the span.
  text : String
  /// Style applied to this span.
  style : TextStyle
}

///|
/// Open font-resolution contract decoupling `parley` paragraph layout from
/// font storage, caching, and GPU backends.
pub(open) trait FontResolver {
  ///|
  /// Shape `text` using `font_id` in the resolved run `direction`.
  fn shape_span(Self, Int32, StringView, @shape.Direction) -> Array[
    @shape.ShapedGlyph,
  ]
  ///|
  /// Return `(ascent, descent, line_gap)` in layout units for `font_id`.
  fn line_metrics(Self, Int32) -> (Int32, Int32, Int32)
}

///|
/// A glyph positioned in paragraph coordinates ready for rendering.
#derive(Eq, Debug)
pub(all) struct PositionedGlyph {
  /// Font glyph identifier.
  glyph_id : @model.GlyphId
  /// Character cluster index in the original paragraph text.
  cluster : Int32
  /// Horizontal origin relative to the paragraph left edge.
  x : Int32
  /// Vertical baseline origin relative to the paragraph top edge.
  y : Int32
  /// Horizontal advance of the positioned glyph.
  x_advance : Int32
}

///|
/// A single wrapped visual line inside a laid-out `Paragraph`.
#derive(Eq, Debug)
pub(all) struct LayoutLine {
  /// Zero-based line index.
  index : Int32
  /// Baseline Y coordinate from the top of the paragraph.
  baseline_y : Int32
  /// Occupied ink/advance width of the line.
  width : Int32
  /// Maximum ascent among spans on this line.
  ascent : Int32
  /// Maximum descent among spans on this line.
  descent : Int32
  /// Positioned glyphs in visual left-to-right order.
  glyphs : Array[PositionedGlyph]
}

///|
/// Complete laid-out paragraph with wrapped lines and bounding dimensions.
#derive(Eq, Debug)
pub(all) struct Paragraph {
  /// Laid-out visual lines in top-to-bottom order.
  lines : Array[LayoutLine]
  /// Maximum line width across the paragraph.
  width : Int32
  /// Total paragraph height.
  height : Int32
}

///|
fn measure_segment(
  text : StringView,
  span_map : Array[(Int32, Int32, TextStyle)],
  resolver : &FontResolver,
  seg_start : Int32,
  seg_stop : Int32,
) -> Int32 {
  let mut w = 0
  for entry in span_map {
    let (s0, s1, style) = entry
    let lo = if seg_start > s0 { seg_start } else { s0 }
    let hi = if seg_stop < s1 { seg_stop } else { s1 }
    if lo < hi {
      let shaped = resolver.shape_span(style.font_id, text[lo:hi], Ltr)
      for g in shaped {
        w = w + g.x_advance + style.letter_spacing
      }
    }
  }
  w
}

///|
/// Lay out `spans` using `resolver`, UAX #14 line breaking (`@moonucd/linebreak`),
/// and UAX #9 bidirectional reordering (`resolve_bidi`).
pub fn layout_paragraph(
  spans : Array[TextSpan],
  resolver : &FontResolver,
  max_width~ : Int32 = 2147483647,
  align~ : Align = Start,
  line_break~ : LineBreak = Greedy,
  base_dir? : @shape.Direction,
) -> Paragraph {
  let sb = StringBuilder()
  let span_map : Array[(Int32, Int32, TextStyle)] = []
  let mut cursor = 0
  for span in spans {
    let slen = span.text.length()
    sb.write_string(span.text)
    span_map.push((cursor, cursor + slen, span.style))
    cursor = cursor + slen
  }
  let full = sb.to_string()
  if full.length() == 0 {
    return { lines: [], width: 0, height: 0, }
  }

  let raw_breaks = @linebreak.breaks(full[:])
  let logical_lines : Array[(Int32, Int32, Bool)] = []
  let mut para_start = 0
  let mut prev_pos = 0
  let mut seg_ends : Array[Int32] = []
  let mut seg_widths : Array[Int32] = []
  for brk in raw_breaks {
    let (pos, mandatory) = brk
    if mandatory {
      let mut vis_stop = pos
      while vis_stop > prev_pos &&
            (full.at(vis_stop - 1) == '\n' || full.at(vis_stop - 1) == '\r') {
        vis_stop = vis_stop - 1
      }
      if vis_stop > prev_pos {
        seg_ends.push(vis_stop)
        seg_widths.push(
          measure_segment(full[:], span_map, resolver, prev_pos, vis_stop),
        )
      }
      let lines = match line_break {
        Greedy =>
          break_greedy(seg_ends, seg_widths, para_start, vis_stop, max_width)
        Optimal =>
          break_optimal(seg_ends, seg_widths, para_start, vis_stop, max_width)
      }
      for ln in lines {
        logical_lines.push(ln)
      }
      para_start = pos
      prev_pos = pos
      seg_ends = []
      seg_widths = []
    } else {
      seg_ends.push(pos)
      seg_widths.push(
        measure_segment(full[:], span_map, resolver, prev_pos, pos),
      )
      prev_pos = pos
    }
  }
  if para_start < full.length() {
    if prev_pos < full.length() {
      seg_ends.push(full.length())
      seg_widths.push(
        measure_segment(full[:], span_map, resolver, prev_pos, full.length()),
      )
    }
    let lines = match line_break {
      Greedy =>
        break_greedy(seg_ends, seg_widths, para_start, full.length(), max_width)
      Optimal =>
        break_optimal(
          seg_ends,
          seg_widths,
          para_start,
          full.length(),
          max_width,
        )
    }
    for ln in lines {
      logical_lines.push(ln)
    }
  }

  let out_lines : Array[LayoutLine] = []
  let mut pen_y = 0
  let mut max_line_w = 0
  for li, line_spec in logical_lines {
    let (l_start, l_stop, is_hard) = line_spec
    let line_text = full[l_start:l_stop]
    let runs = match base_dir {
      Some(d) => resolve_bidi(line_text, base_dir=d)
      None => resolve_bidi(line_text)
    }
    let mut ascent = 0
    let mut descent = 0
    let mut gap = 0
    for entry in span_map {
      let (s0, s1, style) = entry
      if s0 < l_stop && s1 > l_start {
        let (a, d, g) = resolver.line_metrics(style.font_id)
        if a > ascent {
          ascent = a
        }
        if d > descent {
          descent = d
        }
        if g > gap {
          gap = g
        }
      }
    }
    let baseline_y = pen_y + ascent
    let shaped_items : Array[(PositionedGlyph, Bool)] = []
    let mut line_w = 0
    for run in runs {
      let g_start = l_start + run.start
      let g_stop = l_start + run.stop
      for entry in span_map {
        let (s0, s1, style) = entry
        let lo = if g_start > s0 { g_start } else { s0 }
        let hi = if g_stop < s1 { g_stop } else { s1 }
        if lo < hi {
          let sub = full[lo:hi]
          let glyphs = resolver.shape_span(style.font_id, sub, run.direction)
          for g in glyphs {
            let adv = g.x_advance + style.letter_spacing
            let is_space = g.cluster >= 0 &&
              lo + g.cluster < full.length() &&
              full.at(lo + g.cluster) == ' '
            shaped_items.push(
              (
                {
                  glyph_id: g.glyph_id,
                  cluster: lo + g.cluster,
                  x: line_w + g.x_offset,
                  y: baseline_y + g.y_offset,
                  x_advance: adv,
                },
                is_space,
              ),
            )
            line_w = line_w + adv
          }
        }
      }
    }

    // Apply horizontal alignment offset
    let extra = if max_width < 2147483647 && max_width > line_w {
      max_width - line_w
    } else {
      0
    }
    let glyphs_out : Array[PositionedGlyph] = []
    match align {
      Start =>
        for item in shaped_items {
          glyphs_out.push(item.0)
        }
      Center => {
        let dx = extra / 2
        for item in shaped_items {
          let g = item.0
          glyphs_out.push({ ..g, x: g.x + dx, })
        }
      }
      End =>
        for item in shaped_items {
          let g = item.0
          glyphs_out.push({ ..g, x: g.x + extra, })
        }
      Justify =>
        if is_hard || extra <= 0 {
          for item in shaped_items {
            glyphs_out.push(item.0)
          }
        } else {
          let mut spaces = 0
          for item in shaped_items {
            if item.1 {
              spaces = spaces + 1
            }
          }
          if spaces == 0 {
            for item in shaped_items {
              glyphs_out.push(item.0)
            }
          } else {
            let per = extra / spaces
            let mut rem = extra % spaces
            let mut shift = 0
            for item in shaped_items {
              let g = item.0
              glyphs_out.push({ ..g, x: g.x + shift, })
              if item.1 {
                shift = shift + per + (if rem > 0 { 1 } else { 0 })
                if rem > 0 {
                  rem = rem - 1
                }
              }
            }
            line_w = max_width
          }
        }
    }

    if line_w > max_line_w {
      max_line_w = line_w
    }
    out_lines.push({
      index: li,
      baseline_y,
      width: line_w,
      ascent,
      descent,
      glyphs: glyphs_out,
    })
    pen_y = pen_y + ascent + descent + gap
  }
  { lines: out_lines, width: max_line_w, height: pen_y, }
}

///|
/// Return the closest character cluster index for point `(x, y)` in paragraph coordinates.
pub fn Paragraph::hit_test(self : Paragraph, x : Int32, y : Int32) -> Int32 {
  if self.lines.is_empty() {
    return 0
  }
  let mut best_line = self.lines[0]
  let mut best_dy = 2147483647
  for line in self.lines {
    let dy = (y - line.baseline_y).abs()
    if dy < best_dy {
      best_dy = dy
      best_line = line
    }
  }
  if best_line.glyphs.is_empty() {
    return 0
  }
  let mut best_cluster = best_line.glyphs[0].cluster
  let mut best_dx = 2147483647
  for g in best_line.glyphs {
    let mid = g.x + g.x_advance / 2
    let dx = (x - mid).abs()
    if dx < best_dx {
      best_dx = dx
      best_cluster = g.cluster
    }
  }
  best_cluster
}
