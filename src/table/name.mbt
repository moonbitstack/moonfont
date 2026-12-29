// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// OpenType `name` table parser decoding UTF-16BE (Windows/Unicode) and
// single-byte MacRoman name records (family, subfamily, PostScript name, etc.).

///|
/// One decoded record from the OpenType `name` table.
#derive(Eq, Debug)
pub(all) struct NameRecord {
  platform_id : Int32
  encoding_id : Int32
  language_id : Int32
  name_id : Int32
  value : String
}

///|
/// Parsed OpenType `name` table.
pub struct Name {
  records : Array[NameRecord]
}

///|
pub fn Name::empty() -> Name {
  { records: [], }
}

///|
fn decode_utf16be(data : BytesView, start : Int32, length : Int32) -> String {
  let sb = StringBuilder()
  let mut i = start
  let end = start + length
  while i + 1 < end && i + 1 < data.length() {
    let unit = (data[i].to_int() << 8) | data[i + 1].to_int()
    sb.write_char(unit.unsafe_to_char())
    i = i + 2
  }
  sb.to_string()
}

///|
fn decode_ascii(data : BytesView, start : Int32, length : Int32) -> String {
  let sb = StringBuilder()
  let end = start + length
  let mut i = start
  while i < end && i < data.length() {
    let b = data[i].to_int()
    if b >= 0 && b < 128 {
      sb.write_char(b.unsafe_to_char())
    } else {
      sb.write_char('?')
    }
    i = i + 1
  }
  sb.to_string()
}

///|
/// Parse an OpenType `name` table from `cursor`.
pub fn Name::parse(
  cursor : @wire.Cursor,
  limits : @model.Limits,
) -> Name raise @model.Refused {
  ignore(limits)
  let data = cursor.all()
  cursor.seek(0)
  let _format = cursor.u16()
  let count = cursor.u16()
  let string_offset = cursor.u16()
  let records : Array[NameRecord] = []
  for _ in 0..<count {
    let platform_id = cursor.u16()
    let encoding_id = cursor.u16()
    let language_id = cursor.u16()
    let name_id = cursor.u16()
    let length = cursor.u16()
    let offset = cursor.u16()
    let start = string_offset + offset
    if start < 0 || start + length > data.length() {
      continue
    }
    let value = if platform_id == 0 ||
      (platform_id == 3 && (encoding_id == 1 || encoding_id == 10)) {
      decode_utf16be(data, start, length)
    } else {
      decode_ascii(data, start, length)
    }
    records.push({ platform_id, encoding_id, language_id, name_id, value, })
  }
  { records, }
}

///|
/// Return the preferred string for `name_id`, favouring Windows English
/// (platform 3, lang 0x0409), then Unicode (platform 0), then first match.
pub fn Name::get(self : Name, name_id : Int32) -> String? {
  let mut unicode_match : String? = None
  let mut first_match : String? = None
  for rec in self.records {
    if rec.name_id == name_id {
      if rec.platform_id == 3 && rec.language_id == 0x0409 {
        return Some(rec.value)
      }
      if rec.platform_id == 0 && unicode_match is None {
        unicode_match = Some(rec.value)
      }
      if first_match is None {
        first_match = Some(rec.value)
      }
    }
  }
  match unicode_match {
    Some(v) => Some(v)
    None => first_match
  }
}

///|
pub fn Name::family(self : Name) -> String? {
  self.get(1)
}

///|
pub fn Name::subfamily(self : Name) -> String? {
  self.get(2)
}

///|
pub fn Name::full_name(self : Name) -> String? {
  self.get(4)
}

///|
pub fn Name::postscript_name(self : Name) -> String? {
  self.get(6)
}
