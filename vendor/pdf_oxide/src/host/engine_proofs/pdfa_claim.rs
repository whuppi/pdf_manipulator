//! The conversion marks a file as PDF/A only when it fixed every problem, and
//! a font program is written once for the fonts that share one encoding.

use super::support::{open_editor_from_bytes, pdf_from_objects, stream_object};
use crate::cancel::CancelCheck;
use crate::host::dispatch::edit_convert_to_pdf_a;
use crate::object::Object;

/// A page that draws with each of `fonts`, one font object per name, as
/// `/F1`, `/F2`, ... , the font objects being 5 and up. Its content shows
/// `text` (a PDF string body) in `/F1`.
fn document_showing(fonts: &[&str], text: &str) -> Vec<u8> {
    let resources: String =
        (0..fonts.len()).map(|i| format!("/F{} {} 0 R ", i + 1, 5 + i)).collect();
    let mut objects = vec![
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        format!(
            "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] \
             /Resources << /Font << {resources}>> >> /Contents 4 0 R >>\nendobj\n"
        )
        .into_bytes(),
        stream_object(4, "", format!("BT /F1 12 Tf 20 100 Td ({text}) Tj ET").as_bytes()),
    ];
    for (i, font) in fonts.iter().enumerate() {
        objects.push(format!("{} 0 obj\n{font}\nendobj\n", 5 + i).into_bytes());
    }
    pdf_from_objects(&objects)
}

fn document(fonts: &[&str]) -> Vec<u8> {
    document_showing(fonts, "Hello")
}

/// A conversion that cannot embed a font stages neither the identification
/// nor the output intent, so the file is not taken for PDF/A. No Dart battery
/// can observe this: no Dart read reports the XMP packet or the output intent.
#[test]
fn a_conversion_that_cannot_embed_a_font_stages_no_identification() {
    let file = document(&["<< /Type /Font /Subtype /Type1 /BaseFont /Symbol >>"]);
    let mut editor = open_editor_from_bytes(&file, "pdfa_claim_symbol");
    edit_convert_to_pdf_a(&mut editor, 2, &CancelCheck::none()).unwrap();
    match editor.get_modified(1) {
        None => {},
        Some(Object::Dictionary(catalog)) => {
            assert!(!catalog.contains_key("Metadata"), "no XMP packet is staged");
            assert!(!catalog.contains_key("OutputIntents"), "no output intent is staged");
        },
        Some(other) => panic!("the catalog is not a dictionary: {other:?}"),
    }
}

/// A file whose embedded file has no relationship to the document is marked
/// at level 3, which allows embedded files but asks for the relationship and
/// for the file to be listed in an `AF` array: the conversion stages the
/// relationship `Unspecified` and the catalog's `AF` entry, then the
/// identification and the output intent. No Dart read reports the staged
/// catalog.
#[test]
fn an_embedded_file_without_a_relationship_gets_one_and_a3_is_marked() {
    let file = pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R \
          /Names << /EmbeddedFiles << /Names [(notes.txt) 5 0 R] >> >> >>\nendobj\n"
            .to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >>\nendobj\n"
            .to_vec(),
        stream_object(4, "", b"q Q"),
        b"5 0 obj\n<< /Type /Filespec /F (notes.txt) /UF (notes.txt) /EF << /F 6 0 R >> >>\nendobj\n"
            .to_vec(),
        stream_object(6, "/Type /EmbeddedFile", b"hello notes"),
    ]);
    let mut editor = open_editor_from_bytes(&file, "pdfa_claim_attachment");
    edit_convert_to_pdf_a(&mut editor, 3, &CancelCheck::none()).unwrap();
    match editor.get_modified(1) {
        Some(Object::Dictionary(catalog)) => {
            assert!(catalog.contains_key("Metadata"), "the XMP packet is staged");
            assert!(catalog.contains_key("OutputIntents"), "the output intent is staged");
            assert!(catalog.contains_key("AF"), "the file is listed in the catalog's AF array");
        },
        other => panic!("the catalog is not staged as a dictionary: {other:?}"),
    }
    match editor.get_modified(5) {
        Some(Object::Dictionary(spec)) => {
            assert_eq!(spec.get("AFRelationship"), Some(&Object::Name("Unspecified".to_string())));
        },
        other => panic!("the file specification is not staged as a dictionary: {other:?}"),
    }
}

/// Two font objects of one name and one encoding get one program between
/// them: both point at the same descriptor. No Dart battery can observe this:
/// the saved bytes read the same either way; only the object graph differs.
#[test]
#[cfg(feature = "rendering")]
fn font_objects_with_one_encoding_share_one_program() {
    let helvetica = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>";
    let file = document(&[helvetica, helvetica]);
    let mut editor = open_editor_from_bytes(&file, "pdfa_claim_shared");
    edit_convert_to_pdf_a(&mut editor, 2, &CancelCheck::none()).unwrap();
    let descriptor = |id: u32| match editor.get_modified(id) {
        Some(Object::Dictionary(font)) => font
            .get("FontDescriptor")
            .and_then(Object::as_reference)
            .unwrap_or_else(|| panic!("font {id} has no descriptor")),
        other => panic!("font {id} is not staged as a dictionary: {other:?}"),
    };
    assert_eq!(descriptor(5), descriptor(6));
}

/// The walk records, per font object, the union of the codes every content a
/// page can paint shows in it: here the page's own and a form XObject's. No
/// Dart read reports the collector's set, which only the conversion reads.
#[test]
#[cfg(feature = "rendering")]
fn the_walk_records_the_codes_each_font_shows() {
    use crate::host::font_embed::drawn_codes;
    use std::collections::HashMap;

    let font = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>";
    let form_resources = "/Type /XObject /Subtype /Form /BBox [0 0 100 100] \
                          /Resources << /Font << /F1 5 0 R >> >>";
    let file = pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] \
          /Resources << /Font << /F1 5 0 R >> /XObject << /Fm1 6 0 R >> >> \
          /Contents 4 0 R >>\nendobj\n"
            .to_vec(),
        stream_object(4, "", b"BT /F1 12 Tf 20 100 Td (AB) Tj ET /Fm1 Do"),
        format!("5 0 obj\n{font}\nendobj\n").into_bytes(),
        stream_object(6, form_resources, b"BT /F1 12 Tf 20 50 Td (BC) Tj ET"),
    ]);
    let editor = open_editor_from_bytes(&file, "pdfa_claim_codes");
    let none: HashMap<u32, Object> = HashMap::new();
    let drawn = drawn_codes(editor.source(), &none, vec![3], &CancelCheck::none())
        .unwrap()
        .expect("every content is followed to its end");
    let set = drawn.get(&5).expect("font 5 is shown");
    let mut codes: Vec<u8> = (0..=255u8)
        .filter(|&code| set[usize::from(code >> 6)] >> (code & 63) & 1 == 1)
        .collect();
    codes.sort_unstable();
    assert_eq!(codes, b"ABC".to_vec());
}

/// A standard font is refused when the content draws a code its encoding names
/// no character for: the font is left as it was and no identification is
/// staged. No Dart read reports the staged objects.
#[test]
#[cfg(feature = "rendering")]
fn a_font_drawn_with_a_code_it_does_not_name_is_refused() {
    let file = document_showing(
        &["<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"],
        "\\001",
    );
    let mut editor = open_editor_from_bytes(&file, "pdfa_claim_unnamed");
    edit_convert_to_pdf_a(&mut editor, 2, &CancelCheck::none()).unwrap();
    assert!(editor.get_modified(5).is_none(), "the font object is not staged");
    match editor.get_modified(1) {
        None => {},
        Some(Object::Dictionary(catalog)) => {
            assert!(!catalog.contains_key("Metadata"), "no XMP packet is staged");
        },
        Some(other) => panic!("the catalog is not a dictionary: {other:?}"),
    }
}

/// The same font drawn only with codes its encoding names is embedded. No Dart
/// read reports the staged objects.
#[test]
#[cfg(feature = "rendering")]
fn a_font_whose_unnamed_codes_are_not_drawn_is_embedded() {
    let file = document_showing(
        &["<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"],
        "AB",
    );
    let mut editor = open_editor_from_bytes(&file, "pdfa_claim_named");
    edit_convert_to_pdf_a(&mut editor, 2, &CancelCheck::none()).unwrap();
    let Some(Object::Dictionary(font)) = editor.get_modified(5) else {
        panic!("the font object is staged as a dictionary");
    };
    assert_eq!(font.get("Subtype").and_then(Object::as_name), Some("TrueType"));
}
