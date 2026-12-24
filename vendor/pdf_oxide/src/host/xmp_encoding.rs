//! An XMP packet in UTF-16 or UTF-32, read as UTF-8.
//!
//! The XMP Specification lets a packet be written in UTF-8, UTF-16 or UTF-32,
//! each in either byte order, and tells which by the first bytes (the byte
//! order mark, or the bytes of the `<` that opens the packet header). The XML
//! reader takes UTF-8 alone, so the decoded stream goes through
//! [`Transcoded`], which sniffs those bytes, drops a UTF-8 byte order mark and
//! converts the other encodings as they are read, a chunk at a time.

use std::io::{self, BufRead, Read};

/// The encoding a packet is written in.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Encoding {
    Utf8,
    Utf16 { little: bool },
    Utf32 { little: bool },
}

/// What the first bytes of a packet say of its encoding, and how many bytes
/// of byte order mark to skip.
fn sniff(head: &[u8]) -> (Encoding, usize) {
    match head {
        [0xEF, 0xBB, 0xBF, ..] => (Encoding::Utf8, 3),
        [0xFF, 0xFE, 0x00, 0x00, ..] => (Encoding::Utf32 { little: true }, 4),
        [0x00, 0x00, 0xFE, 0xFF, ..] => (Encoding::Utf32 { little: false }, 4),
        [0xFF, 0xFE, ..] => (Encoding::Utf16 { little: true }, 2),
        [0xFE, 0xFF, ..] => (Encoding::Utf16 { little: false }, 2),
        [0x3C, 0x00, 0x00, 0x00, ..] => (Encoding::Utf32 { little: true }, 0),
        [0x00, 0x00, 0x00, 0x3C, ..] => (Encoding::Utf32 { little: false }, 0),
        [0x3C, 0x00, ..] => (Encoding::Utf16 { little: true }, 0),
        [0x00, 0x3C, ..] => (Encoding::Utf16 { little: false }, 0),
        _ => (Encoding::Utf8, 0),
    }
}

/// A reader of the packet `inner` yields, as UTF-8.
pub(crate) struct Transcoded<R: BufRead> {
    inner: R,
    encoding: Encoding,
    started: bool,
    /// Bytes of `inner` not yet converted: the tail of a unit, or a high
    /// surrogate waiting for its low one.
    carry: Vec<u8>,
    /// Converted bytes not yet handed out, from `at`.
    out: Vec<u8>,
    at: usize,
}

impl<R: BufRead> Transcoded<R> {
    pub(crate) fn new(inner: R) -> Self {
        Self { inner, encoding: Encoding::Utf8, started: false, carry: Vec::new(), out: Vec::new(), at: 0 }
    }

    fn start(&mut self) -> io::Result<()> {
        self.started = true;
        let head = self.inner.fill_buf()?;
        let (encoding, skip) = sniff(&head[..head.len().min(4)]);
        self.encoding = encoding;
        self.inner.consume(skip);
        Ok(())
    }

    /// Converts the next chunk of `inner` into `out`; false at its end.
    fn refill(&mut self) -> io::Result<bool> {
        let mut chunk = [0u8; 8192];
        let read = self.inner.read(&mut chunk)?;
        if read == 0 {
            return Ok(false);
        }
        self.carry.extend_from_slice(&chunk[..read]);
        self.out.clear();
        self.at = 0;
        let (width, little) = match self.encoding {
            Encoding::Utf16 { little } => (2, little),
            Encoding::Utf32 { little } => (4, little),
            Encoding::Utf8 => unreachable!("UTF-8 is read straight through"),
        };
        let usable = self.carry.len() - self.carry.len() % width;
        let units: Vec<u32> = self.carry[..usable]
            .chunks_exact(width)
            .map(|unit| {
                let mut word = 0u32;
                for (i, byte) in unit.iter().enumerate() {
                    let shift = if little { 8 * i } else { 8 * (width - 1 - i) };
                    word |= u32::from(*byte) << shift;
                }
                word
            })
            .collect();
        let mut consumed = units.len();
        match self.encoding {
            Encoding::Utf16 { .. } => {
                // A high surrogate at the end waits for its low one.
                if units.last().is_some_and(|unit| (0xD800..0xDC00).contains(unit)) {
                    consumed -= 1;
                }
                let words: Vec<u16> = units[..consumed].iter().map(|u| *u as u16).collect();
                self.out.extend(String::from_utf16_lossy(&words).bytes());
            },
            _ => {
                let text: String = units[..consumed].iter().map(|u| char::from_u32(*u).unwrap_or('\u{FFFD}')).collect();
                self.out.extend(text.bytes());
            },
        }
        self.carry.drain(..consumed * width);
        Ok(true)
    }
}

impl<R: BufRead> Read for Transcoded<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if !self.started {
            self.start()?;
        }
        if self.encoding == Encoding::Utf8 {
            return self.inner.read(buf);
        }
        while self.at >= self.out.len() {
            if !self.refill()? {
                return Ok(0);
            }
        }
        let n = buf.len().min(self.out.len() - self.at);
        buf[..n].copy_from_slice(&self.out[self.at..self.at + n]);
        self.at += n;
        Ok(n)
    }
}

impl<R: BufRead> BufRead for Transcoded<R> {
    fn fill_buf(&mut self) -> io::Result<&[u8]> {
        if !self.started {
            self.start()?;
        }
        if self.encoding == Encoding::Utf8 {
            return self.inner.fill_buf();
        }
        while self.at >= self.out.len() {
            if !self.refill()? {
                return Ok(&[]);
            }
        }
        Ok(&self.out[self.at..])
    }

    fn consume(&mut self, amount: usize) {
        if self.encoding == Encoding::Utf8 {
            self.inner.consume(amount);
        } else {
            self.at += amount;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read_all(bytes: &[u8]) -> String {
        let mut text = String::new();
        Transcoded::new(io::BufReader::new(bytes)).read_to_string(&mut text).unwrap();
        text
    }

    #[test]
    fn utf16_without_a_mark_is_told_by_its_first_bytes() {
        let little: Vec<u8> = "<a>é</a>".encode_utf16().flat_map(u16::to_le_bytes).collect();
        let big: Vec<u8> = "<a>é</a>".encode_utf16().flat_map(u16::to_be_bytes).collect();
        assert_eq!(read_all(&little), "<a>é</a>");
        assert_eq!(read_all(&big), "<a>é</a>");
    }

    #[test]
    fn a_byte_order_mark_is_dropped() {
        let mut marked = vec![0xFF, 0xFE];
        marked.extend("<a>𝄞</a>".encode_utf16().flat_map(u16::to_le_bytes));
        assert_eq!(read_all(&marked), "<a>𝄞</a>");
        let mut utf8 = vec![0xEF, 0xBB, 0xBF];
        utf8.extend("<a/>".bytes());
        assert_eq!(read_all(&utf8), "<a/>");
    }

    #[test]
    fn utf32_is_converted() {
        let big: Vec<u8> = "<a>é</a>".chars().flat_map(|c| (c as u32).to_be_bytes()).collect();
        let little: Vec<u8> = "<a>é</a>".chars().flat_map(|c| (c as u32).to_le_bytes()).collect();
        assert_eq!(read_all(&big), "<a>é</a>");
        assert_eq!(read_all(&little), "<a>é</a>");
    }

    #[test]
    fn a_surrogate_pair_split_between_chunks_is_kept() {
        let mut text = String::from("<a>");
        text.push_str(&"𝄞".repeat(5000));
        text.push_str("</a>");
        let bytes: Vec<u8> = text.encode_utf16().flat_map(u16::to_le_bytes).collect();
        assert_eq!(read_all(&bytes), text);
    }

    #[test]
    fn plain_utf8_passes_through() {
        assert_eq!(read_all(b"<a>x</a>"), "<a>x</a>");
    }
}
