//! A non-embedded simple font, given a TrueType program of its own.
//!
//! The font keeps its codes: each code of the source font draws the glyph of
//! the character its encoding names, found in a stand-in face. The program
//! holds only those glyphs and a Macintosh Roman cmap that maps each code
//! byte to its glyph, so a reader needs no encoding to draw it.

use std::collections::{BTreeSet, HashMap};
use std::fmt;

use sha2::{Digest, Sha256};

use super::sfnt::{mac_cmap, with_cmap};
use crate::fonts::font_dict::standard_encoding_lookup;
use crate::fonts::{Encoding, FontMetrics, TrueTypeFont};
use crate::object::Object;
use crate::writer::ObjectSerializer;

/// What each of the 256 codes of a simple font draws.
pub(crate) type Codes = [Option<char>; 256];

/// Why a font cannot be given a program.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum RetrofitError {
    /// The font's encoding does not say which character a code draws.
    Encoding(String),
    /// The stand-in face has no glyph for a character the font draws.
    NoGlyph { code: u8, ch: char },
    /// The program would need a glyph id a one-byte cmap cannot hold.
    TooManyGlyphs,
    /// The stand-in face is not a TrueType face this can use.
    Face(String),
    /// Cutting the program down failed.
    Subset(String),
}

impl fmt::Display for RetrofitError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Encoding(what) => write!(f, "the encoding does not name its characters ({what})"),
            Self::NoGlyph { code, ch } => {
                write!(f, "the substitute has no glyph for U+{:04X} (code {code})", *ch as u32)
            },
            Self::TooManyGlyphs => write!(f, "the substitute would need more than 256 glyphs"),
            Self::Face(what) => write!(f, "the substitute face is unusable ({what})"),
            Self::Subset(what) => write!(f, "cutting the substitute down failed ({what})"),
        }
    }
}

fn single_char(text: String) -> Option<char> {
    let mut chars = text.chars();
    let first = chars.next()?;
    chars.next().is_none().then_some(first)
}

/// The codes of a font from its encoding alone, never from its /ToUnicode.
pub(crate) fn codes_from(
    encoding: &Encoding,
    multi_char: &HashMap<u8, String>,
    differences: &HashMap<u8, String>,
) -> Result<Codes, RetrofitError> {
    let mut codes: Codes = [None; 256];
    match encoding {
        Encoding::Standard(name) => {
            if let Some(code) = differences.keys().min() {
                return Err(RetrofitError::Encoding(format!(
                    "/Differences name with no single character at code {code}"
                )));
            }
            // The lookup answers ASCII for a name it does not know, so only
            // the three encodings a simple text font names are read.
            if !matches!(name.as_str(), "StandardEncoding" | "WinAnsiEncoding" | "MacRomanEncoding")
            {
                return Err(RetrofitError::Encoding(name.clone()));
            }
            for code in 0..=255u8 {
                codes[code as usize] = standard_encoding_lookup(name, code).and_then(single_char);
            }
        },
        Encoding::Custom(map) => {
            if let Some(code) = multi_char.keys().min() {
                return Err(RetrofitError::Encoding(format!(
                    "/Differences name with no single character at code {code}"
                )));
            }
            if let Some(code) = differences.keys().filter(|code| !map.contains_key(code)).min() {
                return Err(RetrofitError::Encoding(format!(
                    "/Differences name with no single character at code {code}"
                )));
            }
            for (code, ch) in map {
                codes[*code as usize] = Some(*ch);
            }
        },
        Encoding::Identity => return Err(RetrofitError::Encoding("Identity".to_string())),
    }
    Ok(codes)
}

/// A font dictionary and the objects it refers to.
pub(crate) struct Retrofit {
    /// The simple font dictionary, to stand in the place of the source's.
    pub font: HashMap<String, Object>,
    /// The font program, its descriptor and its ToUnicode map, by object id.
    pub objects: Vec<(u32, Object)>,
}

/// A simple TrueType font that draws `codes` with glyphs of `face`.
///
/// `alloc` hands out the object ids, in the order font file, descriptor,
/// ToUnicode.
pub(crate) fn retrofit(
    face: &[u8],
    codes: &Codes,
    alloc: &mut dyn FnMut() -> u32,
) -> Result<Retrofit, RetrofitError> {
    let font = TrueTypeFont::parse(face).map_err(|e| RetrofitError::Face(e.to_string()))?;
    let metrics = FontMetrics::from_font(&font);

    let mut original: [Option<u16>; 256] = [None; 256];
    for (code, ch) in codes.iter().enumerate() {
        if let Some(ch) = *ch {
            let gid = font
                .glyph_id(ch as u32)
                .ok_or(RetrofitError::NoGlyph { code: code as u8, ch })?;
            original[code] = Some(gid);
        }
    }
    let (Some(first), Some(last)) = (
        original.iter().position(Option::is_some),
        original.iter().rposition(Option::is_some),
    ) else {
        return Err(RetrofitError::Encoding("no code".to_string()));
    };

    let used: BTreeSet<u16> = original.iter().flatten().copied().collect();
    let (subset, remapper) = crate::fonts::subset_font_bytes(face, 0, &used)
        .map_err(|e| RetrofitError::Subset(e.to_string()))?;
    let mut glyphs = [0u8; 256];
    for (code, gid) in original.iter().enumerate() {
        if let Some(gid) = gid {
            let new = remapper
                .get(*gid)
                .ok_or_else(|| RetrofitError::Subset("a glyph is missing from the subset".into()))?;
            glyphs[code] = u8::try_from(new).map_err(|_| RetrofitError::TooManyGlyphs)?;
        }
    }
    let program = with_cmap(&subset, &mac_cmap(&glyphs))
        .ok_or_else(|| RetrofitError::Face("subset is not a glyf sfnt".to_string()))?;

    let hash = Sha256::digest(&program);
    let tag: String = hash[..6].iter().map(|b| char::from(b'A' + b % 26)).collect();
    let base_font = format!("{tag}+{}", metrics.name);

    let file_id = alloc();
    let descriptor_id = alloc();
    let to_unicode_id = alloc();

    let program_length = ObjectSerializer::integer(program.len() as i64);
    let file = Object::stream(
        HashMap::from([
            ("Length".to_string(), program_length.clone()),
            ("Length1".to_string(), program_length),
        ]),
        bytes::Bytes::from(program),
    );

    let (llx, lly, urx, ury) = metrics.pdf_bbox();
    let descriptor = ObjectSerializer::dict(vec![
        ("Type", ObjectSerializer::name("FontDescriptor")),
        ("FontName", ObjectSerializer::name(&base_font)),
        // Symbolic: the codes are the font's own, not a named encoding's.
        ("Flags", ObjectSerializer::integer(i64::from((metrics.flags & !(1 << 5)) | (1 << 2)))),
        (
            "FontBBox",
            Object::Array(
                [llx, lly, urx, ury]
                    .into_iter()
                    .map(|v| ObjectSerializer::integer(i64::from(v)))
                    .collect(),
            ),
        ),
        ("ItalicAngle", Object::Real(f64::from(metrics.italic_angle))),
        ("Ascent", ObjectSerializer::integer(i64::from(metrics.pdf_ascender()))),
        ("Descent", ObjectSerializer::integer(i64::from(metrics.pdf_descender()))),
        ("CapHeight", ObjectSerializer::integer(i64::from(metrics.pdf_cap_height()))),
        ("StemV", ObjectSerializer::integer(i64::from(metrics.stem_v))),
        ("FontFile2", ObjectSerializer::reference(file_id, 0)),
    ]);

    let cmap = to_unicode(codes);
    let to_unicode = Object::stream(
        HashMap::from([("Length".to_string(), ObjectSerializer::integer(cmap.len() as i64))]),
        bytes::Bytes::from(cmap),
    );

    let widths: Vec<Object> = (first..=last)
        .map(|code| {
            let width = original[code].map_or(0, |gid| font.glyph_width(gid));
            ObjectSerializer::integer(i64::from(width))
        })
        .collect();
    let font_dict = HashMap::from([
        ("Type".to_string(), ObjectSerializer::name("Font")),
        ("Subtype".to_string(), ObjectSerializer::name("TrueType")),
        ("BaseFont".to_string(), ObjectSerializer::name(&base_font)),
        ("FirstChar".to_string(), ObjectSerializer::integer(first as i64)),
        ("LastChar".to_string(), ObjectSerializer::integer(last as i64)),
        ("Widths".to_string(), Object::Array(widths)),
        ("FontDescriptor".to_string(), ObjectSerializer::reference(descriptor_id, 0)),
        ("ToUnicode".to_string(), ObjectSerializer::reference(to_unicode_id, 0)),
    ]);

    Ok(Retrofit {
        font: font_dict,
        objects: vec![(file_id, file), (descriptor_id, descriptor), (to_unicode_id, to_unicode)],
    })
}

/// A ToUnicode CMap with one `bfchar` line per mapped code.
fn to_unicode(codes: &Codes) -> Vec<u8> {
    let mapped: Vec<(usize, char)> = codes
        .iter()
        .enumerate()
        .filter_map(|(code, ch)| ch.map(|ch| (code, ch)))
        .collect();
    let mut out = String::from(
        "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n\
         /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n\
         /CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n\
         1 begincodespacerange\n<00> <FF>\nendcodespacerange\n",
    );
    for block in mapped.chunks(100) {
        out.push_str(&format!("{} beginbfchar\n", block.len()));
        for (code, ch) in block {
            let mut units = [0u16; 2];
            let hex: String =
                ch.encode_utf16(&mut units).iter().map(|unit| format!("{unit:04X}")).collect();
            out.push_str(&format!("<{code:02X}> <{hex}>\n"));
        }
        out.push_str("endbfchar\n");
    }
    out.push_str("endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n");
    out.into_bytes()
}

#[cfg(test)]
mod tests {
    use super::super::faces::standard_text_face;
    use super::*;
    use crate::object::StreamBody;

    const TWELVE: [&str; 12] = [
        "Helvetica",
        "Helvetica-Bold",
        "Helvetica-Oblique",
        "Helvetica-BoldOblique",
        "Times-Roman",
        "Times-Bold",
        "Times-Italic",
        "Times-BoldItalic",
        "Courier",
        "Courier-Bold",
        "Courier-Oblique",
        "Courier-BoldOblique",
    ];

    fn standard() -> Codes {
        codes_from(&Encoding::Standard("StandardEncoding".into()), &HashMap::new(), &HashMap::new())
            .unwrap()
    }

    fn run(face: &[u8], codes: &Codes) -> Retrofit {
        let mut next = 10;
        retrofit(face, codes, &mut || {
            next += 1;
            next
        })
        .unwrap()
    }

    fn program(retrofit: &Retrofit) -> Vec<u8> {
        match &retrofit.objects[0].1 {
            Object::Stream { body: StreamBody::Inline(bytes), .. } => bytes.to_vec(),
            other => panic!("the font file is not an inline stream: {other:?}"),
        }
    }

    #[test]
    fn every_standard_and_winansi_code_has_a_glyph_in_all_twelve_faces() {
        let mut missing = Vec::new();
        for name in TWELVE {
            let face = ttf_parser::Face::parse(standard_text_face(name).unwrap(), 0).unwrap();
            for encoding in ["StandardEncoding", "WinAnsiEncoding"] {
                for code in 0..=255u8 {
                    let Some(ch) = standard_encoding_lookup(encoding, code).and_then(single_char)
                    else {
                        continue;
                    };
                    if face.glyph_index(ch).is_none() {
                        missing.push(format!("{name} {encoding} {code:#04X} U+{:04X}", ch as u32));
                    }
                }
            }
        }
        assert!(missing.is_empty(), "{missing:?}");
    }

    #[test]
    fn a_retrofit_font_draws_each_code_with_its_glyph() {
        let face_bytes = standard_text_face("Helvetica").unwrap();
        let made = run(face_bytes, &standard());
        let program = program(&made);
        let subset = ttf_parser::Face::parse(&program, 0).unwrap();
        let whole = ttf_parser::Face::parse(face_bytes, 0).unwrap();
        let cmap = subset.tables().cmap.unwrap();
        let mac = cmap.subtables.into_iter().next().unwrap();
        for (code, ch) in [(0x27u32, '\u{2019}'), (0xA9, '\u{0027}'), (0xAE, '\u{FB01}')] {
            let drawn = mac.glyph_index(code).expect("the code has a glyph");
            let want = whole.glyph_index(ch).unwrap();
            assert_eq!(
                subset.glyph_hor_advance(drawn),
                whole.glyph_hor_advance(want),
                "code {code:#04X} draws U+{:04X}",
                ch as u32
            );
        }
        // the three advances differ, so the check above tells the glyphs apart
        let advances: BTreeSet<_> = ['\u{2019}', '\u{0027}', '\u{FB01}']
            .iter()
            .map(|ch| whole.glyph_hor_advance(whole.glyph_index(*ch).unwrap()))
            .collect();
        assert_eq!(advances.len(), 3);
    }

    #[test]
    fn widths_are_the_program_s_advances() {
        let face_bytes = standard_text_face("Times-Roman").unwrap();
        let made = run(face_bytes, &standard());
        let program = program(&made);
        let subset = ttf_parser::Face::parse(&program, 0).unwrap();
        let mac = subset.tables().cmap.unwrap().subtables.into_iter().next().unwrap();
        let first = made.font["FirstChar"].as_integer().unwrap() as u32;
        let last = made.font["LastChar"].as_integer().unwrap() as u32;
        let widths = made.font["Widths"].as_array().unwrap();
        assert_eq!(widths.len() as u32, last - first + 1);
        let codes = standard();
        for code in first..=last {
            let width = widths[(code - first) as usize].as_integer().unwrap();
            match (codes[code as usize], mac.glyph_index(code)) {
                (Some(_), Some(gid)) => {
                    let advance = i64::from(subset.glyph_hor_advance(gid).unwrap());
                    let scaled = advance * 1000 / i64::from(subset.units_per_em());
                    assert!((width - scaled).abs() <= 1, "code {code}: {width} vs {scaled}");
                },
                _ => assert_eq!(width, 0, "code {code} draws nothing"),
            }
        }
    }

    #[test]
    fn the_same_input_gives_the_same_bytes() {
        let face = standard_text_face("Courier-Bold").unwrap();
        let one = run(face, &standard());
        let two = run(face, &standard());
        assert_eq!(program(&one), program(&two));
        assert_eq!(one.font["BaseFont"], two.font["BaseFont"]);
    }

    #[test]
    fn a_differences_name_with_no_character_is_refused() {
        let map = HashMap::from([(65u8, 'A')]);
        let differences = HashMap::from([(66u8, "nosuchglyph".to_string())]);
        let refused = codes_from(&Encoding::Custom(map.clone()), &HashMap::new(), &differences);
        assert!(matches!(refused, Err(RetrofitError::Encoding(_))), "{refused:?}");
        let several = HashMap::from([(66u8, "ff".to_string())]);
        let refused = codes_from(&Encoding::Custom(map), &several, &HashMap::new());
        assert!(matches!(refused, Err(RetrofitError::Encoding(_))), "{refused:?}");
    }

    #[test]
    fn a_symbolic_builtin_encoding_is_refused() {
        let refused = codes_from(
            &Encoding::Standard("SymbolicBuiltIn".into()),
            &HashMap::new(),
            &HashMap::new(),
        );
        assert!(matches!(refused, Err(RetrofitError::Encoding(_))), "{refused:?}");
        let refused = codes_from(&Encoding::Identity, &HashMap::new(), &HashMap::new());
        assert!(matches!(refused, Err(RetrofitError::Encoding(_))), "{refused:?}");
    }
}
