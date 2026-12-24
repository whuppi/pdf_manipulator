//! Four form findings of the outside audit, each proved on the engine's own
//! objects: how a checkbox with no `/V` reads, what removing a radio group
//! leaves in the saved file, how an FDF export encodes a text string, and
//! what a built radio group writes.

use super::redact_save::{obj, write_pdf};
use super::support::open_editor_from_bytes;
use crate::editor::{DocumentEditor, SaveOptions};
use crate::geometry::Rect;
use crate::host::dispatch::{doc_export_form_data, doc_form_fields, edit_remove_form_field};
use crate::object::Object;
use crate::writer::{PdfWriter, RadioButtonGroup};
use crate::PdfDocument;

/// A form with a checkbox that has no `/V`, a radio group `color` whose two
/// widgets carry no `/T`, and a text group `group` whose only kid `kid` has
/// a `/T` and nothing else.
fn form() -> Vec<u8> {
    write_pdf(&[
        obj(1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 9 0 R] >> >>"),
        obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        obj(
            3,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [5 0 R 7 0 R 8 0 R 10 0 R] >>",
        ),
        obj(
            5,
            "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /Rect [20 20 40 40] /F 4 /P 3 0 R >>",
        ),
        obj(6, "<< /FT /Btn /Ff 32768 /T (color) /V /Off /Kids [7 0 R 8 0 R] >>"),
        obj(
            7,
            "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [20 60 40 80] /AS /Off /P 3 0 R >>",
        ),
        obj(
            8,
            "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [60 60 80 80] /AS /Off /P 3 0 R >>",
        ),
        obj(9, "<< /T (group) /FT /Tx /V (shared) /Kids [10 0 R] >>"),
        obj(
            10,
            "<< /Type /Annot /Subtype /Widget /Parent 9 0 R /T (kid) /Rect [20 100 120 120] /P 3 0 R >>",
        ),
    ])
}

fn open(bytes: &[u8]) -> PdfDocument {
    PdfDocument::from_bytes(bytes.to_vec()).expect("the file opens")
}

fn saved(editor: &mut DocumentEditor) -> Vec<u8> {
    editor
        .save_to_bytes_with_options(SaveOptions {
            compress: false,
            object_streams: false,
            ..SaveOptions::full_rewrite()
        })
        .expect("the editor saves")
}

/// The widget annotations the pages' `/Annots` list.
fn page_widgets(doc: &PdfDocument) -> usize {
    let mut count = 0;
    for page_ref in doc.all_page_refs().unwrap() {
        let page = doc.load_object(page_ref).unwrap();
        let annots = match page.as_dict().and_then(|d| d.get("Annots")) {
            Some(Object::Array(a)) => a.clone(),
            Some(Object::Reference(r)) => match doc.load_object(*r).unwrap() {
                Object::Array(a) => a,
                _ => Vec::new(),
            },
            _ => Vec::new(),
        };
        for annot in annots {
            let Some(r) = annot.as_reference() else { continue };
            let widget = doc
                .load_object(r)
                .ok()
                .and_then(|o| o.as_dict().cloned())
                .is_some_and(|d| matches!(d.get("Subtype"), Some(Object::Name(n)) if n == "Widget"));
            if widget {
                count += 1;
            }
        }
    }
    count
}

/// An outside reader (qpdf) lists a checkbox with no `/V` as off; the wire
/// row says so, where it said "no value" before.
///
/// No Dart battery sees it: the Dart value of a missing `/V` is decided by
/// the wire row this proof reads.
#[test]
fn a_checkbox_with_no_v_reads_unchecked() {
    let mut doc = open(&form());
    let rows = doc_form_fields(&mut doc).unwrap();
    let agree = rows.iter().find(|r| r.name == "agree").expect("the checkbox is listed");
    assert_eq!(agree.field_type, "checkbox");
    assert_eq!(agree.value_kind, "checked", "a checkbox with no /V is {}", agree.value_kind);
    assert!(!agree.checked);
}

/// Removing a radio group removes its widgets from the pages as well: it
/// and its kids leave the AcroForm and every `/Annots`.
///
/// No Dart battery sees it: what is left in `/Annots` besides the widgets a
/// reader counts is a property of the written objects.
#[test]
fn removing_a_radio_group_removes_its_widgets() {
    let mut editor = open_editor_from_bytes(&form(), "form_audit_remove_radio");
    edit_remove_form_field(&mut editor, "color").unwrap();
    let bytes = saved(&mut editor);
    let doc = open(&bytes);
    let mut doc_mut = open(&bytes);
    let names: Vec<String> =
        doc_form_fields(&mut doc_mut).unwrap().into_iter().map(|r| r.name).collect();
    assert!(!names.iter().any(|n| n == "color"), "the group is still listed: {names:?}");
    assert_eq!(page_widgets(&doc), 2, "a widget of the removed group is still on the page");
}

/// A name byte that PDFDocEncoding leaves undefined (0x9F) reads as U+FFFD,
/// the way qpdf reads it, and is not dropped.
///
/// No Dart battery sees it: the audit compares names with qpdf's only for the
/// fixtures it holds, and none of them carries an undefined code that is not
/// part of a UTF-8 sequence.
#[test]
fn an_undefined_pdfdoc_code_in_a_name_reads_as_the_replacement_character() {
    let bytes = write_pdf(&[
        obj(1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R] >> >>"),
        obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        obj(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [5 0 R] >>"),
        obj(
            5,
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T <619F62> /Rect [20 20 120 40] /P 3 0 R >>",
        ),
    ]);
    let mut doc = open(&bytes);
    let rows = doc_form_fields(&mut doc).unwrap();
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0].name, "a\u{FFFD}b");
}

/// A text string with a non-ASCII character is written as PDFDocEncoding
/// when every character has a code there, else as UTF-16BE after a BOM.
///
/// No Dart battery sees it: the Dart exporter hands back bytes, and the
/// audit's FDF parser reads either encoding; the encoding choice is the
/// engine's.
#[test]
fn an_fdf_export_encodes_non_ascii_text_strings() {
    let bytes = write_pdf(&[
        obj(1, "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R] >> >>"),
        obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        obj(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [5 0 R] >>"),
        obj(
            5,
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T <FEFF00470072 00F6 00DF 0065> /V <FEFF65E5672C> \
             /Rect [20 20 120 40] /P 3 0 R >>",
        ),
    ]);
    let mut doc = open(&bytes);
    let mut out = Vec::new();
    doc_export_form_data(&mut doc, "fdf", &mut out).unwrap();
    let text = String::from_utf8_lossy(&out);
    assert!(text.contains("/T <4772F6DF65>"), "the name is not PDFDocEncoding: {text}");
    assert!(text.contains("/V <FEFF65E5672C>"), "the value is not UTF-16BE: {text}");
}

/// A built radio group is one field with `/Kids`, and each widget names it
/// through `/Parent` and carries no name of its own.
///
/// No Dart battery sees it: whether a widget's `/Parent` points at the field
/// that lists it in `/Kids` is a property of the written objects.
#[test]
fn a_built_radio_group_links_its_widgets() {
    let mut writer = PdfWriter::new();
    {
        let mut page = writer.add_page(300.0, 300.0);
        page.add_radio_group(
            RadioButtonGroup::new("size")
                .add_button("small", Rect::new(20.0, 20.0, 15.0, 15.0), "Small")
                .add_button("large", Rect::new(20.0, 60.0, 15.0, 15.0), "Large")
                .selected("small"),
        );
    }
    let bytes = writer.finish().unwrap();
    let doc = open(&bytes);

    let catalog = doc.catalog().unwrap();
    let acroform = match &catalog.as_dict().unwrap()["AcroForm"] {
        Object::Reference(r) => doc.load_object(*r).unwrap(),
        inline => inline.clone(),
    };
    let fields = acroform.as_dict().unwrap()["Fields"].as_array().unwrap().clone();
    assert_eq!(fields.len(), 1, "the AcroForm lists {fields:?}");
    let field_ref = fields[0].as_reference().unwrap();
    let field = doc.load_object(field_ref).unwrap();
    let field = field.as_dict().unwrap();
    assert!(matches!(field.get("T"), Some(Object::String(s)) if s == b"size"), "{field:?}");
    let kids = field["Kids"].as_array().expect("the field holds /Kids").clone();
    assert_eq!(kids.len(), 2);
    for kid in kids {
        let widget = doc.load_object(kid.as_reference().unwrap()).unwrap();
        let widget = widget.as_dict().unwrap();
        assert_eq!(widget.get("Parent").and_then(|p| p.as_reference()), Some(field_ref));
        assert!(!widget.contains_key("T"), "a widget names the field itself: {widget:?}");
    }
    assert_eq!(page_widgets(&doc), 2);
}
