///|
fn build_gsub_fixture() -> Bytes {
  // Header: major=1, minor=0, script_off=0, feature_list_off=10, lookup_list_off=24
  let w = @wire.Writer::new()
  w.u16(1)
  w.u16(0)
  w.u16(0)
  w.u16(10) // feature_list_off
  w.u16(24) // lookup_list_off

  // FeatureList @ 10 (length 14 bytes -> ends at 24):
  // count=1, tag="liga", off=8 -> FeatureTable @ 18: params=0, count=1, lookup=0
  w.u16(1)
  w.tag(0x6C696761) // "liga"
  w.u16(8)
  w.u16(0) // FeatureParams
  w.u16(1) // LookupCount
  w.u16(0) // LookupIndex 0

  // LookupList @ 24:
  // count=1, lookup_off[0]=4 -> Lookup @ 28
  w.u16(1)
  w.u16(4)
  // Lookup @ 28: type=4 (Ligature), flag=0, sub_count=1, sub_off[0]=8 -> Subtable @ 36
  w.u16(4)
  w.u16(0)
  w.u16(1)
  w.u16(8)

  // LigatureSubstFormat1 @ 36:
  // format=1, cov_off=8 (abs 44), lig_set_count=1, lig_set_off[0]=14 (abs 50)
  w.u16(1)
  w.u16(8)
  w.u16(1)
  w.u16(14)

  // Coverage Format1 @ 44 (6 bytes): format=1, count=1, glyph=10 ('f')
  w.u16(1)
  w.u16(1)
  w.u16(10)

  // LigatureSet @ 50: lig_count=1, lig_off[0]=4 (abs 54)
  w.u16(1)
  w.u16(4)

  // Ligature @ 54: lig_glyph=99 ('fi'), comp_count=2, comp[1]=11 ('i')
  w.u16(99)
  w.u16(2)
  w.u16(11)

  w.to_bytes()
}

///|
fn build_gpos_fixture() -> Bytes {
  // Header: major=1, minor=0, script_off=0, feature_list_off=10, lookup_list_off=24
  let w = @wire.Writer::new()
  w.u16(1)
  w.u16(0)
  w.u16(0)
  w.u16(10)
  w.u16(24)

  // FeatureList @ 10: tag="kern"
  w.u16(1)
  w.tag(0x6B65726E) // "kern"
  w.u16(8)
  w.u16(0)
  w.u16(1)
  w.u16(0)

  // LookupList @ 24: count=1, off=4 -> Lookup @ 28
  w.u16(1)
  w.u16(4)
  // Lookup @ 28: type=2 (PairPos), flag=0, sub_count=1, sub_off[0]=8 -> Subtable @ 36
  w.u16(2)
  w.u16(0)
  w.u16(1)
  w.u16(8)

  // PairPos Format1 @ 36:
  // format=1, cov_off=12 (abs 48), vf1=4 (x_advance), vf2=0, pair_set_count=1, pair_set_off[0]=18 (abs 54)
  w.u16(1)
  w.u16(12)
  w.u16(4)
  w.u16(0)
  w.u16(1)
  w.u16(18)

  // Coverage Format1 @ 48 (6 bytes): format=1, count=1, glyph=20 ('A')
  w.u16(1)
  w.u16(1)
  w.u16(20)

  // PairSet @ 54: pair_count=1, second_glyph=21 ('V'), x_advance=-80
  w.u16(1)
  w.u16(21)
  w.i16(-80)

  w.to_bytes()
}

///|
priv struct TrackingStage {
  bonus : Int32
}

///|
impl @shape.ShapeStage for TrackingStage with fn tag(_self) {
  "custom-track"
}

///|
impl @shape.ShapeStage for TrackingStage with fn apply(self, glyphs) {
  glyphs.map(g => { ..g, x_advance: g.x_advance + self.bonus, })
}

///|
test "GSUB ligature folding, feature toggle, GPOS kerning, RTL, and custom ShapeStage" {
  let gsub = @shape.Gsub::parse_bytes(build_gsub_fixture()[:])
  let gpos = @shape.Gpos::parse_bytes(build_gpos_fixture()[:])
  assert_eq(gsub.feature_tags(), ["liga"])
  assert_eq(gpos.feature_tags(), ["kern"])

  let glyphs = [
    @model.GlyphId::of(10),
    @model.GlyphId::of(11),
    @model.GlyphId::of(20),
    @model.GlyphId::of(21),
  ]
  let clusters = [0, 1, 2, 3]
  let advances = [300, 250, 600, 600]

  // Default features enable liga + kern
  let shaped = @shape.shape_run(glyphs, clusters, advances, gsub~, gpos~, stages=[
    TrackingStage::{ bonus: 10, },
  ])
  assert_eq(shaped.length(), 3)
  assert_eq(shaped[0].glyph_id.index, 99) // fi ligature
  assert_eq(shaped[0].x_advance, 560) // 300 + 250 + 10
  assert_eq(shaped[1].glyph_id.index, 20)
  assert_eq(shaped[1].x_advance, 530) // 600 - 80 + 10
  assert_eq(shaped[2].glyph_id.index, 21)

  // Disabling liga keeps f + i separate
  let no_liga = @shape.shape_run(glyphs, clusters, advances, gsub~, gpos~, features=[
    @shape.Feature::new("liga", enabled=false),
    @shape.Feature::new("kern"),
  ])
  assert_eq(no_liga.length(), 4)
  assert_eq(no_liga[0].glyph_id.index, 10)

  // RTL reverses visual glyph order
  let rtl = @shape.shape_run(
    glyphs,
    clusters,
    advances,
    gsub~,
    gpos~,
    direction=@shape.Direction::Rtl,
  )
  assert_eq(rtl[0].glyph_id.index, 21)
  assert_eq(rtl[2].glyph_id.index, 99)
}

///|
fn build_single_gsub(tag : Int32, from_gid : Int32, to_gid : Int32) -> Bytes {
  let w = @wire.Writer::new()
  // Header: major=1, minor=0, script_off=0, feature_list_off=10, lookup_list_off=24
  w.u16(1)
  w.u16(0)
  w.u16(0)
  w.u16(10)
  w.u16(24)
  // FeatureList @ 10
  w.u16(1)
  w.tag(tag)
  w.u16(8)
  w.u16(0)
  w.u16(1)
  w.u16(0)
  // LookupList @ 24
  w.u16(1)
  w.u16(4)
  // Lookup @ 28: type=1 (Single), flag=0, sub_count=1, sub_off=8 -> 36
  w.u16(1)
  w.u16(0)
  w.u16(1)
  w.u16(8)
  // SingleSubstFormat2 @ 36: format=2, cov_off=8 (->44), count=1, subst=to_gid
  w.u16(2)
  w.u16(8)
  w.u16(1)
  w.u16(to_gid)
  // Coverage Format1 @ 44
  w.u16(1)
  w.u16(1)
  w.u16(from_gid)
  w.to_bytes()
}

///|
test "complex script segmentation, Arabic joining, Indic reordering, and Hangul Jamo" {
  // Script segmentation attaches spaces/punctuation to adjacent strong script
  let segs = @shape.segment_scripts(
    "Hi! العربية हिन्दी 한글 日本語",
  )
  assert_eq(segs.length(), 5)
  assert_eq(segs[0].script, @shape.ShapingScript::Latin)
  assert_eq(segs[1].script, @shape.ShapingScript::Arabic)
  assert_eq(segs[2].script, @shape.ShapingScript::Indic)
  assert_eq(segs[3].script, @shape.ShapingScript::Hangul)
  assert_eq(segs[4].script, @shape.ShapingScript::Cjk)

  // Arabic 4-state joining skips transparent fatha (U+064E)
  // ب (0x0628 dual) + َ (0x064E transparent) + ت (0x062A dual) + ا (0x0627 right) + ب (0x0628 dual)
  let forms = @shape.resolve_arabic_forms(
    "\u{0628}\u{064E}\u{062A}\u{0627}\u{0628}",
  )
  assert_eq(forms[0], @shape.JoiningForm::Init)
  assert_eq(forms[1], @shape.JoiningForm::Isol)
  assert_eq(forms[2], @shape.JoiningForm::Medi)
  assert_eq(forms[3], @shape.JoiningForm::Fina)
  assert_eq(forms[4], @shape.JoiningForm::Isol)

  // Arabic contextual GSUB applies `init` on first dual-joining glyph and reverses RTL
  let init_gsub = @shape.Gsub::parse_bytes(
    build_single_gsub(0x696E6974, 30, 300)[:],
  )
  let ar_shaped = @shape.shape_complex(
    "\u{0628}\u{062A}",
    [@model.GlyphId::of(30), @model.GlyphId::of(31)],
    [0, 1],
    [400, 400],
    gsub=init_gsub,
  )
  assert_eq(ar_shaped[0].glyph_id.index, 31) // reversed RTL visual order
  assert_eq(ar_shaped[1].glyph_id.index, 300) // initial form substituted

  // Indic pre-base matra `ि` (U+093F) moves before consonant base `क` (U+0915)
  let ki = @shape.reorder_indic("\u{0915}\u{093F}", [
    {
      glyph_id: @model.GlyphId::of(1),
      cluster: 0,
      x_advance: 500,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    },
    {
      glyph_id: @model.GlyphId::of(2),
      cluster: 0,
      x_advance: 200,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    },
  ])
  assert_eq(ki[0].glyph_id.index, 2)
  assert_eq(ki[1].glyph_id.index, 1)

  // Indic Reph `र` + `्` + `क` moves Ra+Virama after base consonant
  let rka = @shape.reorder_indic("\u{0930}\u{094D}\u{0915}", [
    {
      glyph_id: @model.GlyphId::of(10),
      cluster: 0,
      x_advance: 300,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    },
    {
      glyph_id: @model.GlyphId::of(11),
      cluster: 0,
      x_advance: 0,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    },
    {
      glyph_id: @model.GlyphId::of(12),
      cluster: 0,
      x_advance: 500,
      y_advance: 0,
      x_offset: 0,
      y_offset: 0,
    },
  ])
  assert_eq(rka[0].glyph_id.index, 12)
  assert_eq(rka[1].glyph_id.index, 10)
  assert_eq(rka[2].glyph_id.index, 11)

  // Hangul Jamo classification and feature mapping
  assert_eq(@shape.jamo_class('\u{1100}'), @shape.JamoClass::Leading)
  assert_eq(@shape.jamo_class('\u{1161}'), @shape.JamoClass::Vowel)
  assert_eq(@shape.jamo_class('\u{11A8}'), @shape.JamoClass::Trailing)
  assert_eq(@shape.jamo_class('\u{AC00}'), @shape.JamoClass::Syllable)
  assert_eq(@shape.hangul_features('\u{1100}')[0].tag, "ljmo")
  assert_eq(@shape.hangul_features('\u{1161}')[0].tag, "vjmo")
  assert_eq(@shape.hangul_features('\u{11A8}')[0].tag, "tjmo")
}

///|
test "CJK vertical shaping activates vert and centers glyphs with VORG" {
  assert_true(@shape.is_vertical_punctuation('。'))
  assert_true(@shape.is_vertical_punctuation('「'))
  assert_false(@shape.is_vertical_punctuation('漢'))

  let vert_gsub = @shape.Gsub::parse_bytes(
    build_single_gsub(0x76657274, 50, 500)[:],
  )
  let vorg : Map[Int32, Int32] = Map([(500, 900)])
  let col = @shape.shape_vertical(
    [@model.GlyphId::of(50), @model.GlyphId::of(51)],
    [0, 1],
    [1000, 1000],
    vorg~,
    units_per_em=1000,
    gsub=vert_gsub,
  )
  assert_eq(col.length(), 2)
  assert_eq(col[0].glyph_id.index, 500) // substituted via `vert`
  assert_eq(col[0].x_advance, 0)
  assert_eq(col[0].y_advance, -1000)
  assert_eq(col[0].x_offset, -500)
  assert_eq(col[0].y_offset, -900)
  assert_eq(col[1].glyph_id.index, 51)
  assert_eq(col[1].y_offset, -880) // fallback 88% of units_per_em
}
