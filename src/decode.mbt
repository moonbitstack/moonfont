// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Container probing, face table assembly, and public decoding entry points.

///|
pub using @model {
  type Bounds,
  type CoverageMask,
  type FontMetrics,
  type GlyphId,
  type GlyphMetrics,
  type Limits,
  type Outline,
  type PathCommand,
  type Point,
  type Refused,
  type Scale,
  type TextMetrics,
  type VerticalMetrics,
}

///|
/// The desktop preset, re-exported so one import reaches every name a caller
/// needs.
pub let limits : @model.Limits = @model.limits

///|
/// The untrusted-input preset.
pub let limits_strict : @model.Limits = @model.limits_strict

///|
/// The version of the library.
pub fn version() -> String {
  "0.3.2"
}

///|
fn build(
  source : &@sfnt.TableSource,
  limits : @model.Limits,
) -> Face raise @model.Refused {
  let head = @table.Head::parse(
    @sfnt.table_cursor(source, @sfnt.tag_head(), limits),
  )
  let maxp = @table.Maxp::parse(
    @sfnt.table_cursor(source, @sfnt.tag_maxp(), limits),
    limits,
  )
  let hhea = @table.Hhea::parse(
    @sfnt.table_cursor(source, @sfnt.tag_hhea(), limits),
  )
  let hmtx = @table.Metrics::parse(
    @sfnt.table_cursor(source, @sfnt.tag_hmtx(), limits),
    maxp.num_glyphs,
    hhea.number_of_h_metrics,
    limits,
  )
  let vhea = if source.has(@sfnt.tag_vhea()) {
    Some(
      @table.Vhea::parse(@sfnt.table_cursor(source, @sfnt.tag_vhea(), limits)),
    )
  } else {
    None
  }
  let vmtx = match vhea {
    Some(header) =>
      if source.has(@sfnt.tag_vmtx()) {
        Some(
          @table.Metrics::parse(
            @sfnt.table_cursor(source, @sfnt.tag_vmtx(), limits),
            maxp.num_glyphs,
            header.number_of_long_metrics,
            limits,
          ),
        )
      } else {
        None
      }
    None => None
  }
  let cmap = @table.Cmap::parse(
    @sfnt.table_cursor(source, @sfnt.tag_cmap(), limits),
    limits,
  )
  let kern = if source.has(@sfnt.tag_kern()) {
    @table.Kern::parse(
      @sfnt.table_cursor(source, @sfnt.tag_kern(), limits),
      limits,
    )
  } else {
    @table.Kern::empty()
  }
  let os2 = if source.has(@sfnt.tag_os2()) {
    @table.Os2::parse(@sfnt.table_cursor(source, @sfnt.tag_os2(), limits))
  } else {
    @table.Os2::empty()
  }
  let mut source_glyphs : @outline.GlyphSource? = None
  let mut cff : @cff.Font? = None
  if source.has(@sfnt.tag_glyf()) {
    let loca = @table.Loca::parse(
      @sfnt.table_cursor(source, @sfnt.tag_loca(), limits),
      maxp.num_glyphs,
      head.index_to_loc_format,
      limits,
    )
    let glyf = source.table_bytes(@sfnt.tag_glyf(), limits)
    source_glyphs = Some(@outline.GlyphSource::of(glyf, loca, limits))
  } else if source.has(@sfnt.tag_cff2()) {
    cff = Some(
      @cff.Font::parse(
        @sfnt.table_cursor(source, @sfnt.tag_cff2(), limits),
        true,
        head.units_per_em,
        limits,
      ),
    )
  } else if source.has(@sfnt.tag_cff()) {
    cff = Some(
      @cff.Font::parse(
        @sfnt.table_cursor(source, @sfnt.tag_cff(), limits),
        false,
        head.units_per_em,
        limits,
      ),
    )
  } else {
    raise @model.MissingTable(tag="glyf or CFF")
  }
  let fvar = if source.has(@sfnt.tag_fvar()) {
    Some(
      @variations.Fvar::parse(
        @sfnt.table_cursor(source, @sfnt.tag_fvar(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let avar = match fvar {
    Some(table) if source.has(@sfnt.tag_avar()) =>
      Some(
        @variations.Avar::parse(
          @sfnt.table_cursor(source, @sfnt.tag_avar(), limits),
          table.axes.length(),
          limits,
        ),
      )
    _ => None
  }
  let gvar = if source.has(@sfnt.tag_gvar()) {
    Some(
      @variations.Gvar::parse(
        @sfnt.table_cursor(source, @sfnt.tag_gvar(), limits),
        maxp.num_glyphs,
        limits,
      ),
    )
  } else {
    None
  }
  let hvar = if source.has(@sfnt.tag_hvar()) {
    Some(
      @variations.MetricDeltas::parse(
        @sfnt.table_cursor(source, @sfnt.tag_hvar(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let vvar = if source.has(@sfnt.tag_vvar()) {
    Some(
      @variations.MetricDeltas::parse(
        @sfnt.table_cursor(source, @sfnt.tag_vvar(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let mvar = if source.has(@sfnt.tag_mvar()) {
    Some(
      @variations.Mvar::parse(
        @sfnt.table_cursor(source, @sfnt.tag_mvar(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let cvt = if source.has(@sfnt.tag_cvt()) {
    Some(
      @table.Cvt::parse(
        @sfnt.table_cursor(source, @sfnt.tag_cvt(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let cvar = match (cvt, fvar) {
    (Some(_), Some(table)) =>
      if source.has(@sfnt.tag_cvar()) {
        Some(
          @variations.Cvar::parse(
            @sfnt.table_cursor(source, @sfnt.tag_cvar(), limits),
            table.axes.length(),
            limits,
          ),
        )
      } else {
        None
      }
    _ => None
  }
  let gsub = if source.has(@sfnt.tag_gsub()) {
    Some(
      @shape.Gsub::parse(
        @sfnt.table_cursor(source, @sfnt.tag_gsub(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  let gpos = if source.has(@sfnt.tag_gpos()) {
    Some(
      @shape.Gpos::parse(
        @sfnt.table_cursor(source, @sfnt.tag_gpos(), limits),
        limits,
      ),
    )
  } else {
    None
  }
  {
    head,
    hhea,
    maxp,
    hmtx,
    vhea,
    vmtx,
    cmap,
    kern,
    os2,
    source: source_glyphs,
    cff,
    fvar,
    avar,
    gvar,
    hvar,
    vvar,
    mvar,
    cvar,
    cvt,
    gsub,
    gpos,
    limits,
  }
}

///|
/// The containers this library opens, in the order they are tried.
let containers : Array[&@sfnt.Container] = [
  @sfnt.Sfnt::new(),
  @woff.Woff1::new(),
  @woff.Woff2::new(),
]

///|
/// Every face in a file, whatever container it arrived in.
fn faces_of(
  bytes : BytesView,
  limits : @model.Limits,
) -> Array[@sfnt.TableSet] raise @model.Refused {
  limits.check_file(bytes.length())
  if bytes.length() < 4 {
    raise @model.Truncated(at=0, want=4)
  }
  let magic = (bytes[0].to_int() << 24) |
    (bytes[1].to_int() << 16) |
    (bytes[2].to_int() << 8) |
    bytes[3].to_int()
  for container in containers {
    if container.claims(magic) {
      return container.open(bytes, limits)
    }
  }
  raise @model.Unknown(at=0, got="a file that opens with \{magic}")
}

///|
/// Read the first face of a font file.
pub fn decode(
  bytes : BytesView,
  limits~ : @model.Limits = @model.limits,
) -> Face raise @model.Refused {
  let faces = faces_of(bytes, limits)
  build(faces[0], limits)
}

///|
/// Read every face in the file. A plain font yields exactly one.
pub fn decode_all(
  bytes : BytesView,
  limits~ : @model.Limits = @model.limits,
) -> Array[Face] raise @model.Refused {
  let faces = faces_of(bytes, limits)
  let built : Array[Face] = []
  for face in faces {
    built.push(build(face, limits))
  }
  built
}

///|
/// Build a face from a table source rather than from a file.
pub fn decode_from(
  source : &@sfnt.TableSource,
  limits~ : @model.Limits = @model.limits,
) -> Face raise @model.Refused {
  build(source, limits)
}
