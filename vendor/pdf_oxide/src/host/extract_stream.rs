//! extractImages: the images of some pages, each written to the wire as it
//! is read, never decoded whole.
//!
//! This file is part of the pdf_manipulator host layer (NOT upstream).
//!
//! The images of a page come from `PdfDocument::page_image_handles`, which
//! reads the page's content and the images' dictionaries and decodes nothing.
//! Each one is delivered by what it is stored as:
//!
//! - **A JPEG (`DCTDecode`) or JPEG 2000 (`JPXDecode`) stream** goes through
//!   byte for byte: the stored codestream, decrypted and with any filter
//!   before the codec undone, never decoded. Its soft mask, `/Mask` and
//!   `/Decode` are the caller's to read from the file; they are not applied.
//! - **Every other image** is written as a PNG file, its rows read from the
//!   image cursor (`host::images::stream`) and encoded as they come: a raw
//!   or Flate, LZW or run-length stream, a CCITT stream by line, a JBIG2
//!   bitmap kept at one bit a pixel. The PNG is 1-bit gray for a stencil mask
//!   and for a 1-bit gray image, 8-bit gray for gray, 8-bit RGB for RGB, CMYK
//!   and every other colour space (converted as the renderer converts), and
//!   8-bit RGBA when the image has an `/SMask` or a `/Mask` stream, which is
//!   applied as the alpha channel: a picture extracted without it would show
//!   pixels the page never shows, and a caller cannot get the mask back
//!   from a file that has no room for it. A colour-key `/Mask` array is
//!   applied as alpha too. A 16-bit image is written at 8 bits.
//!
//! The wire is the chunked framing of `host::chunked`, one item per image,
//! whose header is `{ kind = "header", page, index, width, height,
//! bitsPerComponent, encoding, color }`: the descriptor, before any byte.
//!
//! An image narrower or shorter than 8 pixels (a glyph fragment) is not
//! listed, nor is one whose filter the engine does not know: they never
//! were. Nor is one whose own data cannot be decoded, which for every codec
//! means that no row of it can be read (a Flate stream that is not one, a
//! JBIG2 stream with no segment, a JPEG with no frame header): the rest of
//! the call goes on, and the page's later images take the index it would
//! have had. An image that yields some rows is kept and its missing rows are
//! padded. Only a failure of the image's own data skips it: a read error, a
//! cancel, a size limit, a decryption failure and a failing sink fail the
//! call.

use std::io::{Read, Write};

use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::{Error, Result};
use crate::extractors::images::{ColorSpace, PdfFilter, PdfImageHandle};
use crate::host::chunked::{png_error, Encoded, Framer, PNG_CHUNK_BYTES};
use crate::host::images::stream::{ImageCursor, ImageRows};
use crate::object::Object;

/// Images narrower or shorter than this are not extracted.
const MIN_SIDE: u32 = 8;

/// How an image is stored, by the name the wire carries.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Encoding {
    Raw,
    Jpeg,
    Jpx,
    Ccitt,
    Jbig2,
}

impl Encoding {
    fn name(self) -> &'static str {
        match self {
            Self::Raw => "raw",
            Self::Jpeg => "jpeg",
            Self::Jpx => "jpx",
            Self::Ccitt => "ccitt",
            Self::Jbig2 => "jbig2",
        }
    }
}

/// What an image's samples mean, by the name the wire carries.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Color {
    Bilevel,
    Gray,
    Rgb,
    Cmyk,
    Other,
}

impl Color {
    fn name(self) -> &'static str {
        match self {
            Self::Bilevel => "bilevel",
            Self::Gray => "gray",
            Self::Rgb => "rgb",
            Self::Cmyk => "cmyk",
            Self::Other => "other",
        }
    }

    fn of(space: ColorSpace, indexed_base: Option<ColorSpace>) -> Self {
        match space {
            ColorSpace::DeviceGray | ColorSpace::CalGray => Self::Gray,
            ColorSpace::DeviceRGB | ColorSpace::CalRGB => Self::Rgb,
            ColorSpace::DeviceCMYK => Self::Cmyk,
            ColorSpace::ICCBased(1) => Self::Gray,
            ColorSpace::ICCBased(3) => Self::Rgb,
            ColorSpace::ICCBased(4) => Self::Cmyk,
            ColorSpace::Indexed => indexed_base.map_or(Self::Other, |base| Self::of(base, None)),
            _ => Self::Other,
        }
    }
}

/// An image on its way out: what the caller is told first, and the stream
/// the bytes come from.
struct Found {
    width: u32,
    height: u32,
    bits: u8,
    encoding: Encoding,
    color: Color,
    stencil: bool,
}

/// Writes the images drawn on `pages` to `writer` as chunked items, then the
/// terminator. Returns the number of images written.
pub fn extract_images_streamed<W: Write>(
    doc: &PdfDocument,
    pages: &[usize],
    writer: &mut W,
    cancel: &CancelCheck,
) -> Result<usize> {
    let mut framer = Framer::new(writer);
    let mut delivered = 0;
    cancel.each(pages.iter().copied(), |page| {
        let mut index = 0;
        for handle in doc.page_image_handles(page)? {
            cancel.check()?;
            let Some(found) = describe(&handle)? else {
                continue;
            };
            if write_image(doc, &handle, &found, page, index, &mut framer)? {
                index += 1;
                delivered += 1;
            }
        }
        Ok(())
    })?;
    framer.terminate()?;
    Ok(delivered)
}

/// What `handle` is, or `None` for an image that is not listed.
fn describe(handle: &PdfImageHandle<'_>) -> Result<Option<Found>> {
    if handle.width < MIN_SIDE || handle.height < MIN_SIDE {
        return Ok(None);
    }
    let encoding = match handle.filter_chain.last() {
        None
        | Some(
            PdfFilter::FlateDecode
            | PdfFilter::LZWDecode
            | PdfFilter::RunLengthDecode
            | PdfFilter::ASCIIHexDecode
            | PdfFilter::ASCII85Decode
            | PdfFilter::Crypt,
        ) => Encoding::Raw,
        Some(PdfFilter::DCTDecode) => Encoding::Jpeg,
        Some(PdfFilter::JPXDecode) => Encoding::Jpx,
        Some(PdfFilter::CCITTFaxDecode) => Encoding::Ccitt,
        Some(PdfFilter::JBIG2Decode) => Encoding::Jbig2,
        Some(PdfFilter::Other(_)) => return Ok(None),
    };
    let (object, _, _) = handle.stream_parts()?;
    let Object::Stream { dict, .. } = &object else {
        return Ok(None);
    };
    let stencil = matches!(dict.get("ImageMask"), Some(Object::Boolean(true)));
    let indexed = handle.color_space == ColorSpace::Indexed;
    let color = if stencil {
        Color::Bilevel
    } else {
        match Color::of(handle.color_space, handle.indexed_base()) {
            Color::Gray if handle.bits_per_component == 1 && !indexed => Color::Bilevel,
            other => other,
        }
    };
    Ok(Some(Found {
        width: handle.width,
        height: handle.height,
        bits: if stencil { 1 } else { handle.bits_per_component },
        encoding,
        color,
        stencil,
    }))
}

fn write_image<W: Write>(
    doc: &PdfDocument,
    handle: &PdfImageHandle<'_>,
    found: &Found,
    page: usize,
    index: usize,
    framer: &mut Framer<'_, W>,
) -> Result<bool> {
    let (object, _, color_spaces) = handle.stream_parts()?;
    // An image whose own data cannot be decoded is left out before its
    // header is written, so no sink is ever created for it. Any other
    // failure fails the call.
    let rows = match found.encoding {
        Encoding::Jpeg | Encoding::Jpx => None,
        _ => match open_rows(doc, &object, color_spaces, found) {
            Ok(Some(opened)) => Some(opened),
            Ok(None) => return Ok(false),
            Err(e) if undecodable(&e) => return Ok(false),
            Err(other) => return Err(other),
        },
    };
    if rows.is_none() {
        match codestream_readable(&object, found.encoding) {
            Ok(true) => {},
            Ok(false) => return Ok(false),
            Err(e) if undecodable(&e) => return Ok(false),
            Err(other) => return Err(other),
        }
    }
    framer
        .header(|frame| {
            frame.put_i32("page", page as i32);
            frame.put_i32("index", index as i32);
            frame.put_i32("width", found.width as i32);
            frame.put_i32("height", found.height as i32);
            frame.put_i32("bitsPerComponent", i32::from(found.bits));
            frame.put_str("encoding", found.encoding.name());
            frame.put_str("color", found.color.name());
        })
        .map_err(Error::Io)?;
    match rows {
        None => pass_through(&object, framer)?,
        Some(opened) => write_png(doc, &object, opened, found, framer)?,
    }
    framer.end().map_err(Error::Io)?;
    Ok(true)
}

/// Whether `error` says the image's own data cannot be decoded: a decoder
/// refusing it, or a filter reading bytes that are not its format. A read
/// error, a cancel, a size limit and a decryption failure are none of these,
/// and fail the call.
fn undecodable(error: &Error) -> bool {
    match error {
        Error::Decode(_) | Error::Image(_) => true,
        // A filter's refusal of bytes that are not its format, or of a
        // stream that ends before its format allows. A typed error carried
        // through a reader (a cancel, a decryption failure) is not one.
        Error::Io(e) => {
            matches!(
                e.kind(),
                std::io::ErrorKind::InvalidData
                    | std::io::ErrorKind::InvalidInput
                    | std::io::ErrorKind::UnexpectedEof
            ) && !e.get_ref().is_some_and(|inner| inner.is::<Error>())
        },
        _ => false,
    }
}

/// The stored codec stream's reader: the stream's filters before the codec
/// are undone, the codec's own are not.
fn stored_reader(object: &Object) -> Result<Box<dyn Read>> {
    let Object::Stream { dict, body } = object else {
        return Err(Error::Image("image XObject is not a stream".to_string()));
    };
    let owned = body.clone();
    crate::decoders::stream::reader_in(dict, body.origin(), move || owned.owned_reader())
}

/// Whether a JPEG or JPEG 2000 stream has the header of one: the file's
/// signature, and for a JPEG a frame the decoder can read. The codestream is
/// read as far as its header and no further.
fn codestream_readable(object: &Object, encoding: Encoding) -> Result<bool> {
    const JP2_SIGNATURE: [u8; 12] = [0, 0, 0, 12, b'j', b'P', b' ', b' ', 0x0D, 0x0A, 0x87, 0x0A];
    const J2K_SOC_SIZ: [u8; 4] = [0xFF, 0x4F, 0xFF, 0x51];
    let reader = stored_reader(object)?;
    match encoding {
        Encoding::Jpx => {
            let mut head = Vec::new();
            reader.take(12).read_to_end(&mut head).map_err(crate::encryption::stream::from_io)?;
            Ok(head.starts_with(&JP2_SIGNATURE) || head.starts_with(&J2K_SOC_SIZ))
        },
        _ => {
            let mut decoder = jpeg_decoder::Decoder::new(reader.take(1 << 20));
            match decoder.read_info() {
                Ok(()) => Ok(true),
                Err(jpeg_decoder::Error::Io(e)) => Err(crate::encryption::stream::from_io(e)),
                Err(_) => Ok(false),
            }
        },
    }
}

/// The stored codec stream, byte for byte.
fn pass_through<W: Write>(object: &Object, framer: &mut Framer<'_, W>) -> Result<()> {
    let mut reader = stored_reader(object)?;
    let mut chunk = vec![0u8; 64 * 1024];
    loop {
        let n = match reader.read(&mut chunk) {
            Ok(0) => return Ok(()),
            Ok(n) => n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(crate::encryption::stream::from_io(e)),
        };
        framer.push(&chunk[..n]).map_err(Error::Io)?;
    }
}

/// How a row is read and what it becomes: bilevel images (a stencil
/// included) are read as luma and written at one bit a pixel.
enum Source {
    Luma(ImageRows),
    Cursor(ImageCursor),
}

/// An image's rows, opened, with the first already read.
struct Opened {
    source: Source,
    /// The first row, as `source` reads it: one luma byte a pixel for a
    /// stencil, four RGBA bytes a pixel otherwise.
    first: Vec<u8>,
}

/// Opens the rows of the image `object` and reads the first, so that an
/// image whose data yields no row is known before anything of it is written:
/// `None`. An image that yields some rows is kept whole, its missing rows
/// padded.
fn open_rows(
    doc: &PdfDocument,
    object: &Object,
    color_spaces: &std::collections::HashMap<String, Object>,
    found: &Found,
) -> Result<Option<Opened>> {
    let Object::Stream { dict, .. } = object else {
        return Err(Error::Image("image XObject is not a stream".to_string()));
    };
    let mut source = if found.stencil {
        Source::Luma(ImageRows::open_stencil_strict(doc, object)?)
    } else {
        Source::Cursor(ImageCursor::open(
            doc,
            object,
            color_spaces,
            dict.get("SMask"),
            dict.get("Mask"),
            None,
        )?)
    };
    let (width, _) = match &source {
        Source::Luma(rows) => rows.size(),
        Source::Cursor(cursor) => cursor.size(),
    };
    let mut first = vec![0u8; width as usize * if matches!(source, Source::Luma(_)) { 1 } else { 4 }];
    let served = match &mut source {
        Source::Luma(rows) => {
            rows.read(doc, &mut first)?;
            rows.served_from_data()
        },
        Source::Cursor(cursor) => {
            cursor.read_straight(doc, &mut first)?;
            cursor.served_from_data()
        },
    };
    Ok(served.then_some(Opened { source, first }))
}

/// The image as a PNG file, its rows encoded as they are read.
fn write_png<W: Write>(
    doc: &PdfDocument,
    object: &Object,
    opened: Opened,
    found: &Found,
    framer: &mut Framer<'_, W>,
) -> Result<()> {
    let Opened { mut source, first } = opened;
    let Object::Stream { dict, .. } = object else {
        return Err(Error::Image("image XObject is not a stream".to_string()));
    };
    let (width, height) = match &source {
        Source::Luma(rows) => rows.size(),
        Source::Cursor(cursor) => cursor.size(),
    };
    // A mask stream is read in step with the image; a colour-key array
    // clears pixels of the rows themselves. Either is the alpha channel.
    let alpha = matches!(&source, Source::Cursor(c) if c.has_masks() || c.tint_has_alpha())
        || matches!(dict.get("Mask"), Some(Object::Array(_)));
    let (color, depth, samples) = if found.stencil {
        (png::ColorType::Grayscale, png::BitDepth::One, 1)
    } else if alpha {
        (png::ColorType::Rgba, png::BitDepth::Eight, 4)
    } else if found.color == Color::Bilevel {
        (png::ColorType::Grayscale, png::BitDepth::One, 1)
    } else if found.color == Color::Gray {
        (png::ColorType::Grayscale, png::BitDepth::Eight, 1)
    } else {
        (png::ColorType::Rgb, png::BitDepth::Eight, 3)
    };

    let encoded = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let mut encoder = png::Encoder::new(Encoded(std::rc::Rc::clone(&encoded)), width, height);
    encoder.set_color(color);
    encoder.set_depth(depth);
    encoder.set_compression(png::Compression::Balanced);
    encoder.set_filter(png::Filter::Adaptive);
    let mut png = encoder
        .write_header()
        .map_err(png_error)?
        .into_stream_writer_with_size(PNG_CHUNK_BYTES)
        .map_err(png_error)?;
    let drain = |framer: &mut Framer<'_, W>| -> Result<()> {
        let mut bytes = encoded.borrow_mut();
        let result = framer.push(&bytes).map_err(Error::Io);
        bytes.clear();
        result
    };
    drain(framer)?;

    let mut read = first;
    let mut row = Vec::with_capacity(width as usize * samples);
    for y in 0..height {
        crate::cancel::poll()?;
        row.clear();
        match &mut source {
            Source::Luma(rows) => {
                if y > 0 {
                    rows.read(doc, &mut read)?;
                }
                // A stencil's paint is the page's ink: black.
                pack_bits(read.iter().map(|&g| g < 128), &mut row);
            },
            Source::Cursor(cursor) => {
                if y > 0 {
                    cursor.read_straight(doc, &mut read)?;
                }
                match (color, depth) {
                    (_, png::BitDepth::One) => {
                        pack_bits(read.chunks_exact(4).map(|px| px[0] >= 128), &mut row)
                    },
                    (png::ColorType::Rgba, _) => row.extend_from_slice(&read),
                    (png::ColorType::Grayscale, _) => row.extend(read.chunks_exact(4).map(|px| px[0])),
                    _ => {
                        for px in read.chunks_exact(4) {
                            row.extend_from_slice(&px[..3]);
                        }
                    },
                }
            },
        }
        png.write_all(&row).map_err(Error::Io)?;
        drain(framer)?;
    }
    png.finish().map_err(png_error)?;
    drain(framer)
}

/// Packs one bit a pixel, the first pixel in the high bit, a row padded to a
/// whole byte with zeros.
fn pack_bits(bits: impl Iterator<Item = bool>, out: &mut Vec<u8>) {
    let mut byte = 0u8;
    let mut filled = 0u8;
    for bit in bits {
        byte = (byte << 1) | u8::from(bit);
        filled += 1;
        if filled == 8 {
            out.push(byte);
            byte = 0;
            filled = 0;
        }
    }
    if filled > 0 {
        out.push(byte << (8 - filled));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::ErrorKind;

    /// Only a failure of the image's own data leaves the image out: a decoder
    /// refusing it, or a filter reading bytes that are not its format. A
    /// cancel, a size limit, a read error and a decryption failure are not
    /// that.
    #[test]
    fn only_a_failure_of_the_images_own_data_is_undecodable() {
        let io = |kind| Error::Io(std::io::Error::new(kind, "x"));
        assert!(undecodable(&Error::Decode("bad".into())));
        assert!(undecodable(&Error::Image("JBIG2 decode error".into())));
        assert!(undecodable(&io(ErrorKind::InvalidData)));
        assert!(undecodable(&io(ErrorKind::InvalidInput)));
        assert!(!undecodable(&io(ErrorKind::Other)), "a cancel arrives as an Other I/O error");
        assert!(undecodable(&io(ErrorKind::UnexpectedEof)), "a stream that ends before its format");
        assert!(!undecodable(&io(ErrorKind::PermissionDenied)), "a read error");
        assert!(!undecodable(&io(ErrorKind::BrokenPipe)), "a sink error");
        assert!(!undecodable(&super::super::images::limit("too large")), "a size limit");
        assert!(!undecodable(&Error::InvalidPdf("AES: bad padding".into())), "a decryption failure");
        let typed = std::io::Error::new(ErrorKind::InvalidData, Error::InvalidPdf("AES: bad padding".into()));
        assert!(!undecodable(&Error::Io(typed)), "a typed error carried through a reader");
    }
}
