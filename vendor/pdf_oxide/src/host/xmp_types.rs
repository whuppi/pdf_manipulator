//! XMP value types and what it takes for a node to hold a value of one, as
//! veraPDF decides it for PDF/A-2 and PDF/A-3 (`ValidatorsContainer` and the
//! `validators` package of `core/src/main/java/org/verapdf/model/tools/xmp/` in
//! `https://github.com/veraPDF/veraPDF-library`, branch `integration`).
//!
//! A [`Container`] maps a type name to a rule. The predefined container holds
//! the simple types and the structure types of `xmp_predefined`; an extension
//! schema adds the value types it defines.

use std::collections::HashMap;

use super::xmp_predefined::STRUCTURE_TYPES;
use super::xmp_tree::{XmpNode, XmpShape};

/// How a simple value is checked.
#[derive(Clone, Copy)]
enum Simple {
    Anything,
    Boolean,
    Integer,
    Real,
    MimeType,
    GpsCoordinate,
}

#[derive(Clone)]
enum Rule {
    Simple(Simple),
    Date,
    LangAlt,
    /// A URI or a URL: veraPDF takes any simple value.
    Uri,
    XPath,
    Structure {
        namespace: String,
        /// Field name to the type name of its value.
        fields: HashMap<String, String>,
    },
}

/// The array types, in the order veraPDF tries them.
const ARRAYS: [&str; 3] = ["bag", "alt", "seq"];

/// A set of value types.
#[derive(Clone)]
pub(crate) struct Container {
    rules: HashMap<String, Rule>,
}

impl Container {
    /// The simple types, the dates, language alternatives, URIs and URLs, and
    /// the XPath type: the types of a schema that defines none of its own.
    pub(crate) fn basic() -> Self {
        let mut rules = HashMap::new();
        let mut simple = |name: &str, rule: Simple| {
            rules.insert(name.to_string(), Rule::Simple(rule));
        };
        simple("boolean", Simple::Boolean);
        simple("integer", Simple::Integer);
        simple("locale", Simple::Anything);
        simple("real", Simple::Real);
        simple("mimetype", Simple::MimeType);
        simple("propername", Simple::Anything);
        simple("text", Simple::Anything);
        simple("agentname", Simple::Anything);
        simple("rational", Simple::Anything);
        simple("gpscoordinate", Simple::GpsCoordinate);
        simple("renditionclass", Simple::Anything);
        rules.insert("date".to_string(), Rule::Date);
        rules.insert("lang alt".to_string(), Rule::LangAlt);
        rules.insert("uri".to_string(), Rule::Uri);
        rules.insert("url".to_string(), Rule::Uri);
        rules.insert("xpath".to_string(), Rule::XPath);
        Self { rules }
    }

    /// The types PDF/A-2 and PDF/A-3 predefine: [`basic`](Self::basic) and the
    /// structure types of the predefined schemas.
    pub(crate) fn predefined() -> Self {
        let mut container = Self::basic();
        for structure in STRUCTURE_TYPES {
            container.rules.insert(
                structure.name.to_string(),
                Rule::Structure {
                    namespace: structure.namespace.to_string(),
                    fields: structure.fields.iter().map(|(n, t)| (n.to_string(), t.to_string())).collect(),
                },
            );
        }
        container
    }

    /// Defines the value type `name`: a text when it has no fields, otherwise a
    /// structure of `fields` in `namespace`.
    pub(crate) fn define(&mut self, name: &str, namespace: Option<&str>, fields: HashMap<String, String>) {
        let name = simplify(name);
        if fields.is_empty() {
            self.rules.insert(name, Rule::Simple(Simple::Anything));
        } else if let Some(namespace) = namespace {
            self.rules.insert(name, Rule::Structure { namespace: namespace.to_string(), fields });
        }
    }

    /// Whether `type_name` names a type: an array of a type counts as the type.
    pub(crate) fn is_known(&self, type_name: &str) -> bool {
        let mut name = simplify(type_name);
        'strip: loop {
            for array in ARRAYS {
                if let Some(rest) = name.strip_prefix(array).and_then(|rest| rest.strip_prefix(' ')) {
                    name = rest.to_string();
                    continue 'strip;
                }
            }
            break;
        }
        self.rules.contains_key(&name)
    }

    /// Whether `node` holds a value of the type `type_name`.
    pub(crate) fn validate(&self, node: &XmpNode, type_name: &str) -> bool {
        let name = simplify(type_name);
        if name == "any" {
            return true;
        }
        for array in ARRAYS {
            if let Some(item) = name.strip_prefix(array).and_then(|rest| rest.strip_prefix(' ')) {
                let shape_ok = match array {
                    "alt" => node.shape == XmpShape::Alt,
                    "seq" => node.shape == XmpShape::Seq,
                    _ => node.shape == XmpShape::Bag,
                };
                return shape_ok && node.children.iter().all(|child| self.validate(child, item));
            }
        }
        let Some(rule) = self.rules.get(&name) else {
            return false;
        };
        match rule {
            Rule::Simple(simple) => node.shape == XmpShape::Simple && simple_matches(*simple, &node.value),
            Rule::Date => node.shape == XmpShape::Simple && is_iso8601(&node.value),
            Rule::LangAlt => node.is_alt_text() || (node.shape == XmpShape::Alt && node.children.is_empty()),
            Rule::Uri => node.shape == XmpShape::Simple,
            Rule::XPath => node.shape == XmpShape::Simple,
            Rule::Structure { namespace, fields } => {
                node.shape == XmpShape::Struct
                    && node.children.iter().all(|child| {
                        fields.get(&child.name).is_some_and(|field_type| {
                            child.namespace == *namespace && self.validate(child, field_type)
                        })
                    })
            },
        }
    }
}

/// veraPDF's normal form of a type name: lowercase, with the words of a choice
/// (`Open Choice of Text`, `Closed Choice`) removed, an empty name read as a
/// text, and a bare array name read as an array of texts.
pub(crate) fn simplify(type_name: &str) -> String {
    let lower = type_name.to_lowercase();
    let mut kept = String::new();
    let mut at = 0;
    while at < lower.len() {
        let rest = &lower[at..];
        let mut skip = 0;
        if rest.starts_with("open ") {
            skip = 5;
        } else if rest.starts_with("closed ") {
            skip = 7;
        }
        let after = &rest[skip..];
        let choice = if after.starts_with("choice ") {
            Some(7)
        } else if after == "choice" {
            Some(6)
        } else {
            None
        };
        if let Some(choice) = choice {
            let mut end = skip + choice;
            if rest[end..].starts_with("of ") {
                end += 3;
            }
            at += end;
            continue;
        }
        let character = rest.chars().next().unwrap_or(' ');
        kept.push(character);
        at += character.len_utf8();
    }
    let kept = kept.trim_matches(|c: char| c <= ' ').to_string();
    if kept.is_empty() {
        "text".to_string()
    } else if kept.ends_with("lang alt") {
        kept
    } else if ARRAYS.iter().any(|array| kept.ends_with(array)) {
        format!("{kept} text")
    } else {
        kept
    }
}

fn simple_matches(rule: Simple, value: &str) -> bool {
    match rule {
        Simple::Anything => true,
        Simple::Boolean => value == "True" || value == "False",
        Simple::Integer => {
            let digits = value.strip_prefix(['+', '-']).unwrap_or(value);
            !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit())
        },
        Simple::Real => is_real(value),
        Simple::MimeType => is_mime_type(value),
        Simple::GpsCoordinate => is_gps_coordinate(value),
    }
}

/// `[+-]?\d+\.?\d*` or `[+-]?\d*\.?\d+`, the whole value.
fn is_real(value: &str) -> bool {
    let body = value.strip_prefix(['+', '-']).unwrap_or(value);
    let digits = |s: &str| s.bytes().all(|b| b.is_ascii_digit());
    match body.split_once('.') {
        None => !body.is_empty() && digits(body),
        Some((whole, fraction)) => digits(whole) && digits(fraction) && !(whole.is_empty() && fraction.is_empty()),
    }
}

/// `[-\w+.]+/[-\w+.]+`, the whole value.
fn is_mime_type(value: &str) -> bool {
    let part = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'+' | b'.'));
    value.split_once('/').is_some_and(|(kind, subtype)| part(kind) && part(subtype))
}

/// `\d{1,3},\d{1,2}(,\d{1,2}|\.\d+)[NSEW]`, the whole value.
fn is_gps_coordinate(value: &str) -> bool {
    let Some(body) = value.strip_suffix(['N', 'S', 'E', 'W']) else {
        return false;
    };
    let digits = |s: &str, most: usize| !s.is_empty() && s.len() <= most && s.bytes().all(|b| b.is_ascii_digit());
    let Some((degrees, rest)) = body.split_once(',') else {
        return false;
    };
    if !digits(degrees, 3) {
        return false;
    }
    if let Some((minutes, seconds)) = rest.split_once(',') {
        digits(minutes, 2) && digits(seconds, 2)
    } else if let Some((minutes, fraction)) = rest.split_once('.') {
        digits(minutes, 2) && digits(fraction, usize::MAX)
    } else {
        false
    }
}

/// Whether Adobe's XMP library reads `value` as a date (`ISO8601Converter`): an
/// empty value, or a year, month, day, time and zone, each part after the year
/// optional. A part past its largest value is clamped, not refused.
pub(crate) fn is_iso8601(value: &str) -> bool {
    if value.is_empty() {
        return true;
    }
    let chars: Vec<char> = value.chars().collect();
    let mut at = 0;
    let at_end = |at: usize| at >= chars.len();
    let current = |at: usize| chars.get(at).copied().unwrap_or('\0');
    let gather = |at: &mut usize| -> bool {
        let start = *at;
        while current(*at).is_ascii_digit() {
            *at += 1;
        }
        *at > start
    };
    if current(0) == '-' {
        at += 1;
    }
    if !gather(&mut at) {
        return false;
    }
    if !at_end(at) && current(at) != '-' {
        return false;
    }
    if at_end(at) {
        return true;
    }
    at += 1;
    if !gather(&mut at) || (!at_end(at) && current(at) != '-') {
        return false;
    }
    if at_end(at) {
        return true;
    }
    at += 1;
    if !gather(&mut at) || (!at_end(at) && current(at) != 'T') {
        return false;
    }
    if at_end(at) {
        return true;
    }
    at += 1;
    if !gather(&mut at) {
        return false;
    }
    if at_end(at) {
        return true;
    }
    if current(at) == ':' {
        at += 1;
        if !gather(&mut at) || (!at_end(at) && !matches!(current(at), ':' | 'Z' | '+' | '-')) {
            return false;
        }
    }
    if at_end(at) {
        return true;
    } else if current(at) == ':' {
        at += 1;
        if !gather(&mut at) || (!at_end(at) && !matches!(current(at), '.' | 'Z' | '+' | '-')) {
            return false;
        }
        if current(at) == '.' {
            at += 1;
            if !gather(&mut at) || (!at_end(at) && !matches!(current(at), 'Z' | '+' | '-')) {
                return false;
            }
        }
    } else if !matches!(current(at), 'Z' | '+' | '-') {
        return false;
    }
    if at_end(at) {
        return true;
    }
    if current(at) == 'Z' {
        at += 1;
    } else {
        at += 1;
        if !gather(&mut at) {
            return false;
        }
        if !at_end(at) {
            if current(at) != ':' {
                return false;
            }
            at += 1;
            if !gather(&mut at) {
                return false;
            }
        }
    }
    at_end(at)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_type_name_is_read_the_way_verapdf_reads_it() {
        assert_eq!(simplify("Open Choice of Text"), "text");
        assert_eq!(simplify("Closed Choice of Integer"), "integer");
        assert_eq!(simplify("Bag Open Choice of Text"), "bag text");
        assert_eq!(simplify("Seq"), "seq text");
        assert_eq!(simplify("Lang Alt"), "lang alt");
        assert_eq!(simplify(""), "text");
    }

    #[test]
    fn an_array_of_a_type_is_a_known_type() {
        let container = Container::predefined();
        assert!(container.is_known("Bag ProperName"));
        assert!(container.is_known("Seq Date"));
        assert!(container.is_known("Colorant"));
        assert!(!container.is_known("Bag Nonesuch"));
        assert!(!Container::basic().is_known("Colorant"));
    }

    #[test]
    fn a_date_reads_as_the_xmp_library_reads_it() {
        for date in ["2016", "2016-02", "2016-02-01", "2016-02-01T13", "2016-02-01T13:19:21+01:00", "2016-02-01T13:19:21.5Z", ""] {
            assert!(is_iso8601(date), "{date}");
        }
        for date in ["yesterday", "2016-", "2016-02-01 13:19", "2016-02-01T13:19:21+", "2016-02-01T13:19:21Zx"] {
            assert!(!is_iso8601(date), "{date}");
        }
    }

    #[test]
    fn simple_values_match_their_patterns() {
        assert!(is_real("1") && is_real("1.") && is_real(".5") && is_real("-1.5"));
        assert!(!is_real(".") && !is_real("1.2.3") && !is_real("a"));
        assert!(is_mime_type("application/pdf") && !is_mime_type("pdf") && !is_mime_type("a/b/c"));
        assert!(is_gps_coordinate("12,34.5N") && is_gps_coordinate("12,34,56E") && !is_gps_coordinate("12N"));
    }
}
