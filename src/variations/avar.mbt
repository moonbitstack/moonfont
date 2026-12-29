// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// `avar` bends the linear mapping from user space to normalised space so that
// a design can make its axes feel even. Version 1.0 uses per-axis piecewise
// linear segment maps; OpenType 1.9 version 2.0 adds an optional `DeltaSetIndexMap`
// and `ItemVariationStore` for multi-axis nonlinear remapping.

///|
/// Per-axis segment maps with optional OpenType 1.9 `avar` v2 store.
#derive(Eq, Debug)
pub(all) struct Avar {
  maps : Array[Array[(Int32, Int32)]]
  major : Int32
  minor : Int32
}

///|
/// Parsed `avar` v2 extension tables (`axis_index_map` and `ItemVariationStore`).
pub struct AvarV2 {
  base : Avar
  axis_index_map : DeltaMap?
  var_store : Store?
}

///|
pub fn Avar::parse(
  cursor : @wire.Cursor,
  axis_count : Int32,
  limits : @model.Limits,
) -> Avar raise @model.Refused {
  cursor.seek(0)
  let major = cursor.u16()
  let minor = cursor.u16()
  if major != 1 {
    raise @model.Unsupported(at=0, got="avar version \{major}.\{minor}")
  }
  cursor.skip(2)
  let count = cursor.u16()
  if count != axis_count {
    raise @model.Malformed(
      at=6,
      got="an avar table with \{count} axes beside \{axis_count}",
    )
  }
  limits.check_glyphs(count)
  let maps : Array[Array[(Int32, Int32)]] = []
  for _ in 0..<count {
    let pairs = cursor.u16()
    let map : Array[(Int32, Int32)] = []
    for _ in 0..<pairs {
      let from = cursor.i16()
      let to = cursor.i16()
      map.push((from, to))
    }
    maps.push(map)
  }
  { maps, major, minor, }
}

///|
/// Parse an `avar` table including OpenType 1.9 version 2.0 `axisIndexMap`
/// and `varStore` when present.
pub fn AvarV2::parse(
  cursor : @wire.Cursor,
  axis_count : Int32,
  limits : @model.Limits,
) -> AvarV2 raise @model.Refused {
  let base = Avar::parse(cursor, axis_count, limits)
  if base.major == 1 && base.minor >= 0 {
    // Check if the table carries the v2 extension header (major=2, minor=0 is
    // handled directly below; here minor==0 stays v1 unless bytes remain).
    let data = cursor.all()
    if base.minor >= 1 && cursor.position() + 8 <= data.length() {
      let map_off = cursor.u32()
      let store_off = cursor.u32()
      let axis_index_map = if map_off > 0 {
        DeltaMap::parse(data, map_off, limits)
      } else {
        None
      }
      let var_store = if store_off > 0 && store_off < data.length() {
        Some(Store::parse(@wire.Cursor::at(data, store_off), limits))
      } else {
        None
      }
      return { base, axis_index_map, var_store, }
    }
  }
  { base, axis_index_map: None, var_store: None, }
}

///|
/// Parse a strict OpenType 1.9 `avar` version 2.0 table (`major == 2, minor == 0`).
pub fn AvarV2::parse_v2(
  cursor : @wire.Cursor,
  axis_count : Int32,
  limits : @model.Limits,
) -> AvarV2 raise @model.Refused {
  let data = cursor.all()
  cursor.seek(0)
  let major = cursor.u16()
  let minor = cursor.u16()
  if major != 2 {
    raise @model.Unsupported(at=0, got="avar2 version \{major}.\{minor}")
  }
  cursor.skip(2)
  let count = cursor.u16()
  if count != axis_count {
    raise @model.Malformed(
      at=6,
      got="an avar2 table with \{count} axes beside \{axis_count}",
    )
  }
  limits.check_glyphs(count)
  let maps : Array[Array[(Int32, Int32)]] = []
  for _ in 0..<count {
    let pairs = cursor.u16()
    let map : Array[(Int32, Int32)] = []
    for _ in 0..<pairs {
      let from = cursor.i16()
      let to = cursor.i16()
      map.push((from, to))
    }
    maps.push(map)
  }
  let map_off = cursor.u32()
  let store_off = cursor.u32()
  let axis_index_map = if map_off > 0 {
    DeltaMap::parse(data, map_off, limits)
  } else {
    None
  }
  let var_store = if store_off > 0 && store_off < data.length() {
    Some(Store::parse(@wire.Cursor::at(data, store_off), limits))
  } else {
    None
  }
  { base: { maps, major, minor, }, axis_index_map, var_store, }
}

///|
/// Apply `avar` v1 segment maps followed by `avar` v2 multi-axis `ItemVariationStore`
/// deltas, clamping each axis coordinate to F2Dot14 `[-16384, 16384]`.
pub fn AvarV2::map_coords(self : AvarV2, coords : Array[Int32]) -> Array[Int32] {
  let mapped : Array[Int32] = []
  for i = 0; i < coords.length(); i = i + 1 {
    mapped.push(self.base.map_axis(i, coords[i]))
  }
  match self.var_store {
    Some(store) => {
      let out : Array[Int32] = []
      for i = 0; i < mapped.length(); i = i + 1 {
        let (outer, inner) = match self.axis_index_map {
          Some(m) => m.resolve(i)
          None => (0, i)
        }
        let delta = store.delta(outer, inner, mapped)
        let v = mapped[i] + delta
        let clamped = if v < -16384 {
          -16384
        } else if v > 16384 {
          16384
        } else {
          v
        }
        out.push(clamped)
      }
      out
    }
    None => mapped
  }
}

///|
/// Apply the segment map of one axis. A coordinate outside the first and last
/// pair keeps its distance from that pair's output, which is how `avar` extends
/// a map past its own ends. An empty map is the identity.
pub fn Avar::map_axis(self : Avar, axis : Int32, value : Int32) -> Int32 {
  if axis < 0 || axis >= self.maps.length() {
    return value
  }
  let map = self.maps[axis]
  if map.length() == 0 {
    return value
  }
  let (first_from, first_to) = map[0]
  if value <= first_from {
    return value - first_from + first_to
  }
  let (last_from, last_to) = map[map.length() - 1]
  if value >= last_from {
    return value - last_from + last_to
  }
  for i in 1..<map.length() {
    let (from, to) = map[i]
    if value <= from {
      let (before_from, before_to) = map[i - 1]
      if from == before_from {
        return to
      }
      let step = (value - before_from).to_int64() * (to - before_to).to_int64()
      return before_to + @wire.div_round(step, (from - before_from).to_int64())
    }
  }
  value
}
