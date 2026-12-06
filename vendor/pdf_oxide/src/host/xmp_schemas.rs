//! The XMP schemas PDF/A names, in one place for the converter that writes
//! them and the validator that checks them.
//!
//! PDF/A-2 and PDF/A-3 allow an XMP property only when its schema is one of
//! the predefined ones or an extension schema in the same packet describes it
//! (ISO 19005-2, 6.6.2.3.1). A schema is its namespace: the prefix a packet
//! binds to it is free, so `xap:` and `xmp:` can both name the XMP basic schema.

/// The namespace of RDF, the syntax every XMP packet is written in.
pub(crate) const RDF_NAMESPACE: &str = "http://www.w3.org/1999/02/22-rdf-syntax-ns#";

/// The namespace of the `x:xmpmeta` wrapper element.
pub(crate) const WRAPPER_NAMESPACE: &str = "adobe:ns:meta/";

/// The namespace of the extension-schema `schema` vocabulary, whose
/// `namespaceURI` field names the namespace a schema describes.
pub(crate) const PDFA_SCHEMA_NAMESPACE: &str = "http://www.aiim.org/pdfa/ns/schema#";

/// The namespaces whose properties PDF/A-2 and PDF/A-3 allow without an
/// extension schema: the schemas of ISO 19005-2 (the ones veraPDF holds as
/// predefined), the structure types their values use, and the vocabulary of
/// extension schemas.
pub(crate) const PREDEFINED_NAMESPACES: &[&str] = &[
    // Schemas
    "http://purl.org/dc/elements/1.1/",                // dc
    "http://ns.adobe.com/xap/1.0/",                    // xmp
    "http://ns.adobe.com/xap/1.0/rights/",             // xmpRights
    "http://ns.adobe.com/xap/1.0/mm/",                 // xmpMM
    "http://ns.adobe.com/xap/1.0/bj/",                 // xmpBJ
    "http://ns.adobe.com/pdf/1.3/",                    // pdf
    "http://ns.adobe.com/photoshop/1.0/",              // photoshop
    "http://ns.adobe.com/tiff/1.0/",                   // tiff
    "http://ns.adobe.com/exif/1.0/",                   // exif
    "http://ns.adobe.com/exif/1.0/aux/",               // aux
    "http://ns.adobe.com/xmp/1.0/DynamicMedia/",       // xmpDM
    "http://ns.adobe.com/camera-raw-settings/1.0/",    // crs
    "http://www.aiim.org/pdfa/ns/id/",                 // pdfaid
    // Structure types of property values
    "http://ns.adobe.com/xap/1.0/sType/Dimensions#",   // stDim
    "http://ns.adobe.com/xap/1.0/t/",                  // xmpT
    "http://ns.adobe.com/xap/1.0/t/pg/",               // xmpTPg
    "http://ns.adobe.com/xap/1.0/g/",                  // xmpG
    "http://ns.adobe.com/xap/1.0/g/img/",              // xmpGImg
    "http://ns.adobe.com/xap/1.0/sType/Font#",         // stFnt
    "http://ns.adobe.com/xap/1.0/sType/ResourceEvent#", // stEvt
    "http://ns.adobe.com/xap/1.0/sType/ResourceRef#",  // stRef
    "http://ns.adobe.com/xap/1.0/sType/Version#",      // stVer
    "http://ns.adobe.com/xap/1.0/sType/Job#",          // stJob
    "http://ns.adobe.com/xap/1.0/sType/ManifestItem#", // stMfs
    "http://ns.adobe.com/xmp/Identifier/qual/1.0/",    // xmpidq
    // The vocabulary of extension schemas
    "http://www.aiim.org/pdfa/ns/extension/",          // pdfaExtension
    PDFA_SCHEMA_NAMESPACE,                             // pdfaSchema
    "http://www.aiim.org/pdfa/ns/property#",           // pdfaProperty
    "http://www.aiim.org/pdfa/ns/type#",               // pdfaType
    "http://www.aiim.org/pdfa/ns/field#",              // pdfaField
];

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
