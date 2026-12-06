//! The XMP schemas PDF/A names, in one place for the converter that writes
//! them and the validator that checks them.
//!
//! PDF/A-2 and PDF/A-3 allow an XMP property only when its schema is one of
//! the predefined ones (`xmp_predefined`) or an extension schema in the same
//! packet describes it (ISO 19005-2, 6.6.2.3.1). A schema is its namespace: the
//! prefix a packet binds to it is free, so `xap:` and `xmp:` can both name the
//! XMP basic schema.

/// The namespace of RDF, the syntax every XMP packet is written in.
pub(crate) const RDF_NAMESPACE: &str = "http://www.w3.org/1999/02/22-rdf-syntax-ns#";

/// The namespace of the `x:xmpmeta` wrapper element.
pub(crate) const WRAPPER_NAMESPACE: &str = "adobe:ns:meta/";

/// The namespace of the extension-schema `schema` vocabulary, whose
/// `namespaceURI` field names the namespace a schema describes.
pub(crate) const PDFA_SCHEMA_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/schema#";

/// The namespace of the extension-schema `type` vocabulary, whose
/// `namespaceURI` field names the namespace of a value type's own fields.
pub(crate) const PDFA_TYPE_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/type#";

/// The namespace of the extension-schema container, whose `schemas` property
/// holds the extension schemas.
pub(crate) const PDFA_EXTENSION_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/extension/";

/// The namespace of the extension-schema `property` vocabulary.
pub(crate) const PDFA_PROPERTY_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/property#";

/// The namespace of the extension-schema `field` vocabulary.
pub(crate) const PDFA_FIELD_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/field#";

/// The namespace of the PDF/A identification schema.
pub(crate) const PDFA_ID_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/id/";

/// The prefix of the PDF/UA identification schema in the block below.
const PDFUA_PREFIX: &str = "pdfuaid";

/// The namespace of the PDF/UA identification schema.
pub(crate) const PDFUA_NAMESPACE: &str = "http://www.aiim.org/pdfua/ns/id/";

/// The `rdf:Description` that declares the PDF/UA identification schema, as
/// ISO 14289-1 and veraPDF write it.
pub(crate) fn pdfua_extension_block() -> String {
    format!(
        "    <rdf:Description rdf:about=\"\" \
xmlns:pdfaExtension=\"http://www.aiim.org/pdfa/ns/extension/\" \
xmlns:pdfaSchema=\"{PDFA_SCHEMA_NAMESPACE}\" \
xmlns:pdfaProperty=\"http://www.aiim.org/pdfa/ns/property#\">\n\
      <pdfaExtension:schemas>\n\
        <rdf:Bag>\n\
          <rdf:li rdf:parseType=\"Resource\">\n\
            <pdfaSchema:schema>PDF/UA identification schema</pdfaSchema:schema>\n\
            <pdfaSchema:namespaceURI>{PDFUA_NAMESPACE}</pdfaSchema:namespaceURI>\n\
            <pdfaSchema:prefix>{PDFUA_PREFIX}</pdfaSchema:prefix>\n\
            <pdfaSchema:property>\n\
              <rdf:Seq>\n\
                <rdf:li rdf:parseType=\"Resource\">\n\
                  <pdfaProperty:name>part</pdfaProperty:name>\n\
                  <pdfaProperty:valueType>Integer</pdfaProperty:valueType>\n\
                  <pdfaProperty:category>internal</pdfaProperty:category>\n\
                  <pdfaProperty:description>Indicates, which part of ISO 14289 standard is followed</pdfaProperty:description>\n\
                </rdf:li>\n\
              </rdf:Seq>\n\
            </pdfaSchema:property>\n\
          </rdf:li>\n\
        </rdf:Bag>\n\
      </pdfaExtension:schemas>\n\
    </rdf:Description>\n"
    )
}
