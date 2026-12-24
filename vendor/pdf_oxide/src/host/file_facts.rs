//! The facts about a file's bytes that a parsed object has lost: how an object
//! header is spaced, what follows `stream` and precedes `endstream`, whether
//! `/Length` is the length of the data, how a hex string is written, how big
//! a number or a string is as written.
//!
//! The loader records them where it already reads those bytes (see
//! `PdfDocument::object_facts` and the content lexer); nothing here reads a
//! file. The lexers and the loader take a [`Lexical`] type: [`Silent`] for an
//! ordinary parse, whose methods are empty and whose guard `ON` is a constant,
//! so the code compiles to what it was without the facts; [`Recording`] for a
//! validation, which keeps what it is told.

use std::cell::Cell;

use crate::object::Object;

/// What a lexer or the loader tells of the bytes it reads.
pub trait Lexical {
    /// Whether anything is recorded; a constant, so a guarded block is gone
    /// from the code that records nothing.
    const ON: bool;
    /// What a load of one object keeps of its bytes: nothing for an ordinary
    /// parse, an [`ObjectFacts`] for a validation.
    type Facts: FactSink;
    /// Records how the hex string with these digits is written.
    fn hex(digits: &[u8]);
    /// Records what the content token `raw`, read as `value`, breaks.
    fn token(raw: &[u8], value: &Object);
}

/// An ordinary parse: nothing is recorded.
pub struct Silent;

impl Lexical for Silent {
    const ON: bool = false;
    type Facts = ();
    #[inline(always)]
    fn hex(_: &[u8]) {}
    #[inline(always)]
    fn token(_: &[u8], _: &Object) {}
}

/// A validation: the rules the tokens break are kept for [`take`].
pub struct Recording;

impl Lexical for Recording {
    const ON: bool = true;
    type Facts = ObjectFacts;

    fn hex(digits: &[u8]) {
        let mut count = 0usize;
        // PDF white space is NUL too, which `is_ascii_whitespace` leaves out.
        for c in digits.iter().filter(|c| !c.is_ascii_whitespace() && **c != 0) {
            count += 1;
            if !c.is_ascii_hexdigit() {
                note(HEX_BAD);
            }
        }
        if count % 2 == 1 {
            note(HEX_ODD);
        }
    }

    fn token(raw: &[u8], value: &Object) {
        if raw.first() == Some(&b'<') && raw.get(1) != Some(&b'<') {
            Self::hex(&raw[1..raw.len().saturating_sub(1).max(1)]);
        }
        match value {
            Object::Integer(n) if n.unsigned_abs() > i32::MAX as u64 => note(INT_RANGE),
            Object::String(text) if text.len() > 65535 => note(STRING_LENGTH | STRING_HUGE),
            Object::String(text) if text.len() > 32767 => note(STRING_LENGTH),
            Object::Real(real) if real.abs() > 32767.0 => note(REAL_RANGE),
            Object::Name(name) if name.chars().count() > 127 => note(NAME_LENGTH),
            _ => {},
        }
    }
}

/// A hex string with an odd number of digits.
pub(crate) const HEX_ODD: u8 = 1;
/// A hex string with a character that is no hex digit or white-space.
pub(crate) const HEX_BAD: u8 = 2;
/// An integer outside the 32-bit range.
pub(crate) const INT_RANGE: u8 = 4;
/// A string of more than 32767 bytes.
pub(crate) const STRING_LENGTH: u8 = 8;
/// A name of more than 127 bytes.
pub(crate) const NAME_LENGTH: u8 = 16;
/// A string of more than 65535 bytes, which also sets [`STRING_LENGTH`].
pub(crate) const STRING_HUGE: u8 = 32;
/// A real number of more than 32767 in absolute value.
pub(crate) const REAL_RANGE: u8 = 64;

thread_local! {
    static LEXICAL: Cell<u8> = const { Cell::new(0) };
}

/// The rules the recording tokens of this thread broke since the last call,
/// forgotten by the call.
pub(crate) fn take() -> u8 {
    LEXICAL.with(|c| c.replace(0))
}

fn note(bit: u8) {
    LEXICAL.with(|c| c.set(c.get() | bit));
}

/// Where a load puts the facts of the object it reads; `()` takes none, and
/// its `record` is empty, so what it would have computed is never built.
pub trait FactSink {
    /// Lets `f` write the facts.
    fn record(&mut self, f: impl FnOnce(&mut ObjectFacts));
}

impl FactSink for () {
    #[inline(always)]
    fn record(&mut self, _: impl FnOnce(&mut ObjectFacts)) {}
}

impl FactSink for ObjectFacts {
    fn record(&mut self, f: impl FnOnce(&mut ObjectFacts)) {
        f(self);
    }
}

/// What the loader found of an indirect object's bytes that breaks a rule of
/// ISO 19005-2, 6.1.7.1 and 6.1.9. A default value is a clean object.
#[derive(Debug, Clone, Copy, Default)]
pub struct ObjectFacts {
    /// The object number, generation number and `obj` are not each separated
    /// by one space.
    pub bad_header_spacing: bool,
    /// The object number does not start a line.
    pub bad_number_start: bool,
    /// `obj` is not followed by an end-of-line marker.
    pub bad_obj_end: bool,
    /// `endobj` is not preceded by an end-of-line marker.
    pub bad_endobj_start: bool,
    /// `endobj` is not followed by an end-of-line marker.
    pub bad_endobj_end: bool,
    /// The facts of the stream, when the object is one.
    pub stream: Option<StreamFacts>,
}

/// The same for a stream.
#[derive(Debug, Clone, Copy, Default)]
pub struct StreamFacts {
    /// `stream` is not followed by CRLF or LF.
    pub bad_stream_end: bool,
    /// `endstream` is not preceded by an end-of-line marker.
    pub bad_endstream_start: bool,
    /// `/Length` is not the number of bytes between the end-of-line after
    /// `stream` and the one before `endstream`.
    pub bad_length: bool,
}

fn is_eol_byte(b: u8) -> bool {
    b == b'\n' || b == b'\r'
}

/// The length of the end-of-line marker (CRLF, LF or CR) that starts `bytes`.
fn eol_len(bytes: &[u8]) -> usize {
    match bytes {
        [b'\r', b'\n', ..] => 2,
        [b'\n', ..] | [b'\r', ..] => 1,
        _ => 0,
    }
}

/// Reads the head of an object, `N G obj` and what follows, as
/// `(bad spacing, obj not followed by an end-of-line marker)`.
pub(crate) fn header_facts(buf: &[u8]) -> (bool, bool) {
    let digits = |at: usize| buf.get(at..).unwrap_or(&[]).iter().take_while(|b| b.is_ascii_digit()).count();
    // One digit run, then exactly one space.
    let field = |at: usize| -> Option<usize> {
        let run = digits(at);
        let space = at + run;
        let single = run > 0 && buf.get(space) == Some(&b' ') && !buf.get(space + 1).is_some_and(|b| b.is_ascii_whitespace());
        single.then_some(space + 1)
    };
    let Some(at) = field(0).and_then(field) else {
        return (true, false);
    };
    if !buf.get(at..).is_some_and(|rest| rest.starts_with(b"obj")) {
        return (true, false);
    }
    (false, eol_len(buf.get(at + 3..).unwrap_or(&[])) == 0)
}

/// Whether the byte before an object's number ends a line (or there is none).
pub(crate) fn number_starts_line(before: Option<u8>) -> bool {
    before.is_none_or(is_eol_byte)
}

/// Whether `endobj` at `at` of `buf` is preceded by a line end and followed by
/// one, or by the end of the file; `file_ends` says `buf` ends where the file
/// does. Returns `(bad before, bad after)`.
pub(crate) fn endobj_facts(buf: &[u8], at: usize, file_ends: bool) -> (bool, bool) {
    let before_bad = at == 0 || !is_eol_byte(buf[at - 1]);
    let after = buf.get(at + 6..).unwrap_or(&[]);
    let after_bad = !(after.is_empty() && file_ends) && eol_len(after) == 0;
    (before_bad, after_bad)
}

/// The tail of a stream, from where its data ends: `prev` is the last byte of
/// the data, `tail` the bytes from there on, `declared_holds` whether `/Length`
/// named this very place. Returns the stream's facts and, when the tail holds
/// `endobj`, its `(bad before, bad after)`.
pub(crate) fn stream_tail(prev: Option<u8>, tail: &[u8], declared_holds: bool) -> (StreamFacts, Option<(bool, bool)>) {
    let gap = eol_len(tail);
    let keyword = tail.get(gap..).is_some_and(|rest| rest.starts_with(b"endstream"));
    let prev_eol = prev.is_some_and(is_eol_byte);
    let facts = StreamFacts {
        bad_stream_end: false,
        bad_endstream_start: !(gap > 0 || prev_eol),
        bad_length: !(declared_holds && keyword && (gap > 0 || !prev_eol)),
    };
    if !keyword {
        return (facts, None);
    }
    let rest = tail.get(gap + 9..).unwrap_or(&[]);
    let space = rest.iter().take_while(|b| b.is_ascii_whitespace() || **b == 0).count();
    let endobj = rest.get(space..).filter(|r| r.starts_with(b"endobj")).map(|r| {
        let before_bad = !(space > 0 && space == eol_len(rest));
        let after_bad = !r.get(6..).is_none_or(|a| a.is_empty() || eol_len(a) > 0);
        (before_bad, after_bad)
    });
    (facts, endobj)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bits_of(digits: &[u8]) -> u8 {
        take();
        Recording::hex(digits);
        take()
    }

    #[test]
    fn a_nul_byte_is_white_space_in_a_hex_string() {
        assert_eq!(bits_of(b"4865\x006c6c"), 0);
        assert_eq!(bits_of(b"48 65\t6c\x0c6c"), 0);
        assert_eq!(bits_of(b"486"), HEX_ODD);
        assert_eq!(bits_of(b"48zz"), HEX_BAD);
    }

    #[test]
    fn a_real_and_a_string_over_their_limits_are_noted() {
        take();
        Recording::token(b"40000.5", &Object::Real(40000.5));
        assert_eq!(take(), REAL_RANGE);
        Recording::token(b"(x)", &Object::String(vec![0; 40000]));
        assert_eq!(take(), STRING_LENGTH);
        Recording::token(b"(x)", &Object::String(vec![0; 70000]));
        assert_eq!(take(), STRING_LENGTH | STRING_HUGE);
    }
}
