//! A page needs /Resources, own or inherited; a full save writes an empty
//! dictionary on a page that has neither.

use super::support::pdf_from_objects;
use crate::document::PdfDocument;
use crate::editor::{DocumentEditor, EditableDocument, SaveOptions};
use crate::object::{Object, ObjectRef};

fn plain(id: u32, body: &str) -> Vec<u8> {
    format!("{id} 0 obj\n{body}\nendobj\n").into_bytes()
}

/// A one-page document; `pages` is the extra entries of the /Pages node.
fn document(pages: &str) -> Vec<u8> {
    pdf_from_objects(&[
        plain(1, "<< /Type /Catalog /Pages 2 0 R >>"),
        plain(2, &format!("<< /Type /Pages /Kids [3 0 R] /Count 1 {pages} >>")),
        plain(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>"),
    ])
}

/// The page's own /Resources in the saved bytes; `None` when it has none.
fn own_resources(bytes: Vec<u8>) -> Option<Object> {
    let doc = PdfDocument::from_bytes(bytes).unwrap();
    let page = doc.load_object(ObjectRef::new(3, 0)).unwrap();
    page.as_dict().unwrap().get("Resources").cloned()
}

fn full(source: Vec<u8>, options: SaveOptions) -> Vec<u8> {
    DocumentEditor::from_bytes(source).unwrap().save_to_bytes_with_options(options).unwrap()
}

fn is_empty_dictionary(object: &Option<Object>) -> bool {
    matches!(object, Some(Object::Dictionary(dict)) if dict.is_empty())
}

/// No Dart battery sees it: the saved page dictionary is read from the
/// object table, and no Dart call tells an own /Resources from an inherited one.
#[test]
fn full_save_gives_a_page_with_no_resources_an_empty_dictionary() {
    for compress in [true, false] {
        let options = SaveOptions { compress, ..SaveOptions::full_rewrite() };
        let resources = own_resources(full(document(""), options));
        assert!(is_empty_dictionary(&resources), "compress {compress}: {resources:?}");
    }
}

/// Same case as `full_save_gives_a_page_with_no_resources_an_empty_dictionary`.
#[test]
fn full_save_leaves_the_resources_a_page_inherits_to_its_pages_node() {
    let source = document("/Resources << /Font << >> >>");
    assert!(own_resources(full(source, SaveOptions::full_rewrite())).is_none());
}

/// Same case as `full_save_gives_a_page_with_no_resources_an_empty_dictionary`.
#[test]
fn incremental_save_does_not_rewrite_a_page_with_no_resources() {
    let dir = std::env::temp_dir();
    let src = dir.join(format!("pdf_oxide_page_resources_src_{}.pdf", std::process::id()));
    let out = dir.join(format!("pdf_oxide_page_resources_out_{}.pdf", std::process::id()));
    std::fs::write(&src, document("")).unwrap();
    let mut editor = DocumentEditor::open(&src).unwrap();
    editor.set_title("Appended");
    editor.save_with_options(&out, SaveOptions::incremental()).unwrap();
    let bytes = std::fs::read(&out);
    let _ = std::fs::remove_file(&src);
    let _ = std::fs::remove_file(&out);
    assert!(own_resources(bytes.unwrap()).is_none());
}
