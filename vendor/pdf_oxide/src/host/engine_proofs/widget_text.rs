//! The text a widget adds to a page's text is what its normal appearance draws
//! for its current state, and only a widget with no appearance, or a form that
//! sets `/NeedAppearances`, falls back to the text a viewer would draw from the
//! value. The proofs read the page text back through the engine's own reader,
//! on widgets whose appearance and value disagree, since a Dart battery sees
//! the same text but cannot tell which of the two the engine took it from.

use super::redact_save::{obj, write_pdf};
use super::support::stream_object;
use crate::PdfDocument;

const FORM_RESOURCES: &str = "/Resources << /Font << /Helv 4 0 R /ZaDb 5 0 R >> >>";

/// One page holding the widget `widget` (object 6), with the appearance
/// objects `appearances` from object 8 on.
fn page_with(widget: &str, form_extra: &str, appearances: Vec<(u32, Vec<u8>)>) -> Vec<u8> {
    let mut objects = vec![
        obj(
            1,
            &format!(
                "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R] \
                 /DA (/Helv 12 Tf 0 g) {form_extra} >> >>"
            ),
        ),
        obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        obj(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [6 0 R] >>"),
        obj(4, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
        obj(5, "<< /Type /Font /Subtype /Type1 /BaseFont /ZapfDingbats >>"),
        obj(6, widget),
    ];
    objects.extend(appearances);
    write_pdf(&objects)
}

fn appearance(id: u32, content: &str) -> (u32, Vec<u8>) {
    (
        id,
        stream_object(
            id,
            &format!("/Type /XObject /Subtype /Form /BBox [0 0 100 20] {FORM_RESOURCES}"),
            content.as_bytes(),
        ),
    )
}

fn page_text(bytes: Vec<u8>) -> String {
    PdfDocument::from_bytes(bytes)
        .expect("the file opens")
        .extract_text(0)
        .expect("the text reads")
}

fn words(text: &str) -> Vec<&str> {
    text.split_whitespace().collect()
}

const BOX: &str = "/Type /Annot /Subtype /Widget /F 4 /P 3 0 R /Rect [20 250 120 270] /DA (/Helv 12 Tf 0 g)";

/// A path-drawn check mark draws no text, whatever the value says. The Rust
/// API reads the page text from the engine's own spans, so this proof also
/// holds the span list (not only the joined text) free of a synthetic marker.
#[test]
fn a_checked_box_drawn_with_a_path_adds_no_text() {
    let widget = format!(
        "<< {BOX} /FT /Btn /T (agree) /V /Yes /AS /Yes /AP << /N << /Yes 8 0 R >> >> >>"
    );
    let text = page_text(page_with(&widget, "", vec![appearance(8, "0 0 m 10 10 l S")]));
    assert!(!text.contains("[x]"), "a checked box reads as {text:?}");
    assert!(words(&text).is_empty(), "a checked box reads as {text:?}");
}

/// A check box whose `/AP /N` is a dictionary of states reads the stream the
/// widget's `/AS` names, a ZapfDingbats glyph included.
#[test]
fn a_check_glyph_in_a_state_dictionary_is_read_for_the_current_state() {
    let widget = format!(
        "<< {BOX} /FT /Btn /T (agree) /V /Yes /AS /Yes /AP << /N << /Yes 8 0 R /Off 9 0 R >> >> >>"
    );
    let drawn = appearance(8, "q BT /ZaDb 14 Tf 3 5 Td (4) Tj ET Q");
    let empty = appearance(9, "q Q");
    let text = page_text(page_with(&widget, "", vec![drawn, empty]));
    assert_eq!(words(&text), ["\u{2714}"], "the check glyph reads as {text:?}");
}

/// The `/Off` state of the same dictionary draws nothing, so the box adds no
/// text.
#[test]
fn an_unchecked_state_of_a_state_dictionary_reads_nothing() {
    let widget = format!(
        "<< {BOX} /FT /Btn /T (agree) /V /Off /AS /Off /AP << /N << /Yes 8 0 R /Off 9 0 R >> >> >>"
    );
    let drawn = appearance(8, "q BT /ZaDb 14 Tf 3 5 Td (4) Tj ET Q");
    let empty = appearance(9, "q Q");
    let text = page_text(page_with(&widget, "", vec![drawn, empty]));
    assert!(words(&text).is_empty(), "the unchecked box reads as {text:?}");
}

/// A password field with an appearance reads what that appearance draws, not
/// a mask the engine makes up.
#[test]
fn a_password_field_reads_what_its_appearance_draws() {
    let widget = format!("<< {BOX} /FT /Tx /Ff 8192 /T (pw) /V (secret) /AP << /N 8 0 R >> >>");
    let drawn = appearance(8, "/Tx BMC q BT /Helv 12 Tf 2 5 Td (******) Tj ET Q EMC");
    let text = page_text(page_with(&widget, "", vec![drawn]));
    assert_eq!(words(&text), ["******"], "the password field reads as {text:?}");
}

/// A multi-select list box reads the lines its appearance draws, with no
/// comma between them.
#[test]
fn a_multi_select_list_box_reads_what_its_appearance_draws() {
    let widget = format!(
        "<< {BOX} /FT /Ch /Ff 2097152 /T (m) /V [(red) (blue)] /I [0 2] \
         /Opt [(red) (green) (blue) (amber)] /AP << /N 8 0 R >> >>"
    );
    let drawn = appearance(
        8,
        "/Tx BMC q BT /Helv 12 Tf 2 66 Td (red) Tj 0 -14 Td (blue) Tj ET Q EMC",
    );
    let text = page_text(page_with(&widget, "", vec![drawn]));
    assert_eq!(words(&text), ["red", "blue"], "the list box reads as {text:?}");
    assert!(!text.contains(','), "the list box reads as {text:?}");
}

/// A value far longer than its box reads as the short text the appearance
/// draws, with no length cut of the engine's own.
#[test]
fn a_value_longer_than_its_widget_reads_what_the_appearance_draws() {
    let long = "word ".repeat(60);
    let widget = format!("<< {BOX} /FT /Tx /T (t) /V ({long}) /AP << /N 8 0 R >> >>");
    let drawn = appearance(8, "/Tx BMC q BT /Helv 12 Tf 2 5 Td (word word word) Tj ET Q EMC");
    let text = page_text(page_with(&widget, "", vec![drawn]));
    assert_eq!(words(&text), ["word", "word", "word"], "the field reads as {text:?}");
}

/// With no appearance to bound it, a long value is read whole.
#[test]
fn a_long_value_with_no_appearance_is_read_whole() {
    let long = "word ".repeat(60);
    let widget = format!("<< {BOX} /FT /Tx /T (t) /V ({long}) >>");
    let text = page_text(page_with(&widget, "/NeedAppearances true", vec![]));
    assert_eq!(words(&text).len(), 60, "the field reads as {text:?}");
}

/// `/NeedAppearances true` marks the stored appearance stale, so the value is
/// read instead; only the engine's own choice between the two can show it.
#[test]
fn a_form_that_needs_appearances_reads_the_value_not_the_appearance() {
    let widget = format!("<< {BOX} /FT /Tx /T (t) /V (hello world) /AP << /N 8 0 R >> >>");
    let stale = appearance(8, "/Tx BMC q BT /Helv 12 Tf 2 5 Td (stale) Tj ET Q EMC");
    let text = page_text(page_with(&widget, "/NeedAppearances true", vec![stale]));
    assert_eq!(words(&text), ["hello", "world"], "the field reads as {text:?}");
}

/// A text field with no appearance reads its value, as a viewer draws it.
#[test]
fn a_text_field_with_no_appearance_reads_its_value() {
    let widget = format!("<< {BOX} /FT /Tx /T (t) /V (hello world) >>");
    let text = page_text(page_with(&widget, "", vec![]));
    assert_eq!(words(&text), ["hello", "world"], "the field reads as {text:?}");
}

/// A checked box with no appearance draws nothing, so it adds no marker.
#[test]
fn a_checked_box_with_no_appearance_reads_nothing() {
    let widget = format!("<< {BOX} /FT /Btn /T (agree) /V /Yes /AS /Yes >>");
    let text = page_text(page_with(&widget, "/NeedAppearances true", vec![]));
    assert!(words(&text).is_empty(), "a checked box reads as {text:?}");
}

/// A list box with no appearance draws its options, one to a line, and its
/// selection only marks some of them.
#[test]
fn a_multi_select_list_box_with_no_appearance_reads_its_options_one_to_a_line() {
    let widget = "<< /Type /Annot /Subtype /Widget /F 4 /P 3 0 R /Rect [20 150 120 230] \
                  /DA (/Helv 12 Tf 0 g) /FT /Ch /Ff 2097152 /T (m) /V [(red) (blue)] \
                  /Opt [(red) (green) (blue) (amber)] >>";
    let text = page_text(page_with(widget, "/NeedAppearances true", vec![]));
    assert_eq!(words(&text), ["red", "green", "blue", "amber"], "the list box reads as {text:?}");
    assert!(!text.contains(','), "the list box reads as {text:?}");
}
