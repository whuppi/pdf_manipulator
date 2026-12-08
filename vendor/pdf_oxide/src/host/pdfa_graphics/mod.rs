//! The PDF/A-2 and PDF/A-3 rules for graphics (6.2): output intents, ICC
//! profiles, device and special colour spaces, extended graphics states,
//! halftones, rendering intents, images, forms, transparency and the fonts
//! beyond their embedding.
//!
//! One walk serves every rule. It visits each page and what the page draws
//! with, each with the resources it is drawn with: the page content, the form
//! XObjects, the tiling patterns and shadings, the Type 3 glyph procedures and
//! the appearance streams of the annotations. A content stream is read as the
//! engine's other content walks read it, one operator at a time, and what is
//! visited by object (a form, a pattern, an image, a colour space) is visited
//! once.
//!
//! The rules are the tests of veraPDF's PDF/A-2b profile (`PDFA-2B.xml` in
//! `https://github.com/veraPDF/veraPDF-validation-profiles`, `PDF_A/`), read
//! the way the model of `veraPDF-validation` reads the objects.

mod content;
mod dicts;
mod fonts;
mod glyphs;
mod icc;
mod jpx;

use std::collections::{HashMap, HashSet};

use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::Result;
use crate::object::{Object, ObjectRef};

type Dictionary = HashMap<String, Object>;

/// What an issue is about, which decides the error code it becomes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum IssueKind {
    /// A device colour space the document has no output intent for.
    DeviceColour,
    /// A transparent page that has no blending colour space and no output intent.
    MissingIntent,
    /// An output intent or an ICC profile that PDF/A does not allow.
    Profile,
    /// Anything else of the graphics rules: operators, states, halftones, images.
    Graphics,
    /// A JPEG 2000 image, or other image data, PDF/A does not allow.
    Image,
    /// A PostScript XObject.
    PostScript,
    /// A reference XObject.
    Reference,
    /// A font dictionary, its CMap, its glyphs or its metrics PDF/A does not allow.
    Font,
    /// A hex string, a number, a string or a name of a content stream, or the
    /// size of a page, that PDF/A does not allow.
    File,
}

/// A step from an object to one of its parts.
#[derive(Debug, Clone)]
pub(crate) enum Key {
    Name(String),
    Index(usize),
}

/// A change of one dictionary of the document.
#[derive(Debug, Clone)]
pub(crate) enum Edit {
    Remove(&'static str),
    Set(&'static str, Object),
}

/// Where a dictionary is: the indirect object it is stored in, and the steps
/// inside it.
#[derive(Debug, Clone, Default)]
pub(crate) struct Loc {
    pub root: Option<ObjectRef>,
    pub path: Vec<Key>,
}

/// The change that fixes an issue, when there is one.
#[derive(Debug, Clone)]
pub(crate) struct Patch {
    pub at: Loc,
    pub edits: Vec<Edit>,
}

/// A rule the document breaks.
#[derive(Debug, Clone)]
pub(crate) struct Issue {
    pub kind: IssueKind,
    pub clause: &'static str,
    pub message: String,
    pub patch: Option<Patch>,
    /// The device colour space a `DeviceColour` issue is about.
    pub device: Option<&'static str>,
}

/// An object and where it is.
#[derive(Clone)]
pub(super) struct Node {
    pub object: Object,
    pub at: Loc,
}

/// The device colour spaces a colour space leads to.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(super) struct Devices {
    pub gray: bool,
    pub rgb: bool,
    pub cmyk: bool,
}

/// What the output intents say.
pub(super) struct Intent {
    /// The colour space of the PDF/A output intent's profile (`RGB `, `CMYK`,
    /// `GRAY`, ...), or `None` without one.
    pub space: Option<String>,
}

pub(super) struct Walk<'a> {
    pub document: &'a mut PdfDocument,
    pub cancel: &'a CancelCheck,
    pub issues: Vec<Issue>,
    /// Whether the rules are those of PDF/A-1 rather than PDF/A-2 and -3.
    pub part1: bool,
    pub intent: Intent,
    /// The messages already raised: an issue is raised once.
    reported: HashSet<String>,
    /// The streams and dictionaries read, by object number, per kind.
    pub seen: HashSet<(&'static str, u32)>,
    /// Each separation colorant name with the alternate space and tint
    /// transform of each use, to check that the same name means the same.
    pub separations: HashMap<String, Vec<(Object, Object)>>,
    /// Whether the page being walked draws anything transparent.
    pub transparent: bool,
    /// The glyph models of the fonts selected so far, by object number, oldest
    /// first, and the bytes of the programs they hold.
    pub models: HashMap<u32, Option<std::rc::Rc<glyphs::FontModel>>>,
    pub model_order: std::collections::VecDeque<u32>,
    pub model_bytes: usize,
    /// PDF/A-1: the fonts the page content shows with a rendering mode other
    /// than 3, by object number, with the codes it shows.
    pub rendered: HashMap<u32, glyphs::Rendered>,
}

impl<'a> Walk<'a> {
    pub fn raise(&mut self, kind: IssueKind, clause: &'static str, message: String, patch: Option<Patch>) {
        let place = patch.as_ref().and_then(|p| p.at.root).map(|r| r.id);
        if self.reported.insert(format!("{clause}|{message}|{place:?}")) {
            self.issues.push(Issue { kind, clause, message, patch, device: None });
        }
    }

    /// Raises a device colour space that no output intent and no default
    /// colour space covers.
    pub fn raise_device(&mut self, device: &'static str, clause: &'static str, message: String) {
        if self.reported.insert(format!("{clause}|{message}")) {
            self.issues.push(Issue { kind: IssueKind::DeviceColour, clause, message, patch: None, device: Some(device) });
        }
    }

    /// The object `object` stands for, with where it is: an indirect one is
    /// its own root, a direct one is a step inside `parent`.
    pub fn follow(&mut self, object: &Object, parent: &Loc, step: Key) -> Option<Node> {
        match object {
            Object::Reference(r) => {
                let loaded = self.document.load_object(*r).ok()?;
                Some(Node { object: loaded, at: Loc { root: Some(*r), path: Vec::new() } })
            },
            other => {
                let mut path = parent.path.clone();
                path.push(step);
                Some(Node { object: other.clone(), at: Loc { root: parent.root, path } })
            },
        }
    }

    /// The entry `key` of the dictionary of `node` (a dictionary, or a
    /// stream's dictionary), followed.
    pub fn entry(&mut self, node: &Node, key: &str) -> Option<Node> {
        let value = dictionary_of(&node.object)?.get(key)?.clone();
        self.follow(&value, &node.at, Key::Name(key.to_string()))
    }

    pub fn has(node: &Node, key: &str) -> bool {
        dictionary_of(&node.object).is_some_and(|d| d.contains_key(key))
    }

    pub fn name_of(node: &Node, key: &str) -> Option<String> {
        dictionary_of(&node.object)?.get(key)?.as_name().map(str::to_string)
    }

    /// Whether the object `r` was visited as `kind` before; marks it visited.
    pub fn first_visit(&mut self, kind: &'static str, node: &Node) -> bool {
        match node.at.root {
            Some(r) if node.at.path.is_empty() => self.seen.insert((kind, r.id)),
            _ => true,
        }
    }
}

/// The dictionary of an object: a dictionary, or the dictionary of a stream.
pub(super) fn dictionary_of(object: &Object) -> Option<&Dictionary> {
    match object {
        Object::Dictionary(d) => Some(d),
        Object::Stream { dict, .. } => Some(dict),
        _ => None,
    }
}

pub(super) fn number(object: Option<&Object>) -> Option<f64> {
    object.and_then(|o| o.as_real().or_else(|| o.as_integer().map(|i| i as f64)))
}

/// Walks the document and returns every rule it breaks.
pub(crate) fn check(document: &mut PdfDocument, cancel: &CancelCheck, part1: bool) -> Result<Vec<Issue>> {
    let mut walk = Walk {
        document,
        cancel,
        issues: Vec::new(),
        part1,
        intent: Intent { space: None },
        reported: HashSet::new(),
        seen: HashSet::new(),
        separations: HashMap::new(),
        transparent: false,
        models: HashMap::new(),
        model_order: std::collections::VecDeque::new(),
        model_bytes: 0,
        rendered: HashMap::new(),
    };
    content::pages(&mut walk)?;
    Ok(walk.issues)
}

/// Applies `patch` to the document being converted.
pub(crate) fn apply(editor: &mut crate::editor::DocumentEditor, patch: &Patch) -> bool {
    let Some(root) = patch.at.root else {
        return false;
    };
    let current = editor.get_modified(root.id).cloned().or_else(|| editor.source().load_object(root).ok());
    let Some(mut object) = current else {
        return false;
    };
    let mut target = &mut object;
    for key in &patch.at.path {
        let step = match (key, target) {
            (Key::Name(name), Object::Dictionary(d)) => d.get_mut(name),
            (Key::Name(name), Object::Stream { dict, .. }) => dict.get_mut(name),
            (Key::Index(index), Object::Array(items)) => items.get_mut(*index),
            _ => None,
        };
        match step {
            Some(next) => target = next,
            None => return false,
        }
    }
    let dict = match target {
        Object::Dictionary(d) => d,
        Object::Stream { dict, .. } => dict,
        _ => return false,
    };
    for edit in &patch.edits {
        match edit {
            Edit::Remove(key) => {
                dict.remove(*key);
            },
            Edit::Set(key, value) => {
                dict.insert((*key).to_string(), value.clone());
            },
        }
    }
    editor.insert_modified(root.id, object);
    true
}
