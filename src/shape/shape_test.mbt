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
