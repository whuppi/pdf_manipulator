//! What the conversion to PDF/A does about the annotations, actions and forms
//! `host::pdfa_checks` refuses, and what it leaves to the user.
//!
//! A fix never changes what the document shows or says beyond what PDF/A
//! forbids: the Print flag is set on an annotation, the appearances an
//! annotation holds besides its normal one and the actions PDF/A forbids are
//! removed, and `NeedAppearances` is dropped. An annotation of a type PDF/A
//! forbids, one that is hidden, a normal appearance of the wrong kind, an XFA
//! form and a catalog that asks for rendering are not fixed: each is a reason
//! the file cannot be marked as PDF/A.

use std::collections::{HashMap, HashSet};

use crate::cancel::CancelCheck;
use crate::compliance::ActionType;
use crate::editor::DocumentEditor;
use crate::error::Result;
use crate::host::pdfa_rules::{action_allowed, annotation_flags_allowed, annotation_flags_fixed, annotation_subtype_allowed};
use crate::object::{Object, ObjectRef};

type Dictionary = HashMap<String, Object>;

/// The deepest chain of actions, outline levels and parents followed.
const DEPTH: usize = 64;

/// What a pass did and what it could not.
#[derive(Default)]
pub(crate) struct Outcome {
    /// Each change made, with the kind of action it records.
    pub done: Vec<(ActionType, String)>,
    /// One reason for each thing that is left as it is.
    pub refused: Vec<String>,
}

/// The object as the conversion sees it now: the staged version when there
/// is one.
fn current(editor: &DocumentEditor, object: &Object) -> Option<Object> {
    match object {
        Object::Reference(r) => editor.get_modified(r.id).cloned().or_else(|| editor.source().load_object(*r).ok()),
        other => Some(other.clone()),
    }
}

fn current_dictionary(editor: &DocumentEditor, object: &Object) -> Option<Dictionary> {
    match current(editor, object)? {
        Object::Dictionary(dictionary) => Some(dictionary),
        _ => None,
    }
}

fn catalog_ref(editor: &DocumentEditor) -> Option<ObjectRef> {
    editor.source().trailer().as_dict().and_then(|d| d.get("Root")).and_then(|r| r.as_reference())
}

/// The catalog and the object it is stored as.
fn catalog(editor: &DocumentEditor) -> Option<(ObjectRef, Dictionary)> {
    let reference = catalog_ref(editor)?;
    Some((reference, current_dictionary(editor, &Object::Reference(reference))?))
}

fn page_refs(editor: &mut DocumentEditor) -> Vec<ObjectRef> {
    editor.source_mut().all_page_refs().unwrap_or_default()
}

// ── 6.3: annotations ──

/// Sets the Print flag of the annotations that lack it (6.3.2) and removes the
/// appearances they hold besides the normal one (6.3.3); refuses the annotations
/// whose type, flags or normal appearance cannot be fixed (6.3.1, 6.3.2,
/// 6.3.3).
pub(crate) fn fix_annotations(editor: &mut DocumentEditor, cancel: &CancelCheck) -> Result<Outcome> {
    let mut outcome = Outcome::default();
    for (index, page_ref) in page_refs(editor).into_iter().enumerate() {
        cancel.check()?;
        let Some(page) = current_dictionary(editor, &Object::Reference(page_ref)) else {
            continue;
        };
        let Some(Object::Array(items)) = page.get("Annots").and_then(|a| current(editor, a)) else {
            continue;
        };
        let mut rewritten = items.clone();
        let mut direct_changed = false;
        for (position, item) in items.into_iter().enumerate() {
            cancel.check()?;
            let Some(mut annotation) = current_dictionary(editor, &item) else {
                continue;
            };
            let subtype = annotation.get("Subtype").and_then(|o| o.as_name()).map(str::to_string);
            let name = subtype.clone().unwrap_or_else(|| "(none)".to_string());
            let before = annotation.clone();
            let mut notes = Vec::new();
            if !annotation_subtype_allowed(subtype.as_deref()) {
                outcome.refused.push(format!(
                    "An annotation of the type {name} on page {} is not allowed and cannot be converted",
                    index + 1
                ));
            }
            let flags = annotation.get("F").and_then(|o| o.as_integer());
            let wants_flags = (subtype.as_deref() != Some("Popup") && flags.is_none())
                || flags.is_some_and(|flags| !annotation_flags_allowed(flags));
            if wants_flags {
                match annotation_flags_fixed(flags) {
                    Some(fixed) => {
                        annotation.insert("F".to_string(), Object::Integer(fixed));
                        notes.push((ActionType::FixedAnnotation, format!("Set the Print flag of a {name} annotation")));
                    },
                    None => outcome.refused.push(format!(
                        "A {name} annotation on page {} is hidden, so its flags cannot be set without changing what the document shows",
                        index + 1
                    )),
                }
            }
            if let Some(trimmed) = trimmed_appearance(editor, &mut annotation) {
                notes.push((ActionType::FixedAnnotation, format!("Removed {trimmed} from the appearance of a {name} annotation")));
            }
            check_normal_appearance(editor, &annotation, &name, index + 1, &mut outcome);
            match item {
                _ if annotation == before => outcome.done.extend(notes),
                Object::Reference(r) => {
                    editor.insert_modified(r.id, Object::Dictionary(annotation));
                    outcome.done.extend(notes);
                },
                _ => {
                    rewritten[position] = Object::Dictionary(annotation);
                    direct_changed = true;
                    outcome.done.extend(notes);
                },
            }
        }
        if direct_changed {
            store_annotations(editor, page_ref, page, rewritten);
        }
    }
    Ok(outcome)
}

/// Writes `items` as the annotation array of the page: in the array object
/// when the page refers to one, in the page otherwise.
pub(crate) fn store_annotations(editor: &mut DocumentEditor, page_ref: ObjectRef, mut page: Dictionary, items: Vec<Object>) {
    match page.get("Annots") {
        Some(Object::Reference(array)) => editor.insert_modified(array.id, Object::Array(items)),
        _ => {
            page.insert("Annots".to_string(), Object::Array(items));
            editor.insert_modified(page_ref.id, Object::Dictionary(page));
        },
    }
}

/// Removes every appearance but the normal one from the appearance dictionary
/// of `annotation`, when it has a normal one; says what was removed. An
/// appearance dictionary stored apart is changed in place.
fn trimmed_appearance(editor: &mut DocumentEditor, annotation: &mut Dictionary) -> Option<String> {
    let appearance = annotation.get("AP")?.clone();
    let mut dictionary = current_dictionary(editor, &appearance)?;
    if !dictionary.contains_key("N") || dictionary.len() == 1 {
        return None;
    }
    let mut removed: Vec<String> = dictionary.keys().filter(|key| *key != "N").cloned().collect();
    removed.sort();
    dictionary.retain(|key, _| key == "N");
    match appearance {
        Object::Reference(r) => editor.insert_modified(r.id, Object::Dictionary(dictionary)),
        _ => {
            annotation.insert("AP".to_string(), Object::Dictionary(dictionary));
        },
    }
    Some(removed.join(" and "))
}

/// 6.3.3: the normal appearance of a button widget is a dictionary of
/// appearances, any other is a stream. Nothing here can make it so.
fn check_normal_appearance(editor: &DocumentEditor, annotation: &Dictionary, name: &str, page: usize, outcome: &mut Outcome) {
    let Some(appearance) = annotation.get("AP").and_then(|ap| current_dictionary(editor, ap)) else {
        return;
    };
    if appearance.len() != 1 {
        return;
    }
    let Some(normal) = appearance.get("N") else {
        return;
    };
    let normal = current(editor, normal);
    let button = annotation.get("Subtype").and_then(|o| o.as_name()) == Some("Widget") && field_type(editor, annotation) == Some("Btn".to_string());
    let fits = if button {
        matches!(&normal, Some(Object::Dictionary(states)) if !states.is_empty())
    } else {
        matches!(normal, Some(Object::Stream { .. }))
    };
    if !fits {
        outcome.refused.push(format!("The normal appearance of a {name} annotation on page {page} is not of the kind PDF/A asks for"));
    }
}

fn field_type(editor: &DocumentEditor, annotation: &Dictionary) -> Option<String> {
    let mut current_field = annotation.clone();
    for _ in 0..DEPTH {
        if let Some(name) = current_field.get("FT").and_then(|o| o.as_name()) {
            return Some(name.to_string());
        }
        current_field = current_dictionary(editor, current_field.get("Parent")?)?;
    }
    None
}

// ── 6.4 and 6.5: forms and actions ──

/// Whether every action of the chain that starts at `object` is one PDF/A
/// allows (6.5.1).
fn chain_allowed(editor: &DocumentEditor, object: &Object, depth: usize, seen: &mut HashSet<u32>) -> bool {
    if depth > DEPTH {
        return true;
    }
    if let Object::Reference(r) = object {
        if !seen.insert(r.id) {
            return true;
        }
    }
    let Some(Object::Dictionary(action)) = current(editor, object) else {
        return true;
    };
    let kind = action.get("S").and_then(|o| o.as_name());
    let named = action.get("N").and_then(|o| o.as_name());
    if !action_allowed(kind, named) {
        return false;
    }
    match action.get("Next") {
        None => true,
        Some(next) => match current(editor, next) {
            Some(Object::Array(items)) => items.iter().all(|item| chain_allowed(editor, item, depth + 1, seen)),
            Some(_) => chain_allowed(editor, next, depth + 1, seen),
            None => true,
        },
    }
}

fn allowed(editor: &DocumentEditor, object: &Object) -> bool {
    chain_allowed(editor, object, 0, &mut HashSet::new())
}

/// Removes every action PDF/A forbids, the way JavaScript is removed: the
/// additional actions of the catalog (6.5.2), of the pages (6.5.2) and of the
/// form fields and widgets (6.4.1), the `A` key of a widget (6.4.1), and an
/// `A`, `OpenAction` or additional action that is, or chains to, an action of
/// a type PDF/A forbids (6.5.1). A chain with one forbidden action goes
/// whole, so no action runs without the one that was to run before it.
pub(crate) fn remove_forbidden_actions(editor: &mut DocumentEditor, cancel: &CancelCheck) -> Result<Outcome> {
    let mut outcome = Outcome::default();
    if let Some((catalog_ref, mut catalog)) = catalog(editor) {
        let mut changed = false;
        if catalog.remove("AA").is_some() {
            outcome.done.push((ActionType::RemovedActions, "Removed the additional actions of the catalog".to_string()));
            changed = true;
        }
        if catalog.get("OpenAction").is_some_and(|open| !allowed(editor, open)) {
            catalog.remove("OpenAction");
            outcome.done.push((ActionType::RemovedActions, "Removed the open action of the catalog".to_string()));
            changed = true;
        }
        let outlines = catalog.get("Outlines").cloned();
        if changed {
            editor.insert_modified(catalog_ref.id, Object::Dictionary(catalog));
        }
        if let Some(outlines) = outlines {
            outline_actions(editor, &outlines, cancel, &mut outcome)?;
        }
    }
    for (index, page_ref) in page_refs(editor).into_iter().enumerate() {
        cancel.check()?;
        let Some(mut page) = current_dictionary(editor, &Object::Reference(page_ref)) else {
            continue;
        };
        let annotations = page.get("Annots").and_then(|a| current(editor, a));
        if page.remove("AA").is_some() {
            editor.insert_modified(page_ref.id, Object::Dictionary(page));
            outcome.done.push((ActionType::RemovedActions, format!("Removed the additional actions of page {}", index + 1)));
        }
        let Some(Object::Array(items)) = annotations else {
            continue;
        };
        let mut rewritten = items.clone();
        let mut direct_changed = false;
        for (position, item) in items.iter().enumerate() {
            cancel.check()?;
            if let Some(fixed) = annotation_actions(editor, item, index + 1, &mut outcome) {
                rewritten[position] = fixed;
                direct_changed = true;
            }
        }
        if direct_changed {
            if let Some(current_page) = current_dictionary(editor, &Object::Reference(page_ref)) {
                store_annotations(editor, page_ref, current_page, rewritten);
            }
        }
    }
    form_actions(editor, cancel, &mut outcome)?;
    Ok(outcome)
}

/// Removes the forbidden actions of an annotation: every action of a widget
/// (6.4.1), the actions PDF/A forbids of any other. An annotation stored as
/// its own object is changed there; one written inside the page's array is
/// returned changed, for the caller to write the array.
fn annotation_actions(editor: &mut DocumentEditor, item: &Object, page: usize, outcome: &mut Outcome) -> Option<Object> {
    let mut annotation = current_dictionary(editor, item)?;
    let widget = annotation.get("Subtype").and_then(|o| o.as_name()) == Some("Widget");
    let mut removed = Vec::new();
    if annotation.get("A").is_some_and(|action| widget || !allowed(editor, action)) {
        annotation.remove("A");
        removed.push("A");
    }
    if let Some(actions) = annotation.get("AA").cloned() {
        if widget {
            annotation.remove("AA");
            removed.push("AA");
        } else if let Some(mut dictionary) = current_dictionary(editor, &actions) {
            let before = dictionary.len();
            dictionary.retain(|_, action| allowed(editor, action));
            if dictionary.len() != before {
                if dictionary.is_empty() {
                    annotation.remove("AA");
                } else {
                    annotation.insert("AA".to_string(), Object::Dictionary(dictionary));
                }
                removed.push("AA");
            }
        }
    }
    if removed.is_empty() {
        return None;
    }
    outcome.done.push((ActionType::RemovedActions, format!("Removed the {} of an annotation on page {page}", removed.join(" and "))));
    match item {
        Object::Reference(r) => {
            editor.insert_modified(r.id, Object::Dictionary(annotation));
            None
        },
        _ => Some(Object::Dictionary(annotation)),
    }
}

/// Removes the forbidden actions of the outline items.
fn outline_actions(editor: &mut DocumentEditor, outlines: &Object, cancel: &CancelCheck, outcome: &mut Outcome) -> Result<()> {
    let Some(root) = current_dictionary(editor, outlines) else {
        return Ok(());
    };
    let mut seen = HashSet::new();
    let mut pending: Vec<Object> = root.get("First").cloned().into_iter().collect();
    while let Some(item) = pending.pop() {
        cancel.check()?;
        let Object::Reference(reference) = &item else {
            continue;
        };
        if !seen.insert(reference.id) {
            continue;
        }
        let Some(mut dictionary) = current_dictionary(editor, &item) else {
            continue;
        };
        pending.extend(dictionary.get("First").cloned());
        pending.extend(dictionary.get("Next").cloned());
        if dictionary.get("A").is_some_and(|action| !allowed(editor, action)) {
            dictionary.remove("A");
            editor.insert_modified(reference.id, Object::Dictionary(dictionary));
            outcome.done.push((ActionType::RemovedActions, "Removed the action of an outline item".to_string()));
        }
    }
    Ok(())
}

/// Removes the additional actions of the form fields (6.4.1).
fn form_actions(editor: &mut DocumentEditor, cancel: &CancelCheck, outcome: &mut Outcome) -> Result<()> {
    let Some((_, catalog)) = catalog(editor) else {
        return Ok(());
    };
    let Some(form) = catalog.get("AcroForm").and_then(|f| current_dictionary(editor, f)) else {
        return Ok(());
    };
    let mut seen = HashSet::new();
    let mut pending: Vec<Object> = match form.get("Fields").and_then(|f| current(editor, f)) {
        Some(Object::Array(fields)) => fields,
        _ => Vec::new(),
    };
    while let Some(field) = pending.pop() {
        cancel.check()?;
        let Object::Reference(reference) = &field else {
            continue;
        };
        if !seen.insert(reference.id) {
            continue;
        }
        let Some(mut dictionary) = current_dictionary(editor, &field) else {
            continue;
        };
        if let Some(Object::Array(kids)) = dictionary.get("Kids").and_then(|k| current(editor, k)) {
            pending.extend(kids);
        }
        if dictionary.remove("AA").is_some() {
            editor.insert_modified(reference.id, Object::Dictionary(dictionary));
            outcome.done.push((ActionType::RemovedActions, "Removed the additional actions of a form field".to_string()));
        }
    }
    Ok(())
}

/// Drops `NeedAppearances` from the interactive form (6.4.1); refuses an XFA
/// form and a catalog that needs rendering (6.4.2), which cannot be dropped
/// without changing the form.
pub(crate) fn fix_form(editor: &mut DocumentEditor) -> Outcome {
    let mut outcome = Outcome::default();
    let Some((_, catalog)) = catalog(editor) else {
        return outcome;
    };
    if let Some(Object::Boolean(true)) = catalog.get("NeedsRendering").and_then(|o| current(editor, o)) {
        outcome.refused.push("The catalog asks for the document to be rendered dynamically (NeedsRendering), which PDF/A forbids".to_string());
    }
    let Some(form_object) = catalog.get("AcroForm") else {
        return outcome;
    };
    let Some(mut form) = current_dictionary(editor, form_object) else {
        return outcome;
    };
    if form.contains_key("XFA") {
        outcome.refused.push("The interactive form is an XFA form, which PDF/A forbids and which cannot be removed without changing the form".to_string());
    }
    let needs = !matches!(form.get("NeedAppearances").and_then(|o| current(editor, o)), None | Some(Object::Boolean(false)));
    if needs {
        form.remove("NeedAppearances");
        match form_object {
            Object::Reference(r) => {
                editor.insert_modified(r.id, Object::Dictionary(form));
                outcome.done.push((ActionType::FixedAnnotation, "Dropped NeedAppearances from the interactive form".to_string()));
            },
            _ => {
                if let Some((catalog_ref, mut catalog)) = self::catalog(editor) {
                    catalog.insert("AcroForm".to_string(), Object::Dictionary(form));
                    editor.insert_modified(catalog_ref.id, Object::Dictionary(catalog));
                    outcome.done.push((ActionType::FixedAnnotation, "Dropped NeedAppearances from the interactive form".to_string()));
                }
            },
        }
    }
    outcome
}

// ── 6.1.12: permissions ──

/// Removes the keys of the catalog's permissions dictionary that are neither
/// `UR3` nor `DocMDP` (6.1.12): ISO 32000-1 defines no other, so a reader
/// takes nothing from them.
pub(crate) fn remove_extra_permissions(editor: &mut DocumentEditor) -> Outcome {
    let mut outcome = Outcome::default();
    let Some((catalog_ref, mut catalog)) = catalog(editor) else {
        return outcome;
    };
    let Some(perms) = catalog.get("Perms").cloned() else {
        return outcome;
    };
    let Some(mut dictionary) = current_dictionary(editor, &perms) else {
        return outcome;
    };
    let before = dictionary.len();
    dictionary.retain(|key, _| key == "UR3" || key == "DocMDP");
    if dictionary.len() == before {
        return outcome;
    }
    match perms {
        Object::Reference(r) => editor.insert_modified(r.id, Object::Dictionary(dictionary)),
        _ => {
            catalog.insert("Perms".to_string(), Object::Dictionary(dictionary));
            editor.insert_modified(catalog_ref.id, Object::Dictionary(catalog));
        },
    }
    outcome.done.push((ActionType::FixedGraphics, "Removed the keys of the permissions dictionary that are neither UR3 nor DocMDP".to_string()));
    outcome
}

// ── 6.8: embedded files ──

/// Completes what the embedded files of the document lack (6.8): a MIME type of
/// `application/octet-stream` when the file has none, the `UF` key from `F` (or
/// `F` from `UF`), an `AFRelationship` of `Unspecified`, and an entry in the
/// catalog's `AF` array. Each is the neutral value the standard names; a file
/// specification written inside another object cannot be changed and is refused.
pub(crate) fn fix_embedded_files(editor: &mut DocumentEditor, cancel: &CancelCheck) -> Result<Outcome> {
    use crate::host::pdfa_files::{findings, Problem};
    use crate::host::pdfa_graphics::{apply, Edit, Loc, Patch};

    let mut outcome = Outcome::default();
    let mut associate: Vec<ObjectRef> = Vec::new();
    let found = findings(editor.source_mut(), cancel)?;
    for finding in found {
        let done = |what: &str| (ActionType::FixedEmbeddedFile, what.to_string());
        let Some(spec) = finding.spec else {
            outcome.refused.push(format!("{}, and the file specification is written inside another object, so it cannot be changed", finding.message));
            continue;
        };
        match finding.problem {
            Problem::MimeType => match finding.stream {
                Some(stream) => {
                    let patch = Patch {
                        at: Loc { root: Some(stream), path: Vec::new() },
                        edits: vec![Edit::Set("Subtype", Object::Name("application/octet-stream".to_string()))],
                    };
                    if apply(editor, &patch) {
                        outcome.done.push(done("Gave an embedded file the MIME type application/octet-stream"));
                    } else {
                        outcome.refused.push(finding.message);
                    }
                },
                None => outcome.refused.push(format!("{}, and the stream is written inside another object, so it cannot be changed", finding.message)),
            },
            Problem::FileNames => {
                let Some(mut dictionary) = current_dictionary(editor, &Object::Reference(spec)) else {
                    outcome.refused.push(finding.message);
                    continue;
                };
                let name = dictionary.get("F").or_else(|| dictionary.get("UF")).cloned();
                match name {
                    Some(name) => {
                        dictionary.entry("F".to_string()).or_insert_with(|| name.clone());
                        dictionary.entry("UF".to_string()).or_insert(name);
                        editor.insert_modified(spec.id, Object::Dictionary(dictionary));
                        outcome.done.push(done("Gave a file specification the F and UF keys of one name"));
                    },
                    None => outcome.refused.push(format!("{}, and it has no name to copy", finding.message)),
                }
            },
            Problem::Relationship => {
                let patch = Patch {
                    at: Loc { root: Some(spec), path: Vec::new() },
                    edits: vec![Edit::Set("AFRelationship", Object::Name("Unspecified".to_string()))],
                };
                if apply(editor, &patch) {
                    outcome.done.push(done("Gave a file specification the AFRelationship Unspecified"));
                } else {
                    outcome.refused.push(finding.message);
                }
            },
            Problem::Association => associate.push(spec),
        }
    }
    if !associate.is_empty() {
        let Some((catalog_ref, mut catalog)) = catalog(editor) else {
            outcome.refused.push("The catalog cannot be read, so embedded files cannot be associated".to_string());
            return Ok(outcome);
        };
        let mut list = match catalog.get("AF").and_then(|af| current(editor, af)) {
            Some(Object::Array(items)) => items,
            _ => Vec::new(),
        };
        for spec in associate {
            if !list.contains(&Object::Reference(spec)) {
                list.push(Object::Reference(spec));
            }
            outcome.done.push((ActionType::FixedEmbeddedFile, "Listed an embedded file in the AF array of the catalog".to_string()));
        }
        catalog.insert("AF".to_string(), Object::Array(list));
        editor.insert_modified(catalog_ref.id, Object::Dictionary(catalog));
    }
    Ok(outcome)
}

// ── 6.1.10 of PDF/A-1: LZW ──

/// Writes every LZW stream as Flate, the same bytes under another filter
/// (ISO 19005-1, 6.1.10). A stream whose filters are more than the one LZW, one
/// that is too large to read at once and one that does not decode are refused:
/// the file stays unmarked.
pub(crate) fn recode_lzw(editor: &mut DocumentEditor, cancel: &CancelCheck) -> Result<Outcome> {
    use crate::host::deflate::{encoding, lzw_to_flate, recode, Encoding, MEMORY_STREAM};
    use std::io::Read;

    let mut outcome = Outcome::default();
    let mut recoded = 0usize;
    for id in editor.source_mut().all_object_ids() {
        cancel.check()?;
        let Some(generation) = editor.source().object_generation(id) else {
            continue;
        };
        let reference = ObjectRef::new(id, generation);
        let Some(Object::Stream { mut dict, body }) = current(editor, &Object::Reference(reference)) else {
            continue;
        };
        let lzw = dict.get("Filter").map(crate::object::extract_filter_names).unwrap_or_default().iter().any(|f| f == "LZWDecode" || f == "LZW");
        if !lzw {
            continue;
        }
        let kind = encoding(&dict);
        if !matches!(kind, Encoding::Lzw { .. }) || !matches!(body.decrypted_len(), Ok(len) if len <= MEMORY_STREAM) {
            outcome.refused.push(format!("The stream of object {id} uses LZWDecode with other filters or is too large to be written as Flate"));
            continue;
        }
        let mut raw = Vec::new();
        let read = body.raw_reader().and_then(|reader| {
            reader.take(MEMORY_STREAM).read_to_end(&mut raw).map_err(crate::encryption::stream::from_io)
        });
        let mut flate = Vec::new();
        if read.is_err() || recode(raw.as_slice(), kind, 9, &mut flate).is_err() {
            outcome.refused.push(format!("The LZW stream of object {id} does not decode"));
            continue;
        }
        lzw_to_flate(&mut dict);
        dict.insert("Length".to_string(), Object::Integer(flate.len() as i64));
        editor.insert_modified(id, Object::stream(dict, flate));
        recoded += 1;
    }
    if recoded > 0 {
        outcome.done.push((ActionType::RewroteFile, format!("Wrote {recoded} LZW streams as Flate")));
    }
    Ok(outcome)
}
