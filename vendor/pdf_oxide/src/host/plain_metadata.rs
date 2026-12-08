//! A save that keeps the metadata stream unfiltered.
//!
//! PDF/A-1 forbids a `Filter` in the metadata stream of the catalog
//! (ISO 19005-1, 6.7.2), and a compressing save deflates every stream it can.
//! The save of a PDF/A-1 file holds a [`Guard`] while it writes; the places that
//! deflate a stream ask [`keeps_plain`] first.

use std::cell::Cell;
use std::collections::HashMap;

use crate::object::Object;

thread_local! {
    static ACTIVE: Cell<bool> = const { Cell::new(false) };
}

/// Holds the rule for as long as it lives.
pub(crate) struct Guard;

/// Starts the rule on this thread.
pub(crate) fn enter() -> Guard {
    ACTIVE.with(|active| active.set(true));
    Guard
}

impl Drop for Guard {
    fn drop(&mut self) {
        ACTIVE.with(|active| active.set(false));
    }
}

/// Whether the stream with this dictionary is written as it is, with no
/// compression: a metadata stream, while a [`Guard`] lives.
pub(crate) fn keeps_plain(dict: &HashMap<String, Object>) -> bool {
    ACTIVE.with(Cell::get) && dict.get("Type").and_then(|t| t.as_name()) == Some("Metadata")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_metadata_stream_under_the_guard_stays_plain() {
        let mut dict = HashMap::new();
        dict.insert("Type".to_string(), Object::Name("Metadata".to_string()));
        assert!(!keeps_plain(&dict));
        {
            let _guard = enter();
            assert!(keeps_plain(&dict));
            dict.insert("Type".to_string(), Object::Name("XObject".to_string()));
            assert!(!keeps_plain(&dict));
        }
        dict.insert("Type".to_string(), Object::Name("Metadata".to_string()));
        assert!(!keeps_plain(&dict));
    }
}
