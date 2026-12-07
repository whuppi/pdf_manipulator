//! The one rule for the bytes of a PDF name (ISO 32000-1 §7.3.5).
//!
//! A name is a string of bytes. The engine holds it as a `String` with one
//! character per byte: the byte `0xE9` is U+00E9, whether the file spells it
//! raw or as `#E9`, and the two bytes of the UTF-8 `é` are the two characters
//! U+00C3 U+00A9. [`name_from_bytes`] reads a spelling into that form,
//! [`escape_name`] writes it back, and a name made from Unicode text goes
//! through [`name_from_text`] first. Nothing else reads or spells a name.

/// A byte of a name that may be written raw: printable ASCII that is neither
/// a delimiter nor `#`.
fn is_plain(byte: u8) -> bool {
    (0x21..=0x7E).contains(&byte)
        && !matches!(
            byte,
            b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%' | b'#'
        )
}

/// The name a spelling holds: each raw byte, and each `#XX` escape, is the
/// character of that value. A `#` not followed by two hex digits is a plain
/// `#`.
pub fn name_from_bytes(spelling: impl AsRef<[u8]>) -> String {
    let bytes = spelling.as_ref();
    let mut name = String::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let byte = bytes[i];
        if byte == b'#' {
            let escaped = bytes
                .get(i + 1..i + 3)
                .and_then(|hex| std::str::from_utf8(hex).ok())
                .and_then(|hex| u8::from_str_radix(hex, 16).ok());
            if let Some(value) = escaped {
                name.push(char::from(value));
                i += 3;
                continue;
            }
        }
        name.push(char::from(byte));
        i += 1;
    }
    name
}

/// The name that holds the UTF-8 bytes of `text`, one character per byte.
/// Use it where a name is made from text a person wrote. A name the engine
/// itself listed and takes back (an image resource name) is not text: it is
/// used as the string it is.
pub fn name_from_text(text: &str) -> String {
    text.bytes().map(char::from).collect()
}

/// The text a name holds when its bytes are UTF-8, or `None` when they are
/// not. The inverse of [`name_from_text`].
pub fn text_from_name(name: &str) -> Option<String> {
    let bytes: Option<Vec<u8>> = name.chars().map(|c| u8::try_from(u32::from(c)).ok()).collect();
    String::from_utf8(bytes?).ok()
}

/// What the host is shown of `name`: its text when its bytes are UTF-8, else
/// its characters as they are. [`name_matches`] finds a name again from
/// either form.
pub fn name_for_host(name: &str) -> String {
    text_from_name(name).unwrap_or_else(|| name.to_string())
}

/// Whether the host string `text` stands for `name`: the same characters, or
/// the text its UTF-8 bytes spell.
pub fn name_matches(name: &str, text: &str) -> bool {
    name == text || text_from_name(name).as_deref() == Some(text)
}

/// The spelling of `name` after the `/`: each character is one byte, and a
/// byte that is no plain printable ASCII character, a delimiter, white-space
/// or `#` is written as `#XX`.
///
/// A character above U+00FF is no byte. It is refused by a debug assertion;
/// a release build writes the bytes of its UTF-8 form.
pub fn escape_name(name: &str) -> String {
    fn push(out: &mut String, byte: u8) {
        use std::fmt::Write;
        if is_plain(byte) {
            out.push(char::from(byte));
        } else {
            let _ = write!(out, "#{byte:02X}");
        }
    }
    let mut out = String::with_capacity(name.len());
    let mut utf8 = [0u8; 4];
    for ch in name.chars() {
        match u8::try_from(u32::from(ch)) {
            Ok(byte) => push(&mut out, byte),
            Err(_) => {
                debug_assert!(false, "the name holds {ch:?}, which is no byte");
                ch.encode_utf8(&mut utf8).bytes().for_each(|byte| push(&mut out, byte));
            },
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_hash_without_two_hex_digits_is_a_hash() {
        assert_eq!(name_from_bytes("A#"), "A#");
        assert_eq!(name_from_bytes("A#2"), "A#2");
        assert_eq!(name_from_bytes("A#ZZ"), "A#ZZ");
        assert_eq!(name_from_bytes("A#20B#23C"), "A B#C");
    }

    #[test]
    fn text_makes_a_name_of_its_utf8_bytes_and_back() {
        let name = name_from_text("\u{E9}");
        assert_eq!(name, "\u{C3}\u{A9}");
        assert_eq!(text_from_name(&name).as_deref(), Some("\u{E9}"));
        assert_eq!(text_from_name("F\u{E9}"), None);
        assert_eq!(text_from_name("\u{4E2D}"), None);
    }

    #[test]
    fn text_matches_a_name_by_its_characters_or_by_its_utf8_text() {
        assert!(name_matches("\u{E9}", "\u{E9}"));
        assert!(name_matches("\u{C3}\u{A9}", "\u{E9}"));
        assert!(!name_matches("\u{C3}\u{A9}", "e"));
        assert!(!name_matches("F\u{E9}", "F"));
    }

    #[cfg(debug_assertions)]
    #[test]
    #[should_panic(expected = "which is no byte")]
    fn a_character_above_u00ff_is_refused_in_debug() {
        let _ = escape_name("\u{4E2D}");
    }
}
