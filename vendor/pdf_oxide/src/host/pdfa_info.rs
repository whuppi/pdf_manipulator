//! The PDF/A-1 rule that the document information dictionary and the XMP
//! packet say the same (ISO 19005-1, 6.7.3).
//!
//! Each entry of the information dictionary that is present must equal its
//! XMP property: `Title` and `dc:title`, `Author` and `dc:creator`, `Subject`
//! and `dc:description`, `Keywords` and `pdf:Keywords`, `Creator` and
//! `xmp:CreatorTool`, `Producer` and `pdf:Producer`, and the two dates, which
//! are compared as instants. A text is the `x-default` item of a language
//! alternative; `dc:creator` must hold exactly one name.
//!
//! Each rule is one test of veraPDF's PDF/A-1b profile (`PDFA-1B.xml`, clause
//! 6.7.3).

use super::xmp_tree::{XmpNode, XmpShape};
use crate::document::PdfDocument;
use crate::object::Object;

const DC: &str = "http://purl.org/dc/elements/1.1/";
const XMP: &str = "http://ns.adobe.com/xap/1.0/";
const PDF: &str = "http://ns.adobe.com/pdf/1.3/";

/// The information dictionary's entries a rule compares, as text; an entry
/// that is no string has no text, and equals no XMP property.
pub(crate) fn info_entries(document: &mut PdfDocument) -> Vec<(&'static str, Option<String>)> {
    let Some(info) = document.trailer().as_dict().and_then(|d| d.get("Info")).cloned() else {
        return Vec::new();
    };
    let info = match info {
        Object::Reference(r) => document.load_object(r).ok(),
        other => Some(other),
    };
    let Some(Object::Dictionary(info)) = info else {
        return Vec::new();
    };
    let mut found = Vec::new();
    for key in ["Title", "Author", "Subject", "Keywords", "Creator", "Producer", "CreationDate", "ModDate"] {
        let value = match info.get(key) {
            Some(Object::Reference(r)) => document.load_object(*r).ok(),
            Some(other) => Some(other.clone()),
            None => None,
        };
        match value {
            Some(Object::String(bytes)) => found.push((key, Some(super::text_string::decode_pdf_text_string(&bytes)))),
            Some(Object::Null) | None => {},
            Some(_) => found.push((key, None)),
        }
    }
    found
}

/// What the XMP packet says of the entries, kept as the packet's properties go by.
#[derive(Default)]
pub(crate) struct XmpSide {
    title: Option<String>,
    creators: Vec<String>,
    description: Option<String>,
    keywords: Option<String>,
    tool: Option<String>,
    producer: Option<String>,
    created: Option<String>,
    modified: Option<String>,
}

fn default_text(node: &XmpNode) -> Option<String> {
    node.children.iter().find(|item| item.lang == "x-default").map(|item| item.value.clone())
}

impl XmpSide {
    pub(crate) fn property(&mut self, node: &XmpNode) {
        let simple = || (node.shape == XmpShape::Simple).then(|| node.value.clone());
        match (node.namespace.as_str(), node.name.as_str()) {
            (DC, "title") => self.title = default_text(node),
            (DC, "description") => self.description = default_text(node),
            (DC, "creator") => self.creators = node.children.iter().map(|item| item.value.clone()).collect(),
            (PDF, "Keywords") => self.keywords = simple(),
            (PDF, "Producer") => self.producer = simple(),
            (XMP, "CreatorTool") => self.tool = simple(),
            (XMP, "CreateDate") => self.created = simple(),
            (XMP, "ModifyDate") => self.modified = simple(),
            _ => {},
        }
    }

    /// How the entry `key` of the information dictionary, holding `value`, differs from its XMP property.
    pub(crate) fn gap(&self, key: &str, value: &Option<String>) -> Option<Gap> {
        let Some(value) = value else {
            return Some(Gap::NotString);
        };
        let text = |held: &Option<String>| match held {
            None => Some(Gap::Absent),
            Some(held) => (held != value).then_some(Gap::Differs),
        };
        let date = |held: &Option<String>| match held {
            None => Some(Gap::Absent),
            Some(held) => (!same_instant(value, Some(held))).then_some(Gap::Differs),
        };
        match key {
            "Title" => text(&self.title),
            "Author" => match self.creators.as_slice() {
                [] => Some(Gap::Absent),
                [only] => (only != value).then_some(Gap::Differs),
                _ => Some(Gap::Differs),
            },
            "Subject" => text(&self.description),
            "Keywords" => text(&self.keywords),
            "Creator" => text(&self.tool),
            "Producer" => text(&self.producer),
            "CreationDate" => date(&self.created),
            _ => date(&self.modified),
        }
    }

    /// The entries of the information dictionary that its XMP property does not repeat.
    pub(crate) fn mismatches(&self, info: &[(&'static str, Option<String>)]) -> Vec<String> {
        info.iter()
            .filter_map(|(key, value)| {
                self.gap(key, value).map(|gap| match gap {
                    Gap::NotString => format!("The {key} entry of the document information dictionary is not a string"),
                    Gap::Absent => format!("The {key} entry of the document information dictionary has no XMP property"),
                    Gap::Differs => format!("The {key} entry of the document information dictionary is not the value of its XMP property"),
                })
            })
            .collect()
    }
}

/// How an entry of the information dictionary and its XMP property differ.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Gap {
    /// The entry is no string.
    NotString,
    /// The packet has no such property.
    Absent,
    /// The packet has the property with another value.
    Differs,
}

/// What the packet of `document` says of the entries of the information dictionary.
pub(crate) fn read_side(document: &PdfDocument) -> XmpSide {
    let mut side = XmpSide::default();
    let _ = crate::extractors::xmp::XmpExtractor::extract_with_tree(document, &mut |property| side.property(&property));
    side
}

fn escaped(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

/// The XMP form of a PDF date (`D:YYYYMMDDHHmmSSOHH'mm'`), keeping every field it gives.
fn xmp_date(info: &str) -> Option<String> {
    let text = info.strip_prefix("D:")?;
    let digits: String = text.chars().take_while(char::is_ascii_digit).collect();
    let rest = &text[digits.len()..];
    let part = |from: usize, len: usize| digits.get(from..from + len);
    let mut out = part(0, 4)?.to_string();
    if let Some(month) = part(4, 2) {
        out.push('-');
        out.push_str(month);
        if let Some(day) = part(6, 2) {
            out.push('-');
            out.push_str(day);
            if let Some(hour) = part(8, 2) {
                out.push('T');
                out.push_str(hour);
                out.push(':');
                out.push_str(part(10, 2).unwrap_or("00"));
                if let Some(second) = part(12, 2) {
                    out.push(':');
                    out.push_str(second);
                }
                match rest.chars().next() {
                    Some('Z') => out.push('Z'),
                    Some(sign @ ('+' | '-')) => {
                        let zone: String = rest.chars().filter(char::is_ascii_digit).collect();
                        out.push(sign);
                        out.push_str(zone.get(0..2).unwrap_or("00"));
                        out.push(':');
                        out.push_str(zone.get(2..4).unwrap_or("00"));
                    },
                    _ => out.push('Z'),
                }
            }
        }
    }
    Some(out)
}

/// An `rdf:Description` that says the entries `only` of `info` as XMP properties.
pub(crate) fn mirror_block(info: &[(&'static str, Option<String>)], only: &[&str]) -> String {
    let mut body = String::new();
    for (key, value) in info {
        let Some(value) = value.as_deref().filter(|_| only.contains(key)) else {
            continue;
        };
        let text = escaped(value);
        match *key {
            "Title" => body.push_str(&format!("      <dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">{text}</rdf:li></rdf:Alt></dc:title>\n")),
            "Author" => body.push_str(&format!("      <dc:creator><rdf:Seq><rdf:li>{text}</rdf:li></rdf:Seq></dc:creator>\n")),
            "Subject" => body.push_str(&format!("      <dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">{text}</rdf:li></rdf:Alt></dc:description>\n")),
            "Keywords" => body.push_str(&format!("      <pdf:Keywords>{text}</pdf:Keywords>\n")),
            "Producer" => body.push_str(&format!("      <pdf:Producer>{text}</pdf:Producer>\n")),
            "Creator" => body.push_str(&format!("      <xmp:CreatorTool>{text}</xmp:CreatorTool>\n")),
            "CreationDate" => {
                if let Some(date) = xmp_date(value) {
                    body.push_str(&format!("      <xmp:CreateDate>{date}</xmp:CreateDate>\n"));
                }
            },
            _ => {
                if let Some(date) = xmp_date(value) {
                    body.push_str(&format!("      <xmp:ModifyDate>{date}</xmp:ModifyDate>\n"));
                }
            },
        }
    }
    if body.is_empty() {
        return body;
    }
    format!(
        "    <rdf:Description rdf:about=\"\" xmlns:dc=\"{DC}\" xmlns:pdf=\"{PDF}\" xmlns:xmp=\"{XMP}\">\n{body}    </rdf:Description>\n"
    )
}

/// Seconds since the epoch of a PDF date (`D:YYYYMMDDHHmmSSOHH'mm'`) or an
/// XMP date (`YYYY-MM-DDThh:mm:ssTZD`), with a missing part taken as zero and a
/// missing zone as UTC.
fn instant(text: &str) -> Option<i64> {
    let text = text.trim();
    let text = text.strip_prefix("D:").unwrap_or(text);
    // The date and time fields end where the zone begins.
    let zone_at = text.find(['Z', '+']).or_else(|| text.rfind('-').filter(|at| *at > 7));
    let (stamp, zone) = zone_at.map_or((text, ""), |at| text.split_at(at));
    let stamp_digits: String = stamp.chars().filter(char::is_ascii_digit).collect();
    let field = |from: usize, len: usize, default: i64| -> Option<i64> {
        match stamp_digits.get(from..from + len) {
            Some(part) => part.parse().ok(),
            None => Some(default),
        }
    };
    let (year, month, day) = (field(0, 4, 0)?, field(4, 2, 1)?, field(6, 2, 1)?);
    let (hour, minute, second) = (field(8, 2, 0)?, field(10, 2, 0)?, field(12, 2, 0)?);
    let offset = match zone.chars().next() {
        Some(sign @ ('+' | '-')) => {
            let zone_digits: String = zone.chars().filter(char::is_ascii_digit).collect();
            let hours: i64 = zone_digits.get(0..2).and_then(|d| d.parse().ok()).unwrap_or(0);
            let minutes: i64 = zone_digits.get(2..4).and_then(|d| d.parse().ok()).unwrap_or(0);
            let seconds = hours * 3600 + minutes * 60;
            if sign == '+' { seconds } else { -seconds }
        },
        _ => 0,
    };
    // Days from a civil date (proleptic Gregorian).
    let (y, m) = if month <= 2 { (year - 1, month + 9) } else { (year, month - 3) };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * m + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some(days * 86_400 + hour * 3600 + minute * 60 + second - offset)
}

fn same_instant(info: &str, xmp: Option<&str>) -> bool {
    // The information dictionary writes a date as `D:YYYYMMDDHHmmSS...`.
    if !info.starts_with("D:") {
        return false;
    }
    match (instant(info), xmp.and_then(instant)) {
        (Some(a), Some(b)) => a == b,
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pdf_date_and_an_xmp_date_are_one_instant() {
        assert!(same_instant("D:20150310171921+01'00'", Some("2015-03-10T17:19:21+01:00")));
        assert!(same_instant("D:20150310161921Z", Some("2015-03-10T17:19:21+01:00")));
        assert!(!same_instant("D:20150310171921+01'00'", Some("2015-03-10T17:19:22+01:00")));
        assert!(!same_instant("D:20150310171921", None));
    }

    #[test]
    fn a_missing_part_is_zero() {
        assert!(same_instant("D:2015", Some("2015-01-01T00:00:00Z")));
    }
}
