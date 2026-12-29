// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `sbix` embedded bitmap color glyph extractor returning zero-copy
// image payload slices (`BytesView`) plus bearing offsets for external decoding.

///|
/// A single extracted bitmap glyph payload (typically PNG bytes).
pub struct BitmapGlyph {
  origin_x : Int32
  origin_y : Int32
  graphic_type : Int32
  data : BytesView
}

///|
/// Parsed `sbix` strike header pointing at per-glyph offsets.
priv struct Strike {
  ppem : Int32
  offset : Int32
}

///|
/// Parsed OpenType `sbix` bitmap table.
struct Sbix {
  data : BytesView
  num_glyphs : Int32
  strikes : Array[Strike]
}

///|
/// Parse an `sbix` table from `cursor`.
pub fn Sbix::parse(
  cursor : @wire.Cursor,
  num_glyphs : Int32,
) -> Sbix raise @model.Refused {
  let data = cursor.all()
  cursor.seek(0)
  let _version = cursor.u16()
  let _flags = cursor.u16()
  let num_strikes = cursor.u32()
  let strikes : Array[Strike] = []
  for _ in 0..<num_strikes {
    let off = cursor.u32()
    if off > 0 && off + 4 <= data.length() {
      let sc = @wire.Cursor::at(data, off)
      let ppem = sc.u16()
      let _ppi = sc.u16()
      strikes.push({ ppem, offset: off, })
    }
  }
  { data, num_glyphs, strikes, }
}

///|
/// Extract the bitmap glyph payload for `glyph_id` from the strike whose `ppem`
/// is closest to (preferring >=) the requested size.
pub fn Sbix::glyph(self : Sbix, glyph_id : Int32, ppem : Int32) -> BitmapGlyph? {
  if self.strikes.is_empty() || glyph_id < 0 || glyph_id >= self.num_glyphs {
    return None
  }
  let mut best = self.strikes[0]
  for s in self.strikes {
    let best_ok = best.ppem >= ppem
    let cur_ok = s.ppem >= ppem
    if (cur_ok && !best_ok) ||
      (cur_ok && best_ok && s.ppem < best.ppem) ||
      (!cur_ok && !best_ok && s.ppem > best.ppem) {
      best = s
    }
  }
  let off_table = best.offset + 4
  let entry_at = off_table + glyph_id * 4
  if entry_at + 8 > self.data.length() {
    return None
  }
  let c0 = @wire.Cursor::at(self.data, entry_at) catch { _ => return None }
  let start = c0.u32() catch { _ => return None }
  let end = c0.u32() catch { _ => return None }
  if end <= start + 8 || best.offset + end > self.data.length() {
    return None
  }
  let gc = @wire.Cursor::at(self.data, best.offset + start) catch {
    _ => return None
  }
  let origin_x = gc.i16() catch { _ => return None }
  let origin_y = gc.i16() catch { _ => return None }
  let graphic_type = gc.u32() catch { _ => return None }
  let payload = self.data.clamped_view(
    start=best.offset + start + 8,
    end=best.offset + end,
  )
  Some({ origin_x, origin_y, graphic_type, data: payload, })
}
