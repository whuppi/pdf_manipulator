//! What PDF/A-2 and PDF/A-3 allow in annotations and actions, as data and
//! small predicates the validator and the converter share, so that what one
//! refuses the other fixes the same way.
//!
//! The lists are the tests of veraPDF's PDF/A-2b profile (`PDFA-2B.xml` in
//! `https://github.com/veraPDF/veraPDF-validation-profiles`, `PDF_A/`), rules
//! 6.3.1, 6.3.2, 6.5.1 and 6.4.1; PDF/A-3b has the same tests.

/// The annotation subtypes of ISO 32000-1 PDF/A allows (6.3.1): every subtype
/// it defines but 3D, Sound, Screen and Movie.
const ANNOTATION_SUBTYPES: &[&str] = &[
    "Text",
    "Link",
    "FreeText",
    "Line",
    "Square",
    "Circle",
    "Polygon",
    "PolyLine",
    "Highlight",
    "Underline",
    "Squiggly",
    "StrikeOut",
    "Stamp",
    "Caret",
    "Ink",
    "Popup",
    "FileAttachment",
    "Widget",
    "PrinterMark",
    "TrapNet",
    "Watermark",
];

/// The action types PDF/A allows (6.5.1).
const ACTION_TYPES: &[&str] = &["GoTo", "GoToR", "GoToE", "Thread", "URI", "Named", "SubmitForm"];

/// The named actions PDF/A allows (6.5.1).
const NAMED_ACTIONS: &[&str] = &["NextPage", "PrevPage", "FirstPage", "LastPage"];

/// The flag bits of an annotation (ISO 32000-1, 12.5.3): Invisible, Hidden,
/// Print, NoView, ToggleNoView.
const INVISIBLE: i64 = 1;
const HIDDEN: i64 = 2;
const PRINT: i64 = 4;
const NO_VIEW: i64 = 32;
const TOGGLE_NO_VIEW: i64 = 256;

/// Whether `subtype` is an annotation subtype PDF/A allows.
pub(crate) fn annotation_subtype_allowed(subtype: Option<&str>) -> bool {
    subtype.is_some_and(|subtype| ANNOTATION_SUBTYPES.contains(&subtype))
}

/// Whether the flags of an annotation are the ones PDF/A asks of them: Print
/// set, and Invisible, Hidden, NoView and ToggleNoView clear (6.3.2).
pub(crate) fn annotation_flags_allowed(flags: i64) -> bool {
    flags & PRINT != 0 && flags & (INVISIBLE | HIDDEN | NO_VIEW | TOGGLE_NO_VIEW) == 0
}

/// The flags of an annotation made fit for PDF/A without hiding anything it
/// shows or showing anything it hides: the Print bit set on top of the flags it
/// has. `None` when the annotation is hidden in some way, which no flag change
/// can undo without changing what the document shows.
pub(crate) fn annotation_flags_fixed(flags: Option<i64>) -> Option<i64> {
    let flags = flags.unwrap_or(0);
    (flags & (INVISIBLE | HIDDEN | NO_VIEW | TOGGLE_NO_VIEW) == 0).then_some(flags | PRINT)
}

/// Whether PDF/A allows an action of type `action_type` (`S`) and, for a named
/// action, the name `named` (`N`).
pub(crate) fn action_allowed(action_type: Option<&str>, named: Option<&str>) -> bool {
    match action_type {
        Some("Named") => named.is_some_and(|name| NAMED_ACTIONS.contains(&name)),
        Some(action_type) => ACTION_TYPES.contains(&action_type),
        None => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn annotation_flags_follow_the_profile() {
        assert!(annotation_flags_allowed(4));
        assert!(annotation_flags_allowed(4 | 16));
        assert!(!annotation_flags_allowed(0));
        assert!(!annotation_flags_allowed(4 | 2));
        assert!(!annotation_flags_allowed(4 | 32));
        assert!(!annotation_flags_allowed(4 | 256));
        assert!(!annotation_flags_allowed(4 | 1));
    }

    #[test]
    fn flags_are_fixed_only_when_nothing_is_hidden() {
        assert_eq!(annotation_flags_fixed(None), Some(4));
        assert_eq!(annotation_flags_fixed(Some(16)), Some(20));
        assert_eq!(annotation_flags_fixed(Some(2)), None);
        assert_eq!(annotation_flags_fixed(Some(32 | 4)), None);
    }

    #[test]
    fn actions_follow_the_profile() {
        assert!(action_allowed(Some("URI"), None));
        assert!(action_allowed(Some("Named"), Some("NextPage")));
        assert!(!action_allowed(Some("Named"), Some("SomePage")));
        assert!(!action_allowed(Some("Named"), None));
        assert!(!action_allowed(Some("Launch"), None));
        assert!(!action_allowed(None, None));
    }
}
