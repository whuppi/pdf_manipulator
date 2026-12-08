//! The rules about what a font dictionary holds (ISO 19005-2, 6.2.11 but the
//! glyphs and metrics): composite fonts, their CMaps, and the encodings of
//! TrueType fonts.

use std::io::Read;

use super::{dictionary_of, Edit, IssueKind, Key, Node, Patch, Walk};
use crate::object::Object;

/// The CMaps ISO 32000-1, Table 118 lists: a file need not embed these.
const PREDEFINED_CMAPS: &[&str] = &[
    "Identity-H",
    "Identity-V",
    "GB-EUC-H",
    "GB-EUC-V",
    "GBpc-EUC-H",
    "GBpc-EUC-V",
    "GBK-EUC-H",
    "GBK-EUC-V",
    "GBKp-EUC-H",
    "GBKp-EUC-V",
    "GBK2K-H",
    "GBK2K-V",
    "UniGB-UCS2-H",
    "UniGB-UCS2-V",
    "UniGB-UTF16-H",
    "UniGB-UTF16-V",
    "B5pc-H",
    "B5pc-V",
    "HKscs-B5-H",
    "HKscs-B5-V",
    "ETen-B5-H",
    "ETen-B5-V",
    "ETenms-B5-H",
    "ETenms-B5-V",
    "CNS-EUC-H",
    "CNS-EUC-V",
    "UniCNS-UCS2-H",
    "UniCNS-UCS2-V",
    "UniCNS-UTF16-H",
    "UniCNS-UTF16-V",
    "83pv-RKSJ-H",
    "90ms-RKSJ-H",
    "90ms-RKSJ-V",
    "90msp-RKSJ-H",
    "90msp-RKSJ-V",
    "90pv-RKSJ-H",
    "Add-RKSJ-H",
    "Add-RKSJ-V",
    "EUC-H",
    "EUC-V",
    "Ext-RKSJ-H",
    "Ext-RKSJ-V",
    "H",
    "V",
    "UniJIS-UCS2-H",
    "UniJIS-UCS2-V",
    "UniJIS-UCS2-HW-H",
    "UniJIS-UCS2-HW-V",
    "UniJIS-UTF16-H",
    "UniJIS-UTF16-V",
    "KSC-EUC-H",
    "KSC-EUC-V",
    "KSCms-UHC-H",
    "KSCms-UHC-V",
    "KSCms-UHC-HW-H",
    "KSCms-UHC-HW-V",
    "KSCpc-EUC-H",
    "UniKS-UCS2-H",
    "UniKS-UCS2-V",
    "UniKS-UTF16-H",
    "UniKS-UTF16-V",
];

/// The most bytes of an embedded CMap read to find its writing mode.
const CMAP_BYTES: u64 = 1 << 20;

/// The registry, ordering and supplement of a CIDSystemInfo dictionary.
#[derive(PartialEq)]
struct SystemInfo {
    registry: Option<Vec<u8>>,
    ordering: Option<Vec<u8>>,
    supplement: Option<i64>,
}

impl Walk<'_> {
    /// The rules of one font dictionary, the first time it is met.
    pub(super) fn font_dictionary(&mut self, font: &Node) {
        if !self.first_visit("font", font) {
            return;
        }
        if !self.part1 {
            self.subset_listings(font);
        }
        match Self::name_of(font, "Subtype").as_deref() {
            Some("Type0") => self.composite_font(font),
            Some("TrueType") => self.true_type_font(font),
            _ => {},
        }
    }

    // ── 6.2.11.3: composite fonts ──

    fn composite_font(&mut self, font: &Node) {
        let descendant = self.entry(font, "DescendantFonts").and_then(|list| match &list.object {
            Object::Array(items) => items.first().cloned().and_then(|item| self.follow(&item, &list.at, Key::Index(0))),
            _ => None,
        });
        let encoding = self.entry(font, "Encoding");
        if let Some(encoding) = &encoding {
            self.cmap(encoding);
            self.system_info(encoding, descendant.as_ref());
        }
        if let Some(descendant) = descendant.as_ref().filter(|_| !self.part1) {
            self.cid_to_gid_map(descendant);
        }
    }

    /// 6.2.11.3.1: the CIDSystemInfo of the CIDFont and of the CMap agree.
    fn system_info(&mut self, encoding: &Node, descendant: Option<&Node>) {
        let name = match &encoding.object {
            Object::Name(name) => name.clone(),
            _ => Self::name_of(encoding, "CMapName").unwrap_or_default(),
        };
        // A predefined CMap carries its own system information, which only its
        // definition holds.
        if matches!(name.as_str(), "Identity-H" | "Identity-V") || matches!(encoding.object, Object::Name(_)) {
            return;
        }
        let Some(descendant) = descendant else {
            return;
        };
        let font_info = self.system_info_of(descendant);
        let cmap_info = self.system_info_of(encoding);
        let agree = match (font_info, cmap_info) {
            (Some(font), Some(cmap)) => {
                font.ordering.is_some()
                    && font.ordering == cmap.ordering
                    && font.registry.is_some()
                    && font.registry == cmap.registry
                    && matches!((font.supplement, cmap.supplement), (Some(a), Some(b)) if a <= b)
            },
            _ => false,
        };
        if !agree {
            self.raise(
                IssueKind::Font,
                "6.2.11.3.1",
                "The CIDSystemInfo of a CIDFont and of its embedded CMap do not have the same registry and ordering, and a supplement of at most the CMap's".into(),
                None,
            );
        }
    }

    fn system_info_of(&mut self, owner: &Node) -> Option<SystemInfo> {
        let info = self.entry(owner, "CIDSystemInfo")?;
        let dict = dictionary_of(&info.object)?;
        Some(SystemInfo {
            registry: dict.get("Registry").and_then(|o| o.as_string()).map(<[u8]>::to_vec),
            ordering: dict.get("Ordering").and_then(|o| o.as_string()).map(<[u8]>::to_vec),
            supplement: dict.get("Supplement").and_then(|o| o.as_integer()),
        })
    }

    /// 6.2.11.3.3: a CMap that Table 118 does not list is embedded, its
    /// writing mode is the one its dictionary says, and it refers to no CMap
    /// Table 118 does not list.
    fn cmap(&mut self, encoding: &Node) {
        match &encoding.object {
            Object::Name(name) => {
                if !PREDEFINED_CMAPS.contains(&name.as_str()) {
                    self.raise(
                        IssueKind::Font,
                        "6.2.11.3.3",
                        format!("The CMap {name} is not embedded in the file and not listed in ISO 32000-1, 9.7.5.2, Table 118"),
                        None,
                    );
                }
            },
            Object::Stream { .. } => {
                let dict_mode = dictionary_of(&encoding.object).and_then(|d| d.get("WMode")).and_then(|o| o.as_integer()).unwrap_or(0);
                let mut text = Vec::new();
                if let Ok(reader) = crate::host::content::parts::decoded_reader(&encoding.object) {
                    let _ = reader.take(CMAP_BYTES).read_to_end(&mut text);
                }
                let program = String::from_utf8_lossy(&text);
                if cid_above_limit(&program) {
                    self.raise(IssueKind::File, "6.1.13", "An embedded CMap maps a code to a CID above 65535".into(), None);
                }
                let stream_mode = crate::fonts::cmap::parse_wmode_directive_public(&program).map_or(0, i64::from);
                if dict_mode != stream_mode {
                    self.raise(
                        IssueKind::Font,
                        "6.2.11.3.3",
                        format!("The WMode of an embedded CMap is {dict_mode} in its dictionary and {stream_mode} in its stream"),
                        None,
                    );
                }
                if let Some(used) = self.entry(encoding, "UseCMap") {
                    let name = match &used.object {
                        Object::Name(name) => Some(name.clone()),
                        _ => Self::name_of(&used, "CMapName"),
                    };
                    if !name.as_deref().is_some_and(|n| PREDEFINED_CMAPS.contains(&n)) {
                        self.raise(
                            IssueKind::Font,
                            "6.2.11.3.3",
                            format!("A CMap refers to the CMap {}, which ISO 32000-1, 9.7.5.2, Table 118 does not list", name.unwrap_or_default()),
                            None,
                        );
                    }
                }
            },
            _ => {},
        }
    }

    /// 6.2.11.3.2: an embedded CIDFontType2 has a CIDToGIDMap that is a stream
    /// or `Identity`. An entry that is missing means `Identity`, so the fix
    /// writes it; any other value is no map at all and has no fix.
    pub(super) fn cid_to_gid_map(&mut self, cid_font: &Node) {
        if Self::name_of(cid_font, "Subtype").as_deref() != Some("CIDFontType2") {
            return;
        }
        let embedded = self.entry(cid_font, "FontDescriptor").is_some_and(|d| {
            dictionary_of(&d.object).is_some_and(|d| d.contains_key("FontFile") || d.contains_key("FontFile2") || d.contains_key("FontFile3"))
        });
        if !embedded {
            return;
        }
        let map = dictionary_of(&cid_font.object).and_then(|d| d.get("CIDToGIDMap")).cloned();
        let fine = match &map {
            None => false,
            Some(Object::Name(name)) => name == "Identity",
            Some(Object::Reference(_) | Object::Stream { .. }) => true,
            Some(_) => false,
        };
        if fine {
            return;
        }
        let patch = (map.is_none() && cid_font.at.root.is_some())
            .then(|| Patch { at: cid_font.at.clone(), edits: vec![Edit::Set("CIDToGIDMap", Object::Name("Identity".into()))] });
        self.raise(
            IssueKind::Font,
            "6.2.11.3.2",
            "An embedded CIDFontType2 has no CIDToGIDMap entry that is a stream or the name Identity".into(),
            patch,
        );
    }

    // ── 6.2.11.6: TrueType encodings ──

    /// A non-symbolic TrueType font names MacRomanEncoding or WinAnsiEncoding
    /// and a Differences array of Adobe Glyph List names only; a symbolic one has
    /// no Encoding entry.
    fn true_type_font(&mut self, font: &Node) {
        let flags = self
            .entry(font, "FontDescriptor")
            .and_then(|d| dictionary_of(&d.object).and_then(|d| d.get("Flags")).and_then(|o| o.as_integer()))
            .unwrap_or(0);
        let symbolic = flags & 4 != 0;
        let encoding = self.entry(font, "Encoding");
        if symbolic {
            if encoding.is_some() {
                self.raise(IssueKind::Font, "6.2.11.6", "A symbolic TrueType font has an Encoding entry in its font dictionary".into(), None);
            }
            return;
        }
        let (base, differences) = match &encoding {
            None => (None, None),
            Some(node) => match &node.object {
                Object::Name(name) => (Some(name.clone()), None),
                _ => (Self::name_of(node, "BaseEncoding"), self.entry(node, "Differences")),
            },
        };
        if !matches!(base.as_deref(), Some("MacRomanEncoding" | "WinAnsiEncoding")) {
            self.raise(
                IssueKind::Font,
                "6.2.11.6",
                "A non-symbolic TrueType font has no Encoding or BaseEncoding of MacRomanEncoding or WinAnsiEncoding".into(),
                None,
            );
            return;
        }
        if let Some(Node { object: Object::Array(items), .. }) = differences {
            let unknown = items.iter().filter_map(|item| item.as_name()).any(|name| name != ".notdef" && !in_glyph_list(name));
            if unknown {
                self.raise(
                    IssueKind::Font,
                    "6.2.11.6",
                    "The Differences array of a non-symbolic TrueType font has a glyph name that is not in the Adobe Glyph List".into(),
                    None,
                );
            }
        }
    }
}

/// Whether a CMap program maps a code or a range of codes to a CID above 65535:
/// the last number of each line of a `begincidrange` or `begincidchar` section.
fn cid_above_limit(program: &str) -> bool {
    let mut inside = false;
    for line in program.lines() {
        let mut words = line.split_whitespace();
        match words.clone().last() {
            Some("begincidrange" | "begincidchar") => inside = true,
            Some("endcidrange" | "endcidchar") => inside = false,
            Some(last) if inside => {
                if last.parse::<u64>().is_ok_and(|cid| cid > 65535) && words.next().is_some_and(|w| w.starts_with('<')) {
                    return true;
                }
            },
            _ => {},
        }
    }
    false
}

/// Whether the Adobe Glyph List names the glyph, in full or as `uniXXXX` or
/// `uXXXX..`.
fn in_glyph_list(name: &str) -> bool {
    !name.contains('.') && crate::fonts::character_mapper::glyph_name_to_unicode(name).is_some()
}
