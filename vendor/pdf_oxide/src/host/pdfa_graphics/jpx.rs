//! The header of a JPEG 2000 image, as far as the PDF/A rules for JPXDecode
//! images (6.2.8.3) read it: the number of colour channels, the colour
//! specification boxes and the bit depth.

use std::io::Read;

use crate::object::Object;

/// How much of the image is read: the header boxes come first.
const HEADER_BYTES: usize = 64 * 1024;

/// What the `jp2h` header box of the image says.
#[derive(Default)]
pub(super) struct JpxHeader {
    /// The number of channels the image header box (`ihdr`) gives.
    pub channels: Option<u32>,
    /// The bit depth of the image header box, 1 to 38; `None` when it is
    /// variable (the `bpcc` box gives it).
    pub bit_depth: Option<u32>,
    /// Whether a bits-per-component box (`bpcc`) is present.
    pub bpcc: bool,
    /// Each colour specification box (`colr`): method, approximation and, for
    /// the enumerated method, the enumerated colour space.
    pub colour_specs: Vec<(u8, u8, Option<u32>)>,
}

impl JpxHeader {
    /// The colour specification the reader uses: the first with the accurate
    /// approximation value, else the first.
    pub fn spec(&self) -> Option<(u8, u8, Option<u32>)> {
        self.colour_specs.iter().copied().find(|spec| spec.1 == 1).or_else(|| self.colour_specs.first().copied())
    }
}

/// The header of the JPEG 2000 data that the stream object `stream` holds,
/// read from the stream as it is stored, or `None` when it is no JP2 file.
pub(super) fn header(stream: &Object) -> Option<JpxHeader> {
    let Object::Stream { body, .. } = stream else {
        return None;
    };
    let mut bytes = Vec::new();
    body.owned_reader().ok()?.take(HEADER_BYTES as u64).read_to_end(&mut bytes).ok()?;
    if bytes.len() < 12 || bytes[4..8] != *b"jP  " {
        return None;
    }
    let mut header = JpxHeader::default();
    boxes(&bytes, &mut header, 0);
    Some(header)
}

/// Reads the boxes of `data` (a file, or the content of a super box).
fn boxes(data: &[u8], header: &mut JpxHeader, depth: usize) {
    let mut at = 0;
    while at + 8 <= data.len() {
        let length = u32::from_be_bytes([data[at], data[at + 1], data[at + 2], data[at + 3]]) as usize;
        let kind = &data[at + 4..at + 8];
        let (start, end) = match length {
            0 => (at + 8, data.len()),
            1 => {
                if at + 16 > data.len() {
                    return;
                }
                let long = u64::from_be_bytes(data[at + 8..at + 16].try_into().unwrap_or([0; 8])) as usize;
                (at + 16, at.saturating_add(long))
            },
            n => (at + 8, at + n),
        };
        if end < start {
            return;
        }
        let body = &data[start..end.min(data.len())];
        match kind {
            b"jp2h" if depth == 0 => boxes(body, header, depth + 1),
            b"ihdr" if body.len() >= 14 => {
                header.channels = Some(u32::from(u16::from_be_bytes([body[8], body[9]])));
                header.bit_depth = (body[10] != 0xFF).then(|| u32::from(body[10] & 0x7F) + 1);
            },
            b"bpcc" => header.bpcc = true,
            b"colr" if body.len() >= 3 => {
                let enumerated = (body[0] == 1 && body.len() >= 7)
                    .then(|| u32::from_be_bytes([body[3], body[4], body[5], body[6]]));
                header.colour_specs.push((body[0], body[2], enumerated));
            },
            _ => {},
        }
        at = end;
    }
}
