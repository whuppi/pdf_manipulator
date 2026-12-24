//! The PDF/A-2 and PDF/A-3 rules for the file as bytes (ISO 19005-2, 6.1): the
//! header, the cross-reference table's layout, the spacing and line ends of
//! each indirect object and stream, how a hex string is written, the
//! implementation limits, and the keys a stream dictionary may not hold.
//!
//! Each rule is one test of veraPDF's PDF/A-2b profile (`PDFA-2B.xml`, clause
//! 6.1). What a parsed object no longer says is read from the facts the loader
//! records as it reads the bytes (`host::file_facts`); this file reads no byte
//! of the file itself but the first kilobyte, for the header.

use std::collections::BTreeSet;

use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::Result;
use crate::host::file_facts::{self, ObjectFacts};
use crate::object::{Object, ObjectRef};

/// A rule of 6.1 the file breaks.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) struct FileIssue {
    pub clause: &'static str,
    pub message: String,
}

fn issue(clause: &'static str, message: &str) -> FileIssue {
    FileIssue { clause, message: message.to_string() }
}

/// What a bit of the lexers' word says, as the rules 6.1.6 and 6.1.13 name it.
///
/// `part1` reads the limits of PDF/A-1 (6.1.12): a string of up to 65535
/// bytes and a real of up to 32767, where PDF/A-2 and -3 (6.1.13) allow 32767
/// bytes and no limit on reals.
pub(crate) fn lexical_issues(bits: u8, place: &str, part1: bool) -> Vec<FileIssue> {
    let mut found = Vec::new();
    let limits = if part1 { "6.1.12" } else { "6.1.13" };
    let mut add = |bit: u8, clause: &'static str, what: &str| {
        if bits & bit != 0 {
            found.push(FileIssue { clause, message: format!("{what} in {place}") });
        }
    };
    add(file_facts::HEX_ODD, "6.1.6", "A hex string has an odd number of digits");
    add(file_facts::HEX_BAD, "6.1.6", "A hex string has a character that is no hex digit");
    add(file_facts::INT_RANGE, limits, "An integer is outside the range of a 32-bit integer");
    if part1 {
        add(file_facts::STRING_HUGE, limits, "A string is longer than 65535 bytes");
        add(file_facts::REAL_RANGE, limits, "A real is larger than 32767 in absolute value");
    } else {
        add(file_facts::STRING_LENGTH, limits, "A string is longer than 32767 bytes");
    }
    add(file_facts::NAME_LENGTH, limits, "A name is longer than 127 bytes");
    found
}

/// Whether a full rewrite of the file writes clean what the issue names: the
/// header, the table, the spacing and line ends and a string of an object. A
/// version of PDF 2 or later, a stream's external file, a content stream, a
/// number, a string or a name above its limit are values, which no rewrite
/// changes; a colorant name that is no UTF-8 is one too, since a save writes
/// its bytes as they are, and a printer matches the name by its bytes.
pub(crate) fn rewrite_clears(clause: &str, message: &str) -> bool {
    match clause {
        "6.1.2" => !message.contains("PDF 2"),
        "6.1.4" | "6.1.9" => true,
        "6.1.7.1" => !message.contains("stream dictionary"),
        "6.1.6" => message.ends_with("an object"),
        _ => false,
    }
}

/// 6.1.2: the header line and the comment after it.
fn header_issues(document: &PdfDocument, part1: bool) -> Vec<FileIssue> {
    let mut buf = vec![0u8; 1024];
    let n = document.read_source_at(0, &mut buf).unwrap_or(0);
    buf.truncate(n);
    let mut found = Vec::new();
    let at = buf.windows(5).position(|w| w == b"%PDF-");
    let line_end = |from: usize| buf[from..].iter().position(|b| *b == b'\r' || *b == b'\n').map_or(buf.len(), |i| from + i);
    let version_fine = at == Some(0) && {
        let line = &buf[..line_end(0)];
        if part1 {
            line.len() >= 8 && line.starts_with(b"%PDF-") && line[5].is_ascii_digit() && line[6] == b'.' && line[7].is_ascii_digit()
        } else {
            line.len() == 8 && line.starts_with(b"%PDF-1.") && (b'0'..=b'7').contains(&line[7])
        }
    };
    if !version_fine {
        let later = at.is_some_and(|start| buf.get(start + 5).is_some_and(|major| *major >= b'2'));
        found.push(issue(
            "6.1.2",
            if later {
                "The file header names PDF 2 or later, not %PDF-1.0 to %PDF-1.7"
            } else {
                "The file header is not %PDF-1.0 to %PDF-1.7 at the start of the file"
            },
        ));
    }
    let comment = at.map(|start| {
        let end = line_end(start);
        let skip = match &buf[end..] {
            [b'\r', b'\n', ..] => 2,
            [_, ..] => 1,
            [] => 0,
        };
        end + skip
    });
    let binary = comment.is_some_and(|c| buf.get(c) == Some(&b'%') && buf.get(c + 1..c + 5).is_some_and(|b| b.len() == 4 && b.iter().all(|x| *x > 127)));
    if !binary {
        found.push(issue("6.1.2", "The comment after the file header does not start with four bytes above 127"));
    }
    found
}

fn object_issues(facts: &ObjectFacts, found: &mut BTreeSet<FileIssue>) {
    if facts.bad_header_spacing {
        found.insert(issue("6.1.9", "The object number, the generation number and obj are not each separated by one space"));
    }
    if facts.bad_number_start {
        found.insert(issue("6.1.9", "The object number is not preceded by an end-of-line marker"));
    }
    if facts.bad_obj_end {
        found.insert(issue("6.1.9", "The obj keyword is not followed by an end-of-line marker"));
    }
    if facts.bad_endobj_start {
        found.insert(issue("6.1.9", "The endobj keyword is not preceded by an end-of-line marker"));
    }
    if facts.bad_endobj_end {
        found.insert(issue("6.1.9", "The endobj keyword is not followed by an end-of-line marker"));
    }
    if let Some(stream) = facts.stream {
        if stream.bad_stream_end {
            found.insert(issue("6.1.7.1", "The stream keyword is not followed by CRLF or LF"));
        }
        if stream.bad_endstream_start {
            found.insert(issue("6.1.7.1", "The endstream keyword is not preceded by an end-of-line marker"));
        }
        if stream.bad_length {
            found.insert(issue("6.1.7.1", "The value of the Length key does not match the number of bytes in the stream"));
        }
    }
}

/// The rules of 6.1.7.1 and 6.1.13 that a parsed object says: the keys of a
/// stream dictionary, and the size of each number, string and name.
fn value_issues(object: &Object, found: &mut BTreeSet<FileIssue>, depth: usize, part1: bool) {
    if depth > 64 {
        return;
    }
    let limits = if part1 { "6.1.12" } else { "6.1.13" };
    match object {
        Object::Integer(n) if n.unsigned_abs() > i32::MAX as u64 => {
            found.insert(issue(limits, "An integer is outside the range of a 32-bit integer"));
        },
        Object::Real(real) if part1 && real.abs() > 32767.0 => {
            found.insert(issue(limits, "A real is larger than 32767 in absolute value"));
        },
        Object::String(text) if part1 && text.len() > 65535 => {
            found.insert(issue(limits, "A string is longer than 65535 bytes"));
        },
        Object::String(text) if !part1 && text.len() > 32767 => {
            found.insert(issue(limits, "A string is longer than 32767 bytes"));
        },
        Object::Name(name) if name.chars().count() > 127 => {
            found.insert(issue(limits, "A name is longer than 127 bytes"));
        },
        Object::Array(items) => {
            if part1 && items.len() > 8191 {
                found.insert(issue(limits, "An array holds more than 8191 elements"));
            }
            items.iter().for_each(|item| value_issues(item, found, depth + 1, part1));
        },
        Object::Dictionary(dict) => dictionary_issues(dict, found, depth, part1),
        Object::Stream { dict, .. } => {
            let keys: Vec<&str> = ["F", "FFilter", "FDecodeParms"].into_iter().filter(|k| dict.contains_key(*k)).collect();
            if !keys.is_empty() {
                found.insert(FileIssue { clause: "6.1.7.1", message: format!("A stream dictionary contains the {} keys", keys.join(", ")) });
            }
            if part1 {
                let filters = dict.get("Filter").map(crate::object::extract_filter_names).unwrap_or_default();
                if filters.iter().any(|f| f == "LZWDecode" || f == "LZW") {
                    found.insert(issue("6.1.10", "A stream uses the LZWDecode filter"));
                }
                // veraPDF's PDF/A-1b profile has no test for it; ISO 19005-1 is PDF 1.4, which has no JPEG 2000.
                if filters.iter().any(|f| f == "JPXDecode") {
                    found.insert(issue("6.1.10", "A stream uses the JPXDecode filter, which PDF 1.4 does not have"));
                }
            }
            dictionary_issues(dict, found, depth, part1);
        },
        _ => {},
    }
}

fn dictionary_issues(dict: &std::collections::HashMap<String, Object>, found: &mut BTreeSet<FileIssue>, depth: usize, part1: bool) {
    let limits = if part1 { "6.1.12" } else { "6.1.13" };
    if part1 && dict.len() > 4095 {
        found.insert(issue(limits, "A dictionary holds more than 4095 entries"));
    }
    for (key, value) in dict {
        if key.chars().count() > 127 {
            found.insert(issue(limits, "A name is longer than 127 bytes"));
        }
        value_issues(value, found, depth + 1, part1);
    }
}

fn resolved(document: &PdfDocument, object: &Object) -> Option<Object> {
    match object {
        Object::Reference(r) => document.load_object(*r).ok(),
        other => Some(other.clone()),
    }
}

/// 6.1.12: the permissions dictionary holds UR3 and DocMDP only, and when it
/// holds DocMDP no signature reference of it has a digest key.
fn permissions_issues(document: &PdfDocument, catalog: &std::collections::HashMap<String, Object>, found: &mut BTreeSet<FileIssue>) {
    let Some(Object::Dictionary(perms)) = catalog.get("Perms").and_then(|p| resolved(document, p)) else {
        return;
    };
    if perms.keys().any(|key| key != "UR3" && key != "DocMDP") {
        found.insert(issue("6.1.12", "The permissions dictionary contains keys other than UR3 and DocMDP"));
    }
    if !perms.contains_key("DocMDP") {
        return;
    }
    for key in ["UR3", "DocMDP"] {
        let Some(Object::Dictionary(signature)) = perms.get(key).and_then(|s| resolved(document, s)) else {
            continue;
        };
        let Some(Object::Array(references)) = signature.get("Reference").and_then(|r| resolved(document, r)) else {
            continue;
        };
        let digest = references.iter().filter_map(|r| resolved(document, r)).any(|r| {
            matches!(&r, Object::Dictionary(d) if ["DigestLocation", "DigestMethod", "DigestValue"].iter().any(|k| d.contains_key(*k)))
        });
        if digest {
            found.insert(issue(
                "6.1.12",
                "A signature reference dictionary contains DigestLocation, DigestMethod or DigestValue while the permissions contain DocMDP",
            ));
        }
    }
}

/// Every rule of 6.1 that the bytes of the file break, one issue for each
/// rule and kind of fault.
pub(crate) fn findings(document: &mut PdfDocument, cancel: &CancelCheck, part1: bool) -> Result<Vec<FileIssue>> {
    let mut found: BTreeSet<FileIssue> = header_issues(document, part1).into_iter().collect();
    if document.xref_layout_faulty() {
        found.insert(issue("6.1.4", "The xref keyword or a subsection header of a cross reference table is not set apart by one end-of-line marker, or its two numbers by one space"));
    }
    if part1 && document.xref_uses_stream() {
        found.insert(issue("6.1.4", "The file uses a cross reference stream"));
    }
    if let (false, Ok(Object::Dictionary(catalog))) = (part1, document.catalog()) {
        permissions_issues(document, &catalog, &mut found);
    }
    for id in document.all_object_ids() {
        cancel.check()?;
        let Some(generation) = document.object_generation(id) else {
            continue;
        };
        let reference = ObjectRef::new(id, generation);
        file_facts::take();
        let loaded = match document.object_facts(reference) {
            Some((object, facts)) => Some((object, Some(facts))),
            None if document.in_object_stream(id) => document.load_object(reference).ok().map(|object| (object, None)),
            None => None,
        };
        // How a hex string was written is lost to the parsed object; the size
        // of a number, a string or a name is not, and `value_issues` reads it.
        found.extend(lexical_issues(file_facts::take() & (file_facts::HEX_ODD | file_facts::HEX_BAD), "an object", part1));
        let Some((object, facts)) = loaded else {
            continue;
        };
        if let Some(facts) = facts {
            object_issues(&facts, &mut found);
        }
        value_issues(&object, &mut found, 0, part1);
    }
    Ok(found.into_iter().collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn clauses(bits: u8, part1: bool) -> Vec<&'static str> {
        lexical_issues(bits, "an object", part1).into_iter().map(|issue| issue.clause).collect()
    }

    #[test]
    fn the_limits_of_part_one_are_its_own() {
        // A string of 40000 bytes breaks the limit of part 2 and 3, not of part 1.
        assert_eq!(clauses(file_facts::STRING_LENGTH, false), ["6.1.13"]);
        assert!(clauses(file_facts::STRING_LENGTH, true).is_empty());
        let huge = file_facts::STRING_LENGTH | file_facts::STRING_HUGE;
        assert_eq!(clauses(huge, true), ["6.1.12"]);
        // A real of more than 32767 is a limit of part 1 alone.
        assert_eq!(clauses(file_facts::REAL_RANGE, true), ["6.1.12"]);
        assert!(clauses(file_facts::REAL_RANGE, false).is_empty());
    }
}
