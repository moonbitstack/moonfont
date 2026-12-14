///|
priv struct MonoResolver {
  advance : Int32
}

///|
impl @parley.FontResolver for MonoResolver with fn shape_span(
  self,
  _font_id,
  text,
  dir,
) {
  let out : Array[@shape.ShapedGlyph] = []
  for i = 0; i < text.length(); i = i + 1 {
    let code = text.at(i).to_int()
    out.push({
      glyph_id: @model.GlyphId::of(code),
      cluster: i,
      x_advance: self.advance,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    })
  }
  if dir == @shape.Direction::Rtl {
    out.rev_in_place()
  }
  out
}

///|
impl @parley.FontResolver for MonoResolver with fn line_metrics(_self, _font_id) {
  (16, 4, 2)
}

///|
test "resolve_bidi orders mixed LTR/RTL and keeps digits LTR inside RTL" {
  let runs = @parley.resolve_bidi("Hello مرحبا 123 world")
  assert_true(runs.length() >= 3)
  assert_eq(runs[0].direction, @shape.Direction::Ltr) // "Hello "
  // Inside LTR paragraph, Arabic run is RTL; digits "123" inside RTL stay even-level LTR
  let has_rtl = runs.iter().any(r => r.direction == @shape.Direction::Rtl)
  assert_true(has_rtl)
  assert_eq(runs[runs.length() - 1].direction, @shape.Direction::Ltr) // " world"

  // Pure RTL with digits: visual order flips around LTR digits
  let rtl_runs = @parley.resolve_bidi("שלום 42")
  assert_true(rtl_runs.length() >= 2)
  assert_eq(rtl_runs[0].direction, @shape.Direction::Ltr) // "42" visual left
  assert_eq(rtl_runs[1].direction, @shape.Direction::Rtl) // "שלום " visual right
}

///|
test "layout_paragraph wraps UAX 14 lines, aligns, and hit_tests" {
  let resolver : MonoResolver = { advance: 10, }
  let style : @parley.TextStyle = {
    font_id: 0,
    font_size: 16,
    letter_spacing: 0,
  }
  let para = @parley.layout_paragraph(
    [{ text: "alpha beta\ngamma", style, }],
    resolver,
    max_width=65,
    align=@parley.Align::Center,
  )
  assert_eq(para.lines.length(), 3)
  assert_true(para.lines[0].glyphs[0].x > 0) // centered offset > 0
  let cluster = para.hit_test(para.lines[0].glyphs[2].x + 2, 16)
  assert_true(cluster >= 0)
}
