//! pdf_manipulator host layer.
//!
//! This entire module is added by pdf_manipulator for the Flutter bridge.
//! It is NOT part of upstream pdf_oxide.
//!
//! Target-shared modules carry the operation logic and wire format;
//! `native/` (executor threads, condvar I/O) and `wasm/` (JS-callback I/O)
//! are the per-target edges. Each module's own header states its job.

pub mod attachments;
pub mod binary_codec;
pub mod bridge_api;
pub mod constants;
pub mod content;
pub(crate) mod column_flow;
pub(crate) mod deflate;
pub mod dispatch;
pub(crate) mod duplicates;
pub(crate) mod form_choice;
pub(crate) mod journal;
#[cfg(test)]
mod engine_proofs;
#[cfg(test)]
pub(crate) mod flat_extras_seam;
pub mod caches;
pub mod heap;
pub mod group_table;
pub mod piece_budget;
pub mod engine_state;
/// Per-op dispatch units (entry + handler + linker anchor).
pub mod ops;
pub(crate) mod page_prune;
pub(crate) mod sanitize_objects;
#[cfg(feature = "rendering")]
pub(crate) mod chunked;
#[cfg(feature = "rendering")]
pub(crate) mod extract_stream;
#[cfg(feature = "rendering")]
pub(crate) mod render_stream;
pub(crate) mod resource_prune;
pub(crate) mod row_space;
pub(crate) mod ruling_grid;
pub mod file_facts;
pub(crate) mod scan;
pub(crate) mod forward;
pub(crate) mod span_index;
#[cfg(feature = "test-support")]
pub mod probe;
// Every host the tests run on has a thread CPU clock; wasm32 has none.
#[cfg(any(unix, windows))]
pub mod cpu_clock;
pub(crate) mod plain_metadata;
pub mod positioned_write;
pub mod text_string;
pub mod name_bytes;
pub(crate) mod file_id;
// The PDF/A rules and what the conversion does about them ship with the PDF/A feature.
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_checks;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_info;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_fixes;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_file;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_files;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_graphics;
#[cfg(feature = "pdfa")]
pub(crate) mod pdfa_rules;
pub(crate) mod xmp_encoding;
#[cfg(feature = "pdfa")]
pub(crate) mod xmp_identification;
#[cfg(feature = "pdfa")]
pub(crate) mod xmp_predefined;
pub(crate) mod xmp_schemas;
pub(crate) mod xmp_tree;
#[cfg(feature = "pdfa")]
pub(crate) mod xmp_types;
#[cfg(feature = "pdfa")]
pub(crate) mod xmp_validate;
pub(crate) mod page_resources;
pub mod font_optimizer;
pub(crate) mod font_budget;
pub(crate) mod font_subset;
// The faces ship with the same feature pair that carries them today.
#[cfg(all(feature = "pdfa", feature = "rendering"))]
pub(crate) mod font_embed;
#[cfg(all(feature = "pdfa", feature = "rendering"))]
pub(crate) mod appearance_fill;
pub mod images;
pub mod image_embed;
pub(crate) mod staged;
pub(crate) mod incremental;
#[cfg(feature = "rendering")]
pub(crate) mod named_glyphs;
pub(crate) mod ink_index;
pub(crate) mod object_streams;
#[cfg(feature = "signatures")]
pub mod sign;
#[cfg(feature = "signatures")]
pub(crate) mod verify;

#[cfg(not(target_arch = "wasm32"))]
pub mod native;

#[cfg(target_arch = "wasm32")]
pub mod wasm;
