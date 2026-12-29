// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Open multi-font fallback contract decoupling script/emoji fallback routing
// from concrete font caches or network loaders.

///|
/// Open contract for selecting a fallback font identifier for a Unicode scalar
/// value when the primary face lacks a glyph.
pub(open) trait FontFallback {
  ///|
  /// Return the font id that can render `codepoint`, or `None` if unsupported.
  fn fallback_for(Self, Int32) -> Int32?
}

///|
/// Simple priority-ordered fallback chain backed by caller-supplied matchers.
pub struct FallbackChain {
  primary : Int32
  sources : Array[&FontFallback]
}

///|
/// Construct a `FallbackChain` starting from `primary` and consulting `sources`
/// in order.
pub fn FallbackChain::new(
  primary : Int32,
  sources : Array[&FontFallback],
) -> FallbackChain {
  { primary, sources, }
}

///|
/// Return the first matching font id for `codepoint`, falling back to `primary`
/// if no registered source claims it.
pub fn FallbackChain::resolve(self : FallbackChain, codepoint : Int32) -> Int32 {
  for src in self.sources {
    match src.fallback_for(codepoint) {
      Some(fid) => return fid
      None => ()
    }
  }
  self.primary
}

///|
/// Split `text` into contiguous `(start, stop, font_id)` slices according to
/// the resolved fallback font for each UTF-16 code unit / surrogate pair.
pub fn FallbackChain::segment(
  self : FallbackChain,
  text : StringView,
) -> Array[(Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32)] = []
  let len = text.length()
  if len == 0 {
    return out
  }
  let mut idx = 0
  let mut run_start = 0
  let mut cur_font = self.primary
  let mut first = true
  while idx < len {
    let code = text.at(idx).to_int()
    let step = if code >= 0xD800 && code <= 0xDBFF && idx + 1 < len {
      let lo = text.at(idx + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        2
      } else {
        1
      }
    } else {
      1
    }
    let scalar = if step == 2 {
      0x10000 + ((code - 0xD800) << 10) + (text.at(idx + 1).to_int() - 0xDC00)
    } else {
      code
    }
    let fid = self.resolve(scalar)
    if first {
      cur_font = fid
      run_start = idx
      first = false
    } else if fid != cur_font {
      out.push((run_start, idx, cur_font))
      cur_font = fid
      run_start = idx
    }
    idx = idx + step
  }
  out.push((run_start, len, cur_font))
  out
}
