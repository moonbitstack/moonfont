// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Transitive glyph closure for TrueType/SFNT subsetting: seeds `.notdef` (0)
// and every glyph mapped by `cmap` for the requested codepoints, then follows
// composite `glyf` component references recursively.

///|
/// Compute the sorted, deduplicated list of retained glyph ids and the mapping
/// from old glyph id to new glyph id (identity when `retain_gids` is true).
pub fn glyph_closure(
  cmap : @table.Cmap,
  glyf : BytesView,
  loca : @table.Loca,
  num_glyphs : Int32,
  codepoints : Array[Int32],
  limits~ : @model.Limits = @model.limits,
  retain_gids~ : Bool = false,
) -> (Array[Int32], Map[Int32, Int32]) {
  let seen : Map[Int32, Bool] = Map([])
  let queue : Array[Int32] = []
  let enqueue = fn(gid : Int32) -> Unit {
    if gid >= 0 && gid < num_glyphs && !seen.contains(gid) {
      seen[gid] = true
      queue.push(gid)
    }
  }
  // `.notdef` is always retained.
  enqueue(0)
  for cp in codepoints {
    match cmap.glyph_index(cp) {
      Some(gid) => enqueue(gid.to_int())
      None => ()
    }
  }
  let mut head = 0
  while head < queue.length() {
    let gid = queue[head]
    head = head + 1
    match loca.range(gid) {
      Some((begin, end)) if end > begin && begin >= 0 && end <= glyf.length() => {
        let view = glyf.clamped_view(start=begin, end~)
        let parsed = @table.GlyphData::parse(view, limits) catch {
          _ => continue
        }
        match parsed {
          @table.GlyphData::Composite(comp) =>
            for c in comp.components {
              enqueue(c.glyph_index)
            }
          _ => ()
        }
      }
      _ => ()
    }
  }
  let retained : Array[Int32] = []
  if retain_gids {
    for gid = 0; gid < num_glyphs; gid = gid + 1 {
      retained.push(gid)
    }
  } else {
    for gid, _ in seen {
      retained.push(gid)
    }
    retained.sort()
  }
  let remap : Map[Int32, Int32] = Map([])
  for new_id = 0; new_id < retained.length(); new_id = new_id + 1 {
    remap[retained[new_id]] = new_id
  }
  (retained, remap)
}
