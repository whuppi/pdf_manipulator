//! `search` reads the text `extract_text` returns: the same words, the same
//! characters for a quote or a ligature, and its query is the literal text
//! it names.
//!
//! These open a document because they compare the two engine entry points on
//! one page, word by word; the Dart audit compares each against pdftotext
//! only, and only when its tools are installed (`make test-audit ONLY=text`).

use super::support::{pdf_from_objects, stream_object};
use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::host::dispatch::{extract_text, search_text};

fn open(bytes: Vec<u8>) -> PdfDocument {
    PdfDocument::from_bytes(bytes).expect("the fixture parses")
}

fn text_of(doc: &mut PdfDocument) -> String {
    extract_text(doc, None, "plainText", &CancelCheck::none()).expect("text").text
}

fn hits(doc: &mut PdfDocument, query: &str) -> usize {
    search_text(doc, query, None, &CancelCheck::none()).expect("search").hits.len()
}

fn words(text: &str) -> Vec<&str> {
    text.split_whitespace().collect()
}

/// One page of Helvetica showing `content`, with `widgets` as the page's
/// annotations (object 6 on).
fn page_with(content: &str, widgets: &[&str]) -> Vec<u8> {
    let annots: String = (0..widgets.len()).map(|i| format!("{} 0 R ", 6 + i)).collect();
    let mut objects = vec![
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        format!(
            "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 4 0 R \
             /Resources << /Font << /F1 5 0 R >> >> /Annots [{annots}] >>\nendobj\n"
        )
        .into_bytes(),
        stream_object(4, "", content.as_bytes()),
        b"5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n".to_vec(),
    ];
    for (i, widget) in widgets.iter().enumerate() {
        objects.push(format!("{} 0 obj\n{widget}\nendobj\n", 6 + i).into_bytes());
    }
    pdf_from_objects(&objects)
}

/// The query is a regular expression: `One.` matches `One` and any character
/// after it, `One\.` only a full stop, and a pattern that does not parse is
/// refused with the pattern named, as the caller's mistake and not the
/// document's.
#[test]
fn search_query_is_a_regular_expression() {
    let bytes = page_with(
        "BT /F1 12 Tf 20 250 Td (Chapter One) Tj 0 -20 Td (Opening page of Chapter One.) Tj ET\n",
        &[],
    );
    let mut doc = open(bytes);
    assert_eq!(hits(&mut doc, "One."), 2);
    assert_eq!(hits(&mut doc, r"One\."), 1);
    assert_eq!(hits(&mut doc, r"\d+"), 0);
    let refused = search_text(&mut doc, "(One", None, &CancelCheck::none())
        .err()
        .expect("an unclosed group is refused");
    assert!(matches!(refused, crate::error::Error::InvalidOperation(_)), "{refused:?}");
    assert!(refused.to_string().contains("(One"), "the pattern is named: {refused}");
}

/// A text field's value is on the page, so a search finds it where
/// `extract_text` returns it, the field having no appearance stream.
#[test]
fn search_finds_a_widget_value_extract_text_returns() {
    let widget = "<< /Type /Annot /Subtype /Widget /FT /Tx /T (f) /V (VALUE-7-SECRET) \
                  /Rect [20 20 200 40] /F 4 >>";
    let bytes = page_with("BT /F1 12 Tf 20 250 Td (PAGE-7-SECRET) Tj ET\n", &[widget]);
    let mut doc = open(bytes);
    assert!(words(&text_of(&mut doc)).contains(&"VALUE-7-SECRET"));
    assert_eq!(hits(&mut doc, "VALUE-7-SECRET"), 1);
    assert_eq!(hits(&mut doc, "PAGE-7-SECRET"), 1);
}

/// A list box shows its options, one to a line, so `extract_text` returns
/// each of them and a search finds each; a combo box shows its value alone.
#[test]
fn a_list_box_shows_its_options() {
    let list = "<< /Type /Annot /Subtype /Widget /FT /Ch /T (list) /Ff 0 /V (red) \
                /Opt [(red) (green) (blue) (amber)] /Rect [20 150 120 230] /F 4 \
                /DA (/Helv 12 Tf 0 g) >>";
    let combo = "<< /Type /Annot /Subtype /Widget /FT /Ch /T (combo) /Ff 131072 /V (red) \
                 /Opt [(red) (green) (blue) (amber)] /Rect [20 250 120 270] /F 4 \
                 /DA (/Helv 12 Tf 0 g) >>";
    let mut doc = open(page_with("q Q\n", &[combo, list]));
    let text = text_of(&mut doc);
    assert_eq!(
        words(&text),
        ["red", "red", "green", "blue", "amber"],
        "combo shows its value, list shows its four options: {text:?}"
    );
    assert_eq!(hits(&mut doc, "green"), 1);
    assert_eq!(hits(&mut doc, "red"), 2);
}

/// Without an `/Encoding` the font reads StandardEncoding: code 0x60 is a
/// left quote, 0x27 a right quote, 0xA9 a straight quote, and 0xAE the `fi`
/// ligature, which `extract_text` and a search both give as two letters.
#[test]
fn standard_encoding_quotes_and_ligature_read_alike_in_text_and_search() {
    let bytes = page_with(r"BT /F1 18 Tf 72 250 Td (QUOTES \047 \140 \251 \256) Tj ET", &[]);
    let mut doc = open(bytes);
    assert_eq!(words(&text_of(&mut doc)), ["QUOTES", "\u{2019}", "\u{2018}", "'", "fi"]);
    assert_eq!(hits(&mut doc, "\u{2018}"), 1);
    assert_eq!(hits(&mut doc, "fi"), 1);
    assert_eq!(hits(&mut doc, "\u{FB01}"), 0);
}

/// A word drawn in pieces that touch (two `Tj`, a `TJ` array with a kerning
/// adjustment, two text objects that meet) is one word in `extract_text`, so a
/// search finds it whole, and two words with a space between them stay two.
#[test]
fn a_word_drawn_in_pieces_is_found_whole() {
    let bytes = page_with(
        "BT /F1 12 Tf 20 250 Td (Hel) Tj (lo) Tj ET\n\
         BT /F1 12 Tf 20 230 Td [(Wor) -20 (ld)] TJ ET\n\
         BT /F1 12 Tf 20 210 Td (Ag) Tj ET\n\
         BT /F1 12 Tf 34.676 210 Td (ain) Tj ET\n\
         BT /F1 12 Tf 20 190 Td (Two) Tj ( words) Tj ET\n",
        &[],
    );
    let mut doc = open(bytes);
    assert_eq!(words(&text_of(&mut doc)), ["Hello", "World", "Again", "Two", "words"]);
    assert_eq!(hits(&mut doc, "Hello"), 1);
    assert_eq!(hits(&mut doc, "World"), 1);
    assert_eq!(hits(&mut doc, "Again"), 1);
    assert_eq!(hits(&mut doc, "Two words"), 1);
    assert_eq!(hits(&mut doc, "Hel lo"), 0);
}

/// An empty query names no text, so it finds nothing: a match of no
/// characters is no hit, however many places it could stand.
#[test]
fn an_empty_query_finds_nothing() {
    let mut doc = open(page_with("BT /F1 12 Tf 20 250 Td (Chapter One) Tj ET\n", &[]));
    assert_eq!(hits(&mut doc, ""), 0);
}
