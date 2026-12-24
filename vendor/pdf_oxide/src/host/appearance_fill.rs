//! The normal appearance an annotation needs to be PDF/A, and has not.
//!
//! This file is part of the pdf_manipulator host layer (NOT upstream).
//!
//! A widget gets the appearance its field value gives (`form_regen`, the
//! generator the renderer and the flattener share), with the fonts of that
//! appearance given programs; a checkbox or a radio button gets a state
//! dictionary holding its current state; any other annotation gets a form of
//! its rectangle that draws nothing, so what the page shows does not change.

use std::collections::HashMap;

use crate::annotation_types::WidgetFieldType;
use crate::cancel::CancelCheck;
use crate::editor::DocumentEditor;
use crate::error::Result;
use crate::fonts::Encoding;
use crate::host::font_embed::{codes_from, retrofit, standard_text_face};
use crate::object::{Object, ObjectRef};

/// What a pass staged and what it could not.
#[derive(Default)]
pub(crate) struct Filled {
    /// Annotations that got an appearance.
    pub added: usize,
    /// One reason for each annotation that did not.
    pub refused: Vec<String>,
}

/// The names of the base fonts staged so far, each with its font object.
type Fonts = HashMap<String, u32>;

fn number(object: Option<&Object>) -> Option<f64> {
    object.and_then(|o| o.as_real().or_else(|| o.as_integer().map(|i| i as f64)))
}

fn resolved(editor: &DocumentEditor, object: &Object) -> Option<Object> {
    match object {
        Object::Reference(r) => editor.source().load_object(*r).ok(),
        other => Some(other.clone()),
    }
}

/// Gives every annotation of the document that lacks a normal appearance one.
/// The annotations the validator excuses (a Popup, a Link, a Projection, a
/// rectangle of no size) are left as they are.
pub(crate) fn fill_missing_appearances(
    editor: &mut DocumentEditor,
    cancel: &CancelCheck,
) -> Result<Filled> {
    let mut filled = Filled::default();
    let mut fonts = Fonts::new();
    // One walk of the page tree: asking for each page's reference walks it again.
    let references = editor.source().all_page_refs_cancellable(cancel)?;
    for page_ref in references {
        cancel.check()?;
        let page_object = editor.source().load_object(page_ref)?;
        let Some(annots) = page_object.as_dict().and_then(|d| d.get("Annots")) else {
            continue;
        };
        let Some(Object::Array(items)) = resolved(editor, annots) else {
            continue;
        };
        let mut rewritten = items.clone();
        let mut direct_changed = false;
        for (position, item) in items.into_iter().enumerate() {
            cancel.check()?;
            let Some(Object::Dictionary(annotation)) = resolved(editor, &item) else {
                continue;
            };
            let Some(size) = missing_appearance(editor, &annotation) else {
                continue;
            };
            let annot_ref = match &item {
                Object::Reference(r) => Some(*r),
                _ => None,
            };
            match appearance_of(editor, annot_ref, &annotation, size, &mut fonts) {
                Ok(normal) => {
                    let mut updated = annotation;
                    let mut ap = match updated.get("AP").and_then(|ap| resolved(editor, ap)) {
                        Some(Object::Dictionary(ap)) => ap,
                        _ => HashMap::new(),
                    };
                    ap.insert("N".to_string(), normal);
                    updated.insert("AP".to_string(), Object::Dictionary(ap));
                    match annot_ref {
                        Some(r) => editor.insert_modified(r.id, Object::Dictionary(updated)),
                        None => {
                            rewritten[position] = Object::Dictionary(updated);
                            direct_changed = true;
                        },
                    }
                    filled.added += 1;
                },
                Err(reason) => filled.refused.push(reason),
            }
        }
        if direct_changed {
            let current = editor
                .get_modified(page_ref.id)
                .cloned()
                .unwrap_or(page_object);
            if let Object::Dictionary(page_dict) = current {
                crate::host::pdfa_fixes::store_annotations(editor, page_ref, page_dict, rewritten);
            }
        }
    }
    Ok(filled)
}

/// The width and height of the rectangle of an annotation that needs an
/// appearance, or `None` when it has one or the validator excuses it.
fn missing_appearance(
    editor: &DocumentEditor,
    annotation: &HashMap<String, Object>,
) -> Option<(f64, f64)> {
    let subtype = annotation.get("Subtype").and_then(Object::as_name).unwrap_or("");
    if matches!(subtype, "Popup" | "Link" | "Projection") {
        return None;
    }
    let rect = annotation.get("Rect").and_then(|r| resolved(editor, r));
    let corner = |i: usize| number(rect.as_ref().and_then(Object::as_array).and_then(|r| r.get(i)));
    let (x0, y0, x1, y1) = (corner(0), corner(1), corner(2), corner(3));
    if x0.is_some() && y0.is_some() && x0 == x1 && y0 == y1 {
        return None;
    }
    let has_normal = annotation
        .get("AP")
        .and_then(|ap| resolved(editor, ap))
        .and_then(|ap| ap.as_dict().map(|d| d.contains_key("N")))
        .unwrap_or(false);
    if has_normal {
        return None;
    }
    let side = |a: Option<f64>, b: Option<f64>| a.zip(b).map_or(0.0, |(a, b)| (b - a).abs());
    Some((side(x0, x1), side(y0, y1)))
}

/// The `/N` entry for one annotation: a form, or a state dictionary of one.
fn appearance_of(
    editor: &mut DocumentEditor,
    annot_ref: Option<ObjectRef>,
    annotation: &HashMap<String, Object>,
    (width, height): (f64, f64),
    fonts: &mut Fonts,
) -> std::result::Result<Object, String> {
    let is_widget = annotation.get("Subtype").and_then(Object::as_name) == Some("Widget");
    let mut content = Vec::new();
    let mut bbox = [0.0, 0.0, width, height];
    let mut resources = None;
    let mut state = None;
    // A widget written inside the page belongs to no field (a field's list holds
    // references only), so it has nothing to draw and keeps the empty form.
    // A widget written inside the page belongs to no field (a field's list holds
    // references only), so it has nothing to draw and keeps the empty form.
    if let (true, Some(annot_ref)) = (is_widget, annot_ref) {
        let parsed = editor
            .source()
            .parse_annotation(annot_ref)
            .map_err(|e| format!("A widget cannot be read ({e})"))?;
        if matches!(
            parsed.field_type,
            Some(WidgetFieldType::Checkbox { .. } | WidgetFieldType::Radio { .. })
        ) {
            state = Some(
                parsed
                    .appearance_state
                    .clone()
                    .filter(|name| !name.is_empty())
                    .unwrap_or_else(|| "Off".to_string()),
            );
        }
        let generated = editor
            .source()
            .regenerate_widget_appearance(&parsed)
            .map_err(|e| format!("A widget's appearance cannot be drawn ({e})"))?;
        if let Some(generated) = generated {
            content = generated.content;
            bbox = generated.bbox.map(f64::from);
            resources = generated.resources;
        }
    }
    let resources = match resources {
        Some(resources) => Some(embed_fonts(editor, resources, fonts)?),
        None => None,
    };

    let mut form = HashMap::new();
    form.insert("Type".to_string(), Object::Name("XObject".to_string()));
    form.insert("Subtype".to_string(), Object::Name("Form".to_string()));
    form.insert(
        "BBox".to_string(),
        Object::Array(bbox.iter().map(|v| Object::Real(*v)).collect()),
    );
    if let Some(resources) = resources {
        form.insert("Resources".to_string(), resources);
    }
    form.insert("Length".to_string(), Object::Integer(content.len() as i64));
    let form_id = editor.alloc_id();
    editor.insert_modified(form_id, Object::stream(form, bytes::Bytes::from(content)));
    let form_ref = Object::Reference(ObjectRef::new(form_id, 0));
    Ok(match state {
        Some(state) => Object::Dictionary(HashMap::from([(state, form_ref)])),
        None => form_ref,
    })
}

/// `resources` with each font replaced by a reference to a font that has a
/// program: the fonts of a generated appearance draw WinAnsi codes.
fn embed_fonts(
    editor: &mut DocumentEditor,
    resources: Object,
    made: &mut Fonts,
) -> std::result::Result<Object, String> {
    let Object::Dictionary(mut resources) = resources else {
        return Ok(resources);
    };
    let Some(Object::Dictionary(fonts)) = resources.get("Font").cloned() else {
        return Ok(Object::Dictionary(resources));
    };
    let mut embedded = HashMap::new();
    for (name, font) in fonts {
        let base = font
            .as_dict()
            .and_then(|d| d.get("BaseFont"))
            .and_then(Object::as_name)
            .unwrap_or("")
            .to_string();
        let id = match made.get(&base) {
            Some(id) => *id,
            None => {
                let face = standard_text_face(&base)
                    .ok_or_else(|| format!("Font '{base}' of a form field has no embeddable substitute"))?;
                let codes = codes_from(
                    &Encoding::Standard("WinAnsiEncoding".to_string()),
                    &HashMap::new(),
                    &HashMap::new(),
                )
                .map_err(|e| format!("Font '{base}' cannot be embedded: {e}"))?;
                let built = retrofit(face, &codes, &mut || editor.alloc_id())
                    .map_err(|e| format!("Font '{base}' cannot be embedded: {e}"))?;
                for (object_id, object) in built.objects {
                    editor.insert_modified(object_id, object);
                }
                let id = editor.alloc_id();
                editor.insert_modified(id, Object::Dictionary(built.font));
                made.insert(base, id);
                id
            },
        };
        embedded.insert(name, Object::Reference(ObjectRef::new(id, 0)));
    }
    resources.insert("Font".to_string(), Object::Dictionary(embedded));
    Ok(Object::Dictionary(resources))
}
