//! The header of an ICC profile, as far as the PDF/A rules for output intents
//! (6.2.3) and ICC-based colour spaces (6.2.4.2) read it.

use std::io::Read;

use crate::object::Object;

/// The fields of the 128-byte profile header the rules look at.
pub(super) struct IccHeader {
    /// The device class: `prtr`, `mntr`, `scnr`, `spac`, `abst`, `link`, `nmcl`.
    pub class: String,
    /// The colour space of the data: `RGB `, `CMYK`, `GRAY`, `Lab ` and the others.
    pub space: String,
    /// The major version of the profile.
    pub major: u8,
}

/// The header of the profile that the stream object `stream` holds, or `None`
/// when the stream cannot be read, is shorter than a header or lacks the `acsp`
/// signature.
pub(super) fn header(stream: &Object) -> Option<IccHeader> {
    let mut reader = crate::host::content::parts::decoded_reader(stream).ok()?;
    let mut bytes = [0u8; 128];
    let mut read = 0;
    while read < bytes.len() {
        match reader.read(&mut bytes[read..]) {
            Ok(0) | Err(_) => break,
            Ok(n) => read += n,
        }
    }
    if read < bytes.len() || &bytes[36..40] != b"acsp" {
        return None;
    }
    let text = |range: std::ops::Range<usize>| String::from_utf8_lossy(&bytes[range]).to_string();
    Some(IccHeader { class: text(12..16), space: text(16..20), major: bytes[8] })
}

impl IccHeader {
    /// Whether the profile is one an output intent may hold (6.2.3): an output
    /// or monitor profile of a gray, RGB or CMYK space, below version 5.
    pub fn output_profile_allowed(&self) -> bool {
        matches!(self.class.as_str(), "prtr" | "mntr")
            && matches!(self.space.as_str(), "RGB " | "CMYK" | "GRAY")
            && self.major < 5
    }

    /// Whether the profile is one an ICC-based colour space may hold (6.2.4.2):
    /// an input, display, output or colour-space profile of a gray, RGB, CMYK
    /// or Lab space, below version 5.
    pub fn input_profile_allowed(&self) -> bool {
        matches!(self.class.as_str(), "prtr" | "mntr" | "scnr" | "spac")
            && matches!(self.space.as_str(), "RGB " | "CMYK" | "GRAY" | "Lab ")
            && self.major < 5
    }
}
