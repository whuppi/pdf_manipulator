//! A PDF name is a string of bytes (ISO 32000-1 §7.3.5): the engine holds it
//! as a `String` with one character per byte, U+0000 to U+00FF, whether the
//! file spells the byte raw or as `#XX`, and every writer gives the same
//! byte back.
//!
//! No Dart battery sees it: the wire carries names as UTF-8 text, so a
//! battery cannot tell the character U+00E9 from the two bytes of its UTF-8
//! form, and the parser's token values and the serializer's escape table are
//! not reachable from it.

use crate::content::{parse_content_stream, Operator};
use crate::host::name_bytes::escape_name;
use crate::object::Object;
use crate::parser::parse_object;
use crate::writer::ObjectSerializer;

/// The bytes a name may spell raw: not white-space, not a delimiter.
fn is_regular(byte: u8) -> bool {
    !matches!(
        byte,
        0x00 | b'\t' | b'\n' | 0x0C | b'\r' | b' ' | b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%'
    )
}

fn name_of(source: &[u8]) -> String {
    match parse_object(source).expect("a name parses").1 {
        Object::Name(name) => name,
        other => panic!("not a name: {other:?}"),
    }
}

/// Every byte of a name reads as the character of its value, spelled raw or
/// as `#XX`, and a raw byte that is no UTF-8 is no empty name.
#[test]
fn a_name_byte_reads_as_the_character_of_its_value() {
    for byte in 0..=255u8 {
        let want = format!("F{}", char::from(byte));
        let escaped = format!("/F#{byte:02X}");
        assert_eq!(name_of(escaped.as_bytes()), want, "escaped byte {byte:#04x}");
        if is_regular(byte) {
            assert_eq!(name_of(&[b"/F".as_slice(), &[byte]].concat()), want, "raw byte {byte:#04x}");
        }
    }
}

/// Two names that differ only in a byte that is no UTF-8 stay two names.
#[test]
fn names_with_different_invalid_bytes_differ() {
    assert_ne!(name_of(b"/F\xE9"), name_of(b"/F\xE8"));
    assert_ne!(name_of(b"/F\xE9"), String::new());
    assert_eq!(name_of(b"/F\xC3\xA9"), "F\u{C3}\u{A9}");
}

/// A content stream reads an operand name the same way an object does.
#[test]
fn a_content_stream_reads_a_name_byte_the_way_an_object_does() {
    for spelling in [b"/F\xE9 12 Tf".as_slice(), b"/F#E9 12 Tf"] {
        let operators = parse_content_stream(spelling).expect("the stream parses");
        assert!(
            matches!(&operators[..], [Operator::Tf { font, .. }] if font == "F\u{E9}"),
            "{operators:?}"
        );
    }
}

/// A name the serializer writes parses back to the same characters, for every
/// byte, and the bytes written are `#XX` for each one that is not a regular
/// printable ASCII character.
#[test]
fn a_serialized_name_reads_back_byte_for_byte() {
    let serializer = ObjectSerializer::new();
    for byte in 0..=255u8 {
        let name = format!("F{}", char::from(byte));
        let written = serializer.serialize(&Object::Name(name.clone()));
        let printable = (0x21..=0x7E).contains(&byte) && is_regular(byte) && byte != b'#';
        let want = if printable { format!("/F{}", char::from(byte)) } else { format!("/F#{byte:02X}") };
        assert_eq!(written, want.as_bytes(), "byte {byte:#04x}");
        assert_eq!(name_of(&written), name, "byte {byte:#04x}");
    }
}

/// A dictionary key is a name: the serializer writes each of two keys that
/// differ in one non-UTF-8 byte as its own bytes, and the dictionary has both
/// entries after the read.
#[test]
fn two_dictionary_keys_with_invalid_bytes_stay_two() {
    let (_, parsed) = parse_object(b"<< /F\xE9 1 /F\xE8 2 >>").expect("the dictionary parses");
    let Object::Dictionary(dict) = &parsed else { panic!("not a dictionary") };
    assert_eq!(dict.len(), 2);
    let written = ObjectSerializer::new().serialize(&parsed);
    let (_, again) = parse_object(&written).expect("the written dictionary parses");
    assert_eq!(again, parsed);
}

/// A content writer spells a name through `escape_name`: a space, a
/// delimiter and `#` are escaped, a byte above 0x7E is its own `#XX`.
#[test]
fn escape_name_writes_each_character_as_its_byte() {
    assert_eq!(escape_name("Plain-1.2_x"), "Plain-1.2_x");
    assert_eq!(escape_name("F X"), "F#20X");
    assert_eq!(escape_name("F(Y)"), "F#28Y#29");
    assert_eq!(escape_name("A#B/C%D"), "A#23B#2FC#25D");
    assert_eq!(escape_name("F\u{E9}\u{C3}\u{A9}"), "F#E9#C3#A9");
    assert_eq!(escape_name("\u{0}\u{7F}"), "#00#7F");
}
