//! Rewrites the PDF/A identification of an XMP packet to the level the file is
//! converted to: the `pdfaid:part` and `pdfaid:conformance` values, written as
//! elements or as attributes, and, when the part changes, without the `amd` and
//! `corr` properties that belong to the old claim. Everything else in the
//! packet is copied as it is.

use std::borrow::Cow;
use std::collections::HashMap;
use std::io::BufReader;

use quick_xml::events::attributes::Attribute;
use quick_xml::events::{BytesStart, BytesText, Event};
use quick_xml::name::QName;
use quick_xml::{Reader, Writer};

use crate::extractors::xmp::{namespace_bindings, namespace_of, Scope, XmpExtractor};
use crate::host::xmp_schemas::PDFA_ID_NAMESPACE;
use crate::object::{Object, StreamBody};

/// What the rewrite made of a packet.
pub(crate) enum Rewritten {
    /// The packet with the identification of the level.
    Done(bytes::Bytes),
    /// The packet already says what it is to say.
    Unchanged,
    /// The packet cannot be read as XML.
    Unreadable,
}

/// The local name of the PDF/A identification property `name` is, if it is one.
fn identification<'a>(name: &'a str, own: &Scope, open: &[Scope]) -> Option<&'a str> {
    let (prefix, local) = name.split_once(':').unwrap_or(("", name));
    (namespace_of(prefix, own, open) == Some(PDFA_ID_NAMESPACE)).then_some(local)
}

/// Rewrites the identification of the packet that `dict` and `body` decode to
/// so that it says part `part` and conformance `conformance`.
pub(crate) fn rewrite(
    dict: &HashMap<String, Object>,
    body: &StreamBody,
    part: &str,
    conformance: &str,
) -> Rewritten {
    let open = || crate::decoders::stream::reader_in(dict, body.origin(), || body.raw_reader());
    let Ok(decoded) = open() else {
        return Rewritten::Unreadable;
    };
    let mut written = None;
    let read = XmpExtractor::read_packet_tree(BufReader::with_capacity(64 * 1024, decoded), &mut |node| {
        if node.namespace == PDFA_ID_NAMESPACE && node.name == "part" && written.is_none() {
            written = Some(node.value);
        }
    });
    if read.is_none() {
        return Rewritten::Unreadable;
    }
    // The amendment and the corrigendum belong to the claim of the old part.
    let drop_old_claim = written.as_deref() != Some(part);

    let Ok(decoded) = open() else {
        return Rewritten::Unreadable;
    };
    let mut reader = Reader::from_reader(BufReader::with_capacity(64 * 1024, decoded));
    let mut writer = Writer::new(Vec::new());
    let mut scopes: Vec<Scope> = Vec::new();
    // The depth inside a dropped element, 0 outside one.
    let mut dropped = 0usize;
    let mut value: Option<&str> = None;
    let mut changed = false;
    let mut buffer = Vec::new();
    loop {
        buffer.clear();
        let event = match reader.read_event_into(&mut buffer) {
            Ok(Event::Eof) => break,
            Ok(event) => event,
            Err(_) => return Rewritten::Unreadable,
        };
        let written = match event {
            Event::Start(element) => {
                if dropped > 0 {
                    dropped += 1;
                    continue;
                }
                let own = namespace_bindings(&element);
                let name = element.name().as_ref().to_string();
                match identification(&name, &own, &scopes) {
                    Some("amd" | "corr") if drop_old_claim => {
                        dropped = 1;
                        changed = true;
                        continue;
                    },
                    Some("part") => value = Some(part),
                    Some("conformance") => value = Some(conformance),
                    _ => {},
                }
                let element = rewritten_attributes(&element, &own, &scopes, part, conformance, drop_old_claim, &mut changed)
                    .unwrap_or_else(|| element.into_owned());
                scopes.push(own);
                writer.write_event(Event::Start(element))
            },
            Event::Empty(element) => {
                if dropped > 0 {
                    continue;
                }
                let own = namespace_bindings(&element);
                let name = element.name().as_ref().to_string();
                if matches!(identification(&name, &own, &scopes), Some("amd" | "corr")) && drop_old_claim {
                    changed = true;
                    continue;
                }
                let element = rewritten_attributes(&element, &own, &scopes, part, conformance, drop_old_claim, &mut changed)
                    .unwrap_or_else(|| element.into_owned());
                writer.write_event(Event::Empty(element))
            },
            Event::Text(text) => {
                if dropped > 0 {
                    continue;
                }
                match value.take() {
                    Some(new) if text.xml11_content().trim() != new => {
                        changed = true;
                        writer.write_event(Event::Text(BytesText::from_escaped(new)))
                    },
                    _ => writer.write_event(Event::Text(text)),
                }
            },
            Event::End(end) => {
                if dropped > 0 {
                    dropped -= 1;
                    continue;
                }
                scopes.pop();
                value = None;
                writer.write_event(Event::End(end))
            },
            other => {
                if dropped > 0 {
                    continue;
                }
                writer.write_event(other)
            },
        };
        if written.is_err() {
            return Rewritten::Unreadable;
        }
    }
    if !changed {
        return Rewritten::Unchanged;
    }
    Rewritten::Done(bytes::Bytes::from(writer.into_inner()))
}

/// `element` with the identification attributes it holds rewritten, or `None`
/// when it holds none that change.
fn rewritten_attributes(
    element: &BytesStart,
    own: &Scope,
    open: &[Scope],
    part: &str,
    conformance: &str,
    drop_old_claim: bool,
    changed: &mut bool,
) -> Option<BytesStart<'static>> {
    let mut attributes = Vec::new();
    let mut touched = false;
    for attribute in element.attributes().flatten() {
        let key = attribute.key.as_ref().to_string();
        let mut value = attribute.value.to_string();
        if let Some(field) = identification(&key, own, open).filter(|_| !key.starts_with("xmlns")) {
            match field {
                "part" if value != part => {
                    value = part.to_string();
                    touched = true;
                },
                "conformance" if value != conformance => {
                    value = conformance.to_string();
                    touched = true;
                },
                "amd" | "corr" if drop_old_claim => {
                    touched = true;
                    continue;
                },
                _ => {},
            }
        }
        attributes.push((key, value));
    }
    if !touched {
        return None;
    }
    *changed = true;
    let mut start = BytesStart::new(element.name().as_ref().to_string());
    for (key, value) in &attributes {
        start.push_attribute(Attribute { key: QName(key), value: Cow::Borrowed(value) });
    }
    Some(start.into_owned())
}
