//! The rules about the glyphs a text-showing operator selects (ISO 19005-2,
//! 6.2.11): that the embedded program defines each (6.2.11.4.1), that the
//! width the font dictionary gives agrees with the program's (6.2.11.5), and
//! that none is the `.notdef` glyph (6.2.11.8).
//!
//! The font is read by the engine's own font loader (`FontInfo`), which
//! decodes the embedded program once, and the program by `ttf-parser`, the
//! parser the engine reads TrueType and CFF programs with. A glyph is looked up
//! the first time a code is shown and remembered, so a program is parsed per
//! distinct code and never held beyond the budget of the font cache.

use std::cell::RefCell;
use std::collections::HashMap;
use std::io::Read;
use std::rc::Rc;

use ttf_parser::{Face, GlyphId, PlatformId};

use super::{dictionary_of, IssueKind, Node, Walk};
use crate::fonts::{CIDToGIDMap, Encoding, FontInfo};
use crate::object::Object;

/// The largest difference between two widths, in thousandths of text space,
/// that the profile still calls the same.
const WIDTH_TOLERANCE: f64 = 1.0;

/// The most bytes of a CIDSet read: one bit for each of the 65536 CIDs.
const CID_SET_BYTES: u64 = 8192;

/// The CIDs a CID font program holds a glyph for.
fn cids_of(face: &Face, info: &FontInfo) -> Vec<u16> {
    if face.tables().glyf.is_none() {
        return match &info.cff_cid_to_gid {
            Some(map) => map.keys().copied().filter(|cid| *cid != 0).collect(),
            None => (1..face.number_of_glyphs()).collect(),
        };
    }
    let outlined = |gid: u16| face.glyph_bounding_box(GlyphId(gid)).is_some();
    match &info.cid_to_gid_map {
        Some(CIDToGIDMap::Explicit(map)) => map.iter().enumerate().filter(|(_, gid)| **gid != 0 && outlined(**gid)).map(|(cid, _)| cid as u16).collect(),
        _ => (1..face.number_of_glyphs()).filter(|gid| outlined(*gid)).collect(),
    }
}

/// What a font program holds for one code.
#[derive(Clone, Copy)]
pub(super) struct Glyph {
    /// The program defines the glyph.
    present: bool,
    /// The glyph is `.notdef`.
    notdef: bool,
    /// The advance the program gives, in thousandths of text space.
    width: Option<f64>,
}

/// An embedded font as the glyph rules read it.
pub(crate) struct FontModel {
    name: String,
    info: FontInfo,
    composite: bool,
    /// Whether the font dictionary has an `Encoding` entry.
    has_encoding: bool,
    /// For a Type 3 font, the width each glyph procedure declares by code.
    type3: Option<HashMap<u32, f64>>,
    glyphs: RefCell<HashMap<u32, Option<Glyph>>>,
    /// The bytes of the program, for the cache budget.
    pub bytes: usize,
}

impl FontModel {
    fn glyph(&self, code: u32) -> Option<Glyph> {
        if let Some(found) = self.glyphs.borrow().get(&code) {
            return *found;
        }
        let computed = self.compute(code);
        self.glyphs.borrow_mut().insert(code, computed);
        computed
    }

    fn compute(&self, code: u32) -> Option<Glyph> {
        if let Some(declared) = &self.type3 {
            return declared.get(&code).map(|width| Glyph { present: true, notdef: false, width: Some(*width) });
        }
        let data = self.info.embedded_font_data.as_ref()?;
        let face = Face::parse(data, 0).ok()?;
        let units = f64::from(face.units_per_em()).max(1.0);
        let truetype = face.tables().glyf.is_some();
        let (gid, present) = if self.composite {
            let gid = self.cid_gid(&face, code as u16);
            let present = gid.is_some_and(|g| {
                if truetype {
                    g < face.number_of_glyphs() && (g == 0 || face.glyph_bounding_box(GlyphId(g)).is_some())
                } else {
                    g < face.number_of_glyphs()
                }
            });
            (gid, present)
        } else {
            let gid = if truetype { self.truetype_gid(&face, code as u8) } else { self.cff_gid(&face, code as u8) };
            // A glyph with no outline is a space only when its character is one;
            // a symbolic font names no character to tell by.
            let symbolic = self.info.flags.is_some_and(|f| f & 4 != 0);
            let blank_fine = symbolic || self.encoded_char(code as u8).unwrap_or(char::from(code as u8)).is_whitespace();
            let present = gid.is_some_and(|g| g != 0 && (!truetype || blank_fine || face.glyph_bounding_box(GlyphId(g)).is_some()));
            (gid, present)
        };
        let width = gid.and_then(|g| {
            let advance = if truetype {
                face.glyph_hor_advance(GlyphId(g))
            } else {
                face.tables().cff.as_ref().and_then(|cff| cff.glyph_width(GlyphId(g)))
            };
            advance.map(|a| f64::from(a) * 1000.0 / units)
        });
        let notdef = if self.composite { gid == Some(0) } else { gid.is_none() || gid == Some(0) };
        Some(Glyph { present, notdef, width })
    }

    /// The glyph a CID of a CIDFont leads to.
    fn cid_gid(&self, face: &Face, cid: u16) -> Option<u16> {
        if face.tables().glyf.is_some() {
            return Some(match &self.info.cid_to_gid_map {
                Some(map) => map.get_gid(cid),
                None => cid,
            });
        }
        match &self.info.cff_cid_to_gid {
            Some(map) => map.get(&cid).copied(),
            None => Some(cid),
        }
    }

    /// The character a code of a simple font stands for in its encoding.
    fn encoded_char(&self, code: u8) -> Option<char> {
        match &self.info.encoding {
            Encoding::Standard(name) => crate::fonts::font_dict::standard_encoding_lookup(name, code).and_then(|s| s.chars().next()),
            Encoding::Custom(map) => map.get(&code).copied(),
            Encoding::Identity => None,
        }
    }

    /// The glyph of a simple TrueType font for a code: through the Unicode
    /// cmap when the font is non-symbolic and has an encoding, through the
    /// symbol or Macintosh cmap otherwise.
    fn truetype_gid(&self, face: &Face, code: u8) -> Option<u16> {
        let cmap = face.tables().cmap?;
        let find = |platform: PlatformId, encoding: u16| cmap.subtables.into_iter().find(|s| s.platform_id == platform && s.encoding_id == encoding);
        let symbolic = self.info.flags.is_some_and(|f| f & 4 != 0);
        if !symbolic {
            let ch = self.encoded_char(code).unwrap_or(char::from(code));
            return match find(PlatformId::Windows, 1) {
                Some(sub) => sub.glyph_index(u32::from(ch)).map(|g| g.0),
                None => find(PlatformId::Macintosh, 0).and_then(|sub| sub.glyph_index(u32::from(code))).map(|g| g.0),
            };
        }
        for (platform, encoding) in [(PlatformId::Windows, 0), (PlatformId::Macintosh, 0), (PlatformId::Windows, 1)] {
            if let Some(sub) = find(platform, encoding) {
                for c in [u32::from(code), 0xF000 | u32::from(code)] {
                    if let Some(g) = sub.glyph_index(c) {
                        return Some(g.0);
                    }
                }
            }
        }
        None
    }

    /// The glyph of a simple CFF font for a code: by the name a Differences
    /// array gives, by the character its encoding gives, or through the
    /// encoding the program holds when the font names none.
    fn cff_gid(&self, face: &Face, code: u8) -> Option<u16> {
        let cff = face.tables().cff.as_ref()?;
        if let Some(name) = self.info.diff_glyph_names.get(&code) {
            return cff.glyph_index_by_name(name).map(|g| g.0);
        }
        if self.has_encoding {
            let wanted = self.encoded_char(code)?;
            return (1..cff.number_of_glyphs()).find(|gid| {
                cff.glyph_name(GlyphId(*gid)).and_then(crate::fonts::font_dict::glyph_name_to_unicode) == Some(wanted)
            });
        }
        cff.glyph_index(code).map(|g| g.0)
    }

    /// The name of the glyph a code of a simple font shows: by a Differences
    /// array, or by the encoding of an embedded CFF program.
    fn glyph_name(&self, code: u32) -> Option<String> {
        if self.composite {
            return None;
        }
        let code = u8::try_from(code).ok()?;
        if let Some(name) = self.info.diff_glyph_names.get(&code) {
            return Some(name.clone());
        }
        let data = self.info.embedded_font_data.as_ref()?;
        let face = Face::parse(data, 0).ok()?;
        let gid = self.cff_gid(&face, code)?;
        face.tables().cff.as_ref()?.glyph_name(GlyphId(gid)).map(str::to_string)
    }

    /// The width the font dictionary gives for a code, in thousandths of text
    /// space.
    fn dictionary_width(&self, code: u32) -> Option<f64> {
        if self.composite {
            let cid = code as u16;
            return self
                .info
                .cid_widths
                .as_ref()
                .and_then(|w| w.get(&cid).copied())
                .or_else(|| self.info.has_explicit_dw.then_some(self.info.cid_default_width))
                .map(f64::from);
        }
        let first = self.info.first_char?;
        let widths = self.info.widths.as_ref()?;
        code.checked_sub(first).and_then(|i| widths.get(i as usize)).map(|w| f64::from(*w))
    }
}

/// A font the page content shows (PDF/A-1): its dictionary and the codes shown.
pub(crate) struct Rendered {
    node: Node,
    /// The codes a simple font shows.
    codes: std::collections::BTreeSet<u32>,
}

/// Whether a font name carries the tag of a subset: six capitals and a plus.
fn subset_tagged(name: &str) -> bool {
    let bytes = name.as_bytes();
    bytes.len() > 7 && bytes[..6].iter().all(u8::is_ascii_uppercase) && bytes[6] == b'+'
}

impl Walk<'_> {
    /// Notes that the content shows `strings` with the font `node` and a
    /// rendering mode other than 3.
    pub(super) fn note_rendered<'t>(&mut self, node: &Node, strings: impl Iterator<Item = &'t [u8]>) {
        let Some(root) = node.at.root.filter(|_| node.at.path.is_empty()) else {
            return;
        };
        let composite = Self::name_of(node, "Subtype").as_deref() == Some("Type0");
        let entry = self.rendered.entry(root.id).or_insert_with(|| Rendered { node: node.clone(), codes: Default::default() });
        if !composite {
            for text in strings {
                entry.codes.extend(text.iter().map(|byte| u32::from(*byte)));
            }
        }
    }

    /// 6.3.3.2 and 6.3.5 of PDF/A-1, which hold only for a font the content
    /// renders: an embedded CIDFontType2 has a CIDToGIDMap, and the `CharSet`
    /// or `CIDSet` of an embedded subset lists the glyphs the content shows.
    pub(super) fn part1_font_listings(&mut self) {
        let mut ids: Vec<u32> = self.rendered.keys().copied().collect();
        ids.sort_unstable();
        for id in ids {
            let Some(rendered) = self.rendered.remove(&id) else {
                continue;
            };
            let font = rendered.node.clone();
            match Self::name_of(&font, "Subtype").as_deref() {
                Some("Type0") => {
                    let descendant = self.entry(&font, "DescendantFonts").and_then(|list| match &list.object {
                        Object::Array(items) => items.first().cloned().and_then(|item| self.follow(&item, &list.at, super::Key::Index(0))),
                        _ => None,
                    });
                    if let Some(descendant) = descendant {
                        self.cid_to_gid_map(&descendant);
                        self.part1_listing(&descendant, &rendered, None);
                        // A CIDSet lists every glyph of the program, as the profile reads it.
                        self.subset_listings(&font);
                    }
                },
                Some("Type1" | "MMType1") => {
                    let model = self.font_model(&font);
                    self.part1_listing(&font, &rendered, model.as_deref());
                },
                _ => {},
            }
        }
    }

    /// 6.3.5: a subset's `CharSet` (Type 1) or `CIDSet` (CIDFont) is there and
    /// lists the glyphs the content shows.
    fn part1_listing(&mut self, carrier: &Node, rendered: &Rendered, model: Option<&FontModel>) {
        let composite = model.is_none() && Self::name_of(&rendered.node, "Subtype").as_deref() == Some("Type0");
        let Some(descriptor) = self.entry(carrier, "FontDescriptor") else {
            return;
        };
        let Some(dict) = dictionary_of(&descriptor.object) else {
            return;
        };
        let name = dict.get("FontName").and_then(|o| o.as_name()).map(str::to_string).or_else(|| Self::name_of(carrier, "BaseFont")).unwrap_or_default();
        let embedded = ["FontFile", "FontFile2", "FontFile3"].iter().any(|key| dict.contains_key(*key));
        if !subset_tagged(&name) || !embedded {
            return;
        }
        let key: &'static str = if composite { "CIDSet" } else { "CharSet" };
        let Some(listing) = self.entry(&descriptor, key) else {
            self.raise(IssueKind::Font, "6.3.5", format!("The font descriptor of the subset {name} has no {key}"), None);
            return;
        };
        if composite {
            return;
        }
        let Object::String(text) = &listing.object else {
            return;
        };
        let listed: std::collections::HashSet<String> = String::from_utf8_lossy(text).split('/').map(|n| n.trim().to_string()).filter(|n| !n.is_empty()).collect();
        let Some(model) = model else {
            return;
        };
        if !rendered.codes.iter().filter_map(|code| model.glyph_name(*code)).filter(|n| n != ".notdef").all(|n| listed.contains(&n)) {
            self.raise(IssueKind::Font, "6.3.5", format!("The CharSet string does not list all the glyphs the content shows of the subset {name}"), None);
        }
    }

    /// 6.2.11.4.2: the `CharSet` of an embedded subset Type 1 font lists every
    /// glyph the program holds, and the `CIDSet` of an embedded subset CID font
    /// every CID. Both keys are optional in PDF/A-2, so a list that falls short
    /// is fixed by removing it.
    pub(super) fn subset_listings(&mut self, font: &Node) {
        let composite = match Self::name_of(font, "Subtype").as_deref() {
            Some("Type1" | "MMType1") => false,
            Some("Type0") => true,
            _ => return,
        };
        let carrier = if composite {
            let Some(list) = self.entry(font, "DescendantFonts") else {
                return;
            };
            let Object::Array(items) = &list.object else {
                return;
            };
            let Some(first) = items.first().cloned() else {
                return;
            };
            match self.follow(&first, &list.at, super::Key::Index(0)) {
                Some(node) => node,
                None => return,
            }
        } else {
            font.clone()
        };
        let Some(descriptor) = self.entry(&carrier, "FontDescriptor") else {
            return;
        };
        let Some(dict) = dictionary_of(&descriptor.object) else {
            return;
        };
        let key: &'static str = if composite { "CIDSet" } else { "CharSet" };
        if !dict.contains_key(key) {
            return;
        }
        let name = dict.get("FontName").and_then(|o| o.as_name()).map(str::to_string).or_else(|| Self::name_of(&carrier, "BaseFont")).unwrap_or_default();
        if !subset_tagged(&name) {
            return;
        }
        let Some(listing) = self.entry(&descriptor, key) else {
            return;
        };
        let Ok(info) = FontInfo::from_dict(&font.object, self.document) else {
            return;
        };
        let Some(data) = info.embedded_font_data.clone() else {
            return;
        };
        let Ok(face) = Face::parse(&data, 0) else {
            return;
        };
        let complete = if composite {
            let mut bytes = Vec::new();
            if let Ok(reader) = crate::host::content::parts::decoded_reader(&listing.object) {
                reader.take(CID_SET_BYTES).read_to_end(&mut bytes).ok();
            }
            let listed = |cid: u16| bytes.get(usize::from(cid) / 8).is_some_and(|b| b & (0x80 >> (cid % 8)) != 0);
            cids_of(&face, &info).into_iter().all(listed)
        } else {
            let listed: std::collections::HashSet<String> = match &listing.object {
                Object::String(text) => String::from_utf8_lossy(text).split('/').map(|n| n.trim().to_string()).filter(|n| !n.is_empty()).collect(),
                _ => return,
            };
            match face.tables().cff.as_ref() {
                Some(cff) => (1..cff.number_of_glyphs()).filter_map(|g| cff.glyph_name(GlyphId(g))).all(|n| listed.contains(n)),
                None => return,
            }
        };
        if !complete {
            let what = if composite { "CIDSet stream does not identify all the CIDs" } else { "CharSet string does not list all the glyphs" };
            self.raise(
                IssueKind::Font,
                "6.2.11.4.2",
                format!("The {what} of the embedded font program of {name}"),
                descriptor.at.root.filter(|_| !self.part1).map(|_| super::Patch { at: descriptor.at.clone(), edits: vec![super::Edit::Remove(key)] }),
            );
        }
    }

    /// The glyph model of the font `node`, or `None` when the glyph rules do
    /// not read it: a font with no embedded program, a Type 3 font, a program
    /// of the Type 1 kind, and a composite font whose codes are not CIDs.
    ///
    /// The answer is kept by the font's object number, a `None` as well: a
    /// font of no embedded program is asked about at every `Tf` of the
    /// document, and its dictionary is read once.
    pub(super) fn font_model(&mut self, node: &Node) -> Option<Rc<FontModel>> {
        let key = node.at.root.filter(|_| node.at.path.is_empty()).map(|r| r.id);
        if let Some(found) = key.and_then(|k| self.models.get(&k)) {
            return found.clone();
        }
        let built = self.build_font_model(node);
        if let Some(key) = key {
            self.keep_model(key, built.clone());
        }
        built
    }

    fn build_font_model(&mut self, node: &Node) -> Option<Rc<FontModel>> {
        let dict = dictionary_of(&node.object)?;
        let composite = match dict.get("Subtype").and_then(|o| o.as_name()) {
            Some("Type0") => true,
            Some("Type1" | "MMType1" | "TrueType") => false,
            Some("Type3") => return self.type3_model(node),
            _ => return None,
        };
        let identity = dict.get("Encoding").and_then(|o| o.as_name()).is_some_and(|n| matches!(n, "Identity-H" | "Identity-V"));
        if composite && !identity {
            return None;
        }
        let has_encoding = dict.contains_key("Encoding");
        let info = FontInfo::from_dict(&node.object, self.document).ok()?;
        let bytes = info.embedded_font_data.as_ref()?.len();
        if let Some(CIDToGIDMap::Explicit(map)) = &info.cid_to_gid_map {
            if map.is_empty() {
                return None;
            }
        }
        let model = Rc::new(FontModel {
            name: info.base_font.clone(),
            info,
            composite,
            has_encoding,
            type3: None,
            glyphs: RefCell::new(HashMap::new()),
            bytes,
        });
        Some(model)
    }

    /// The model of a Type 3 font: the width each glyph procedure declares in
    /// its `d0` or `d1` operator, in glyph space, as the font's `Widths` give it.
    fn type3_model(&mut self, node: &Node) -> Option<Rc<FontModel>> {
        let info = FontInfo::from_dict(&node.object, self.document).ok()?;
        let procedures = self.entry(node, "CharProcs")?;
        let mut declared = HashMap::new();
        let mut codes: Vec<(u8, String)> = info.diff_glyph_names.iter().map(|(c, n)| (*c, n.clone())).collect();
        codes.sort();
        for (code, name) in codes {
            let Some(procedure) = self.entry(&procedures, &name) else {
                continue;
            };
            let Some(reference) = procedure.at.root.filter(|_| procedure.at.path.is_empty()) else {
                continue;
            };
            let Ok(mut operators) = self.document.form_operators(reference) else {
                continue;
            };
            if let Some(Ok(crate::content::operators::Operator::Other { name, operands })) = operators.next() {
                if matches!(name.as_str(), "d0" | "d1") {
                    if let Some(width) = super::number(operands.first()) {
                        declared.insert(u32::from(code), width);
                    }
                }
            }
        }
        let model = Rc::new(FontModel {
            name: info.base_font.clone(),
            info,
            composite: false,
            has_encoding: true,
            type3: Some(declared),
            glyphs: RefCell::new(HashMap::new()),
            bytes: 0,
        });
        Some(model)
    }

    /// Keeps `model` (or that the font has none) for the next time the font
    /// is selected, forgetting the oldest ones once the programs held pass the
    /// budget of the machine's font cache; a model above the budget is not kept.
    fn keep_model(&mut self, key: u32, model: Option<Rc<FontModel>>) {
        let budget = crate::host::font_budget::MACHINE_FONT_BYTES;
        let bytes = model.as_ref().map_or(0, |m| m.bytes);
        if bytes > budget {
            return;
        }
        while self.model_bytes + bytes > budget {
            let Some(oldest) = self.model_order.pop_front() else {
                break;
            };
            if let Some(gone) = self.models.remove(&oldest) {
                self.model_bytes -= gone.map_or(0, |m| m.bytes);
            }
        }
        self.model_bytes += bytes;
        self.model_order.push_back(key);
        self.models.insert(key, model);
    }

    /// The glyph rules for the text a text-showing operator shows with `model`.
    pub(super) fn show_text(&mut self, model: &FontModel, text: &[u8], render: u8) {
        let codes: Vec<u32> = if model.composite {
            text.chunks_exact(2).map(|pair| u32::from(u16::from_be_bytes([pair[0], pair[1]]))).collect()
        } else {
            text.iter().map(|b| u32::from(*b)).collect()
        };
        for code in codes {
            let Some(glyph) = model.glyph(code) else {
                continue;
            };
            let name = &model.name;
            if glyph.notdef {
                self.raise(
                    IssueKind::Font,
                    "6.2.11.8",
                    format!("A text showing operator refers to the .notdef glyph of the font {name} with the code {code}"),
                    None,
                );
            }
            if render == 3 {
                continue;
            }
            if !glyph.present {
                self.raise(
                    IssueKind::Font,
                    "6.2.11.4.1",
                    format!("The embedded font {name} does not define the glyph of the code {code}, which is rendered"),
                    None,
                );
            }
            if let (Some(program), Some(dictionary)) = (glyph.width, model.dictionary_width(code)) {
                if (program - dictionary).abs() > WIDTH_TOLERANCE {
                    self.raise(
                        IssueKind::Font,
                        "6.2.11.5",
                        format!("The width {dictionary} of the code {code} in the dictionary of the font {name} is not the width {program} of its embedded program"),
                        None,
                    );
                }
            }
        }
    }
}
