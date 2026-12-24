//! The PDF/A-3 rules for embedded files (ISO 19005-3, 6.8): each file
//! specification of an embedded file names its MIME type, holds `F` and `UF`
//! and an `AFRelationship`, and is an associated file, listed in an `AF` array
//! of the catalog or of a part of the document.
//!
//! Each rule is one test of veraPDF's PDF/A-3b profile (`PDFA-3B.xml`, clause
//! 6.8, tests 1 to 4). An embedded file is a file specification dictionary
//! with an `EF` entry, found in the `EmbeddedFiles` name tree, in a file
//! attachment annotation, or in an `AF` array. A file is associated when an
//! `AF` array of the catalog, a page, an annotation or a form XObject lists its
//! file specification as an object of its own.

use std::collections::{HashMap, HashSet};

use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::Result;
use crate::object::{Object, ObjectRef};

type Dictionary = HashMap<String, Object>;

/// The deepest name tree, form nesting and resource chain followed.
const DEPTH: usize = 16;

/// The rule an embedded file breaks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Problem {
    /// 6.8 test 1: the embedded file stream has no valid MIME type.
    MimeType,
    /// 6.8 test 2: the file specification lacks `F` or `UF`.
    FileNames,
    /// 6.8 test 3: the file specification lacks an `AFRelationship` name.
    Relationship,
    /// 6.8 test 4: no `AF` array lists the file specification.
    Association,
}

/// One rule broken by one embedded file.
#[derive(Debug, Clone)]
pub(crate) struct Finding {
    pub problem: Problem,
    pub message: String,
    /// The file specification, when it is an object of its own.
    pub spec: Option<ObjectRef>,
    /// The embedded file stream, when it is an object of its own.
    pub stream: Option<ObjectRef>,
}

fn load(document: &mut PdfDocument, object: &Object) -> Option<Object> {
    match object {
        Object::Reference(r) => document.load_object(*r).ok(),
        other => Some(other.clone()),
    }
}

fn dictionary(document: &mut PdfDocument, object: &Object) -> Option<Dictionary> {
    match load(document, object)? {
        Object::Dictionary(d) => Some(d),
        Object::Stream { dict, .. } => Some(dict),
        _ => None,
    }
}

/// Whether `text` is a MIME type as the profile reads it: `[-\w+.]+/[-\w+.]+`.
fn mime_type(text: &str) -> bool {
    let part = |p: &str| !p.is_empty() && p.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '+' | '.'));
    text.split_once('/').is_some_and(|(a, b)| part(a) && part(b))
}

struct Scan<'a> {
    document: &'a mut PdfDocument,
    cancel: &'a CancelCheck,
    /// File specifications to check, with the object they are, by object number.
    specs: Vec<(Option<ObjectRef>, Dictionary)>,
    seen_specs: HashSet<u32>,
    /// The object numbers the `AF` arrays list.
    associated: HashSet<u32>,
    seen_forms: HashSet<u32>,
}

impl Scan<'_> {
    fn add_spec(&mut self, object: &Object) {
        let reference = object.as_reference();
        if let Some(r) = reference {
            if !self.seen_specs.insert(r.id) {
                return;
            }
        }
        if let Some(dict) = dictionary(self.document, object) {
            if dict.contains_key("EF") {
                self.specs.push((reference, dict));
            }
        }
    }

    /// Reads an `AF` array of `owner`: its entries are associated files.
    fn associated_files(&mut self, owner: &Dictionary) {
        let Some(Object::Array(items)) = owner.get("AF").and_then(|a| load(self.document, a)) else {
            return;
        };
        for item in &items {
            if let Some(r) = item.as_reference() {
                self.associated.insert(r.id);
            }
            self.add_spec(item);
        }
    }

    fn name_tree(&mut self, node: &Object, depth: usize) {
        if depth > DEPTH {
            return;
        }
        let Some(dict) = dictionary(self.document, node) else {
            return;
        };
        if let Some(Object::Array(pairs)) = dict.get("Names").and_then(|n| load(self.document, n)) {
            for (index, item) in pairs.iter().enumerate() {
                if index % 2 == 1 {
                    self.add_spec(item);
                }
            }
        }
        if let Some(Object::Array(kids)) = dict.get("Kids").and_then(|k| load(self.document, k)) {
            for kid in &kids {
                self.name_tree(kid, depth + 1);
            }
        }
    }

    /// The `AF` arrays and file attachments of a form XObject and of the forms
    /// its resources hold.
    fn form(&mut self, form: &Object, depth: usize) {
        if depth > DEPTH {
            return;
        }
        let Some(dict) = dictionary(self.document, form) else {
            return;
        };
        if let Some(r) = form.as_reference() {
            if !self.seen_forms.insert(r.id) {
                return;
            }
        }
        self.associated_files(&dict);
        self.resources(&dict, depth);
    }

    fn resources(&mut self, owner: &Dictionary, depth: usize) {
        let Some(resources) = owner.get("Resources").and_then(|r| dictionary(self.document, r)) else {
            return;
        };
        let Some(xobjects) = resources.get("XObject").and_then(|x| dictionary(self.document, x)) else {
            return;
        };
        let mut names: Vec<&String> = xobjects.keys().collect();
        names.sort();
        for name in names {
            self.form(&xobjects[name], depth + 1);
        }
    }

    fn pages(&mut self) -> Result<()> {
        let pages = self.document.all_page_refs().unwrap_or_default();
        for page_ref in pages {
            self.cancel.check()?;
            let Ok(Object::Dictionary(page)) = self.document.load_object(page_ref) else {
                continue;
            };
            self.associated_files(&page);
            self.resources(&page, 0);
            let Some(Object::Array(annotations)) = page.get("Annots").and_then(|a| load(self.document, a)) else {
                continue;
            };
            for annotation in &annotations {
                let Some(dict) = dictionary(self.document, annotation) else {
                    continue;
                };
                self.associated_files(&dict);
                if let Some(spec) = dict.get("FS") {
                    self.add_spec(spec);
                }
                let appearance = dict.get("AP").and_then(|ap| dictionary(self.document, ap));
                if let Some(normal) = appearance.and_then(|ap| ap.get("N").cloned()) {
                    self.form(&normal, 0);
                }
            }
        }
        Ok(())
    }
}

/// The rules of 6.8 that the embedded files of the document break.
pub(crate) fn findings(document: &mut PdfDocument, cancel: &CancelCheck) -> Result<Vec<Finding>> {
    let Ok(Object::Dictionary(catalog)) = document.catalog() else {
        return Ok(Vec::new());
    };
    let mut scan = Scan {
        document,
        cancel,
        specs: Vec::new(),
        seen_specs: HashSet::new(),
        associated: HashSet::new(),
        seen_forms: HashSet::new(),
    };
    if let Some(tree) = catalog.get("Names").and_then(|n| dictionary(scan.document, n)).and_then(|n| n.get("EmbeddedFiles").cloned()) {
        scan.name_tree(&tree, 0);
    }
    scan.associated_files(&catalog);
    scan.pages()?;

    let mut found = Vec::new();
    let specs = std::mem::take(&mut scan.specs);
    for (reference, spec) in specs {
        let embedded = spec.get("EF").and_then(|ef| dictionary(scan.document, ef)).unwrap_or_default();
        let file = embedded.get("F").or_else(|| embedded.get("UF")).cloned();
        let stream = file.as_ref().and_then(|f| f.as_reference());
        let subtype = file.as_ref().and_then(|f| dictionary(scan.document, f)).and_then(|d| d.get("Subtype").and_then(|s| s.as_name().map(str::to_string)));
        let add = |found: &mut Vec<Finding>, problem, message: &str| {
            found.push(Finding { problem, message: message.to_string(), spec: reference, stream });
        };
        if !subtype.as_deref().is_some_and(mime_type) {
            add(&mut found, Problem::MimeType, "The MIME type of an embedded file is missing or invalid");
        }
        if !(spec.contains_key("F") && spec.contains_key("UF")) {
            add(&mut found, Problem::FileNames, "The file specification dictionary for an embedded file does not contain either the F or the UF key");
        }
        if spec.get("AFRelationship").and_then(|r| r.as_name()).is_none() {
            add(&mut found, Problem::Relationship, "The file specification dictionary for an embedded file does not contain the AFRelationship key or it has an invalid value type");
        }
        if !reference.is_some_and(|r| scan.associated.contains(&r.id)) {
            add(&mut found, Problem::Association, "The file specification dictionary for an embedded file is not associated with the PDF document or any of its parts");
        }
    }
    Ok(found)
}
