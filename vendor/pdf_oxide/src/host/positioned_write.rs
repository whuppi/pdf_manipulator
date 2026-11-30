//! Write trait with position tracking — no Seek required.
//!
//! This file is part of the pdf_manipulator host layer (NOT upstream).
//!
//! PDF serialization needs to know byte offsets for the xref table
//! but never seeks backwards. PositionedWrite captures exactly that:
//! sequential Write + "where am I?" position query.
//!
//! Two impls:
//!   CountingWriter<W: Write> — wraps any Write, tracks position via counter.
//!     A position is a count of the bytes written, never a seek that can
//!     fail into 0.
//!   DigestWriter — wraps a PositionedWrite and, when asked, keeps the
//!     SHA-256 of every byte written, for a save that derives a file
//!     identifier from its own output.

use std::io::{self, Write};

/// A writer that knows its current byte position.
pub trait PositionedWrite: Write {
    /// Return the current byte offset in the output stream.
    fn position(&mut self) -> u64;

    /// SHA-256 of every byte written so far, when the writer keeps one.
    fn digest(&self) -> Option<[u8; 32]> {
        None
    }
}

/// Wraps any Write, tracks position with a counter.
pub struct CountingWriter<W: Write> {
    inner: W,
    pos: u64,
}

impl<W: Write> CountingWriter<W> {
    /// Create a new counting writer starting at position 0.
    pub fn new(inner: W) -> Self {
        Self { inner, pos: 0 }
    }

    /// Consume the wrapper and return the inner writer.
    pub fn into_inner(self) -> W {
        self.inner
    }
}

impl<W: Write> Write for CountingWriter<W> {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        let n = self.inner.write(buf)?;
        self.pos += n as u64;
        Ok(n)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.inner.flush()
    }
}

impl<W: Write> PositionedWrite for CountingWriter<W> {
    fn position(&mut self) -> u64 {
        self.pos
    }
}

/// Forwards every write to `inner` and, when `on`, hashes the bytes it took.
pub struct DigestWriter<'a, W: PositionedWrite> {
    inner: &'a mut W,
    hasher: Option<sha2::Sha256>,
}

impl<'a, W: PositionedWrite> DigestWriter<'a, W> {
    /// Wrap `inner`; the digest is kept only when `on`.
    pub fn new(inner: &'a mut W, on: bool) -> Self {
        use sha2::Digest;
        Self {
            inner,
            hasher: on.then(sha2::Sha256::new),
        }
    }
}

impl<W: PositionedWrite> Write for DigestWriter<'_, W> {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        use sha2::Digest;
        let n = self.inner.write(buf)?;
        if let Some(hasher) = self.hasher.as_mut() {
            hasher.update(&buf[..n]);
        }
        Ok(n)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.inner.flush()
    }
}

impl<W: PositionedWrite> PositionedWrite for DigestWriter<'_, W> {
    fn position(&mut self) -> u64 {
        self.inner.position()
    }

    fn digest(&self) -> Option<[u8; 32]> {
        use sha2::Digest;
        self.hasher.as_ref().map(|hasher| hasher.clone().finalize().into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    /// Accepts at most 3 bytes per call to force short writes.
    struct ChunkySink {
        out: Vec<u8>,
    }

    impl Write for ChunkySink {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            let n = buf.len().min(3);
            self.out.extend_from_slice(&buf[..n]);
            Ok(n)
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    #[test]
    fn position_counts_across_writes() {
        let mut w = CountingWriter::new(Vec::new());
        w.write_all(b"abc").unwrap();
        w.write_all(b"de").unwrap();
        w.write_all(b"fghij").unwrap();
        assert_eq!(w.position(), 10);
        assert_eq!(w.into_inner(), b"abcdefghij".to_vec());
    }

    #[test]
    fn position_tracks_short_inner_writes() {
        let mut sink = ChunkySink { out: Vec::new() };
        let mut w = CountingWriter::new(&mut sink);
        w.write_all(&[0u8; 10]).unwrap();
        assert_eq!(w.position(), 10);
        assert_eq!(sink.out.len(), 10);
    }

    #[test]
    fn digest_writer_hashes_what_it_wrote() {
        use sha2::Digest;
        let mut inner = CountingWriter::new(Vec::new());
        let mut on = DigestWriter::new(&mut inner, true);
        on.write_all(b"abc").unwrap();
        on.write_all(b"defgh").unwrap();
        let want: [u8; 32] = sha2::Sha256::digest(b"abcdefgh").into();
        assert_eq!(on.digest(), Some(want));

        let mut other = CountingWriter::new(Vec::new());
        let mut off = DigestWriter::new(&mut other, false);
        off.write_all(b"abc").unwrap();
        assert_eq!(off.digest(), None);
    }

    #[test]
    fn digest_writer_keeps_the_position() {
        let mut sink = CountingWriter::new(ChunkySink { out: Vec::new() });
        let mut w = DigestWriter::new(&mut sink, true);
        w.write_all(&[7u8; 10]).unwrap();
        assert_eq!(w.position(), 10);
        drop(w);
        assert_eq!(sink.into_inner().out.len(), 10);
    }
}
