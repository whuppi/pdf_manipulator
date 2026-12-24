//! The PDF/A-2 and PDF/A-3 rules for annotations (6.3), interactive forms
//! (6.4) and actions (6.5): what each annotation, form and action of a
//! document must and must not hold.
//!
//! Each rule is one test of veraPDF's PDF/A-2b profile (`PDFA-2B.xml` in
//! `https://github.com/veraPDF/veraPDF-validation-profiles`, `PDF_A/`), read the
//! way veraPDF's model reads the object (`GFPDAnnot`, `GFPDAction`,
//! `GFPDAcroForm` and the others of `veraPDF-validation`): an appearance
//! dictionary is told by its keys joined with `&`, a flag by its integer value,
//! a field type by the key or the nearest parent that holds it.

use std::collections::HashSet;

use crate::cancel::CancelCheck;
use crate::compliance::types::{ComplianceError, ErrorCode, ValidationResult};
use crate::document::PdfDocument;
use crate::error::Result;
use crate::host::pdfa_rules::{action_allowed, annotation_flags_allowed, annotation_subtype_allowed};
use crate::object::Object;
use std::collections::HashMap;

type Dictionary = HashMap<String, Object>;

/// The deepest chain of `Next` actions, parents and outline levels followed.
const DEPTH: usize = 64;

fn resolve(document: &mut PdfDocument, object: &Object) -> Option<Object> {
    match object {
        Object::Reference(r) => document.load_object(*r).ok(),
        other => Some(other.clone()),
    }
}

fn dictionary(document: &mut PdfDocument, object: Option<&Object>) -> Option<Dictionary> {
    match object.and_then(|object| resolve(document, object))? {
        Object::Dictionary(dictionary) => Some(dictionary),
        _ => None,
    }
}

fn number(object: Option<&Object>) -> Option<f64> {
    object.and_then(|o| o.as_real().or_else(|| o.as_integer().map(|i| i as f64)))
}

fn error(code: ErrorCode, clause: &'static str, message: String, location: Option<String>) -> ComplianceError {
    let error = ComplianceError::new(code, message).with_clause(clause);
    match location {
        Some(location) => error.with_location(location),
        None => error,
    }
}

// ── 6.3: annotations ──

/// The type of a form field: its `FT`, or the one of the nearest parent that
/// has it.
fn field_type(document: &mut PdfDocument, annotation: &Dictionary) -> Option<String> {
    let mut current = annotation.clone();
    for _ in 0..DEPTH {
        if let Some(name) = current.get("FT").and_then(|o| o.as_name()) {
            return Some(name.to_string());
        }
        current = dictionary(document, current.get("Parent"))?;
    }
    None
}

/// Checks every annotation of every page: its subtype (6.3.1), its flags
/// (6.3.2), its appearance (6.3.3) and, for a widget, that it holds no action
/// (6.4.1).
pub(crate) fn validate_annotations(
    document: &mut PdfDocument,
    result: &mut ValidationResult,
    cancel: &CancelCheck,
) -> Result<()> {
    for (index, page_ref) in document.all_page_refs().unwrap_or_default().into_iter().enumerate() {
        cancel.check()?;
        let Ok(page) = document.load_object(page_ref) else {
            continue;
        };
        let Some(annots) = page.as_dict().and_then(|d| d.get("Annots")).cloned() else {
            continue;
        };
        let Some(Object::Array(items)) = resolve(document, &annots) else {
            continue;
        };
        let location = format!("page {}", index + 1);
        for item in items {
            cancel.check()?;
            let Some(annotation) = dictionary(document, Some(&item)) else {
                continue;
            };
            annotation_errors(document, &annotation, &location, result);
        }
    }
    Ok(())
}

fn annotation_errors(
    document: &mut PdfDocument,
    annotation: &Dictionary,
    location: &str,
    result: &mut ValidationResult,
) {
    let subtype = annotation.get("Subtype").and_then(|o| o.as_name());
    let name = subtype.unwrap_or("(none)");
    let mut report = |clause: &'static str, message: String| {
        result.add_error(error(ErrorCode::InvalidAnnotation, clause, message, Some(location.to_string())));
    };

    if !annotation_subtype_allowed(subtype) {
        report("6.3.1", format!("An annotation of the type {name} is not allowed"));
    }

    let flags = annotation.get("F").and_then(|o| o.as_integer());
    if subtype != Some("Popup") && flags.is_none() {
        report("6.3.2", format!("An annotation ({name}) has no F key"));
    }
    if let Some(flags) = flags {
        if !annotation_flags_allowed(flags) {
            report(
                "6.3.2",
                format!("The flags of an annotation ({name}) are not Print set and Invisible, Hidden, NoView and ToggleNoView clear"),
            );
        }
    }

    let appearance = dictionary(document, annotation.get("AP"));
    let rect = annotation.get("Rect").and_then(|r| resolve(document, r)).and_then(|r| r.as_array().cloned());
    let no_size = rect.is_some_and(|rect| {
        let value = |i: usize| number(rect.get(i));
        match (value(0), value(1), value(2), value(3)) {
            (Some(x0), Some(y0), Some(x1), Some(y1)) => x1 - x0 == 0.0 && y1 - y0 == 0.0,
            _ => false,
        }
    });
    if !(no_size || subtype == Some("Popup") || subtype == Some("Link") || appearance.is_some()) {
        report("6.3.3", format!("An annotation ({name}) has no appearance dictionary"));
    }
    if let Some(appearance) = &appearance {
        if appearance.len() != 1 || !appearance.contains_key("N") {
            report("6.3.3", format!("The appearance dictionary of an annotation ({name}) holds keys other than N"));
        } else {
            let normal = appearance.get("N").and_then(|n| resolve(document, n));
            let button_widget = subtype == Some("Widget") && field_type(document, annotation).as_deref() == Some("Btn");
            if button_widget {
                let states = matches!(&normal, Some(Object::Dictionary(states)) if !states.is_empty());
                if !states {
                    report("6.3.3", format!("The normal appearance of a button widget ({name}) is not a dictionary of appearances"));
                }
            } else if !matches!(normal, Some(Object::Stream { .. })) {
                report("6.3.3", format!("The normal appearance of an annotation ({name}) is not a stream"));
            }
        }
    }

    if subtype == Some("Widget") {
        for key in ["A", "AA"] {
            if annotation.contains_key(key) {
                result.add_error(error(
                    ErrorCode::InvalidAction,
                    "6.4.1",
                    format!("A widget annotation holds the {key} key"),
                    Some(location.to_string()),
                ));
            }
        }
    }
}

// ── 6.4 and 6.5: forms and actions ──

/// Checks the forms and the actions of the document: the catalog (6.4.2, 6.5.2),
/// the interactive form (6.4.1, 6.4.2), the pages (6.5.2) and every action
/// they reach (6.5.1).
pub(crate) fn validate_actions_and_forms(
    document: &mut PdfDocument,
    result: &mut ValidationResult,
    cancel: &CancelCheck,
) -> Result<()> {
    let Some(Object::Dictionary(catalog)) = document.catalog().ok() else {
        return Ok(());
    };
    let mut seen = HashSet::new();
    let mut walker = Walker { document, result, seen: &mut seen };

    if catalog.contains_key("AA") {
        walker.report(ErrorCode::InvalidAction, "6.5.2", "The catalog holds an AA entry".to_string(), None);
        walker.additional_actions(catalog.get("AA"), None);
    }
    if let Some(open) = catalog.get("OpenAction") {
        walker.action(open, 0, None);
    }
    if let Some(Object::Boolean(true)) = catalog.get("NeedsRendering").and_then(|o| resolve(walker.document, o)) {
        walker.report(ErrorCode::InvalidForm, "6.4.2", "The catalog holds NeedsRendering with the value true".to_string(), None);
    }
    walker.outlines(catalog.get("Outlines"), cancel)?;
    walker.pages(cancel)?;
    walker.form(catalog.get("AcroForm"), cancel)?;
    Ok(())
}

struct Walker<'a> {
    document: &'a mut PdfDocument,
    result: &'a mut ValidationResult,
    /// The indirect objects already read, so a loop of references ends.
    seen: &'a mut HashSet<u32>,
}

impl Walker<'_> {
    fn report(&mut self, code: ErrorCode, clause: &'static str, message: String, location: Option<String>) {
        self.result.add_error(error(code, clause, message, location));
    }

    /// The object `object` stands for, once: `None` for one already read.
    fn first(&mut self, object: &Object) -> Option<Object> {
        if let Object::Reference(r) = object {
            if !self.seen.insert(r.id) {
                return None;
            }
        }
        resolve(self.document, object)
    }

    /// An action and the actions its `Next` entry chains (6.5.1).
    fn action(&mut self, object: &Object, depth: usize, location: Option<String>) {
        if depth > DEPTH {
            return;
        }
        let Some(Object::Dictionary(action)) = self.first(object) else {
            return;
        };
        let kind = action.get("S").and_then(|o| o.as_name());
        let named = action.get("N").and_then(|o| o.as_name());
        if !action_allowed(kind, named) {
            let message = match (kind, named) {
                (Some("Named"), named) => format!("The named action {} is not allowed", named.unwrap_or("(none)")),
                (kind, _) => format!("The {} action is not allowed", kind.unwrap_or("(none)")),
            };
            self.report(ErrorCode::InvalidAction, "6.5.1", message, location.clone());
        }
        if let Some(next) = action.get("Next") {
            match resolve(self.document, next) {
                Some(Object::Array(items)) => {
                    for item in items {
                        self.action(&item, depth + 1, location.clone());
                    }
                },
                Some(_) => self.action(next, depth + 1, location),
                None => {},
            }
        }
    }

    /// The actions of an additional-actions dictionary.
    fn additional_actions(&mut self, object: Option<&Object>, location: Option<String>) {
        let Some(Object::Dictionary(actions)) = object.and_then(|o| resolve(self.document, o)) else {
            return;
        };
        for action in actions.values() {
            self.action(action, 0, location.clone());
        }
    }

    /// The actions of the outline items.
    fn outlines(&mut self, outlines: Option<&Object>, cancel: &CancelCheck) -> Result<()> {
        let Some(Object::Dictionary(root)) = outlines.and_then(|o| resolve(self.document, o)) else {
            return Ok(());
        };
        let mut pending: Vec<Object> = root.get("First").cloned().into_iter().collect();
        while let Some(item) = pending.pop() {
            cancel.check()?;
            let Some(Object::Dictionary(item)) = self.first(&item) else {
                continue;
            };
            if let Some(action) = item.get("A") {
                self.action(action, 0, None);
            }
            pending.extend(item.get("First").cloned());
            pending.extend(item.get("Next").cloned());
        }
        Ok(())
    }

    /// The additional actions of every page (6.5.2), and the actions of its
    /// annotations.
    fn pages(&mut self, cancel: &CancelCheck) -> Result<()> {
        for (index, page_ref) in self.document.all_page_refs().unwrap_or_default().into_iter().enumerate() {
            cancel.check()?;
            let Ok(Object::Dictionary(page)) = self.document.load_object(page_ref) else {
                continue;
            };
            let location = Some(format!("page {}", index + 1));
            if page.contains_key("AA") {
                self.report(ErrorCode::InvalidAction, "6.5.2", "A page holds an AA entry".to_string(), location.clone());
                self.additional_actions(page.get("AA"), location.clone());
            }
            let Some(Object::Array(annotations)) = page.get("Annots").and_then(|a| resolve(self.document, a)) else {
                continue;
            };
            for item in annotations {
                cancel.check()?;
                let Some(Object::Dictionary(annotation)) = self.first(&item) else {
                    continue;
                };
                if let Some(action) = annotation.get("A") {
                    self.action(action, 0, location.clone());
                }
                self.additional_actions(annotation.get("AA"), location.clone());
            }
        }
        Ok(())
    }

    /// The interactive form: its flags (6.4.1, 6.4.2) and the additional
    /// actions of its fields (6.4.1).
    fn form(&mut self, form: Option<&Object>, cancel: &CancelCheck) -> Result<()> {
        let Some(Object::Dictionary(form)) = form.and_then(|f| resolve(self.document, f)) else {
            return Ok(());
        };
        match form.get("NeedAppearances").and_then(|o| resolve(self.document, o)) {
            None | Some(Object::Boolean(false)) => {},
            Some(_) => self.report(
                ErrorCode::InvalidForm,
                "6.4.1",
                "The NeedAppearances flag of the interactive form is not false".to_string(),
                None,
            ),
        }
        if form.contains_key("XFA") {
            self.report(ErrorCode::InvalidForm, "6.4.2", "The interactive form holds the XFA key".to_string(), None);
        }
        let mut pending: Vec<Object> = match form.get("Fields").and_then(|f| resolve(self.document, f)) {
            Some(Object::Array(fields)) => fields,
            _ => Vec::new(),
        };
        while let Some(field) = pending.pop() {
            cancel.check()?;
            let Some(Object::Dictionary(field)) = self.first(&field) else {
                continue;
            };
            if field.contains_key("AA") {
                self.report(ErrorCode::InvalidAction, "6.4.1", "A form field holds the AA key".to_string(), None);
                self.additional_actions(field.get("AA"), None);
            }
            if let Some(Object::Array(kids)) = field.get("Kids").and_then(|k| resolve(self.document, k)) {
                pending.extend(kids);
            }
        }
        Ok(())
    }
}
