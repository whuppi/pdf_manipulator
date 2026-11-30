//! The character codes a content draws with each font object.
//!
//! A font that draws a code its encoding names no character for would be
//! given a program with no glyph for that code, so the conversion looks at
//! what the contents draw before it gives a font one.

use std::collections::{HashMap, HashSet};

use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::Result;
use crate::host::font_subset::{CodeSet, Collector};
use crate::host::resource_prune::{plan, Scope, ScopePage};
use crate::object::Object;

/// The codes each font object of `doc` is shown with, in every content a page of
/// `pages` can paint; `None` when a content could not be followed to its end.
pub(crate) fn drawn_codes(
    doc: &PdfDocument,
    staged: &HashMap<u32, Object>,
    pages: Vec<u32>,
    cancel: &CancelCheck,
) -> Result<Option<HashMap<u32, CodeSet>>> {
    let overrides = HashMap::new();
    let excluded = HashSet::new();
    let mut cuts = HashMap::new();
    let mut collector = Collector::new(doc, staged, &overrides, cancel).recording_codes();
    plan(
        Scope {
            doc,
            staged,
            overrides: &overrides,
            cuts: &mut cuts,
            excluded: &excluded,
            pages: pages.into_iter().map(|id| ScopePage { id, held: false }).collect(),
            page_object: None,
            writers: None,
            glyphs: Some(&mut collector),
        },
        cancel,
    )?;
    Ok(collector.into_codes())
}
