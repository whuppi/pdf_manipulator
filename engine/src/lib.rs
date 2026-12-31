//! The engine library pdf_manipulator ships.
//!
//! The exported C symbols (`executor_*`, `channel_*`,
//! `store_dart_post_cobject`, the `pdf_op_*_anchor` keep anchors) are
//! `#[no_mangle]` items of the vendored engine; linking it here is what puts
//! them in this library.

pub use pdf_oxide;
