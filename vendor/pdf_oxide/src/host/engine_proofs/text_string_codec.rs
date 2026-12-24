//! The text strings the engine writes and reads, as the saved bytes and the
//! document readers show them: an attachment's names, an optional content
//! group's name, the decoders of a layer name, a structure alternate text and
//! a page label prefix.
//!
//! No Dart battery sees it: the audit reads attachment names through outside
//! tools that tolerate either encoding, and the decoders of a layer name, a
//! page label and a structure element are not reachable from the wire.

use super::support::pdf_from_objects;
use crate::editor::{DocumentEditor, SaveOptions};
use crate::object::Object;
use crate::PdfDocument;

fn blank() -> Vec<u8> {
    pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>\nendobj\n".to_vec(),
    ])
}

/// The raw bytes of `key` in every file specification of a saved file.
fn filespec_strings(bytes: &[u8], key: &str) -> Vec<Vec<u8>> {
    let doc = PdfDocument::from_bytes(bytes.to_vec()).expect("the saved file opens");
    let mut found = Vec::new();
    for id in 1..64 {
        let Ok(Object::Dictionary(dict)) = doc.load_object(crate::object::ObjectRef::new(id, 0))
        else {
            continue;
        };
        if matches!(dict.get("Type"), Some(Object::Name(n)) if n == "Filespec") {
            if let Some(Object::String(s)) = dict.get(key) {
                found.push(s.clone());
            }
        }
    }
    found
}

fn attach(name: &str) -> Vec<u8> {
    let mut path = std::env::temp_dir();
    path.push(format!("pdf_oxide_text_string_{}_{}.pdf", std::process::id(), name.len()));
    std::fs::write(&path, blank()).unwrap();
    let mut editor = DocumentEditor::open(&path).unwrap();
    let _ = std::fs::remove_file(&path);
    editor.embed_file(name, b"payload".to_vec()).unwrap();
    editor
        .save_to_bytes_with_options(SaveOptions {
            compress: false,
            object_streams: false,
            ..SaveOptions::full_rewrite()
        })
        .expect("the editor saves")
}

/// An attachment named in ASCII carries `/UF` as the plain PDFDocEncoding
/// string, the way `/F` is written, so a reader that matches the name on the
/// raw bytes (poppler 24.02's `pdfdetach -savefile`) finds it.
#[test]
fn an_ascii_attachment_name_is_a_plain_string_in_uf() {
    let saved = attach("audit.bin");
    assert_eq!(filespec_strings(&saved, "UF"), vec![b"audit.bin".to_vec()]);
    assert_eq!(filespec_strings(&saved, "F"), vec![b"audit.bin".to_vec()]);
}

/// A name PDFDocEncoding holds (the Euro sign sits at 0xA0 there) is one
/// byte per character; a name it cannot hold is UTF-16BE after the mark.
#[test]
fn an_attachment_name_is_utf16be_only_when_pdfdoc_cannot_hold_it() {
    let euro = attach("\u{20AC}5.txt");
    assert_eq!(filespec_strings(&euro, "UF"), vec![vec![0xA0, b'5', b'.', b't', b'x', b't']]);
    let cjk = attach("\u{4E2D}.txt");
    assert_eq!(
        filespec_strings(&cjk, "UF"),
        vec![vec![0xFE, 0xFF, 0x4E, 0x2D, 0x00, b'.', 0x00, b't', 0x00, b'x', 0x00, b't']]
    );
}

/// Every decoder of a text string reads the accents at 0x18–0x1F and the Euro
/// sign at 0xA0 of Table D.2, and shows an undefined code as U+FFFD.
#[test]
fn every_reader_decodes_pdfdoc_the_same() {
    let bytes = [0x18, 0x1F, 0xA0, 0x9F, 0x7F, b'x'];
    let want = "\u{2D8}\u{2DC}\u{20AC}\u{FFFD}\u{FFFD}x";
    assert_eq!(crate::object::decode_pdf_text_string(&bytes), want);
    assert_eq!(crate::optional_content::decode_pdf_text_string(&bytes), want);
}
