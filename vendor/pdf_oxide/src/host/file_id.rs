//! The trailer file identifier (`/ID`) of a saved file.
//!
//! This file is part of the pdf_manipulator host layer (NOT upstream).
//!
//! PDF/A requires every file to carry one (ISO 19005-2, 6.1.3). A save of a
//! source that has none writes the first sixteen bytes of the SHA-256 of what
//! it wrote, so the same input gives the same bytes. `generate_file_id`, which
//! mixes a random UUID and the clock, stays the identifier of an encrypted
//! save, whose key derivation reads it.

use crate::object::Object;

/// Whether `id` is a trailer /ID a reader can use: an array of two non-empty strings.
pub(crate) fn usable(id: &Object) -> bool {
    match id {
        Object::Array(parts) => {
            parts.len() == 2
                && parts
                    .iter()
                    .all(|part| matches!(part, Object::String(s) if !s.is_empty()))
        },
        _ => false,
    }
}

/// The identifier a save writes for a file that has none: the first 16 bytes of `digest`.
pub(crate) fn from_digest(digest: [u8; 32]) -> Vec<u8> {
    digest[..16].to_vec()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn string(bytes: &[u8]) -> Object {
        Object::String(bytes.to_vec())
    }

    #[test]
    fn usable_needs_two_non_empty_strings() {
        assert!(usable(&Object::Array(vec![string(b"a"), string(b"b")])));
        assert!(!usable(&Object::Array(vec![string(b"a")])));
        assert!(!usable(&Object::Array(vec![string(b"a"), string(b"")])));
        assert!(!usable(&Object::Array(vec![string(b""), string(b"b")])));
        assert!(!usable(&Object::Array(vec![string(b"a"), Object::Integer(1)])));
        assert!(!usable(&Object::Array(Vec::new())));
        assert!(!usable(&string(b"ab")));
    }

    #[test]
    fn from_digest_takes_the_first_sixteen_bytes() {
        let mut digest = [0u8; 32];
        for (i, b) in digest.iter_mut().enumerate() {
            *b = i as u8;
        }
        assert_eq!(from_digest(digest), (0u8..16).collect::<Vec<u8>>());
    }
}
