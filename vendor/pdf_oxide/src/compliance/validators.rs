//! Individual PDF/A validation functions.
//!
//! This module contains the validation logic for different aspects of PDF/A compliance.

use super::types::{
    ComplianceError, ComplianceWarning, ErrorCode, PdfALevel, ValidationResult, WarningCode,
};
use crate::document::PdfDocument;
use crate::error::Result;
use crate::object::Object;
use std::collections::HashMap;

/// Type alias for PDF dictionary.
type Dictionary = HashMap<String, Object>;

/// Helper to extract the catalog dictionary from a document.
///
/// Returns `None` if the catalog is not a dictionary, allowing callers
/// to handle this case appropriately.
fn get_catalog_dict(document: &mut PdfDocument) -> Result<Option<Dictionary>> {
    let catalog = document.catalog()?;
    match catalog {
        Object::Dictionary(d) => Ok(Some(d)),
        _ => Ok(None),
    }
}

/// Validate XMP metadata requirements.
pub fn validate_xmp_metadata(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    // Get the catalog
    let catalog_dict = match get_catalog_dict(document)? {
        Some(d) => d,
        None => {
            result.add_error(ComplianceError::new(
                ErrorCode::MissingXmpMetadata,
                "Document catalog is invalid",
            ));
            return Ok(());
        },
    };

    // Check for /Metadata entry
    if !catalog_dict.contains_key("Metadata") {
        result.add_error(
            ComplianceError::new(
                ErrorCode::MissingXmpMetadata,
                "Document is missing XMP metadata stream",
            )
            .with_clause("6.7.2"),
        );
        return Ok(());
    }

    // Parse XMP metadata and check for PDF/A identification
    match crate::extractors::xmp::XmpExtractor::extract(document) {
        Ok(Some(xmp)) => {
            let part = xmp.custom.get("pdfaid:part");
            let conformance = xmp.custom.get("pdfaid:conformance");

            if part.is_none() {
                result.add_error(
                    ComplianceError::new(
                        ErrorCode::MissingPdfaIdentification,
                        "XMP metadata missing pdfaid:part identification",
                    )
                    .with_clause("6.7.11"),
                );
            }

            if conformance.is_none() {
                result.add_error(
                    ComplianceError::new(
                        ErrorCode::MissingPdfaIdentification,
                        "XMP metadata missing pdfaid:conformance identification",
                    )
                    .with_clause("6.7.11"),
                );
            }

            // Validate part matches declared level
            if let Some(part_val) = part {
                let expected_part = level.xmp_part();
                if part_val != expected_part {
                    result.add_warning(ComplianceWarning::new(
                        WarningCode::MissingRecommendedMetadata,
                        format!(
                            "XMP pdfaid:part is '{}' but validating against PDF/A-{} (expected '{}')",
                            part_val, expected_part, expected_part
                        ),
                    ));
                }
            }

            // Store detected level
            if let (Some(p), Some(c)) = (part, conformance) {
                result.detected_level = PdfALevel::from_xmp(p, c);
            }

            // ── pdf_manipulator patch: PDF/A-2 and -3 describe every non-predefined XMP property ──
            if level.xmp_part() != "1" {
                let mut undeclared: Vec<(&String, &String)> = xmp
                    .property_namespaces
                    .iter()
                    .filter(|(namespace, _)| {
                        !crate::host::xmp_schemas::PREDEFINED_NAMESPACES.contains(&namespace.as_str())
                            && !xmp.extension_namespaces.contains(*namespace)
                    })
                    .collect();
                undeclared.sort_unstable();
                for (namespace, prefix) in undeclared {
                    result.add_error(
                        ComplianceError::new(
                            ErrorCode::XmpExtensionSchemaMissing,
                            format!(
                                "XMP properties in namespace '{}' (prefix '{}') are not described by an extension schema",
                                namespace, prefix
                            ),
                        )
                        .with_clause("6.6.2.3.1")
                        .with_location(namespace),
                    );
                }
            }
            // ── end pdf_manipulator patch ──
        },
        Ok(None) => {
            result.add_error(
                ComplianceError::new(
                    ErrorCode::MissingXmpMetadata,
                    "Could not extract XMP metadata from document",
                )
                .with_clause("6.7.11"),
            );
        },
        Err(_) => {
            result.add_warning(ComplianceWarning::new(
                WarningCode::PartialCheck,
                "Failed to parse XMP metadata for PDF/A identification",
            ));
        },
    }

    Ok(())
}

/// Validate font embedding requirements by walking all page resources.
pub fn validate_fonts(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    // ── pdf_manipulator patch: the cancellable twin does the work ──
    validate_fonts_cancellable(document, level, result, &crate::cancel::CancelCheck::none())
    // ── end pdf_manipulator patch ──
}

// ── pdf_manipulator patch: a cancel stops the walk before the next page ──
/// [`validate_fonts`] that stops with the cancelled error once `cancel`
/// reports cancelled.
pub fn validate_fonts_cancellable(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
    cancel: &crate::cancel::CancelCheck,
) -> Result<()> {
    // ── end pdf_manipulator patch ──
    let mut seen: std::collections::HashSet<u32> = std::collections::HashSet::new();

    // Single tree walk; per-index get_page_ref in a loop is O(n²).
    let page_refs = document.all_page_refs().unwrap_or_default();
    for page_ref in page_refs {
        // ── pdf_manipulator patch: a cancel stops the walk before the next page ──
        cancel.check()?;
        // ── end pdf_manipulator patch ──
        let page_obj = match document.load_object(page_ref) {
            Ok(o) => o,
            Err(_) => continue,
        };
        let resources_obj = match page_obj.as_dict().and_then(|d| d.get("Resources")).cloned() {
            Some(r) => match document.resolve_references(&r, 2) {
                Ok(o) => o,
                Err(_) => continue,
            },
            None => continue,
        };
        let font_map = match resources_obj.as_dict().and_then(|d| d.get("Font")).cloned() {
            Some(f) => match document.resolve_references(&f, 1) {
                Ok(o) => o,
                Err(_) => continue,
            },
            None => continue,
        };
        let Some(fonts) = font_map.as_dict() else {
            continue;
        };

        // Sorted by resource name: a PDF dictionary is a `HashMap`, and
        // `check_font_embedding` appends to the shared `result`, so unsorted
        // iteration randomizes the order of reported violations between runs.
        // The `seen` dedup below also makes WHICH duplicate reference is
        // checked first depend on iteration order.
        let mut font_names: Vec<&String> = fonts.keys().collect();
        font_names.sort();
        for font_name in font_names {
            let Some(font_obj) = fonts.get(font_name) else {
                continue;
            };
            let (resolved, font_id) = match font_obj {
                Object::Reference(r) => {
                    if !seen.insert(r.id) {
                        continue;
                    }
                    match document.load_object(*r) {
                        Ok(o) => (o, r.id),
                        Err(_) => continue,
                    }
                },
                other => (other.clone(), 0),
            };
            check_font_embedding(&resolved, document, result, &mut seen)?;
            let _ = font_id;
        }
    }
    Ok(())
}

fn check_font_embedding(
    font: &Object,
    document: &mut PdfDocument,
    result: &mut ValidationResult,
    seen: &mut std::collections::HashSet<u32>,
) -> Result<()> {
    let Some(font_dict) = font.as_dict() else {
        return Ok(());
    };
    let subtype = font_dict
        .get("Subtype")
        .and_then(|o| o.as_name())
        .unwrap_or("");
    let base_font = font_dict
        .get("BaseFont")
        .and_then(|o| o.as_name())
        .unwrap_or("Unknown")
        .to_string();

    // Type3 fonts embed glyph procedures inline — treated as embedded.
    if subtype == "Type3" {
        return Ok(());
    }

    // Type0 (composite): check the first CIDFont in /DescendantFonts.
    if subtype == "Type0" {
        if let Some(desc_arr) = font_dict
            .get("DescendantFonts")
            .and_then(|o| o.as_array())
            .cloned()
        {
            if let Some(first) = desc_arr.into_iter().next() {
                let cid = match &first {
                    Object::Reference(r) => {
                        if !seen.insert(r.id) {
                            return Ok(());
                        }
                        document.load_object(*r)?
                    },
                    other => other.clone(),
                };
                return check_font_embedding(&cid, document, result, seen);
            }
        }
        return Ok(());
    }

    // For all other subtypes, check /FontDescriptor for a /FontFile* entry.
    let descriptor = match font_dict.get("FontDescriptor") {
        Some(Object::Reference(r)) => document.load_object(*r).ok(),
        Some(other) => Some(other.clone()),
        None => None,
    };
    let has_file = descriptor
        .as_ref()
        .and_then(|d| d.as_dict())
        .map(|d| {
            d.contains_key("FontFile") || d.contains_key("FontFile2") || d.contains_key("FontFile3")
        })
        .unwrap_or(false);

    if !has_file {
        result.add_error(
            ComplianceError::new(
                ErrorCode::FontNotEmbedded,
                format!("Font '{}' ({}) has no embedded /FontFile* stream", base_font, subtype),
            )
            .with_clause("6.3.4")
            .with_location(&base_font),
        );
    // ── pdf_manipulator patch: the embedded program is of the kind the font's type takes ──
    } else if let Some(descriptor) = descriptor.as_ref().and_then(|d| d.as_dict()) {
        if !font_program_fits(subtype, descriptor, document) {
            result.add_error(
                ComplianceError::new(
                    ErrorCode::FontNotEmbedded,
                    format!(
                        "Font '{}' ({}) has an embedded program of another kind than the font",
                        base_font, subtype
                    ),
                )
                .with_clause("6.3.4")
                .with_location(&base_font),
            );
        }
    }
    Ok(())
}

/// Whether the program a font descriptor holds is of a kind the font's
/// `/Subtype` takes: Type 1 programs for Type1 and MMType1, TrueType for
/// TrueType and CIDFontType2, CFF for CIDFontType0, and an OpenType program
/// wherever its outlines suit the font. Any other subtype takes any program.
fn font_program_fits(
    subtype: &str,
    descriptor: &HashMap<String, Object>,
    document: &mut PdfDocument,
) -> bool {
    let stream_subtype = |stream: &Object| {
        stream
            .as_dict()
            .and_then(|d| d.get("Subtype"))
            .and_then(|s| s.as_name())
            .map(str::to_string)
    };
    let program_subtype = match descriptor.get("FontFile3") {
        Some(Object::Reference(r)) => document.load_object(*r).ok().and_then(|o| stream_subtype(&o)),
        Some(other) => stream_subtype(other),
        None => None,
    };
    let program_subtype = program_subtype.as_deref();
    let file = descriptor.contains_key("FontFile");
    let file2 = descriptor.contains_key("FontFile2");
    let file3 = descriptor.contains_key("FontFile3");
    match subtype {
        "Type1" | "MMType1" => {
            file || (file3 && matches!(program_subtype, Some("Type1C" | "OpenType")))
        },
        "TrueType" | "CIDFontType2" => file2 || (file3 && program_subtype == Some("OpenType")),
        "CIDFontType0" => file3 && matches!(program_subtype, Some("CIDFontType0C" | "OpenType")),
        _ => true,
    }
}
// ── end pdf_manipulator patch ──

/// Validate color space requirements.
pub fn validate_colors(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    // ── pdf_manipulator patch: the cancellable twin does the work ──
    validate_colors_cancellable(document, level, result, &crate::cancel::CancelCheck::none())
    // ── end pdf_manipulator patch ──
}

// ── pdf_manipulator patch: a cancel stops the walk before the next page and polls its operators ──
/// [`validate_colors`] that stops with the cancelled error once `cancel`
/// reports cancelled.
pub fn validate_colors_cancellable(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
    cancel: &crate::cancel::CancelCheck,
) -> Result<()> {
    // ── end pdf_manipulator patch ──
    // Check for output intent
    let catalog_dict = match get_catalog_dict(document)? {
        Some(d) => d,
        None => return Ok(()),
    };

    let has_output_intent = catalog_dict.contains_key("OutputIntents");

    if !has_output_intent {
        // Without output intent, device colors may not be allowed
        result.add_warning(ComplianceWarning::new(
            WarningCode::MissingRecommendedMetadata,
            "No output intent specified; device-dependent colors may cause issues",
        ));
    }

    // Validate color spaces in content streams
    let page_count = document.page_count()?;
    for page_idx in 0..page_count {
        // ── pdf_manipulator patch: the page's operators are read as its content is decoded ──
        cancel.check()?;
        let operators = match document.page_operators(page_idx) {
            Ok(ops) => ops.with_cancel(cancel.clone()),
            Err(_) => continue,
        };

        for op in operators.flatten() {
            let op = &op;
            // ── end pdf_manipulator patch ──
            let uses_device_color = matches!(
                op,
                crate::content::operators::Operator::SetFillRgb { .. }
                    | crate::content::operators::Operator::SetStrokeRgb { .. }
                    | crate::content::operators::Operator::SetFillCmyk { .. }
                    | crate::content::operators::Operator::SetStrokeCmyk { .. }
                    | crate::content::operators::Operator::SetFillGray { .. }
                    | crate::content::operators::Operator::SetStrokeGray { .. }
            );

            if uses_device_color && !has_output_intent {
                result.add_error(
                    ComplianceError::new(
                        ErrorCode::DeviceColorWithoutIntent,
                        format!(
                            "Page {} uses device-dependent color operators without /OutputIntents",
                            page_idx + 1
                        ),
                    )
                    .with_clause("6.2.3"),
                );
                break; // One error per page is enough
            }
        }
    }

    Ok(())
}

// ── pdf_manipulator patch: a rule for the trailer file identifier ──
/// Validate the file identifier: the trailer's `/ID` must be two non-empty
/// strings (ISO 19005-2, 6.1.3).
pub fn validate_file_identifier(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    let usable = document
        .trailer()
        .as_dict()
        .and_then(|d| d.get("ID"))
        .is_some_and(crate::host::file_id::usable);
    if !usable {
        result.add_error(
            ComplianceError::new(ErrorCode::MissingFileId, "The document trailer has no /ID")
                .with_clause("6.1.3"),
        );
    }
    Ok(())
}
// ── end pdf_manipulator patch ──

/// Validate encryption (must be absent).
///
/// PDF/A documents must not be encrypted.
pub fn validate_encryption(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    // Check the trailer for /Encrypt entry
    let trailer = document.trailer();
    let is_encrypted = if let Object::Dictionary(trailer_dict) = trailer {
        trailer_dict.contains_key("Encrypt")
    } else {
        false
    };

    if is_encrypted {
        result.add_error(
            ComplianceError::new(
                ErrorCode::EncryptionNotAllowed,
                "PDF/A documents must not be encrypted",
            )
            .with_clause("6.1.4"),
        );
    }
    Ok(())
}

/// Validate transparency usage (PDF/A-1 restriction).
///
/// Note: Full transparency validation requires the rendering feature.
pub fn validate_transparency(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    if level.allows_transparency() {
        return Ok(());
    }

    // Full transparency check requires page resources (rendering feature).
    // For now, add a warning about partial checking.
    result.add_warning(ComplianceWarning::new(
        WarningCode::PartialCheck,
        "Full transparency validation requires rendering feature",
    ));

    // Suppress unused variable warning
    let _ = document;

    Ok(())
}

/// Validate document structure (for level A).
pub fn validate_structure(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    if !level.requires_structure() {
        return Ok(());
    }

    let catalog_dict = match get_catalog_dict(document)? {
        Some(d) => d,
        None => return Ok(()),
    };

    // Check for MarkInfo with Marked = true
    let is_marked = if let Some(mark_info) = catalog_dict.get("MarkInfo") {
        let resolved_mark_info = document.resolve_references(mark_info, 1)?;
        if let Object::Dictionary(mi) = resolved_mark_info {
            matches!(mi.get("Marked"), Some(Object::Boolean(true)))
        } else {
            false
        }
    } else {
        false
    };

    if !is_marked {
        result.add_error(
            ComplianceError::new(
                ErrorCode::MissingDocumentStructure,
                "Document must be marked (Tagged PDF) for PDF/A level A conformance",
            )
            .with_clause("6.8"),
        );
    }

    // Check for StructTreeRoot
    if !catalog_dict.contains_key("StructTreeRoot") {
        result.add_error(
            ComplianceError::new(
                ErrorCode::MissingDocumentStructure,
                "Document must have a structure tree for PDF/A level A conformance",
            )
            .with_clause("6.8"),
        );
    }

    // Check for Lang (language specification)
    if !catalog_dict.contains_key("Lang") {
        result.add_error(
            ComplianceError::new(
                ErrorCode::MissingLanguage,
                "Document must specify a primary language for PDF/A level A conformance",
            )
            .with_clause("6.8.1"),
        );
    }

    Ok(())
}

/// Validate JavaScript (must be absent).
pub fn validate_javascript(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    let catalog_dict = match get_catalog_dict(document)? {
        Some(d) => d,
        None => return Ok(()),
    };

    // Check Names dictionary for JavaScript
    if let Some(names) = catalog_dict.get("Names") {
        let resolved_names = document.resolve_references(names, 1)?;
        if let Object::Dictionary(names_dict) = resolved_names {
            if names_dict.contains_key("JavaScript") {
                result.add_error(
                    ComplianceError::new(
                        ErrorCode::JavaScriptNotAllowed,
                        "JavaScript is not allowed in PDF/A documents",
                    )
                    .with_clause("6.6.1"),
                );
            }
        }
    }

    // Check for OpenAction with JavaScript
    if let Some(open_action) = catalog_dict.get("OpenAction") {
        let resolved_action = document.resolve_references(open_action, 1)?;
        if let Object::Dictionary(action) = resolved_action {
            if let Some(Object::Name(s)) = action.get("S") {
                if s == "JavaScript" {
                    result.add_error(
                        ComplianceError::new(
                            ErrorCode::JavaScriptNotAllowed,
                            "JavaScript OpenAction is not allowed in PDF/A documents",
                        )
                        .with_clause("6.6.1"),
                    );
                }
            }
        }
    }

    Ok(())
}

/// Validate embedded files (PDF/A-1/2 restriction, PDF/A-3 requirements).
pub fn validate_embedded_files(
    document: &mut PdfDocument,
    level: PdfALevel,
    result: &mut ValidationResult,
) -> Result<()> {
    let catalog_dict = match get_catalog_dict(document)? {
        Some(d) => d,
        None => return Ok(()),
    };

    // Check Names dictionary for EmbeddedFiles
    let has_embedded_files = if let Some(names) = catalog_dict.get("Names") {
        let resolved_names = document.resolve_references(names, 1)?;
        if let Object::Dictionary(names_dict) = resolved_names {
            names_dict.contains_key("EmbeddedFiles")
        } else {
            false
        }
    } else {
        false
    };

    if has_embedded_files {
        if !level.allows_embedded_files() {
            result.add_error(
                ComplianceError::new(
                    ErrorCode::EmbeddedFileNotAllowed,
                    format!("Embedded files are not allowed in {} (only PDF/A-3)", level),
                )
                .with_clause("6.9"),
            );
        } else {
            // For PDF/A-3, validate that each embedded file has AFRelationship
            if let Some(names) = catalog_dict.get("Names") {
                let resolved_names = document.resolve_references(names, 1)?;
                if let Object::Dictionary(names_dict) = resolved_names {
                    if let Some(ef) = names_dict.get("EmbeddedFiles") {
                        let resolved_ef = document.resolve_references(ef, 1)?;
                        if let Object::Dictionary(ef_dict) = resolved_ef {
                            if let Some(Object::Array(names_arr)) = ef_dict.get("Names") {
                                // Names array: [name1, filespec1, name2, filespec2, ...]
                                for (idx, item) in names_arr.iter().enumerate() {
                                    if idx % 2 == 1 {
                                        // This is a filespec
                                        let resolved_fs = document.resolve_references(item, 1)?;
                                        if let Object::Dictionary(fs_dict) = resolved_fs {
                                            if !fs_dict.contains_key("AFRelationship") {
                                                result.add_error(
                                                    ComplianceError::new(
                                                        ErrorCode::EmbeddedFileNotAllowed,
                                                        format!(
                                                            "Embedded file at index {} missing required AFRelationship",
                                                            idx / 2
                                                        ),
                                                    )
                                                    .with_clause("6.8"),
                                                );
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Ok(())
}

// ── pdf_manipulator patch: every annotation but a few has an appearance ──
/// Reads every page's annotations and stops with the cancelled error once
/// `cancel` reports cancelled. It replaces the upstream `validate_annotations`,
/// which read none and has no other caller.
///
/// Every annotation has an appearance dictionary with a normal appearance
/// (ISO 19005-2, 6.3.3), except a Popup, a Link, a Projection and one whose
/// rectangle has no size.
pub fn validate_annotations_cancellable(
    document: &mut PdfDocument,
    _level: PdfALevel,
    result: &mut ValidationResult,
    cancel: &crate::cancel::CancelCheck,
) -> Result<()> {
    result.add_warning(ComplianceWarning::new(
        WarningCode::PartialCheck,
        "Full annotation validation requires page-level access",
    ));

    let resolve = |document: &mut PdfDocument, object: &Object| match object {
        Object::Reference(r) => document.load_object(*r).ok(),
        other => Some(other.clone()),
    };
    let number = |object: Option<&Object>| {
        object.and_then(|o| o.as_real().or_else(|| o.as_integer().map(|i| i as f64)))
    };

    let page_refs = document.all_page_refs().unwrap_or_default();
    for (index, page_ref) in page_refs.into_iter().enumerate() {
        cancel.check()?;
        let Ok(page) = document.load_object(page_ref) else {
            continue;
        };
        let Some(annots) = page.as_dict().and_then(|d| d.get("Annots")).cloned() else {
            continue;
        };
        let Some(Object::Array(items)) = resolve(document, &annots) else {
            continue;
        };
        for item in items {
            cancel.check()?;
            let Some(annotation) = resolve(document, &item) else {
                continue;
            };
            let Some(dict) = annotation.as_dict() else {
                continue;
            };
            let subtype = dict.get("Subtype").and_then(|o| o.as_name()).unwrap_or("");
            if matches!(subtype, "Popup" | "Link" | "Projection") {
                continue;
            }
            let rect = dict
                .get("Rect")
                .and_then(|r| resolve(document, r))
                .and_then(|r| r.as_array().cloned());
            if let Some(rect) = rect {
                let value = |i: usize| number(rect.get(i));
                if value(0).is_some()
                    && value(1).is_some()
                    && value(0) == value(2)
                    && value(1) == value(3)
                {
                    continue;
                }
            }
            let has_normal_appearance = dict
                .get("AP")
                .and_then(|ap| resolve(document, ap))
                .and_then(|ap| ap.as_dict().map(|d| d.contains_key("N")))
                .unwrap_or(false);
            if !has_normal_appearance {
                result.add_error(
                    ComplianceError::new(
                        ErrorCode::InvalidAnnotation,
                        format!("An annotation ({subtype}) has no appearance dictionary"),
                    )
                    .with_clause("6.3.3")
                    .with_location(format!("page {}", index + 1)),
                );
            }
        }
    }
    Ok(())
}
// ── end pdf_manipulator patch ──

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_validation_result_updates() {
        let mut result = ValidationResult::new(PdfALevel::A2b);

        validate_encryption_mock(&mut result, false);
        assert!(!result.has_errors());

        validate_encryption_mock(&mut result, true);
        assert!(result.has_errors());
    }

    fn validate_encryption_mock(result: &mut ValidationResult, is_encrypted: bool) {
        if is_encrypted {
            result.add_error(ComplianceError::new(
                ErrorCode::EncryptionNotAllowed,
                "Document is encrypted",
            ));
        }
    }

    #[test]
    fn test_validation_result_new() {
        let result = ValidationResult::new(PdfALevel::A1a);
        assert_eq!(result.level, PdfALevel::A1a);
        assert!(!result.is_compliant);
        assert!(result.errors.is_empty());
        assert!(result.warnings.is_empty());
    }

    #[test]
    fn test_validation_result_add_warning() {
        let mut result = ValidationResult::new(PdfALevel::A2b);
        result.add_warning(ComplianceWarning::new(WarningCode::PartialCheck, "Partial check only"));
        assert!(!result.warnings.is_empty());
        assert!(!result.has_errors());
    }

    #[test]
    fn test_validation_result_add_multiple_errors() {
        let mut result = ValidationResult::new(PdfALevel::A1b);
        result.add_error(ComplianceError::new(ErrorCode::EncryptionNotAllowed, "Encrypted"));
        result.add_error(ComplianceError::new(ErrorCode::JavaScriptNotAllowed, "Has JavaScript"));
        assert_eq!(result.errors.len(), 2);
        assert!(result.has_errors());
    }

    #[test]
    fn test_compliance_error_with_clause() {
        let error =
            ComplianceError::new(ErrorCode::MissingXmpMetadata, "No XMP").with_clause("6.7.2");
        assert_eq!(error.code, ErrorCode::MissingXmpMetadata);
        assert_eq!(error.clause.as_deref(), Some("6.7.2"));
    }

    #[test]
    fn test_compliance_warning_codes() {
        let warn = ComplianceWarning::new(
            WarningCode::MissingRecommendedMetadata,
            "Missing recommended metadata",
        );
        assert_eq!(warn.code, WarningCode::MissingRecommendedMetadata);

        let warn2 = ComplianceWarning::new(WarningCode::PartialCheck, "Partial");
        assert_eq!(warn2.code, WarningCode::PartialCheck);
    }

    #[test]
    fn test_all_error_codes_debug() {
        let codes = vec![
            ErrorCode::MissingXmpMetadata,
            ErrorCode::MissingPdfaIdentification,
            ErrorCode::FontNotEmbedded,
            ErrorCode::MissingOutputIntent,
            ErrorCode::DeviceColorWithoutIntent,
            ErrorCode::JavaScriptNotAllowed,
            ErrorCode::EncryptionNotAllowed,
            ErrorCode::TransparencyNotAllowed,
            ErrorCode::EmbeddedFileNotAllowed,
            ErrorCode::MissingDocumentStructure,
            ErrorCode::MissingLanguage,
            ErrorCode::MissingAppearanceStream,
        ];
        for code in codes {
            let debug = format!("{:?}", code);
            assert!(!debug.is_empty());
        }
    }

    #[test]
    fn test_pdfa_level_allows_transparency() {
        assert!(!PdfALevel::A1a.allows_transparency());
        assert!(!PdfALevel::A1b.allows_transparency());
        assert!(PdfALevel::A2a.allows_transparency());
        assert!(PdfALevel::A2b.allows_transparency());
        assert!(PdfALevel::A3a.allows_transparency());
    }

    #[test]
    fn test_pdfa_level_requires_structure() {
        assert!(PdfALevel::A1a.requires_structure());
        assert!(!PdfALevel::A1b.requires_structure());
        assert!(PdfALevel::A2a.requires_structure());
        assert!(!PdfALevel::A2b.requires_structure());
        assert!(PdfALevel::A3a.requires_structure());
        assert!(!PdfALevel::A3b.requires_structure());
    }

    #[test]
    fn test_pdfa_level_allows_embedded_files() {
        assert!(!PdfALevel::A1a.allows_embedded_files());
        assert!(!PdfALevel::A1b.allows_embedded_files());
        assert!(!PdfALevel::A2a.allows_embedded_files());
        assert!(!PdfALevel::A2b.allows_embedded_files());
        assert!(PdfALevel::A3a.allows_embedded_files());
        assert!(PdfALevel::A3b.allows_embedded_files());
    }
}
