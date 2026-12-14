///|
priv struct DemoResolver {
  adv : Int32
}

///|
impl @parley.FontResolver for DemoResolver with fn shape_span(
  self,
  _font_id,
  text,
  dir,
) {
  let out : Array[@shape.ShapedGlyph] = []
  for i = 0; i < text.length(); i = i + 1 {
    out.push({
      glyph_id: @model.GlyphId::of(text.at(i).to_int()),
      cluster: i,
      x_advance: self.adv,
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
impl @parley.FontResolver for DemoResolver with fn line_metrics(_self, _font_id) {
  (16, 4, 2)
}

///|
fn main {
  let resolver : DemoResolver = { adv: 10, }
  let style : @parley.TextStyle = {
    font_id: 0,
    font_size: 16,
    letter_spacing: 0,
  }
  let para = @parley.layout_paragraph(
    [{ text: "Hello שלום 42", style, }],
    resolver,
    max_width=200,
  )
  println(
    "moonfont 01-shape-parley: lines=\{para.lines.length()} glyphs=\{para.lines[0].glyphs.length()}",
  )
}
