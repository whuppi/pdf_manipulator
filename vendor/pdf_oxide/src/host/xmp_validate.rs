//! The XMP rules of PDF/A-2 and PDF/A-3 that read the whole packet: 6.6.2.1
//! (the packet header and its serialization), 6.6.2.3.1 (every property is
//! defined, with a value of its type), 6.6.2.3.2 and 6.6.2.3.3 (the shape of the
//! extension schemas) and 6.6.4 (the identification schema).
//!
//! The rules and their tests are the ones of veraPDF's PDF/A-2b profile
//! (`PDFA-2B.xml` in `https://github.com/veraPDF/veraPDF-validation-profiles`,
//! `PDF_A/`), and the model they read is veraPDF's (`AXLXMPProperty`,
//! `AXLExtension*` and `SchemasDefinitionCreator` in `veraPDF-library`). The
//! PDF/A-3b profile differs in the part number alone.

use std::collections::HashMap;

use super::xmp_predefined::PREDEFINED_PROPERTIES;
use super::xmp_schemas::{
    PDFA_FIELD_NAMESPACE, PDFA_ID_NAMESPACE, PDFA_PROPERTY_NAMESPACE, PDFA_SCHEMA_NAMESPACE, PDFA_TYPE_NAMESPACE,
};
use super::xmp_tree::{XmpNode, XmpShape};
use super::xmp_types::Container;
use crate::extractors::xmp::XmpMetadata;

/// What a finding is about, which decides the error code it becomes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub(crate) enum FindingKind {
    /// The packet itself: its header or its XML.
    Packet,
    /// A property in a namespace no schema describes.
    UndescribedNamespace,
    /// A property its schema does not define, or whose value is of the wrong type.
    Property,
    /// An extension schema that is not written as the standard says.
    ExtensionSchema,
    /// A wrong PDF/A identification.
    Identification,
}

#[derive(Debug, Clone)]
pub(crate) struct Finding {
    pub(crate) kind: FindingKind,
    pub(crate) clause: &'static str,
    pub(crate) message: String,
    /// The namespace of an undescribed property.
    pub(crate) location: Option<String>,
}

fn finding(kind: FindingKind, clause: &'static str, message: impl Into<String>) -> Finding {
    Finding { kind, clause, message: message.into(), location: None }
}

/// What an extension schema defines for one namespace.
struct SchemaDefinition {
    /// Property name to the type name of its value.
    properties: HashMap<String, String>,
    container: Container,
}

/// What PDF/A predefines: the types, and each property's type by namespace and
/// name. Built for each check, so no state outlives it.
struct Predefined {
    container: Container,
    properties: HashMap<(&'static str, &'static str), &'static str>,
}

impl Predefined {
    fn new(part1: bool) -> Self {
        let rows: Box<dyn Iterator<Item = &'static (&'static str, &'static str, &'static str)>> = if part1 {
            Box::new(super::xmp_predefined::part1_properties())
        } else {
            Box::new(PREDEFINED_PROPERTIES.iter())
        };
        Self { container: Container::predefined(), properties: rows.map(|(ns, name, kind)| ((*ns, *name), *kind)).collect() }
    }
}

/// The rules of PDF/A part 2 or 3 applied to a packet read twice: the first
/// read gives the packet's header, its extension schemas and its identification
/// ([`new`](Self::new)); the second hands over each property as it closes
/// ([`property`](Self::property)), so the properties are never held together.
/// A finding is kept once, however many properties raise it.
pub(crate) struct Checker {
    definitions: HashMap<String, SchemaDefinition>,
    predefined: Predefined,
    findings: Vec<Finding>,
    seen: std::collections::HashSet<(FindingKind, String)>,
}

impl Checker {
    /// `xmp` is the first read of the packet, `identification` the properties
    /// of the PDF/A identification schema it handed over, and `part` the part
    /// of PDF/A to check (`"2"` or `"3"`).
    pub(crate) fn new(xmp: &XmpMetadata, identification: &[XmpNode], part: &str) -> Self {
        let predefined = Predefined::new(part == "1");
        let definitions = definitions(xmp.extension_schemas.as_ref(), &predefined.container);
        let mut checker = Self { definitions, predefined, findings: Vec::new(), seen: Default::default() };
        let mut findings = Vec::new();
        check_packet(xmp, &mut findings);
        if let Some(container) = &xmp.extension_schemas {
            check_extension_schemas(container, &checker.definitions, &mut findings);
        }
        check_identification(identification, part, &mut findings);
        checker.keep(findings);
        checker
    }

    /// Checks one top-level property of the second read.
    pub(crate) fn property(&mut self, property: &XmpNode) {
        let mut findings = Vec::new();
        check_property(property, &self.definitions, &self.predefined, &mut findings);
        self.keep(findings);
    }

    pub(crate) fn finish(self) -> Vec<Finding> {
        self.findings
    }

    fn keep(&mut self, findings: Vec<Finding>) {
        for finding in findings {
            if self.seen.insert((finding.kind, finding.message.clone())) {
                self.findings.push(finding);
            }
        }
    }
}

fn check_packet(xmp: &XmpMetadata, findings: &mut Vec<Finding>) {
    if let Some(header) = &xmp.packet_header {
        for name in ["bytes", "encoding"] {
            if has_attribute(header, name) {
                findings.push(finding(
                    FindingKind::Packet,
                    "6.6.2.1",
                    format!("The {name} attribute is used in the header of the XMP packet"),
                ));
            }
        }
    }
    if xmp.malformed {
        findings.push(finding(FindingKind::Packet, "6.6.2.1", "The XMP packet is not well-formed XML and RDF"));
    }
}

/// `name = '...'` or `name = "..."` anywhere in `header`.
fn has_attribute(header: &str, name: &str) -> bool {
    header.match_indices(name).any(|(at, _)| {
        let rest = header[at + name.len()..].trim_start();
        rest.strip_prefix('=').is_some_and(|rest| {
            let rest = rest.trim_start();
            ['\'', '"'].iter().any(|quote| rest.strip_prefix(*quote).is_some_and(|inner| inner.contains(*quote)))
        })
    })
}

// ── The extension schemas a packet defines ──

/// The text of a simple node.
fn text(node: &XmpNode) -> Option<&str> {
    (node.shape == XmpShape::Simple).then_some(node.value.as_str())
}

/// The first child of `node` named `name` in `namespace`.
fn child<'a>(node: &'a XmpNode, namespace: &str, name: &str) -> Option<&'a XmpNode> {
    node.field(namespace, name)
}

fn is_array(node: &XmpNode) -> bool {
    node.is_array()
}

/// An ordered array, which an alternative also is.
fn is_ordered(node: &XmpNode) -> bool {
    matches!(node.shape, XmpShape::Seq | XmpShape::Alt)
}

/// What the extension schemas of `container` define, by namespace. Like
/// veraPDF, a schema counts only with both a `namespaceURI` and a `property`
/// array, and the last schema of a namespace wins.
fn definitions(container: Option<&XmpNode>, predefined: &Container) -> HashMap<String, SchemaDefinition> {
    let mut definitions = HashMap::new();
    let Some(container) = container.filter(|node| is_array(node)) else {
        return definitions;
    };
    for schema in &container.children {
        let namespace = child(schema, PDFA_SCHEMA_NAMESPACE, "namespaceURI").and_then(text);
        let properties = child(schema, PDFA_SCHEMA_NAMESPACE, "property").filter(|node| is_array(node));
        let (Some(namespace), Some(properties)) = (namespace, properties) else {
            continue;
        };
        let mut types = predefined.clone();
        if let Some(defined) = child(schema, PDFA_SCHEMA_NAMESPACE, "valueType").filter(|node| is_array(node)) {
            for value_type in &defined.children {
                define_type(&mut types, value_type);
            }
        }
        let mut registered = HashMap::new();
        for property in &properties.children {
            let name = child(property, PDFA_PROPERTY_NAMESPACE, "name").and_then(text);
            let value_type = child(property, PDFA_PROPERTY_NAMESPACE, "valueType").and_then(text);
            if let (Some(name), Some(value_type)) = (name, value_type) {
                if types.is_known(value_type) {
                    registered.entry(name.to_string()).or_insert_with(|| value_type.to_string());
                }
            }
        }
        definitions.insert(namespace.to_string(), SchemaDefinition { properties: registered, container: types });
    }
    definitions
}

fn define_type(container: &mut Container, value_type: &XmpNode) {
    let name = child(value_type, PDFA_TYPE_NAMESPACE, "type").and_then(text);
    let namespace = child(value_type, PDFA_TYPE_NAMESPACE, "namespaceURI").and_then(text);
    let mut fields = HashMap::new();
    if let Some(list) = child(value_type, PDFA_TYPE_NAMESPACE, "field").filter(|node| is_array(node)) {
        for field in &list.children {
            let name = child(field, PDFA_FIELD_NAMESPACE, "name").and_then(text);
            let field_type = child(field, PDFA_FIELD_NAMESPACE, "valueType").and_then(text);
            if let (Some(name), Some(field_type)) = (name, field_type) {
                fields.insert(name.to_string(), field_type.to_string());
            }
        }
    }
    if let Some(name) = name {
        container.define(name, namespace, fields);
    }
}

// ── 6.6.2.3.1: every property is defined, with a value of its type ──

fn check_property(
    property: &XmpNode,
    definitions: &HashMap<String, SchemaDefinition>,
    predefined: &Predefined,
    findings: &mut Vec<Finding>,
) {
    let described = definitions.get(&property.namespace);
    let extension_type = described.and_then(|schema| schema.properties.get(&property.name));
    let predefined_type = predefined.properties.get(&(property.namespace.as_str(), property.name.as_str()));
    let (container, type_name) = match (described, extension_type, predefined_type) {
        (Some(schema), Some(type_name), _) => (&schema.container, type_name.as_str()),
        (_, _, Some(type_name)) => (&predefined.container, *type_name),
        _ => {
            let known_namespace = described.is_some()
                || predefined.properties.keys().any(|(namespace, _)| *namespace == property.namespace);
            let message = format!(
                "The XMP property {}:{} ({}) is not defined by a predefined schema or an extension schema",
                property.prefix, property.name, property.namespace
            );
            if known_namespace {
                findings.push(finding(FindingKind::Property, "6.6.2.3.1", message));
            } else {
                let mut undescribed = finding(
                    FindingKind::UndescribedNamespace,
                    "6.6.2.3.1",
                    format!(
                        "XMP properties in namespace '{}' (prefix '{}') are not described by an extension schema",
                        property.namespace, property.prefix
                    ),
                );
                undescribed.location = Some(property.namespace.clone());
                findings.push(undescribed);
            }
            return;
        },
    };
    if !container.validate(property, type_name) {
        findings.push(finding(
            FindingKind::Property,
            "6.6.2.3.1",
            format!("The value of the XMP property {}:{} is not of its type {}", property.prefix, property.name, type_name),
        ));
    }
}

// ── 6.6.2.3.2 and 6.6.2.3.3: the shape of the extension schemas ──

fn check_extension_schemas(
    container: &XmpNode,
    definitions: &HashMap<String, SchemaDefinition>,
    findings: &mut Vec<Finding>,
) {
    if container.shape != XmpShape::Bag || container.prefix != "pdfaExtension" {
        findings.push(finding(
            FindingKind::ExtensionSchema,
            "6.6.2.3.3",
            "The extension schema container is not a bag written with the prefix pdfaExtension",
        ));
    }
    if !is_array(container) {
        return;
    }
    let empty = Container::basic();
    for schema in &container.children {
        let namespace = child(schema, PDFA_SCHEMA_NAMESPACE, "namespaceURI").and_then(text);
        let known = namespace.and_then(|namespace| definitions.get(namespace)).map_or(&empty, |schema| &schema.container);
        undefined_fields(
            schema,
            PDFA_SCHEMA_NAMESPACE,
            &["namespaceURI", "prefix", "property", "schema", "valueType"],
            findings,
        );
        for name in ["schema", "namespaceURI", "prefix"] {
            required_text(schema, PDFA_SCHEMA_NAMESPACE, name, "pdfaSchema", name, findings);
        }
        for name in ["property", "valueType"] {
            optional_sequence(schema, PDFA_SCHEMA_NAMESPACE, name, "pdfaSchema", name, findings);
        }
        if let Some(properties) = child(schema, PDFA_SCHEMA_NAMESPACE, "property").filter(|node| is_array(node)) {
            for property in &properties.children {
                check_property_definition(property, known, findings);
            }
        }
        if let Some(types) = child(schema, PDFA_SCHEMA_NAMESPACE, "valueType").filter(|node| is_array(node)) {
            for value_type in &types.children {
                check_value_type_definition(value_type, known, findings);
            }
        }
    }
}

fn check_property_definition(property: &XmpNode, known: &Container, findings: &mut Vec<Finding>) {
    undefined_fields(property, PDFA_PROPERTY_NAMESPACE, &["category", "description", "name", "valueType"], findings);
    required_text(property, PDFA_PROPERTY_NAMESPACE, "name", "pdfaProperty", "name", findings);
    required_type(property, PDFA_PROPERTY_NAMESPACE, "pdfaProperty", known, findings);
    match child(property, PDFA_PROPERTY_NAMESPACE, "category") {
        Some(category) if text(category).is_some_and(|value| value == "external" || value == "internal") => {
            required_text(property, PDFA_PROPERTY_NAMESPACE, "category", "pdfaProperty", "category", findings);
        },
        _ => findings.push(finding(
            FindingKind::ExtensionSchema,
            "6.6.2.3.3",
            "The field category of a property in an extension schema is not external or internal",
        )),
    }
    required_text(property, PDFA_PROPERTY_NAMESPACE, "description", "pdfaProperty", "description", findings);
}

fn check_value_type_definition(value_type: &XmpNode, known: &Container, findings: &mut Vec<Finding>) {
    undefined_fields(
        value_type,
        PDFA_TYPE_NAMESPACE,
        &["description", "field", "namespaceURI", "prefix", "type"],
        findings,
    );
    for name in ["type", "namespaceURI", "prefix", "description"] {
        required_text(value_type, PDFA_TYPE_NAMESPACE, name, "pdfaType", name, findings);
    }
    optional_sequence(value_type, PDFA_TYPE_NAMESPACE, "field", "pdfaType", "field", findings);
    if let Some(fields) = child(value_type, PDFA_TYPE_NAMESPACE, "field").filter(|node| is_array(node)) {
        for field in &fields.children {
            undefined_fields(field, PDFA_FIELD_NAMESPACE, &["description", "name", "valueType"], findings);
            required_text(field, PDFA_FIELD_NAMESPACE, "name", "pdfaField", "name", findings);
            required_type(field, PDFA_FIELD_NAMESPACE, "pdfaField", known, findings);
            required_text(field, PDFA_FIELD_NAMESPACE, "description", "pdfaField", "description", findings);
        }
    }
}

/// 6.6.2.3.2: the object holds no field outside `allowed`, in `namespace`.
fn undefined_fields(object: &XmpNode, namespace: &str, allowed: &[&str], findings: &mut Vec<Finding>) {
    for field in &object.children {
        if field.namespace != namespace || !allowed.contains(&field.name.as_str()) {
            findings.push(finding(
                FindingKind::ExtensionSchema,
                "6.6.2.3.2",
                format!("An extension schema holds the undefined field {} ({})", field.name, field.namespace),
            ));
        }
    }
}

/// 6.6.2.3.3: the field `name` is present, a text, and written with `prefix`.
fn required_text(
    object: &XmpNode,
    namespace: &str,
    name: &str,
    prefix: &str,
    label: &str,
    findings: &mut Vec<Finding>,
) {
    let field = child(object, namespace, name);
    let text_ok = field.is_none_or(|field| field.shape == XmpShape::Simple);
    let prefix_ok = field.is_some_and(|field| field.prefix == prefix);
    if !(text_ok && prefix_ok) {
        findings.push(finding(
            FindingKind::ExtensionSchema,
            "6.6.2.3.3",
            format!("The field {label} of an extension schema is missing, is not a text, or is not written with the prefix {prefix}"),
        ));
    }
}

/// 6.6.2.3.3: the field `valueType` is present, a text naming a type of `known`,
/// and written with `prefix`.
fn required_type(object: &XmpNode, namespace: &str, prefix: &str, known: &Container, findings: &mut Vec<Finding>) {
    let field = child(object, namespace, "valueType");
    let text_ok = field.is_none_or(|field| field.shape == XmpShape::Simple);
    let defined = field.is_none_or(|field| known.is_known(&field.value));
    let prefix_ok = field.is_some_and(|field| field.prefix == prefix);
    if !(text_ok && defined && prefix_ok) {
        findings.push(finding(
            FindingKind::ExtensionSchema,
            "6.6.2.3.3",
            format!("The field valueType of an extension schema is missing, is not a defined type, or is not written with the prefix {prefix}"),
        ));
    }
}

/// 6.6.2.3.3: the field `name`, when present, is an ordered array written with
/// `prefix`.
fn optional_sequence(
    object: &XmpNode,
    namespace: &str,
    name: &str,
    prefix: &str,
    label: &str,
    findings: &mut Vec<Finding>,
) {
    if let Some(field) = child(object, namespace, name) {
        if !is_ordered(field) || field.prefix != prefix {
            findings.push(finding(
                FindingKind::ExtensionSchema,
                "6.6.2.3.3",
                format!("The field {label} of an extension schema is not a sequence written with the prefix {prefix}"),
            ));
        }
    }
}

// ── 6.6.4: the identification schema ──

fn check_identification(properties: &[XmpNode], part: &str, findings: &mut Vec<Finding>) {
    let field = |name: &str| properties.iter().find(|property| property.namespace == PDFA_ID_NAMESPACE && property.name == name);
    if let Some(part_node) = field("part") {
        let value = text(part_node).and_then(|value| value.parse::<i64>().ok());
        if value.map(|value| value.to_string()).as_deref() != Some(part) {
            findings.push(finding(
                FindingKind::Identification,
                "6.6.4",
                format!("The value of pdfaid:part is not {part}"),
            ));
        }
    }
    if let Some(conformance) = field("conformance") {
        // PDF/A-1 knows the levels A and B alone.
        if !text(conformance).is_some_and(|value| matches!(value, "A" | "B") || (part != "1" && value == "U")) {
            findings.push(finding(
                FindingKind::Identification,
                "6.6.4",
                if part == "1" { "The value of pdfaid:conformance is not A or B" } else { "The value of pdfaid:conformance is not A, B or U" },
            ));
        }
    }
    for name in ["part", "conformance", "amd", "corr"] {
        if let Some(node) = field(name) {
            if node.prefix != "pdfaid" {
                findings.push(finding(
                    FindingKind::Identification,
                    "6.6.4",
                    format!("The property {name} of the PDF/A identification schema is not written with the prefix pdfaid"),
                ));
            }
        }
    }
}
