//! The properties of an XMP packet as a tree, read from the XML events of
//! `extractors::xmp`, for the PDF/A rules that look at what a property holds
//! and not only at its name (ISO 19005-2, 6.6.2.3).
//!
//! The shape follows the XMP data model: a property is a simple value, a
//! structure of fields, or a bag, sequence or alternative of items. RDF/XML
//! writes the same property several ways and they all give the same node: a
//! simple value as an element or as an attribute of its `rdf:Description`, a
//! structure as `rdf:parseType="Resource"`, a nested `rdf:Description` or
//! property attributes on an empty element, and an `rdf:value` with qualifiers
//! as the simple value it carries.

use quick_xml::events::BytesStart;

use super::xmp_schemas::{PDFA_EXTENSION_NAMESPACE, RDF_NAMESPACE};

/// How a node holds its value.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum XmpShape {
    /// A text value.
    Simple,
    /// Named fields.
    Struct,
    /// An unordered array (`rdf:Bag`).
    Bag,
    /// An ordered array (`rdf:Seq`).
    Seq,
    /// An array of alternatives (`rdf:Alt`).
    Alt,
}

/// A property, a field of a structure or an item of an array.
#[derive(Debug, Clone)]
pub(crate) struct XmpNode {
    /// The namespace the node's name is in; empty when its prefix is unbound.
    pub(crate) namespace: String,
    /// The prefix the packet writes the node with.
    pub(crate) prefix: String,
    /// The local name; `li` for an item of an array.
    pub(crate) name: String,
    pub(crate) shape: XmpShape,
    /// The text of a simple node, as written (XML escapes resolved).
    pub(crate) value: String,
    /// Whether the node carries an `xml:lang` qualifier.
    pub(crate) has_lang: bool,
    /// The value of the `xml:lang` qualifier, empty without one.
    pub(crate) lang: String,
    /// The fields of a structure, the items of an array.
    pub(crate) children: Vec<XmpNode>,
    /// Set when the node's value is its `rdf:value`: the other children are
    /// qualifiers and are not kept.
    has_rdf_value: bool,
}

impl XmpNode {
    fn new(namespace: String, prefix: &str, name: &str) -> Self {
        Self {
            namespace,
            prefix: prefix.to_string(),
            name: name.to_string(),
            shape: XmpShape::Simple,
            value: String::new(),
            has_lang: false,
            lang: String::new(),
            children: Vec::new(),
            has_rdf_value: false,
        }
    }

    pub(crate) fn is_array(&self) -> bool {
        matches!(self.shape, XmpShape::Bag | XmpShape::Seq | XmpShape::Alt)
    }

    /// An alternative whose items are language-tagged texts.
    pub(crate) fn is_alt_text(&self) -> bool {
        self.shape == XmpShape::Alt && self.children.iter().any(|child| child.has_lang)
    }

    /// The first field named `name` in `namespace`.
    pub(crate) fn field(&self, namespace: &str, name: &str) -> Option<&XmpNode> {
        self.children.iter().find(|child| child.namespace == namespace && child.name == name)
    }
}

enum Frame {
    /// An element the tree does not hold: the packet roots.
    Other,
    /// A top-level `rdf:Description`.
    Description,
    /// A property, a field or an item, still open.
    Property(XmpNode),
    /// An `rdf:Bag`, `rdf:Seq` or `rdf:Alt`; its items belong to the open
    /// property below it.
    Array,
    /// A nested `rdf:Description`; its fields belong to the open property
    /// below it.
    Resource,
}

/// Builds the tree while the packet's events go by: [`start`](Self::start) for
/// each start or empty element, [`text`](Self::text) for each piece of text and
/// [`end`](Self::end) for each end element.
///
/// A property is handed to the `sink` the moment it closes and is not kept, so
/// a packet of any number of properties costs the one being read. The
/// `pdfaExtension:schemas` property, which the others are checked against, is
/// kept in [`extension_schemas`](Self::extension_schemas).
pub(crate) struct TreeBuilder<'a> {
    stack: Vec<Frame>,
    sink: &'a mut dyn FnMut(XmpNode),
    /// The `pdfaExtension:schemas` property.
    pub(crate) extension_schemas: Option<XmpNode>,
}

type Resolve<'a> = &'a dyn Fn(&str) -> Option<String>;

fn split(name: &str) -> (&str, &str) {
    name.split_once(':').unwrap_or(("", name))
}

impl<'a> TreeBuilder<'a> {
    pub(crate) fn new(sink: &'a mut dyn FnMut(XmpNode)) -> Self {
        Self { stack: Vec::new(), sink, extension_schemas: None }
    }

    /// Handles an element start (`empty` false) or an empty element (`empty`
    /// true, which has no end). `resolve` gives the namespace a prefix is bound
    /// to, the empty prefix for the default namespace.
    pub(crate) fn start(&mut self, element: &BytesStart, name: &str, resolve: Resolve, empty: bool) {
        let (prefix, local) = split(name);
        let namespace = resolve(prefix).unwrap_or_default();
        let is_rdf = namespace == RDF_NAMESPACE;
        let parent_is = |frame: &Frame| match frame {
            Frame::Other => 0,
            Frame::Description => 1,
            Frame::Property(_) => 2,
            Frame::Array => 3,
            Frame::Resource => 4,
        };
        let parent = self.stack.last().map_or(0, parent_is);
        let frame = match parent {
            // The packet roots hold the descriptions.
            0 => {
                if is_rdf && local == "Description" {
                    for field in attribute_fields(element, resolve) {
                        self.add_property(field);
                    }
                    Frame::Description
                } else {
                    Frame::Other
                }
            },
            // A description holds properties; the RDF vocabulary is not one.
            1 if is_rdf => Frame::Other,
            2 if is_rdf && matches!(local, "Seq" | "Bag" | "Alt") => {
                if let Some(Frame::Property(open)) = self.stack.last_mut() {
                    open.shape = match local {
                        "Seq" => XmpShape::Seq,
                        "Bag" => XmpShape::Bag,
                        _ => XmpShape::Alt,
                    };
                }
                Frame::Array
            },
            2 if is_rdf && local == "Description" => {
                let fields = attribute_fields(element, resolve);
                if let Some(Frame::Property(open)) = self.stack.last_mut() {
                    open.shape = XmpShape::Struct;
                    open.children.extend(fields);
                }
                Frame::Resource
            },
            _ => {
                if let Some(Frame::Property(open)) = self.stack.last_mut() {
                    if open.shape == XmpShape::Simple {
                        open.shape = XmpShape::Struct;
                    }
                }
                Frame::Property(property_node(element, namespace, prefix, local, resolve, empty))
            },
        };
        if empty {
            if let Frame::Property(node) = frame {
                self.attach(node);
            }
        } else {
            self.stack.push(frame);
        }
    }

    /// Adds `text` to the open property.
    pub(crate) fn text(&mut self, text: &str) {
        if let Some(Frame::Property(node)) = self.stack.last_mut() {
            node.value.push_str(text);
        }
    }

    /// Closes the innermost open element.
    pub(crate) fn end(&mut self) {
        if let Some(Frame::Property(mut node)) = self.stack.pop() {
            if node.shape != XmpShape::Simple && !node.has_rdf_value {
                node.value.clear();
            }
            self.attach(node);
        }
    }

    fn add_property(&mut self, node: XmpNode) {
        if node.namespace == PDFA_EXTENSION_NAMESPACE && node.name == "schemas" {
            self.extension_schemas = Some(node);
        } else {
            (self.sink)(node);
        }
    }

    fn attach(&mut self, node: XmpNode) {
        match self.stack.last() {
            Some(Frame::Description) => self.add_property(node),
            Some(Frame::Property(_) | Frame::Array | Frame::Resource) => {
                let parent = self.stack.iter_mut().rev().find_map(|frame| match frame {
                    Frame::Property(parent) => Some(parent),
                    _ => None,
                });
                if let Some(parent) = parent {
                    if node.namespace == RDF_NAMESPACE && node.name == "value" {
                        parent.value = node.value;
                        parent.shape = XmpShape::Simple;
                        parent.children.clear();
                        parent.has_rdf_value = true;
                    } else if !parent.has_rdf_value {
                        parent.children.push(node);
                    }
                }
            },
            _ => {},
        }
    }
}

/// The node an element makes: its qualifiers and the shape its attributes give.
fn property_node(
    element: &BytesStart,
    namespace: String,
    prefix: &str,
    local: &str,
    resolve: Resolve,
    empty: bool,
) -> XmpNode {
    let mut node = XmpNode::new(namespace, prefix, local);
    let mut resource = false;
    for attribute in element.attributes().flatten() {
        let key = attribute.key.as_ref();
        let (key_prefix, key_local) = split(key);
        if key == "xml:lang" {
            node.has_lang = true;
            node.lang = unescaped(&attribute);
        } else if resolve(key_prefix).as_deref() == Some(RDF_NAMESPACE) && !key_prefix.is_empty() {
            let value = unescaped(&attribute);
            match key_local {
                "parseType" if value == "Resource" => resource = true,
                "resource" => node.value = value,
                _ => {},
            }
        }
    }
    if resource || empty {
        let fields = attribute_fields(element, resolve);
        if !fields.is_empty() || resource {
            node.shape = XmpShape::Struct;
            node.children = fields;
        }
    }
    node
}

/// The attributes of `element` that are properties: not `xmlns`, `xml:`, RDF or
/// the XMP wrapper.
fn attribute_fields(element: &BytesStart, resolve: Resolve) -> Vec<XmpNode> {
    use super::xmp_schemas::WRAPPER_NAMESPACE;
    let mut fields = Vec::new();
    for attribute in element.attributes().flatten() {
        let key = attribute.key.as_ref();
        let Some((prefix, local)) = key.split_once(':') else {
            continue;
        };
        if prefix == "xmlns" || prefix == "xml" {
            continue;
        }
        let namespace = resolve(prefix).unwrap_or_default();
        if namespace == RDF_NAMESPACE || namespace == WRAPPER_NAMESPACE {
            continue;
        }
        let mut field = XmpNode::new(namespace, prefix, local);
        field.value = unescaped(&attribute);
        fields.push(field);
    }
    fields
}

fn unescaped(attribute: &quick_xml::events::attributes::Attribute) -> String {
    attribute
        .normalized_value(quick_xml::XmlVersion::Implicit1_0)
        .map_or_else(|_| attribute.value.to_string(), |value| value.into_owned())
}
