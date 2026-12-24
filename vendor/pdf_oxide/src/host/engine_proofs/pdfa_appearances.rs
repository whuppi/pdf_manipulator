//! The conversion gives an annotation with no normal appearance one: a widget
//! the appearance its field value gives, a checkbox a state dictionary, any
//! other annotation a form that draws nothing.

use super::support::{open_editor_from_bytes, pdf_from_objects};
use crate::cancel::CancelCheck;
use crate::editor::DocumentEditor;
use crate::host::dispatch::edit_convert_to_pdf_a;
use crate::object::Object;

/// A page with a text field (4), a checked box (5) and a note (6), none with
/// an appearance, and the form's Helvetica (7), which has no program.
fn annotated_page() -> Vec<u8> {
    pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R] \
          /DR << /Font << /Helv 7 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>\nendobj\n"
            .to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] \
          /Annots [4 0 R 5 0 R 6 0 R] >>\nendobj\n"
            .to_vec(),
        b"4 0 obj\n<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (Hello) \
          /Rect [50 150 150 170] /DA (/Helv 12 Tf 0 g) /F 4 >>\nendobj\n"
            .to_vec(),
        b"5 0 obj\n<< /Type /Annot /Subtype /Widget /FT /Btn /T (box) /V /Yes /AS /Yes \
          /Rect [50 100 70 120] /F 4 >>\nendobj\n"
            .to_vec(),
        b"6 0 obj\n<< /Type /Annot /Subtype /Text /Contents (note) \
          /Rect [100 100 120 120] /F 4 >>\nendobj\n"
            .to_vec(),
        b"7 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica \
          /Encoding /WinAnsiEncoding >>\nendobj\n"
            .to_vec(),
    ])
}

fn converted() -> DocumentEditor {
    let mut editor = open_editor_from_bytes(&annotated_page(), "pdfa_appearances");
    edit_convert_to_pdf_a(&mut editor, 2, &CancelCheck::none()).unwrap();
    editor
}

/// The staged object an annotation's `/AP /N` names (or holds).
fn normal_of(editor: &DocumentEditor, annotation: u32) -> Object {
    let Some(Object::Dictionary(dict)) = editor.get_modified(annotation) else {
        panic!("annotation {annotation} is not staged as a dictionary");
    };
    let ap = dict.get("AP").unwrap_or_else(|| panic!("annotation {annotation} has no /AP"));
    let ap = match ap {
        Object::Reference(r) => editor.get_modified(r.id).expect("the /AP is staged").clone(),
        other => other.clone(),
    };
    ap.as_dict()
        .and_then(|d| d.get("N"))
        .unwrap_or_else(|| panic!("annotation {annotation} has no /AP /N"))
        .clone()
}

fn staged(editor: &DocumentEditor, object: &Object) -> Object {
    let id = object.as_reference().expect("a reference").id;
    editor.get_modified(id).expect("the object is staged").clone()
}

/// A text field's appearance is a form that shows its value in a font that
/// has a program. No Dart read reports the staged objects.
#[test]
fn a_text_field_gets_an_appearance_with_an_embedded_font() {
    let editor = converted();
    let form = staged(&editor, &normal_of(&editor, 4));
    let dict = form.as_dict().expect("the appearance is a stream");
    assert_eq!(dict.get("Subtype").and_then(Object::as_name), Some("Form"));
    let resources = dict.get("Resources").and_then(Object::as_dict).expect("resources");
    let fonts = resources.get("Font").and_then(Object::as_dict).expect("fonts");
    assert!(!fonts.is_empty());
    for font in fonts.values() {
        let font = staged(&editor, font);
        let descriptor = font
            .as_dict()
            .and_then(|f| f.get("FontDescriptor"))
            .expect("the font has a descriptor");
        let descriptor = staged(&editor, descriptor);
        assert!(descriptor.as_dict().unwrap().contains_key("FontFile2"));
    }
}

/// A checked box gets a state dictionary that holds its state. No Dart read
/// reports the staged objects.
#[test]
fn a_checkbox_gets_a_state_dictionary() {
    let editor = converted();
    let Object::Dictionary(states) = normal_of(&editor, 5) else {
        panic!("the normal appearance of a box is a state dictionary");
    };
    let on = states.get("Yes").expect("the state the box is in");
    assert!(staged(&editor, on).as_dict().unwrap().contains_key("BBox"));
}

/// A note gets a form of its rectangle that draws nothing. No Dart read
/// reports the staged objects.
#[test]
fn a_text_annotation_gets_an_empty_form() {
    let editor = converted();
    let form = staged(&editor, &normal_of(&editor, 6));
    let Object::Stream { dict, body } = form else { panic!("the appearance is a stream") };
    assert_eq!(dict.get("Subtype").and_then(Object::as_name), Some("Form"));
    let bbox: Vec<f64> = dict
        .get("BBox")
        .and_then(Object::as_array)
        .expect("a box")
        .iter()
        .map(|n| n.as_real().or_else(|| n.as_integer().map(|i| i as f64)).unwrap())
        .collect();
    assert_eq!(bbox, vec![0.0, 0.0, 20.0, 20.0]);
    assert!(dict.get("Resources").is_none());
    assert_eq!(body.len(), 0);
}
