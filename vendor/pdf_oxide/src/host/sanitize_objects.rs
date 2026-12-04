//! Sanitize for every object but the catalog: what `sanitize_catalog` does
//! to the catalog, `sanitize_object` does to each other object, so a page's
//! `/AA`, a field's action, a link's JavaScript, a file attachment annotation
//! and an image's XMP packet go too. A pure function over one object, with
//! the document injected as a resolver.

use std::collections::HashMap;

use crate::object::Object;
use crate::redaction::sanitize::collect_ref_ids;
use crate::redaction::{RedactionOptions, SanitizeCounts};

fn dict_of(obj: &Object) -> Option<&HashMap<String, Object>> {
    match obj {
        Object::Dictionary(d) => Some(d),
        Object::Stream { dict, .. } => Some(dict),
        _ => None,
    }
}

fn is_name(d: &HashMap<String, Object>, key: &str, value: &str) -> bool {
    matches!(d.get(key), Some(Object::Name(n)) if n == value)
}

/// What one pass over a non-catalog object removes.
struct ObjectScrub<'a> {
    opts: &'a RedactionOptions,
    resolve: &'a dyn Fn(u32) -> Option<Object>,
    roots: &'a mut Vec<u32>,
    counts: &'a mut SanitizeCounts,
}

impl ObjectScrub<'_> {
    /// `obj`, or the object a reference names, satisfies `test`.
    fn is(&self, obj: &Object, test: impl Fn(&HashMap<String, Object>) -> bool) -> bool {
        match obj {
            Object::Reference(r) => (self.resolve)(r.id)
                .as_ref()
                .and_then(dict_of)
                .is_some_and(test),
            other => dict_of(other).is_some_and(test),
        }
    }

    fn is_javascript_action(&self, obj: &Object) -> bool {
        self.is(obj, |d| is_name(d, "S", "JavaScript") || d.contains_key("JS"))
    }

    fn is_file_attachment(&self, obj: &Object) -> bool {
        self.is(obj, |d| is_name(d, "Subtype", "FileAttachment"))
    }

    fn dict(&mut self, d: &mut HashMap<String, Object>) -> bool {
        let mut changed = false;
        let keys: Vec<String> = d.keys().cloned().collect();
        for key in keys {
            let value = &d[&key];
            let removed = match key.as_str() {
                "AA" if self.opts.remove_javascript => Some(&mut self.counts.javascript),
                "A" | "Next" | "OpenAction"
                    if self.opts.remove_javascript && self.is_javascript_action(value) =>
                {
                    Some(&mut self.counts.javascript)
                },
                "EF" | "AF" if self.opts.remove_embedded_files => {
                    Some(&mut self.counts.embedded_files)
                },
                "Metadata" if self.opts.scrub_metadata => Some(&mut self.counts.metadata_streams),
                _ => None,
            };
            if let Some(count) = removed {
                *count += 1;
                if let Some(value) = d.remove(&key) {
                    collect_ref_ids(&value, self.roots);
                }
                changed = true;
            } else if let Some(value) = d.get_mut(&key) {
                changed |= match (key.as_str(), value) {
                    ("Annots" | "Next", Object::Array(a)) => self.array(a, true),
                    (_, value) => self.nested(value),
                };
            }
        }
        changed
    }

    /// Drops the elements that are JavaScript actions or file attachment
    /// annotations. A referenced element is loaded only when `resolve_refs`
    /// says the array can hold one (`/Annots`, `/Next`, or an indirect array,
    /// whose key is not known here); an inline element is always read.
    fn array(&mut self, a: &mut Vec<Object>, resolve_refs: bool) -> bool {
        let mut changed = false;
        let mut kept = Vec::with_capacity(a.len());
        for mut element in std::mem::take(a) {
            let readable = resolve_refs || !matches!(element, Object::Reference(_));
            let count = if readable && self.opts.remove_javascript && self.is_javascript_action(&element) {
                Some(&mut self.counts.javascript)
            } else if readable && self.opts.remove_embedded_files && self.is_file_attachment(&element) {
                Some(&mut self.counts.embedded_files)
            } else {
                None
            };
            if let Some(count) = count {
                *count += 1;
                collect_ref_ids(&element, self.roots);
                changed = true;
            } else {
                changed |= self.nested(&mut element);
                kept.push(element);
            }
        }
        *a = kept;
        changed
    }

    fn nested(&mut self, obj: &mut Object) -> bool {
        match obj {
            Object::Dictionary(d) => self.dict(d),
            Object::Array(a) => self.array(a, false),
            _ => false,
        }
    }
}

/// One non-catalog object with what `opts` strips removed, or `None` when
/// nothing changed. The scrub reaches every inline dictionary and array
/// inside the object:
///
/// * `remove_javascript`     → every `/AA`; any `/A`, `/Next` or `/OpenAction`
///   value, and any element of a `/Next` array, that is a JavaScript action
///   (`/S /JavaScript` or a `/JS` key), inline or referenced
/// * `remove_embedded_files` → every `/EF` and `/AF`; elements of an `/Annots`
///   array that are `FileAttachment` annotations (an indirect `/Annots` array
///   is an object of its own and loses them when it is the object scrubbed)
/// * `scrub_metadata`        → every `/Metadata`
///
/// `resolve` loads an indirect object. The ids every removed value
/// references go to `roots`, for the engine to drop what nothing else reaches.
pub fn sanitize_object(
    obj: &Object,
    opts: &RedactionOptions,
    resolve: impl Fn(u32) -> Option<Object>,
    roots: &mut Vec<u32>,
    counts: &mut SanitizeCounts,
) -> Option<Object> {
    let mut scrub = ObjectScrub {
        opts,
        resolve: &resolve,
        roots,
        counts,
    };
    match obj {
        Object::Dictionary(d) => {
            let mut d = d.clone();
            scrub.dict(&mut d).then_some(Object::Dictionary(d))
        },
        Object::Stream { dict, body } => {
            let mut dict = dict.clone();
            scrub.dict(&mut dict).then(|| Object::Stream {
                dict,
                body: body.clone(),
            })
        },
        Object::Array(a) => {
            let mut a = a.clone();
            scrub.array(&mut a, true).then_some(Object::Array(a))
        },
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::object::ObjectRef;

    fn r(id: u32) -> Object {
        Object::Reference(ObjectRef::new(id, 0))
    }

    fn name(n: &str) -> Object {
        Object::Name(n.to_string())
    }

    fn dict(entries: Vec<(&str, Object)>) -> HashMap<String, Object> {
        entries.into_iter().map(|(k, v)| (k.to_string(), v)).collect()
    }

    fn js_action() -> Object {
        Object::Dictionary(dict(vec![("S", name("JavaScript")), ("JS", Object::String(b"x".to_vec()))]))
    }

    fn sanitize(
        obj: &Object,
        opts: &RedactionOptions,
        resolve: impl Fn(u32) -> Option<Object>,
    ) -> (Option<Object>, Vec<u32>, SanitizeCounts) {
        let mut roots = Vec::new();
        let mut counts = SanitizeCounts::default();
        let out = sanitize_object(obj, opts, resolve, &mut roots, &mut counts);
        (out, roots, counts)
    }

    fn dict_in(obj: Option<Object>) -> HashMap<String, Object> {
        match obj {
            Some(Object::Dictionary(d)) => d,
            other => panic!("a changed dictionary expected, got {other:?}"),
        }
    }

    #[test]
    fn sanitize_object_drops_page_and_field_aa() {
        let page = Object::Dictionary(dict(vec![("Type", name("Page")), ("AA", r(30))]));
        let (out, roots, counts) = sanitize(&page, &RedactionOptions::default(), |_| None);
        let d = dict_in(out);
        assert!(!d.contains_key("AA"));
        assert!(d.contains_key("Type"));
        assert_eq!(roots, vec![30]);
        assert_eq!(counts.javascript, 1);

        let field = Object::Dictionary(dict(vec![(
            "Kids",
            Object::Array(vec![Object::Dictionary(dict(vec![(
                "AA",
                Object::Dictionary(dict(vec![("K", js_action())])),
            )]))]),
        )]));
        let (out, _, counts) = sanitize(&field, &RedactionOptions::default(), |_| None);
        let d = dict_in(out);
        match d.get("Kids") {
            Some(Object::Array(a)) => assert!(matches!(&a[0], Object::Dictionary(k) if k.is_empty())),
            other => panic!("Kids expected, got {other:?}"),
        }
        assert_eq!(counts.javascript, 1);
    }

    #[test]
    fn sanitize_object_drops_a_javascript_link_action() {
        let inline = Object::Dictionary(dict(vec![("Subtype", name("Link")), ("A", js_action())]));
        let (out, _, counts) = sanitize(&inline, &RedactionOptions::default(), |_| None);
        assert!(!dict_in(out).contains_key("A"));
        assert_eq!(counts.javascript, 1);

        let referenced = Object::Dictionary(dict(vec![("A", r(40))]));
        let (out, roots, _) = sanitize(&referenced, &RedactionOptions::default(), |id| {
            (id == 40).then(js_action)
        });
        assert!(!dict_in(out).contains_key("A"));
        assert_eq!(roots, vec![40]);

        let chained = Object::Dictionary(dict(vec![(
            "Next",
            Object::Array(vec![js_action(), r(41)]),
        )]));
        let (out, roots, counts) = sanitize(&chained, &RedactionOptions::default(), |id| {
            (id == 41).then(js_action)
        });
        match dict_in(out).get("Next") {
            Some(Object::Array(a)) => assert!(a.is_empty()),
            other => panic!("Next array expected, got {other:?}"),
        }
        assert_eq!(roots, vec![41]);
        assert_eq!(counts.javascript, 2);
    }

    #[test]
    fn sanitize_object_keeps_a_uri_link_action() {
        let uri = Object::Dictionary(dict(vec![("S", name("URI")), ("URI", Object::String(b"u".to_vec()))]));
        let link = Object::Dictionary(dict(vec![("Subtype", name("Link")), ("A", uri)]));
        let (out, roots, counts) = sanitize(&link, &RedactionOptions::default(), |_| None);
        assert!(out.is_none());
        assert!(roots.is_empty());
        assert_eq!(counts.total(), 0);

        let referenced = Object::Dictionary(dict(vec![("A", r(40))]));
        let (out, _, _) = sanitize(&referenced, &RedactionOptions::default(), |id| {
            (id == 40).then(|| Object::Dictionary(dict(vec![("S", name("GoTo"))])))
        });
        assert!(out.is_none());
    }

    #[test]
    fn sanitize_object_drops_file_attachment_annotations_and_ef() {
        let opts = RedactionOptions::default();
        let attachment = Object::Dictionary(dict(vec![("Subtype", name("FileAttachment")), ("FS", r(51))]));
        let link = Object::Dictionary(dict(vec![("Subtype", name("Link"))]));

        let annots = Object::Array(vec![r(50), link.clone(), attachment.clone()]);
        let (out, roots, counts) = sanitize(&annots, &opts, |id| (id == 50).then(|| attachment.clone()));
        match out {
            Some(Object::Array(a)) => assert_eq!(a, vec![link]),
            other => panic!("a changed array expected, got {other:?}"),
        }
        assert!(roots.contains(&50) && roots.contains(&51));
        assert_eq!(counts.embedded_files, 2);

        let filespec = Object::Dictionary(dict(vec![
            ("Type", name("Filespec")),
            ("EF", Object::Dictionary(dict(vec![("F", r(52))]))),
            ("AF", r(53)),
        ]));
        let (out, roots, counts) = sanitize(&filespec, &opts, |_| None);
        let d = dict_in(out);
        assert!(!d.contains_key("EF") && !d.contains_key("AF"));
        assert!(d.contains_key("Type"));
        assert!(roots.contains(&52) && roots.contains(&53));
        assert_eq!(counts.embedded_files, 2);
    }

    #[test]
    fn sanitize_object_drops_image_metadata() {
        let image = Object::Stream {
            dict: dict(vec![("Subtype", name("Image")), ("Metadata", r(60))]),
            body: crate::object::StreamBody::Inline(vec![1, 2, 3].into()),
        };
        let (out, roots, counts) = sanitize(&image, &RedactionOptions::default(), |_| None);
        match out {
            Some(Object::Stream { dict, body }) => {
                assert!(!dict.contains_key("Metadata"));
                assert!(dict.contains_key("Subtype"));
                assert_eq!(body.len(), 3);
            },
            other => panic!("a changed stream expected, got {other:?}"),
        }
        assert_eq!(roots, vec![60]);
        assert_eq!(counts.metadata_streams, 1);
    }

    #[test]
    fn sanitize_object_changes_nothing_with_every_toggle_off() {
        let opts = RedactionOptions {
            scrub_metadata: false,
            remove_javascript: false,
            remove_embedded_files: false,
            ..RedactionOptions::default()
        };
        let busy = Object::Dictionary(dict(vec![
            ("AA", r(30)),
            ("A", js_action()),
            ("EF", r(31)),
            ("Metadata", r(32)),
            ("Annots", Object::Array(vec![Object::Dictionary(dict(vec![("Subtype", name("FileAttachment"))]))])),
        ]));
        let (out, roots, counts) = sanitize(&busy, &opts, |_| None);
        assert!(out.is_none());
        assert!(roots.is_empty());
        assert_eq!(counts.total(), 0);
    }
}
