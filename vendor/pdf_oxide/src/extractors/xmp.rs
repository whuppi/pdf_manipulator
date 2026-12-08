//! XMP metadata extraction from PDF documents.
//!
//! Extracts XMP (Extensible Metadata Platform) metadata from PDF documents.
//! XMP is XML-based metadata that provides richer information than the
//! traditional Info dictionary. See ISO 32000-1:2008, Section 14.3.2.
//!
//! ## XMP Namespaces
//!
//! XMP uses several standard namespaces:
//! - Dublin Core (dc): title, creator, description, etc.
//! - XMP Core (xmp): creation date, modify date, creator tool
//! - PDF (pdf): producer, keywords, trapped
//! - XMP Rights (xmpRights): usage terms, copyright

use crate::document::PdfDocument;
use crate::error::{Error, Result};
// ── pdf_manipulator patch: the properties are also read as a tree ──
use crate::host::xmp_tree::{TreeBuilder, XmpNode};
// ── end pdf_manipulator patch ──
use crate::object::Object;
use quick_xml::events::Event;
use quick_xml::Reader;
use std::collections::HashMap;

/// XMP metadata extracted from a PDF document.
#[derive(Debug, Clone, Default)]
pub struct XmpMetadata {
    // Dublin Core namespace (dc:)
    /// Document title (dc:title)
    pub dc_title: Option<String>,
    /// Document creators/authors (dc:creator)
    pub dc_creator: Vec<String>,
    /// Document description (dc:description)
    pub dc_description: Option<String>,
    /// Subject keywords (dc:subject)
    pub dc_subject: Vec<String>,
    /// Document language (dc:language)
    pub dc_language: Option<String>,
    /// Copyright (dc:rights)
    pub dc_rights: Option<String>,
    /// Document format (dc:format)
    pub dc_format: Option<String>,

    // XMP Core namespace (xmp:)
    /// Tool used to create the document (xmp:CreatorTool)
    pub xmp_creator_tool: Option<String>,
    /// Creation date (xmp:CreateDate)
    pub xmp_create_date: Option<String>,
    /// Last modification date (xmp:ModifyDate)
    pub xmp_modify_date: Option<String>,
    /// Metadata modification date (xmp:MetadataDate)
    pub xmp_metadata_date: Option<String>,

    // PDF namespace (pdf:)
    /// PDF producer (pdf:Producer)
    pub pdf_producer: Option<String>,
    /// PDF keywords (pdf:Keywords)
    pub pdf_keywords: Option<String>,
    /// PDF version (pdf:PDFVersion)
    pub pdf_version: Option<String>,
    /// Whether the document has been trapped (pdf:Trapped)
    pub pdf_trapped: Option<String>,

    // XMP Rights namespace (xmpRights:)
    /// Usage terms (xmpRights:UsageTerms)
    pub xmp_rights_usage_terms: Option<String>,
    /// Whether marked with rights (xmpRights:Marked)
    pub xmp_rights_marked: Option<bool>,
    /// Web statement URL (xmpRights:WebStatement)
    pub xmp_rights_web_statement: Option<String>,

    // Custom/unrecognized properties
    /// Custom properties (namespace:property -> value)
    pub custom: HashMap<String, String>,

    // ── pdf_manipulator patch: schemas are told apart by namespace, never by prefix ──
    /// The namespace of every property the packet uses, element or attribute,
    /// with the first prefix that carried it.
    pub property_namespaces: HashMap<String, String>,
    /// The namespaces the packet's extension schemas describe
    /// (`pdfaSchema:namespaceURI`).
    pub extension_namespaces: std::collections::HashSet<String>,
    /// The `pdfaExtension:schemas` property: set only when the packet is read
    /// for validation ([`XmpExtractor::extract_with_tree`]), which hands every
    /// other property to its sink.
    pub(crate) extension_schemas: Option<XmpNode>,
    /// The text of the `xpacket` processing instruction that opens the packet,
    /// read with [`Self::extension_schemas`].
    pub(crate) packet_header: Option<String>,
    /// Whether the packet is not well-formed XML, read with
    /// [`Self::extension_schemas`].
    pub(crate) malformed: bool,
    // ── end pdf_manipulator patch ──

    /// Raw XMP packet (the original XML)
    // ── pdf_manipulator patch: a packet read from a document is parsed as events, not kept ──
    /// Set by [`XmpExtractor::parse_xmp`], which is handed the packet whole;
    /// `None` from [`XmpExtractor::extract`], which never holds it.
    // ── end pdf_manipulator patch ──
    pub raw_xml: Option<String>,
}

impl XmpMetadata {
    /// Create a new empty XMP metadata instance.
    pub fn new() -> Self {
        Self::default()
    }

    /// Check if any metadata is present.
    pub fn is_empty(&self) -> bool {
        self.dc_title.is_none()
            && self.dc_creator.is_empty()
            && self.dc_description.is_none()
            && self.dc_subject.is_empty()
            && self.xmp_creator_tool.is_none()
            && self.xmp_create_date.is_none()
            && self.xmp_modify_date.is_none()
            && self.pdf_producer.is_none()
            && self.pdf_keywords.is_none()
            && self.custom.is_empty()
    }

    /// Set the document title.
    pub fn with_title(mut self, title: impl Into<String>) -> Self {
        self.dc_title = Some(title.into());
        self
    }

    /// Add a creator/author.
    pub fn with_creator(mut self, creator: impl Into<String>) -> Self {
        self.dc_creator.push(creator.into());
        self
    }

    /// Set the description.
    pub fn with_description(mut self, desc: impl Into<String>) -> Self {
        self.dc_description = Some(desc.into());
        self
    }

    /// Set the creator tool.
    pub fn with_creator_tool(mut self, tool: impl Into<String>) -> Self {
        self.xmp_creator_tool = Some(tool.into());
        self
    }

    /// Set the creation date (ISO 8601 format).
    pub fn with_create_date(mut self, date: impl Into<String>) -> Self {
        self.xmp_create_date = Some(date.into());
        self
    }

    /// Set the modification date (ISO 8601 format).
    pub fn with_modify_date(mut self, date: impl Into<String>) -> Self {
        self.xmp_modify_date = Some(date.into());
        self
    }

    /// Set the PDF producer.
    pub fn with_producer(mut self, producer: impl Into<String>) -> Self {
        self.pdf_producer = Some(producer.into());
        self
    }

    /// Add a custom property.
    pub fn with_custom(mut self, key: impl Into<String>, value: impl Into<String>) -> Self {
        self.custom.insert(key.into(), value.into());
        self
    }
}

// ── pdf_manipulator patch: schemas are told apart by namespace, never by prefix ──
/// The `xmlns` bindings of one element: prefix and namespace, the default
/// namespace under the empty prefix.
pub(crate) type Scope = Vec<(String, String)>;

pub(crate) fn namespace_bindings(element: &quick_xml::events::BytesStart) -> Scope {
    element
        .attributes()
        .flatten()
        .filter_map(|attribute| {
            let key = attribute.key.as_ref();
            let prefix = if key == "xmlns" { "" } else { key.strip_prefix("xmlns:")? };
            Some((prefix.to_string(), attribute.value.to_string()))
        })
        .collect()
}

/// The namespace `prefix` is bound to: the element's own bindings first, then
/// those of the open elements, innermost first.
pub(crate) fn namespace_of<'a>(prefix: &str, own: &'a Scope, open: &'a [Scope]) -> Option<&'a str> {
    own.iter()
        .rev()
        .chain(open.iter().rev().flat_map(|scope| scope.iter().rev()))
        .find(|(bound, _)| bound == prefix)
        .map(|(_, namespace)| namespace.as_str())
}

/// Whether `name` is the `namespaceURI` field of an extension schema or of
/// one of its value types: either names a namespace the packet describes.
fn is_extension_namespace_field(name: &str, own: &Scope, open: &[Scope]) -> bool {
    use crate::host::xmp_schemas::{PDFA_SCHEMA_NAMESPACE, PDFA_TYPE_NAMESPACE};
    name.split_once(':').is_some_and(|(prefix, local)| {
        local == "namespaceURI"
            && matches!(
                namespace_of(prefix, own, open),
                Some(PDFA_SCHEMA_NAMESPACE | PDFA_TYPE_NAMESPACE)
            )
    })
}

/// Records the namespace of the element `name` and of each of its prefixed
/// attributes, and the namespace an extension schema names by `rdf:resource`.
/// The packet's own vocabulary (RDF, the XMP wrapper, `xml:`) is not a schema.
fn note_namespaces(
    element: &quick_xml::events::BytesStart,
    name: &str,
    own: &Scope,
    open: &[Scope],
    metadata: &mut XmpMetadata,
) {
    use crate::host::xmp_schemas::{RDF_NAMESPACE, WRAPPER_NAMESPACE};
    let mut record = |prefix: &str| {
        if let Some(namespace) = namespace_of(prefix, own, open) {
            if namespace != RDF_NAMESPACE && namespace != WRAPPER_NAMESPACE {
                metadata
                    .property_namespaces
                    .entry(namespace.to_string())
                    .or_insert_with(|| prefix.to_string());
            }
        }
    };
    record(name.split_once(':').map_or("", |(prefix, _)| prefix));
    for attribute in element.attributes().flatten() {
        if let Some((prefix, _)) = attribute.key.as_ref().split_once(':') {
            if prefix != "xmlns" {
                record(prefix);
            }
        }
    }
    if is_extension_namespace_field(name, own, open) {
        for attribute in element.attributes().flatten() {
            let resource = attribute.key.as_ref().split_once(':').is_some_and(|(prefix, local)| {
                local == "resource" && namespace_of(prefix, own, open) == Some(RDF_NAMESPACE)
            });
            if resource {
                metadata.extension_namespaces.insert(attribute.value.to_string());
            }
        }
    }
}

/// Stores `text` as the value of the property `name`. The one place a
/// property's qualified name picks its field, whether the packet writes the
/// property as an element or as an attribute.
fn assign_property(metadata: &mut XmpMetadata, name: &str, text: String) {
    match name {
        // Dublin Core
        "dc:title" => {
            if metadata.dc_title.is_none() {
                metadata.dc_title = Some(text);
            }
        },
        "dc:creator" => {
            metadata.dc_creator.push(text);
        },
        "dc:description" => {
            if metadata.dc_description.is_none() {
                metadata.dc_description = Some(text);
            }
        },
        "dc:subject" => {
            metadata.dc_subject.push(text);
        },
        "dc:language" => metadata.dc_language = Some(text),
        "dc:rights" => {
            if metadata.dc_rights.is_none() {
                metadata.dc_rights = Some(text);
            }
        },
        "dc:format" => metadata.dc_format = Some(text),

        // XMP Core
        "xmp:CreatorTool" => metadata.xmp_creator_tool = Some(text),
        "xmp:CreateDate" => metadata.xmp_create_date = Some(text),
        "xmp:ModifyDate" => metadata.xmp_modify_date = Some(text),
        "xmp:MetadataDate" => metadata.xmp_metadata_date = Some(text),

        // PDF namespace
        "pdf:Producer" => metadata.pdf_producer = Some(text),
        "pdf:Keywords" => metadata.pdf_keywords = Some(text),
        "pdf:PDFVersion" => metadata.pdf_version = Some(text),
        "pdf:Trapped" => metadata.pdf_trapped = Some(text),

        // XMP Rights
        "xmpRights:UsageTerms" => {
            if metadata.xmp_rights_usage_terms.is_none() {
                metadata.xmp_rights_usage_terms = Some(text);
            }
        },
        "xmpRights:Marked" => {
            metadata.xmp_rights_marked = Some(text.to_lowercase() == "true");
        },
        "xmpRights:WebStatement" => metadata.xmp_rights_web_statement = Some(text),

        // Store unknown properties
        _ => {
            metadata.custom.insert(name.to_string(), text);
        },
    }
}

/// Reads the attributes of `element` as properties when it is a resource: an
/// `rdf:Description`, or a node with `rdf:parseType="Resource"`. Each is
/// stored as the same property written as an element. The packet's own
/// vocabulary (`xmlns`, `xml:`, RDF and the XMP wrapper) is not a property.
fn read_attribute_properties(
    element: &quick_xml::events::BytesStart,
    name: &str,
    own: &Scope,
    open: &[Scope],
    metadata: &mut XmpMetadata,
) {
    use crate::host::xmp_schemas::{RDF_NAMESPACE, WRAPPER_NAMESPACE};
    let rdf_local = |qualified: &str| {
        qualified.split_once(':').and_then(|(prefix, local)| {
            (namespace_of(prefix, own, open) == Some(RDF_NAMESPACE)).then_some(local.to_string())
        })
    };
    let is_resource = rdf_local(name).as_deref() == Some("Description")
        || element
            .attributes()
            .flatten()
            .any(|a| rdf_local(a.key.as_ref()).as_deref() == Some("parseType") && a.value == "Resource");
    if !is_resource {
        return;
    }
    for attribute in element.attributes().flatten() {
        let key = attribute.key.as_ref();
        let Some((prefix, _)) = key.split_once(':') else {
            continue;
        };
        if prefix == "xmlns" || prefix == "xml" {
            continue;
        }
        let namespace = namespace_of(prefix, own, open);
        if namespace == Some(RDF_NAMESPACE) || namespace == Some(WRAPPER_NAMESPACE) {
            continue;
        }
        let value = attribute
            .normalized_value(quick_xml::XmlVersion::Implicit1_0)
            .map_or_else(|_| attribute.value.to_string(), |value| value.into_owned());
        assign_property(metadata, key, value);
    }
}
// ── end pdf_manipulator patch ──

// ── pdf_manipulator patch: the properties are also read as a tree ──
/// The text a character or entity reference stands for: a character reference
/// or one of the five entities XML predefines. `None` for any other entity,
/// which a packet cannot define.
fn general_reference(reference: &quick_xml::events::BytesRef) -> Option<String> {
    if let Ok(Some(character)) = reference.resolve_char_ref() {
        return Some(character.to_string());
    }
    let text = match &*reference.xml11_content() {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "apos" => "'",
        _ => return None,
    };
    Some(text.to_string())
}
// ── end pdf_manipulator patch ──

/// XMP metadata extractor.
pub struct XmpExtractor;

impl XmpExtractor {
    /// Helper function to resolve an Object (handles indirect references).
    fn resolve_object(doc: &PdfDocument, obj: &Object) -> Result<Object> {
        if let Some(ref_val) = obj.as_reference() {
            doc.load_object(ref_val)
        } else {
            Ok(obj.clone())
        }
    }

    /// Extract XMP metadata from a PDF document.
    ///
    /// # Arguments
    ///
    /// * `doc` - The PDF document to extract XMP metadata from
    ///
    /// # Returns
    ///
    /// XMP metadata if present, or None if no XMP metadata exists.
    ///
    /// # Example
    ///
    /// ```no_run
    /// use pdf_oxide::document::PdfDocument;
    /// use pdf_oxide::extractors::xmp::XmpExtractor;
    ///
    /// let mut doc = PdfDocument::open("document.pdf")?;
    /// if let Some(xmp) = XmpExtractor::extract(&mut doc)? {
    ///     if let Some(title) = &xmp.dc_title {
    ///         println!("Title: {}", title);
    ///     }
    ///     for creator in &xmp.dc_creator {
    ///         println!("Author: {}", creator);
    ///     }
    /// }
    /// # Ok::<(), pdf_oxide::error::Error>(())
    /// ```
    pub fn extract(doc: &PdfDocument) -> Result<Option<XmpMetadata>> {
        // ── pdf_manipulator patch: the validation reads the properties as a tree too ──
        Self::extract_inner(doc, None)
    }

    /// [`extract`](Self::extract) with the properties also read as trees: each
    /// one is handed to `sink` as it closes and is not kept, so the cost does
    /// not grow with the number of properties. `extension_schemas`,
    /// `packet_header` and `malformed` are set.
    pub(crate) fn extract_with_tree(
        doc: &PdfDocument,
        sink: &mut dyn FnMut(XmpNode),
    ) -> Result<Option<XmpMetadata>> {
        Self::extract_inner(doc, Some(sink))
    }

    fn extract_inner(doc: &PdfDocument, tree: Option<&mut dyn FnMut(XmpNode)>) -> Result<Option<XmpMetadata>> {
        // ── end pdf_manipulator patch ──
        // Get document catalog
        let catalog = doc.catalog()?;
        let catalog_dict = catalog
            .as_dict()
            .ok_or_else(|| Error::InvalidPdf("Catalog is not a dictionary".to_string()))?;

        // Check if Metadata stream exists
        let metadata_obj = match catalog_dict.get("Metadata") {
            Some(obj) => obj.clone(),
            None => return Ok(None),
        };

        // Resolve the metadata stream
        let metadata_resolved = Self::resolve_object(doc, &metadata_obj)?;

        // ── pdf_manipulator patch: the packet is parsed as XML events over the decoded reader, never held whole ──
        // The decoded stream is read through a buffer and each event is
        // taken as it arrives, so a packet of any size costs the buffer
        // and the properties it names. `raw_xml` is not kept: it would be
        // the whole packet.
        let Object::Stream { dict, body } = &metadata_resolved else {
            return Err(Error::InvalidPdf("Metadata is not a stream".to_string()));
        };
        let decoded = crate::decoders::stream::reader_in(dict, body.origin(), || body.raw_reader())?;
        let packet = crate::host::xmp_encoding::Transcoded::new(std::io::BufReader::with_capacity(64 * 1024, decoded));
        let reader = Reader::from_reader(packet);
        let mut metadata = XmpMetadata::new();
        if !Self::read_properties(reader, &mut metadata, tree) {
            return Ok(None);
        }
        Ok(Some(metadata))
        // ── end pdf_manipulator patch ──
    }

    // ── pdf_manipulator patch: one event loop serves the string and the reader ──
    /// Reads the XMP properties of `reader` into `metadata`, one event at a
    /// time. Returns whether an `x:xmpmeta` or `rdf:RDF` root was met; the
    /// events stop where that root closes.
    fn read_properties<R: std::io::BufRead>(
        mut reader: Reader<R>,
        metadata: &mut XmpMetadata,
        sink: Option<&mut dyn FnMut(XmpNode)>,
    ) -> bool {
        // A tree keeps a value as written, so its text is not trimmed here.
        reader.config_mut().trim_text(sink.is_none());
        let mut tree = sink.map(TreeBuilder::new);

        // Stack to track element hierarchy
        let mut element_stack: Vec<String> = Vec::new();
        // The `xmlns` bindings of each open element, in step with `element_stack`.
        let mut scopes: Vec<Scope> = Vec::new();
        let mut root_seen = false;
        let mut buf = Vec::new();

        loop {
            buf.clear();
            match reader.read_event_into(&mut buf) {
                Ok(Event::Start(e)) => {
                    let name = e.name().as_ref().to_string();
                    if element_stack.is_empty() && (name == "x:xmpmeta" || name == "rdf:RDF") {
                        root_seen = true;
                    }
                    let own = namespace_bindings(&e);
                    note_namespaces(&e, &name, &own, &scopes, metadata);
                    read_attribute_properties(&e, &name, &own, &scopes, metadata);
                    if let Some(tree) = tree.as_mut() {
                        tree.start(&e, &name, &|prefix| namespace_of(prefix, &own, &scopes).map(str::to_string), false);
                    }
                    scopes.push(own);
                    element_stack.push(name);
                },
                Ok(Event::Empty(e)) => {
                    // Empty elements don't have text content
                    let name = e.name().as_ref().to_string();
                    let own = namespace_bindings(&e);
                    note_namespaces(&e, &name, &own, &scopes, metadata);
                    read_attribute_properties(&e, &name, &own, &scopes, metadata);
                    if let Some(tree) = tree.as_mut() {
                        tree.start(&e, &name, &|prefix| namespace_of(prefix, &own, &scopes).map(str::to_string), true);
                    }
                },
                Ok(Event::GeneralRef(e)) => {
                    if let Some(tree) = tree.as_mut() {
                        match general_reference(&e) {
                            Some(text) => tree.text(&text),
                            None => metadata.malformed = true,
                        }
                    }
                },
                Ok(Event::CData(e)) => {
                    if let Some(tree) = tree.as_mut() {
                        tree.text(&e.into_inner());
                    }
                },
                Ok(Event::PI(e)) => {
                    if tree.is_some() && e.target() == "xpacket" && metadata.packet_header.is_none() {
                        metadata.packet_header = Some(e.content().to_string());
                    }
                },
                Ok(Event::Text(e)) => {
                    if let Some(tree) = tree.as_mut() {
                        tree.text(&e.xml11_content());
                    }
                    let text = e.xml11_content().trim().to_string();
                    if text.is_empty() {
                        continue;
                    }

                    if element_stack
                        .last()
                        .is_some_and(|name| is_extension_namespace_field(name, &Scope::new(), &scopes))
                    {
                        metadata.extension_namespaces.insert(text.clone());
                    }

                    // Find the relevant property element (skip rdf:li, rdf:Seq, rdf:Bag, rdf:Alt)
                    let property = element_stack
                        .iter()
                        .rev()
                        .find(|el| !el.starts_with("rdf:") && !el.starts_with("x:"))
                        .cloned();

                    if let Some(prop) = property {
                        assign_property(metadata, &prop, text);
                    }
                },
                Ok(Event::End(_)) => {
                    if let Some(tree) = tree.as_mut() {
                        tree.end();
                    }
                    element_stack.pop();
                    scopes.pop();
                    if root_seen && element_stack.is_empty() {
                        break;
                    }
                },
                Ok(Event::Eof) => {
                    metadata.malformed |= !element_stack.is_empty();
                    break;
                },
                Err(e) => {
                    log::warn!("XMP parsing error: {:?}", e);
                    metadata.malformed = true;
                    break;
                },
                _ => {},
            }
        }

        if let Some(tree) = tree {
            metadata.extension_schemas = tree.extension_schemas;
        }
        root_seen
    }

    /// The properties of the packet `reader` yields, read as [`extract`](Self::extract)
    /// reads a document's; `None` when it has no `x:xmpmeta` or `rdf:RDF` root.
    pub(crate) fn read_packet<R: std::io::BufRead>(reader: R) -> Option<XmpMetadata> {
        let mut metadata = XmpMetadata::new();
        Self::read_properties(Reader::from_reader(reader), &mut metadata, None).then_some(metadata)
    }

    /// [`read_packet`](Self::read_packet) with the properties read as trees,
    /// each handed to `sink` as it closes.
    pub(crate) fn read_packet_tree<R: std::io::BufRead>(
        reader: R,
        sink: &mut dyn FnMut(XmpNode),
    ) -> Option<XmpMetadata> {
        let mut metadata = XmpMetadata::new();
        Self::read_properties(Reader::from_reader(reader), &mut metadata, Some(sink)).then_some(metadata)
    }
    // ── end pdf_manipulator patch ──

    /// Parse XMP XML content.
    pub fn parse_xmp(xml: &str) -> Result<Option<XmpMetadata>> {
        // Find the XMP packet boundaries
        let start = xml.find("<x:xmpmeta").or_else(|| xml.find("<rdf:RDF"));
        let end = xml
            .rfind("</x:xmpmeta>")
            .or_else(|| xml.rfind("</rdf:RDF>"));

        let xmp_content = match (start, end) {
            (Some(s), Some(e)) => {
                let end_adjusted = if xml[e..].starts_with("</x:xmpmeta") {
                    e + "</x:xmpmeta>".len()
                } else {
                    e + "</rdf:RDF>".len()
                };
                &xml[s..end_adjusted]
            },
            _ => return Ok(None),
        };

        let mut metadata = XmpMetadata::new();
        metadata.raw_xml = Some(xml.to_string());

        // ── pdf_manipulator patch: one event loop serves the string and the reader ──
        Self::read_properties(Reader::from_str(xmp_content), &mut metadata, None);
        // ── end pdf_manipulator patch ──

        Ok(Some(metadata))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_xmp_basic() {
        let xmp = r#"<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description rdf:about=""
        xmlns:dc="http://purl.org/dc/elements/1.1/"
        xmlns:xmp="http://ns.adobe.com/xap/1.0/"
        xmlns:pdf="http://ns.adobe.com/pdf/1.3/">
      <dc:title>
        <rdf:Alt>
          <rdf:li xml:lang="x-default">Test Document</rdf:li>
        </rdf:Alt>
      </dc:title>
      <dc:creator>
        <rdf:Seq>
          <rdf:li>John Doe</rdf:li>
          <rdf:li>Jane Smith</rdf:li>
        </rdf:Seq>
      </dc:creator>
      <xmp:CreatorTool>pdf_oxide</xmp:CreatorTool>
      <xmp:CreateDate>2024-01-15T10:30:00Z</xmp:CreateDate>
      <pdf:Producer>pdf_oxide 0.3.0</pdf:Producer>
    </rdf:Description>
  </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>"#;

        let metadata = XmpExtractor::parse_xmp(xmp).unwrap().unwrap();

        assert_eq!(metadata.dc_title, Some("Test Document".to_string()));
        assert_eq!(metadata.dc_creator, vec!["John Doe", "Jane Smith"]);
        assert_eq!(metadata.xmp_creator_tool, Some("pdf_oxide".to_string()));
        assert_eq!(metadata.xmp_create_date, Some("2024-01-15T10:30:00Z".to_string()));
        assert_eq!(metadata.pdf_producer, Some("pdf_oxide 0.3.0".to_string()));
    }

    #[test]
    fn test_xmp_metadata_builder() {
        let metadata = XmpMetadata::new()
            .with_title("My Document")
            .with_creator("Author 1")
            .with_creator("Author 2")
            .with_description("A test document")
            .with_creator_tool("pdf_oxide")
            .with_producer("pdf_oxide 0.3.0");

        assert_eq!(metadata.dc_title, Some("My Document".to_string()));
        assert_eq!(metadata.dc_creator, vec!["Author 1", "Author 2"]);
        assert_eq!(metadata.dc_description, Some("A test document".to_string()));
        assert_eq!(metadata.xmp_creator_tool, Some("pdf_oxide".to_string()));
        assert_eq!(metadata.pdf_producer, Some("pdf_oxide 0.3.0".to_string()));
    }

    #[test]
    fn test_xmp_is_empty() {
        let empty = XmpMetadata::new();
        assert!(empty.is_empty());

        let non_empty = XmpMetadata::new().with_title("Title");
        assert!(!non_empty.is_empty());
    }

    #[test]
    fn test_parse_xmp_with_subjects() {
        let xmp = r#"<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description rdf:about=""
        xmlns:dc="http://purl.org/dc/elements/1.1/">
      <dc:subject>
        <rdf:Bag>
          <rdf:li>PDF</rdf:li>
          <rdf:li>Rust</rdf:li>
          <rdf:li>Metadata</rdf:li>
        </rdf:Bag>
      </dc:subject>
    </rdf:Description>
  </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>"#;

        let metadata = XmpExtractor::parse_xmp(xmp).unwrap().unwrap();
        assert_eq!(metadata.dc_subject, vec!["PDF", "Rust", "Metadata"]);
    }
}
