//! A page's /Resources is required (ISO 32000-1 Table 30), own or inherited
//! from an ancestor /Pages node. A full save writes an empty dictionary on a
//! page that has neither, so no reader has to repair it.

use crate::document::PdfDocument;
use crate::object::Object;
use std::collections::HashMap;

/// The longest /Parent chain followed; a longer one is a cycle.
const MAX_DEPTH: usize = 64;

/// `page` with an empty /Resources when it has none of its own and `source`
/// finds none on its ancestors. A page that is not a dictionary, or has a
/// /Resources of any kind, is returned as it is.
pub(crate) fn complete(source: &PdfDocument, page: Object) -> Object {
    let Object::Dictionary(mut dict) = page else { return page };
    if !dict.contains_key("Resources") && !inherited(source, &dict) {
        dict.insert("Resources".to_string(), Object::Dictionary(HashMap::new()));
    }
    Object::Dictionary(dict)
}

/// `page` with an empty /Resources when it has none. A merged page has taken
/// its inheritable entries into its own dictionary already.
pub(crate) fn complete_own(page: Object) -> Object {
    let Object::Dictionary(mut dict) = page else { return page };
    dict.entry("Resources".to_string()).or_insert_with(|| Object::Dictionary(HashMap::new()));
    Object::Dictionary(dict)
}

fn inherited(source: &PdfDocument, page: &HashMap<String, Object>) -> bool {
    let mut parent = page.get("Parent").and_then(|p| p.as_reference());
    for _ in 0..MAX_DEPTH {
        let Some(reference) = parent else { return false };
        let Ok(node) = source.load_object(reference) else { return false };
        let Some(dict) = node.as_dict() else { return false };
        if dict.contains_key("Resources") {
            return true;
        }
        parent = dict.get("Parent").and_then(|p| p.as_reference());
    }
    true
}
