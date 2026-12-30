// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Script segmentation and complex-script shaping state machines for Arabic/Syriac
// joining forms, Indic/Thai/Myanmar/Khmer syllable reordering, and Hangul Jamo.

///|
/// High-level shaping script group derived from `@moonucd/script`.
#derive(Eq, Debug)
pub(all) enum ShapingScript {
  Common
  Latin
  Arabic
  Indic
  Hangul
  Cjk
  Other
}

///|
/// A contiguous script run indexed by UTF-16 code unit offsets into the input text.
#derive(Eq, Debug)
pub(all) struct ScriptRun {
  start : Int32
  stop : Int32
  script : ShapingScript
}

///|
/// Contextual Arabic/Syriac joining form mapped to OpenType positional feature tags.
#derive(Eq, Debug)
pub(all) enum JoiningForm {
  Isol
  Init
  Medi
  Fina
}

///|
/// OpenType feature tag (`"isol"`, `"init"`, `"medi"`, or `"fina"`) for this joining form.
pub fn JoiningForm::feature_tag(self : JoiningForm) -> String {
  match self {
    Isol => "isol"
    Init => "init"
    Medi => "medi"
    Fina => "fina"
  }
}

///|
/// Joining capability class for Arabic and Syriac code points.
#derive(Eq, Debug)
pub(all) enum ArabicJoin {
  NonJoining
  RightJoining
  DualJoining
  Transparent
}

///|
/// Hangul Jamo classification for `ljmo`/`vjmo`/`tjmo` composition.
#derive(Eq, Debug)
pub(all) enum JamoClass {
  Leading
  Vowel
  Trailing
  Syllable
  Other
}

///|
/// Map a Unicode scalar value to its shaping script group.
pub fn classify_script(ch : Char) -> ShapingScript {
  match @script.script(ch) {
    Common | Inherited => Common
    Latin => Latin
    Arabic | Syriac | Nko | Mandaic | Adlam | HanifiRohingya => Arabic
    Devanagari
    | Bengali
    | Gurmukhi
    | Gujarati
    | Oriya
    | Tamil
    | Telugu
    | Kannada
    | Malayalam
    | Sinhala
    | Myanmar
    | Khmer
    | Thai
    | Lao
    | Tibetan => Indic
    Hangul => Hangul
    Han | Hiragana | Katakana | KatakanaOrHiragana | Bopomofo => Cjk
    _ => Other
  }
}

///|
/// Segment `text` into contiguous `ScriptRun`s.
/// `Common`/`Inherited` characters attach to the preceding strong script, or to
/// the first following strong script when they appear at the start of the text.
pub fn segment_scripts(text : StringView) -> Array[ScriptRun] {
  let items = decode_chars_with_offsets(text)
  if items.is_empty() {
    return []
  }
  let scripts : Array[ShapingScript] = items.map(it => classify_script(it.2))
  let mut prev = ShapingScript::Common
  for i = 0; i < scripts.length(); i = i + 1 {
    if scripts[i] == Common {
      scripts[i] = prev
    } else {
      prev = scripts[i]
    }
  }
  let mut next = ShapingScript::Common
  let mut i = scripts.length() - 1
  while i >= 0 {
    if scripts[i] == Common {
      scripts[i] = next
    } else {
      next = scripts[i]
    }
    i = i - 1
  }
  let runs : Array[ScriptRun] = []
  let mut run_start = items[0].0
  let mut run_stop = items[0].1
  let mut run_script = scripts[0]
  for j = 1; j < items.length(); j = j + 1 {
    if scripts[j] != run_script {
      runs.push({ start: run_start, stop: run_stop, script: run_script, })
      run_start = items[j].0
      run_script = scripts[j]
    }
    run_stop = items[j].1
  }
  runs.push({ start: run_start, stop: run_stop, script: run_script, })
  runs
}

///|
/// Classify an Arabic or Syriac code point into its contextual joining group.
pub fn arabic_joining(ch : Char) -> ArabicJoin {
  let cp = ch.to_int()
  if in_spans(cp, [
      0x0610, 0x061A, 0x064B, 0x065F, 0x0670, 0x0670, 0x06D6, 0x06DC, 0x06DF, 0x06E4,
      0x06E7, 0x06E8, 0x06EA, 0x06ED, 0x0711, 0x0711, 0x0730, 0x074A,
    ]) {
    Transparent
  } else if cp == 0x0640 {
    DualJoining
  } else if in_spans(cp, [
      0x0622, 0x0625, 0x0627, 0x0627, 0x0629, 0x0629, 0x062F, 0x0632, 0x0648, 0x0648,
      0x0671, 0x0671, 0x0688, 0x0699, 0x06C0, 0x06C0, 0x06C3, 0x06CB, 0x06CD, 0x06CD,
      0x06CF, 0x06CF, 0x06D2, 0x06D3, 0x06D5, 0x06D5, 0x0710, 0x0710, 0x0715, 0x0716,
      0x0718, 0x0719, 0x0728, 0x0728, 0x072A, 0x072A, 0x072C, 0x072C, 0x072F, 0x072F,
    ]) {
    RightJoining
  } else if in_spans(cp, [
      0x0626, 0x0628, 0x062A, 0x062E, 0x0633, 0x063F, 0x0641, 0x0647, 0x0649, 0x064A,
      0x066E, 0x0687, 0x069A, 0x06BF, 0x06C1, 0x06C2, 0x06CC, 0x06CC, 0x06CE, 0x06CE,
      0x06D0, 0x06D1, 0x06FA, 0x06FC, 0x06FF, 0x06FF, 0x0712, 0x0714, 0x0717, 0x0717,
      0x071A, 0x0727, 0x0729, 0x0729, 0x072B, 0x072B, 0x072D, 0x072E,
    ]) {
    DualJoining
  } else {
    NonJoining
  }
}

///|
fn find_join(
  joins : Array[ArabicJoin],
  start : Int32,
  step : Int32,
) -> ArabicJoin {
  let mut k = start
  while k >= 0 && k < joins.length() {
    if joins[k] != Transparent {
      return joins[k]
    }
    k = k + step
  }
  NonJoining
}

///|
/// Resolve each code point in `text` to its contextual Arabic joining form
/// (`Isol`, `Init`, `Medi`, `Fina`), skipping transparent diacritics.
pub fn resolve_arabic_forms(text : StringView) -> Array[JoiningForm] {
  let joins = decode_chars_with_offsets(text).map(it => arabic_joining(it.2))
  let forms : Array[JoiningForm] = []
  for i = 0; i < joins.length(); i = i + 1 {
    let cur = joins[i]
    if cur == NonJoining || cur == Transparent {
      forms.push(Isol)
      continue
    }
    let lp = find_join(joins, i - 1, -1) == DualJoining
    let next = find_join(joins, i + 1, 1)
    let ln = cur == DualJoining && (next == DualJoining || next == RightJoining)
    forms.push(
      match (lp, ln) {
        (true, true) => Medi
        (true, false) => Fina
        (false, true) => Init
        (false, false) => Isol
      },
    )
  }
  forms
}

///|
/// Whether `ch` is an Indic virama/halant that forms consonant conjuncts.
pub fn is_indic_virama(ch : Char) -> Bool {
  (
    [
      0x094D, 0x09CD, 0x0A4D, 0x0ACD, 0x0B4D, 0x0BCD, 0x0C4D, 0x0CCD, 0x0D4D, 0x0DCA,
      0x0E3A, 0x1039, 0x17D2,
    ] : ReadOnlyArray[Int32]).contains(ch.to_int())
}

///|
/// Whether `ch` is a pre-base vowel sign in Indic, Thai, Lao, Myanmar, or Khmer.
pub fn is_indic_prebase_matra(ch : Char) -> Bool {
  let c = ch.to_int()
  ([0x093F, 0x09BF, 0x0A3F, 0x0ABF, 0x0B47, 0x1031] : ReadOnlyArray[Int32]).contains(
    c,
  ) ||
  in_spans(c, [
    0x09C7, 0x09C8, 0x0BC6, 0x0BC8, 0x0D46, 0x0D48, 0x0DD9, 0x0DDA, 0x0E40, 0x0E44,
    0x0EC0, 0x0EC4, 0x17C1, 0x17C3,
  ])
}

///|
/// Whether `ch` is the base Ra consonant for Indic `Reph` reordering.
pub fn is_indic_reph(ch : Char) -> Bool {
  (
    [0x0930, 0x09B0, 0x0AB0, 0x0B30, 0x0C30, 0x0CB0, 0x0D30] :
    ReadOnlyArray[Int32]).contains(ch.to_int())
}

///|
/// Reorder pre-base matras (`pref`/`pres`) and leading `Ra + Virama` (`Reph`)
/// clusters according to Indic/Southeast Asian syllable shaping rules.
pub fn reorder_indic(
  text : StringView,
  glyphs : Array[ShapedGlyph],
) -> Array[ShapedGlyph] {
  let items = decode_chars_with_offsets(text)
  if glyphs.length() < 2 || items.length() != glyphs.length() {
    return glyphs.copy()
  }
  let chars : Array[Char] = items.map(it => it.2)
  let out = glyphs.copy()
  let n = out.length()
  for i = 1; i < n; i = i + 1 {
    if is_indic_prebase_matra(chars[i]) {
      let mut target = i - 1
      while target >= 2 && is_indic_virama(chars[target - 1]) {
        target = target - 2
      }
      if target < i {
        let (m, mc) = (out[i], chars[i])
        let mut k = i
        while k > target {
          out[k] = out[k - 1]
          chars[k] = chars[k - 1]
          k = k - 1
        }
        out[target] = m
        chars[target] = mc
      }
    }
  }
  let mut i = 0
  while i + 2 < n {
    if is_indic_reph(chars[i]) && is_indic_virama(chars[i + 1]) {
      let (r0, r1, base) = (out[i], out[i + 1], out[i + 2])
      let (c0, c1, cb) = (chars[i], chars[i + 1], chars[i + 2])
      out[i] = base
      out[i + 1] = r0
      out[i + 2] = r1
      chars[i] = cb
      chars[i + 1] = c0
      chars[i + 2] = c1
      i = i + 3
    } else {
      i = i + 1
    }
  }
  out
}

///|
/// Classify a Hangul code point into leading (`L`), vowel (`V`), trailing (`T`),
/// or precomposed syllable.
pub fn jamo_class(ch : Char) -> JamoClass {
  match ch.to_int() {
    0x1100..<=0x115F | 0xA960..<=0xA97C => Leading
    0x1160..<=0x11A7 | 0xD7B0..<=0xD7C6 => Vowel
    0x11A8..<=0x11FF | 0xD7CB..<=0xD7FB => Trailing
    0xAC00..<=0xD7A3 => Syllable
    _ => Other
  }
}

///|
/// OpenType Jamo feature toggles corresponding to a Hangul code point.
pub fn hangul_features(ch : Char) -> Array[Feature] {
  match jamo_class(ch) {
    Leading => [Feature::new("ljmo")]
    Vowel => [Feature::new("vjmo")]
    Trailing => [Feature::new("tjmo")]
    _ => []
  }
}

///|
/// Shape `text` using script-aware feature activation, Arabic contextual joining,
/// Indic syllable reordering, and Hangul Jamo composition.
pub fn shape_complex(
  text : StringView,
  glyphs : Array[@model.GlyphId],
  clusters : Array[Int32],
  advances : Array[Int32],
  gsub? : Gsub,
  gpos? : Gpos,
  kern? : @table.Kern,
  features~ : Array[Feature] = default_features(),
  direction? : Direction,
  stages~ : Array[&ShapeStage] = [],
) -> Array[ShapedGlyph] {
  let mut dominant = ShapingScript::Common
  for r in segment_scripts(text) {
    if r.script != Common && r.script != Other {
      dominant = r.script
      break
    }
  }
  let dir = direction.unwrap_or(
    if dominant == Arabic {
      Direction::Rtl
    } else {
      Direction::Ltr
    },
  )
  let extra_tags = match dominant {
    Arabic => ["rlig", "isol", "init", "medi", "fina", "curs"]
    Indic => ["rphf", "pref", "pres", "abvs", "blws", "psts", "haln"]
    Hangul => ["ljmo", "vjmo", "tjmo"]
    _ => []
  }
  let active = ensure_features(features, extra_tags)
  let mut run = init_run(glyphs, clusters, advances)
  match gsub {
    Some(table) if dominant == Arabic => {
      let forms = resolve_arabic_forms(text)
      if forms.length() == run.length() {
        for i = 0; i < run.length(); i = i + 1 {
          let single = table.apply([run[i]], [
            Feature::new(forms[i].feature_tag()),
          ])
          if !single.is_empty() {
            run[i] = single[0]
          }
        }
      }
      let non_pos = active
        .iter()
        .filter(f => {
          f.tag != "isol" &&
          f.tag != "init" &&
          f.tag != "medi" &&
          f.tag != "fina"
        })
        .collect()
      run = table.apply(run, non_pos)
    }
    Some(table) => run = table.apply(run, active)
    None => ()
  }
  if dominant == Indic {
    run = reorder_indic(text, run)
  }
  finish_run(run, gpos, kern, active, dir, stages)
}
