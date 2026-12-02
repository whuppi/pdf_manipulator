//! A built page lists in `/Resources /Font` only the fonts its content
//! selects, and a font is one object for the whole document.
//!
//! No Dart battery can observe this: the Dart API has no way to read a page's
//! resource dictionary, and the saved text reads the same with or without the
//! unused entries. The outside audit (`fonts-only-used` in `make test-audit`)
//! judges the same property on the build cases with qpdf.

use std::collections::BTreeMap;

use crate::geometry::Rect;
use crate::object::{Object, ObjectRef};
use crate::writer::{PdfWriter, TextFieldWidget};
use crate::PdfDocument;

/// The `/Font` entries of page `index`: resource name to the font's object.
fn page_fonts(doc: &PdfDocument, index: usize) -> BTreeMap<String, ObjectRef> {
    let page = doc.get_page(index).expect("the page loads");
    let resources = match &page.as_dict().expect("the page is a dictionary")["Resources"] {
        Object::Reference(r) => doc.load_object(*r).expect("the resources load"),
        inline => inline.clone(),
    };
    let fonts = match resources.as_dict().expect("the resources are a dictionary").get("Font") {
        Some(Object::Reference(r)) => doc.load_object(*r).expect("the font dictionary loads"),
        Some(inline) => inline.clone(),
        None => return BTreeMap::new(),
    };
    fonts
        .as_dict()
        .expect("the fonts are a dictionary")
        .iter()
        .map(|(name, font)| (name.clone(), font.as_reference().expect("a font is an object")))
        .collect()
}

/// Page 1 draws in Helvetica, page 2 in Times and Helvetica Bold, page 3
/// holds a form field and no text, page 4 draws in Helvetica again.
#[test]
fn a_page_lists_only_the_fonts_it_draws() {
    let mut writer = PdfWriter::new();
    writer.add_page(300.0, 300.0).add_text("one", 20.0, 200.0, "Helvetica", 12.0);
    {
        let mut page = writer.add_page(300.0, 300.0);
        page.add_text("two", 20.0, 200.0, "Times-Roman", 12.0);
        page.add_text("bold", 20.0, 100.0, "Helvetica-Bold", 12.0);
    }
    writer
        .add_page(300.0, 300.0)
        .add_text_field(TextFieldWidget::new("name", Rect::new(20.0, 20.0, 100.0, 20.0)));
    writer.add_page(300.0, 300.0).add_text("four", 20.0, 200.0, "Helvetica", 12.0);
    let bytes = writer.finish().expect("the document builds");
    let doc = PdfDocument::from_bytes(bytes).expect("the file opens");

    let names = |index: usize| page_fonts(&doc, index).into_keys().collect::<Vec<_>>();
    assert_eq!(names(0), ["Helvetica"]);
    assert_eq!(names(1), ["Helvetica-Bold", "Times-Roman"]);
    assert!(names(2).is_empty(), "a page with no text lists {:?}", names(2));
    assert_eq!(names(3), ["Helvetica"]);
    assert_eq!(
        page_fonts(&doc, 0)["Helvetica"],
        page_fonts(&doc, 3)["Helvetica"],
        "a font is one object for the whole document"
    );
}
