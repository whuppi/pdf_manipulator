//! The faces a non-embedded standard text font is drawn with.

/// The face that stands in for a standard text font, by its `/BaseFont`
/// (a subset tag, six capital letters and `+`, is ignored).
///
/// Helvetica, Times and Courier have the metrics of Liberation Sans, Serif
/// and Mono, so a line keeps its width. Symbol, ZapfDingbats and every other
/// name have no stand-in here.
pub(crate) fn standard_text_face(base_font: &str) -> Option<&'static [u8]> {
    let face: &'static [u8] = match strip_subset_tag(base_font) {
        "Helvetica" => include_bytes!("../../compliance/fonts/LiberationSans-Regular.ttf"),
        "Helvetica-Bold" => include_bytes!("../../compliance/fonts/LiberationSans-Bold.ttf"),
        "Helvetica-Oblique" => include_bytes!("../../compliance/fonts/LiberationSans-Italic.ttf"),
        "Helvetica-BoldOblique" => {
            include_bytes!("../../compliance/fonts/LiberationSans-BoldItalic.ttf")
        },
        "Times-Roman" => include_bytes!("../../compliance/fonts/LiberationSerif-Regular.ttf"),
        "Times-Bold" => include_bytes!("../../compliance/fonts/LiberationSerif-Bold.ttf"),
        "Times-Italic" => include_bytes!("../../compliance/fonts/LiberationSerif-Italic.ttf"),
        "Times-BoldItalic" => {
            include_bytes!("../../compliance/fonts/LiberationSerif-BoldItalic.ttf")
        },
        "Courier" => include_bytes!("../../compliance/fonts/LiberationMono-Regular.ttf"),
        "Courier-Bold" => include_bytes!("../../compliance/fonts/LiberationMono-Bold.ttf"),
        "Courier-Oblique" => include_bytes!("../../compliance/fonts/LiberationMono-Italic.ttf"),
        "Courier-BoldOblique" => {
            include_bytes!("../../compliance/fonts/LiberationMono-BoldItalic.ttf")
        },
        _ => return None,
    };
    Some(face)
}

fn strip_subset_tag(name: &str) -> &str {
    match name.split_once('+') {
        Some((tag, rest)) if tag.len() == 6 && tag.bytes().all(|b| b.is_ascii_uppercase()) => rest,
        _ => name,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TWELVE: [&str; 12] = [
        "Helvetica",
        "Helvetica-Bold",
        "Helvetica-Oblique",
        "Helvetica-BoldOblique",
        "Times-Roman",
        "Times-Bold",
        "Times-Italic",
        "Times-BoldItalic",
        "Courier",
        "Courier-Bold",
        "Courier-Oblique",
        "Courier-BoldOblique",
    ];

    #[test]
    fn the_twelve_names_and_their_subset_forms_resolve() {
        let mut faces = Vec::new();
        for name in TWELVE {
            let face = standard_text_face(name).unwrap_or_else(|| panic!("{name}"));
            let tagged = standard_text_face(&format!("ABCDEF+{name}")).unwrap();
            assert_eq!(face.as_ptr(), tagged.as_ptr(), "{name}");
            ttf_parser::Face::parse(face, 0).unwrap();
            faces.push(face.as_ptr());
        }
        faces.sort();
        faces.dedup();
        assert_eq!(faces.len(), 12, "each name has a face of its own");
    }

    #[test]
    fn symbol_zapf_and_other_names_do_not() {
        for name in [
            "Symbol",
            "ZapfDingbats",
            "Arial",
            "Helvetica-Light",
            "ABCDE+Helvetica",
            "abcdef+Helvetica",
            "ABCDEFG+Helvetica",
            "",
        ] {
            assert!(standard_text_face(name).is_none(), "{name:?}");
        }
    }
}
