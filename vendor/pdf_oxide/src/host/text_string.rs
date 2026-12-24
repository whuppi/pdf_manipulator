//! The one codec for PDF text strings (ISO 32000-1 §7.9.2.2): every reader
//! and writer of a title, name, description, field value or any other text
//! string in the engine goes through [`decode_pdf_text_string`] and
//! [`encode_pdf_text_string`], and through [`pdfdoc_char`] for a single code.
//!
//! PDFDocEncoding here is Table D.2 of ISO 32000-1 Annex D.3 byte for byte:
//! the accents at 0x18–0x1F, the punctuation block at 0x80–0x9E, the Euro
//! sign at 0xA0, and the control codes, 0x7F, 0x9F and 0xAD undefined.

/// The character a PDFDocEncoding code stands for, or `None` for a code the
/// table leaves undefined (0x00–0x08, 0x0B, 0x0C, 0x0E–0x17, 0x7F, 0x9F, 0xAD).
pub fn pdfdoc_char(code: u8) -> Option<char> {
    const ACCENTS: [char; 8] = [
        '\u{02D8}', // breve
        '\u{02C7}', // caron
        '\u{02C6}', // circumflex
        '\u{02D9}', // dot above
        '\u{02DD}', // double acute
        '\u{02DB}', // ogonek
        '\u{02DA}', // ring above
        '\u{02DC}', // small tilde
    ];
    const PUNCTUATION: [char; 31] = [
        '\u{2022}', // 0x80 bullet
        '\u{2020}', // dagger
        '\u{2021}', // double dagger
        '\u{2026}', // ellipsis
        '\u{2014}', // em dash
        '\u{2013}', // en dash
        '\u{0192}', // florin
        '\u{2044}', // fraction slash
        '\u{2039}', // single left angle quote
        '\u{203A}', // single right angle quote
        '\u{2212}', // minus
        '\u{2030}', // per mille
        '\u{201E}', // double low-9 quote
        '\u{201C}', // left double quote
        '\u{201D}', // right double quote
        '\u{2018}', // left single quote
        '\u{2019}', // right single quote
        '\u{201A}', // single low-9 quote
        '\u{2122}', // trade mark
        '\u{FB01}', // fi
        '\u{FB02}', // fl
        '\u{0141}', // L with stroke
        '\u{0152}', // OE
        '\u{0160}', // S with caron
        '\u{0178}', // Y with diaeresis
        '\u{017D}', // Z with caron
        '\u{0131}', // dotless i
        '\u{0142}', // l with stroke
        '\u{0153}', // oe
        '\u{0161}', // s with caron
        '\u{017E}', // z with caron (0x9E)
    ];
    match code {
        0x09 | 0x0A | 0x0D => Some(code as char),
        0x00..=0x17 => None,
        0x18..=0x1F => Some(ACCENTS[usize::from(code - 0x18)]),
        0x20..=0x7E => Some(code as char),
        0x7F | 0x9F | 0xAD => None,
        0x80..=0x9E => Some(PUNCTUATION[usize::from(code - 0x80)]),
        0xA0 => Some('\u{20AC}'),
        0xA1..=0xFF => Some(code as char),
    }
}

/// The PDFDocEncoding code of a character, or `None` when the table has none.
fn pdfdoc_code(c: char) -> Option<u8> {
    if let Ok(code) = u8::try_from(u32::from(c)) {
        if pdfdoc_char(code) == Some(c) {
            return Some(code);
        }
    }
    (0x18..=0x1F)
        .chain(0x80..=0xA0)
        .find(|&code| pdfdoc_char(code) == Some(c))
}

/// A text string as PDF bytes: PDFDocEncoding when every character has a
/// code in it, else UTF-16BE after the `FE FF` byte-order mark.
pub fn encode_pdf_text_string(s: &str) -> Vec<u8> {
    let codes: Option<Vec<u8>> = s.chars().map(pdfdoc_code).collect();
    if let Some(codes) = codes {
        return codes;
    }
    let mut bytes = vec![0xFE, 0xFF];
    for unit in s.encode_utf16() {
        bytes.extend_from_slice(&unit.to_be_bytes());
    }
    bytes
}

/// The text of a PDF text string.
///
/// - `FE FF` → UTF-16BE; `FF FE` → UTF-16LE (not in the spec, found in the
///   wild); `EF BB BF` → UTF-8 (legal since ISO 32000-2).
/// - No byte-order mark, and the bytes are valid UTF-8 with at least one
///   multi-byte sequence → UTF-8. The spec says PDFDocEncoding, but
///   LibreOffice-class producers write raw UTF-8 names and values; read as
///   PDFDocEncoding they come out as mojibake that breaks fill-by-name. Pure
///   ASCII reads the same under both.
/// - Anything else → PDFDocEncoding, with U+FFFD for an undefined code: a
///   dropped byte would make two different names read the same.
pub fn decode_pdf_text_string(bytes: &[u8]) -> String {
    if let Some(units) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        return utf16(units, u16::from_be_bytes);
    }
    if let Some(units) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        return utf16(units, u16::from_le_bytes);
    }
    if let Some(utf8) = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        return String::from_utf8_lossy(utf8).into_owned();
    }
    if !bytes.is_ascii() {
        if let Ok(s) = std::str::from_utf8(bytes) {
            return s.to_string();
        }
    }
    bytes
        .iter()
        .map(|&b| pdfdoc_char(b).unwrap_or('\u{FFFD}'))
        .collect()
}

fn utf16(bytes: &[u8], unit: fn([u8; 2]) -> u16) -> String {
    let units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| unit([c[0], c[1]]))
        .collect();
    String::from_utf16_lossy(&units)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Table D.2 of ISO 32000-1 Annex D.3, one entry per code (`None` is the
    /// table's "U": undefined).
    fn table() -> Vec<Option<u32>> {
        let mut t: Vec<Option<u32>> = vec![None; 256];
        for (code, unicode) in [(0x09, 0x09), (0x0A, 0x0A), (0x0D, 0x0D)] {
            t[code] = Some(unicode);
        }
        for (i, u) in [0x02D8, 0x02C7, 0x02C6, 0x02D9, 0x02DD, 0x02DB, 0x02DA, 0x02DC]
            .into_iter()
            .enumerate()
        {
            t[0x18 + i] = Some(u);
        }
        for code in 0x20..=0x7E {
            t[code] = Some(code as u32);
        }
        for (i, u) in [
            0x2022, 0x2020, 0x2021, 0x2026, 0x2014, 0x2013, 0x0192, 0x2044, 0x2039, 0x203A, 0x2212,
            0x2030, 0x201E, 0x201C, 0x201D, 0x2018, 0x2019, 0x201A, 0x2122, 0xFB01, 0xFB02, 0x0141,
            0x0152, 0x0160, 0x0178, 0x017D, 0x0131, 0x0142, 0x0153, 0x0161, 0x017E,
        ]
        .into_iter()
        .enumerate()
        {
            t[0x80 + i] = Some(u);
        }
        t[0xA0] = Some(0x20AC);
        for code in 0xA1..=0xFF {
            if code != 0xAD {
                t[code] = Some(code as u32);
            }
        }
        t
    }

    #[test]
    fn every_code_matches_the_spec_table() {
        for (code, want) in table().into_iter().enumerate() {
            let got = pdfdoc_char(code as u8).map(u32::from);
            assert_eq!(got, want, "code {code:#04x}");
        }
    }

    #[test]
    fn every_defined_code_round_trips() {
        for code in 0..=255u8 {
            let Some(c) = pdfdoc_char(code) else { continue };
            let s = c.to_string();
            assert_eq!(encode_pdf_text_string(&s), vec![code], "encode {code:#04x}");
            assert_eq!(decode_pdf_text_string(&[code]), s, "decode {code:#04x}");
        }
    }

    #[test]
    fn an_undefined_code_decodes_to_the_replacement_character() {
        for code in [0x00, 0x08, 0x0B, 0x17, 0x7F, 0x9F, 0xAD] {
            assert_eq!(decode_pdf_text_string(&[b'a', code, b'b']), "a\u{FFFD}b");
        }
    }

    #[test]
    fn a_character_without_a_code_writes_utf16be() {
        // The soft hyphen and the control characters have no code, and
        // 0xA0 is the Euro sign here, so the no-break space has none either.
        assert_eq!(encode_pdf_text_string("\u{AD}"), vec![0xFE, 0xFF, 0x00, 0xAD]);
        assert_eq!(encode_pdf_text_string("\u{1}"), vec![0xFE, 0xFF, 0x00, 0x01]);
        assert_eq!(encode_pdf_text_string("\u{A0}"), vec![0xFE, 0xFF, 0x00, 0xA0]);
        assert_eq!(encode_pdf_text_string("\u{20AC}"), vec![0xA0]);
        assert_eq!(encode_pdf_text_string("中"), vec![0xFE, 0xFF, 0x4E, 0x2D]);
        assert_eq!(
            encode_pdf_text_string("𝄞"),
            vec![0xFE, 0xFF, 0xD8, 0x34, 0xDD, 0x1E]
        );
    }

    #[test]
    fn ascii_stays_plain() {
        assert_eq!(encode_pdf_text_string("audit.bin"), b"audit.bin".to_vec());
    }

    #[test]
    fn each_byte_order_mark_picks_its_encoding() {
        assert_eq!(decode_pdf_text_string(&[0xFE, 0xFF, 0x00, 0x41, 0x4E, 0x2D]), "A中");
        assert_eq!(decode_pdf_text_string(&[0xFF, 0xFE, 0x41, 0x00, 0x2D, 0x4E]), "A中");
        assert_eq!(decode_pdf_text_string(&[0xEF, 0xBB, 0xBF, 0xC3, 0xA9]), "é");
    }

    #[test]
    fn raw_utf8_without_a_mark_reads_as_utf8() {
        assert_eq!(decode_pdf_text_string("Zürich".as_bytes()), "Zürich");
        // Valid under PDFDocEncoding only: a lone Latin-1 byte is not UTF-8.
        assert_eq!(decode_pdf_text_string(&[b'Z', 0xFC, b'r']), "Zür");
    }
}
