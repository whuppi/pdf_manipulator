//! The rules about what a dictionary holds: output intents, ICC profiles,
//! extended graphics states, halftones, images, forms and colour spaces.

use super::icc;
use super::jpx;
use super::{dictionary_of, number, Devices, Edit, IssueKind, Key, Loc, Node, Patch, Walk};
use crate::object::Object;

/// The rendering intents ISO 32000-1 defines.
const INTENTS: &[&str] = &["RelativeColorimetric", "AbsoluteColorimetric", "Perceptual", "Saturation"];

/// The blend modes ISO 32000-1 defines.
const BLEND_MODES: &[&str] = &[
    "Normal",
    "Compatible",
    "Multiply",
    "Screen",
    "Overlay",
    "Darken",
    "Lighten",
    "ColorDodge",
    "ColorBurn",
    "HardLight",
    "SoftLight",
    "Difference",
    "Exclusion",
    "Hue",
    "Saturation",
    "Color",
    "Luminosity",
];

/// What an extended graphics state does to what is drawn with it.
#[derive(Default)]
pub(super) struct GsInfo {
    /// Whether it makes what is drawn transparent.
    pub transparent: bool,
    /// The overprint flags for stroking and for filling, and the overprint mode.
    pub stroke_overprint: Option<bool>,
    pub fill_overprint: Option<bool>,
    pub overprint_mode: Option<i64>,
}

/// What a colour space leads to.
#[derive(Default, Clone, Copy)]
pub(super) struct Cs {
    pub devices: Devices,
    /// An ICC-based space of four components.
    pub icc_cmyk: bool,
}

fn patch(at: &Loc, edits: Vec<Edit>) -> Option<Patch> {
    at.root.map(|_| Patch { at: at.clone(), edits })
}

impl Walk<'_> {
    // ── 6.1.13: page boundaries ──

    /// A page boundary is at least 3 and at most 14400 units on each side.
    pub(super) fn page_boxes(&mut self, page: &Node) {
        for key in ["MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox"] {
            let Some(rectangle) = self.entry(page, key) else {
                continue;
            };
            let Object::Array(corners) = &rectangle.object else {
                continue;
            };
            let numbers: Vec<f64> = corners.iter().filter_map(|c| number(Some(c))).collect();
            if let [x0, y0, x1, y1] = numbers[..] {
                let (width, height) = ((x1 - x0).abs(), (y1 - y0).abs());
                if width < 3.0 || height < 3.0 || width > 14400.0 || height > 14400.0 {
                    self.raise(
                        IssueKind::File,
                        "6.1.13",
                        format!("The size of the {key} of a page is less than 3 units or more than 14400 units"),
                        None,
                    );
                }
            }
        }
    }

    // ── 6.2.3: output intents ──

    /// Reads the output intents: sets the colour space of the PDF/A one, and
    /// raises what 6.2.3 forbids of them.
    pub(super) fn output_intents(&mut self) {
        let Some(Object::Dictionary(catalog)) = self.document.catalog().ok() else {
            return;
        };
        let root = Node { object: Object::Dictionary(catalog.clone()), at: Loc::default() };
        let Some(list) = catalog.get("OutputIntents").cloned().and_then(|o| self.follow(&o, &root.at, Key::Name("OutputIntents".into()))) else {
            return;
        };
        let Object::Array(items) = list.object.clone() else {
            return;
        };
        let mut profiles: Vec<String> = Vec::new();
        for (index, item) in items.iter().enumerate() {
            let Some(intent) = self.follow(item, &list.at, Key::Index(index)) else {
                continue;
            };
            let subtype = Self::name_of(&intent, "S");
            if let Some(profile) = self.entry(&intent, "DestOutputProfile") {
                if let Some(root) = profile.at.root {
                    profiles.push(format!("{} {}", root.id, root.gen));
                }
                match icc::header(&profile.object) {
                    None => self.raise(
                        IssueKind::Profile,
                        "6.2.3",
                        "The document contains an OutputIntent with an invalid ICC profile".into(),
                        None,
                    ),
                    Some(header) => {
                        if !header.output_profile_allowed() {
                            self.raise(
                                IssueKind::Profile,
                                "6.2.3",
                                format!(
                                    "The ICC profile of an OutputIntent is not an output or monitor profile of a gray, RGB or CMYK space below version 5 (class {}, space {}, version {})",
                                    header.class.trim(),
                                    header.space.trim(),
                                    header.major
                                ),
                                None,
                            );
                        }
                        if subtype.as_deref() == Some("GTS_PDFA1") {
                            self.intent.space = Some(header.space);
                        }
                    },
                }
            }
            if subtype.as_deref() == Some("GTS_PDFX") && Self::has(&intent, "DestOutputProfileRef") {
                self.raise(IssueKind::Profile, "6.2.3", "A PDF/X OutputIntent holds the DestOutputProfileRef key".into(), None);
            }
        }
        profiles.dedup();
        if profiles.len() > 1 {
            self.raise(
                IssueKind::Profile,
                "6.2.3",
                "The OutputIntents refer to different ICC profiles".into(),
                None,
            );
        }
    }

    // ── 6.2.5, 6.2.6, 6.2.10: graphics states and halftones ──

    /// Checks an extended graphics state once and says what it does.
    pub(super) fn graphics_state(&mut self, state: &Node) -> GsInfo {
        let Some(dict) = dictionary_of(&state.object).cloned() else {
            return GsInfo::default();
        };
        let fresh = self.first_visit("gs", state);
        let mut info = GsInfo::default();
        if dict.contains_key("TR") {
            if fresh {
                self.raise(IssueKind::Graphics, "6.2.5", "The ExtGState dictionary contains the TR key".into(), patch(&state.at, vec![Edit::Remove("TR")]));
            }
        }
        if let Some(function) = dict.get("TR2") {
            if function.as_name() != Some("Default") && fresh {
                self.raise(
                    IssueKind::Graphics,
                    "6.2.5",
                    "The ExtGState dictionary contains the TR2 key with a value other than Default".into(),
                    patch(&state.at, vec![Edit::Remove("TR2")]),
                );
            }
        }
        if dict.contains_key("HTP") && fresh {
            self.raise(IssueKind::Graphics, "6.2.5", "The ExtGState dictionary contains the HTP key".into(), patch(&state.at, vec![Edit::Remove("HTP")]));
        }
        if fresh {
            if let Some(halftone) = self.entry(state, "HT") {
                if halftone.object.as_name() != Some("Default") {
                    self.halftone(&halftone, None);
                }
            }
            if let Some(intent) = dict.get("RI").and_then(|o| o.as_name()) {
                if !INTENTS.contains(&intent) {
                    self.raise(
                        IssueKind::Graphics,
                        "6.2.6",
                        format!("The ExtGState dictionary contains the RI key with the value {intent}"),
                        patch(&state.at, vec![Edit::Set("RI", Object::Name("RelativeColorimetric".into()))]),
                    );
                }
            }
            let blend = match dict.get("BM") {
                Some(Object::Array(modes)) => modes.first().and_then(|m| m.as_name()).map(str::to_string),
                Some(other) => other.as_name().map(str::to_string),
                None => None,
            };
            if let Some(mode) = blend.filter(|mode| !BLEND_MODES.contains(&mode.as_str())) {
                self.raise(IssueKind::Graphics, "6.2.10", format!("The ExtGState dictionary contains the blend mode {mode}"), None);
            }
        }
        let alpha = |key: &str| number(dict.get(key)).is_some_and(|v| v < 1.0);
        let blend_changes = match dict.get("BM") {
            Some(Object::Array(modes)) => modes.first().and_then(|m| m.as_name()),
            Some(other) => other.as_name(),
            None => None,
        }
        .is_some_and(|mode| mode != "Normal" && mode != "Compatible");
        let soft_mask = dict.get("SMask").is_some_and(|mask| mask.as_name() != Some("None"));
        info.transparent = alpha("ca") || alpha("CA") || blend_changes || soft_mask;
        // PDF/A-1 allows no transparency at all (6.4).
        if self.part1 && fresh {
            let not_opaque = |key: &str| number(dict.get(key)).is_some_and(|v| (v - 1.0).abs() > 1e-6);
            if soft_mask {
                self.raise(IssueKind::Graphics, "6.4", "An ExtGState dictionary contains an SMask other than None".into(), None);
            }
            if blend_changes {
                self.raise(IssueKind::Graphics, "6.4", "An ExtGState dictionary contains a blend mode other than Normal or Compatible".into(), None);
            }
            if not_opaque("CA") || not_opaque("ca") {
                self.raise(IssueKind::Graphics, "6.4", "An ExtGState dictionary contains a CA or ca value other than 1.0".into(), None);
            }
        }
        let flag = |key: &str| match dict.get(key) {
            Some(Object::Boolean(b)) => Some(*b),
            _ => None,
        };
        info.stroke_overprint = flag("OP");
        info.fill_overprint = flag("op").or(info.stroke_overprint);
        info.overprint_mode = dict.get("OPM").and_then(|o| o.as_integer());
        info
    }

    /// 6.2.5: a halftone is of type 1 or 5, has no name, and has a transfer
    /// function only for a colorant that is not a process colorant.
    fn halftone(&mut self, halftone: &Node, colorant: Option<&str>) {
        let Some(dict) = dictionary_of(&halftone.object).cloned() else {
            return;
        };
        let kind = dict.get("HalftoneType").and_then(|o| o.as_integer());
        if !matches!(kind, Some(1 | 5)) {
            self.raise(IssueKind::Graphics, "6.2.5", "The HalftoneType key has a value other than 1 or 5 in a halftone dictionary".into(), None);
        }
        if dict.contains_key("HalftoneName") {
            self.raise(
                IssueKind::Graphics,
                "6.2.5",
                "A halftone dictionary contains the HalftoneName key".into(),
                patch(&halftone.at, vec![Edit::Remove("HalftoneName")]),
            );
        }
        let has_function = dict.contains_key("TransferFunction");
        let wants_function = match colorant {
            Some("Default") => None,
            Some("Cyan" | "Magenta" | "Yellow" | "Black") | None => Some(false),
            Some(_) => Some(true),
        };
        if let Some(wants) = wants_function {
            if wants != has_function {
                let remove = (!wants).then(|| vec![Edit::Remove("TransferFunction")]).and_then(|edits| patch(&halftone.at, edits));
                self.raise(
                    IssueKind::Graphics,
                    "6.2.5",
                    format!(
                        "The TransferFunction of a halftone dictionary is {} for the colorant {}",
                        if wants { "absent" } else { "present" },
                        colorant.unwrap_or("(none)")
                    ),
                    remove,
                );
            }
        }
        if kind == Some(5) {
            let mut names: Vec<String> = dict.keys().filter(|k| !matches!(k.as_str(), "Type" | "HalftoneType" | "HalftoneName")).cloned().collect();
            names.sort();
            for name in names {
                if let Some(sub) = self.entry(halftone, &name) {
                    self.halftone(&sub, Some(&name));
                }
            }
        }
    }

    // ── 6.2.8, 6.2.6: images ──

    /// Checks an image XObject once and says which colour space it uses.
    pub(super) fn image(&mut self, image: &Node, resources: &Node) -> (Cs, bool) {
        let Some(dict) = dictionary_of(&image.object).cloned() else {
            return (Cs::default(), false);
        };
        let transparent = dict.get("SMask").is_some_and(|m| m.as_name() != Some("None"));
        let mask = matches!(dict.get("ImageMask"), Some(Object::Boolean(true)));
        self.check_image(image);
        let cs = if mask { Cs::default() } else { self.colour_space_entry(image, "ColorSpace", resources) };
        (cs, transparent)
    }

    /// The rules of an image's dictionary and data, once per image.
    pub(super) fn check_image(&mut self, image: &Node) {
        if !self.first_visit("image", image) {
            return;
        }
        let Some(dict) = dictionary_of(&image.object).cloned() else {
            return;
        };
        let mask = matches!(dict.get("ImageMask"), Some(Object::Boolean(true)));
        self.image_dictionary(image, &dict, mask);
        if self.part1 && dict.contains_key("SMask") {
            self.raise(IssueKind::Graphics, "6.4", "An XObject dictionary contains the SMask key".into(), None);
        }
        // PDF/A-1 has no rule of its own for JPEG 2000 data.
        if !self.part1 && dict.get("Filter").map(crate::object::extract_filter_names).unwrap_or_default().iter().any(|f| f == "JPXDecode") {
            self.jpx(image, dict.contains_key("ColorSpace"));
        }
    }

    /// The dictionary rules of an image: 6.2.8 and, for the intent, 6.2.6.
    pub(super) fn image_dictionary(&mut self, image: &Node, dict: &super::Dictionary, mask: bool) {
        let remove = |key: &'static str| patch(&image.at, vec![Edit::Remove(key)]);
        if dict.contains_key("Alternates") {
            self.raise(IssueKind::Graphics, "6.2.8", "An image dictionary contains the Alternates key".into(), remove("Alternates"));
        }
        if dict.contains_key("OPI") {
            self.raise(IssueKind::Graphics, "6.2.8", "An image dictionary contains the OPI key".into(), remove("OPI"));
        }
        if matches!(dict.get("Interpolate"), Some(Object::Boolean(true))) {
            self.raise(
                IssueKind::Graphics,
                "6.2.8",
                "An image dictionary contains the Interpolate key with the value true".into(),
                patch(&image.at, vec![Edit::Set("Interpolate", Object::Boolean(false))]),
            );
        }
        if let Some(bits) = dict.get("BitsPerComponent").and_then(|o| o.as_integer()) {
            let fine = if mask { bits == 1 } else { matches!(bits, 1 | 2 | 4 | 8 | 16) };
            if !fine {
                self.raise(IssueKind::Graphics, "6.2.8", format!("An image dictionary contains the BitsPerComponent value {bits}"), None);
            }
        }
        if let Some(intent) = dict.get("Intent").and_then(|o| o.as_name()) {
            if !INTENTS.contains(&intent) {
                self.raise(
                    IssueKind::Graphics,
                    "6.2.6",
                    format!("An image dictionary contains the Intent key with the value {intent}"),
                    patch(&image.at, vec![Edit::Set("Intent", Object::Name("RelativeColorimetric".into()))]),
                );
            }
        }
    }

    /// 6.2.8.3: what the header of a JPEG 2000 image says.
    fn jpx(&mut self, image: &Node, has_colour_space: bool) {
        let Some(header) = jpx::header(&image.object) else {
            return;
        };
        let say = |walk: &mut Self, message: &str| walk.raise(IssueKind::Image, "6.2.8.3", message.to_string(), None);
        if !matches!(header.channels, Some(1 | 3 | 4)) {
            say(self, "The number of colour channels in the JPEG2000 data is not 1, 3 or 4");
        }
        let approximations = header.colour_specs.iter().filter(|spec| spec.1 == 1).count();
        if !(has_colour_space || header.colour_specs.len() == 1 || approximations == 1) {
            say(self, "The JPEG2000 data has several colour specifications and not exactly one with the value 1 in its APPROX field");
        }
        let spec = header.spec();
        if !has_colour_space && !matches!(spec.map(|s| s.0), Some(1..=3)) {
            say(self, "The METH entry of the colr box of the JPEG2000 data is not 1, 2 or 3");
        }
        if !has_colour_space && spec.and_then(|s| s.2) == Some(19) {
            say(self, "The JPEG2000 data uses the enumerated colour space 19 (CIEJab)");
        }
        let depth_fine = header.bit_depth.is_some_and(|d| (1..=38).contains(&d));
        if header.bpcc || !depth_fine {
            say(self, "The bit depth of the JPEG2000 data is not in the range 1 to 38 or is given by a bpcc box");
        }
    }

    // ── 6.2.9: form XObjects ──

    /// The dictionary rules of a form XObject (or another XObject).
    pub(super) fn form_dictionary(&mut self, xobject: &Node) {
        if !self.first_visit("xobject", xobject) {
            return;
        }
        let Some(dict) = dictionary_of(&xobject.object).cloned() else {
            return;
        };
        if dict.get("Subtype").and_then(|o| o.as_name()) == Some("PS") {
            self.raise(IssueKind::PostScript, "6.2.9", "The document contains a PostScript XObject".into(), None);
        }
        if self.part1 && dict.contains_key("SMask") {
            self.raise(IssueKind::Graphics, "6.4", "An XObject dictionary contains the SMask key".into(), None);
        }
        if dict.contains_key("Ref") {
            self.raise(IssueKind::Reference, "6.2.9", "The document contains a reference XObject".into(), None);
        }
        for key in ["OPI", "PS"] {
            if dict.contains_key(key) {
                self.raise(
                    IssueKind::Graphics,
                    "6.2.9",
                    format!("A form XObject dictionary contains the {key} key"),
                    patch(&xobject.at, vec![Edit::Remove(if key == "OPI" { "OPI" } else { "PS" })]),
                );
            }
        }
        if dict.get("Subtype2").and_then(|o| o.as_name()) == Some("PS") {
            self.raise(
                IssueKind::Graphics,
                "6.2.9",
                "A form XObject dictionary contains the Subtype2 key with the value PS".into(),
                patch(&xobject.at, vec![Edit::Remove("Subtype2")]),
            );
        }
    }

    // ── 6.2.4: colour spaces ──

    /// The colour space the entry `key` of `owner` gives, resolved against `resources`.
    pub(super) fn colour_space_entry(&mut self, owner: &Node, key: &str, resources: &Node) -> Cs {
        match self.entry(owner, key) {
            Some(space) => self.colour_space(&space, resources, 0),
            None => Cs::default(),
        }
    }

    /// The device colour spaces `space` leads to, checking an ICC-based space,
    /// a DeviceN space and a separation the first time they are met.
    pub(super) fn colour_space(&mut self, space: &Node, resources: &Node, depth: usize) -> Cs {
        if depth > 8 {
            return Cs::default();
        }
        let mut cs = Cs::default();
        match &space.object {
            Object::Name(name) => match name.as_str() {
                "DeviceGray" | "G" => cs.devices.gray = true,
                "DeviceRGB" | "RGB" => cs.devices.rgb = true,
                "DeviceCMYK" | "CMYK" => cs.devices.cmyk = true,
                "Pattern" | "CalGray" | "CalRGB" | "Lab" => {},
                named => {
                    if let Some(found) = self.resource(resources, "ColorSpace", named) {
                        if found.object.as_name() != Some(named) {
                            return self.colour_space(&found, resources, depth + 1);
                        }
                    }
                },
            },
            Object::Array(items) => {
                let kind = items.first().and_then(|o| o.as_name()).unwrap_or("").to_string();
                let item = |walk: &mut Self, index: usize| items.get(index).and_then(|o| walk.follow(o, &space.at, Key::Index(index)));
                match kind.as_str() {
                    "ICCBased" => {
                        if let Some(profile) = item(self, 1) {
                            cs.icc_cmyk = dictionary_of(&profile.object).and_then(|d| d.get("N")).and_then(|n| n.as_integer()) == Some(4);
                            if self.first_visit("icc", &profile) {
                                match icc::header(&profile.object) {
                                    Some(header) if header.input_profile_allowed() => {},
                                    _ => self.raise(
                                        IssueKind::Profile,
                                        "6.2.4.2",
                                        "An ICCBased colour space holds a profile that is not an input, display, output or colour-space profile of a gray, RGB, CMYK or Lab space below version 5".into(),
                                        None,
                                    ),
                                }
                            }
                        }
                    },
                    "Indexed" | "I" | "Pattern" => {
                        if let Some(base) = item(self, 1) {
                            cs = self.colour_space(&base, resources, depth + 1);
                        }
                    },
                    "Separation" => {
                        if let Some(name) = items.get(1).and_then(|o| o.as_name()) {
                            self.colorant_name(name, "a Separation");
                        }
                        if let (Some(alternate), Some(tint)) = (item(self, 2), item(self, 3)) {
                            let name = items.get(1).and_then(|o| o.as_name()).unwrap_or("").to_string();
                            let resolved = (self.deep(&alternate.object, 0), self.deep(&tint.object, 0));
                            self.separations.entry(name).or_default().push(resolved);
                            cs = self.colour_space(&alternate, resources, depth + 1);
                        }
                    },
                    "DeviceN" => {
                        if let Some(alternate) = item(self, 2) {
                            cs = self.colour_space(&alternate, resources, depth + 1);
                        }
                        if self.first_visit("devicen", space) {
                            self.device_n(items, space, resources, depth);
                        }
                    },
                    _ => {},
                }
            },
            _ => {},
        }
        cs
    }

    /// 6.1.8: a colorant name is a valid UTF-8 string once its `#` escapes
    /// are decoded. The parser holds each name byte, raw or escaped, as the
    /// character of that value, so the name's bytes are its characters.
    fn colorant_name(&mut self, name: &str, space: &str) {
        if crate::host::name_bytes::text_from_name(name).is_none() {
            self.raise(IssueKind::File, "6.1.8", format!("The colorant name in {space} colour space is not a valid UTF-8 string"), None);
        }
    }

    /// 6.2.4.4: each spot colorant of a DeviceN space is in its Colorants.
    fn device_n(&mut self, items: &[Object], space: &Node, resources: &Node, depth: usize) {
        let names: Vec<String> = match items.get(1).and_then(|o| self.follow(o, &space.at, Key::Index(1))).map(|n| n.object) {
            Some(Object::Array(names)) => names.iter().filter_map(|n| n.as_name().map(str::to_string)).collect(),
            _ => return,
        };
        if self.part1 && names.len() > 8 {
            self.raise(IssueKind::File, "6.1.12", "A DeviceN colour space has more than 8 components".into(), None);
        }
        for name in &names {
            self.colorant_name(name, "a DeviceN");
        }
        let attributes = items.get(4).and_then(|o| self.follow(o, &space.at, Key::Index(4)));
        let mut known: Vec<String> = Vec::new();
        if let Some(attributes) = &attributes {
            if let Some(colorants) = self.entry(attributes, "Colorants") {
                if let Some(dict) = dictionary_of(&colorants.object).cloned() {
                    known.extend(dict.keys().cloned());
                    for (key, value) in dict {
                        if let Some(separation) = self.follow(&value, &colorants.at, Key::Name(key)) {
                            self.colour_space(&separation, resources, depth + 1);
                        }
                    }
                }
            }
            if let Some(process) = self.entry(attributes, "Process") {
                if let Some(Node { object: Object::Array(components), .. }) = self.entry(&process, "Components") {
                    known.extend(components.iter().filter_map(|c| c.as_name().map(str::to_string)));
                }
            }
        }
        let missing: Vec<&String> = names
            .iter()
            .filter(|n| !matches!(n.as_str(), "None" | "Cyan" | "Magenta" | "Yellow" | "Black") && !known.contains(n))
            .collect();
        if !missing.is_empty() {
            self.raise(
                IssueKind::Graphics,
                "6.2.4.4",
                format!("A spot colour of a DeviceN colour space is not defined in its colorants: {}", missing.iter().map(|n| n.as_str()).collect::<Vec<_>>().join(", ")),
                None,
            );
        }
    }

    /// An object with its references replaced by what they refer to, to the depth of a function.
    fn deep(&mut self, object: &Object, depth: usize) -> Object {
        if depth > 6 {
            return Object::Null;
        }
        match object {
            Object::Reference(r) => match self.document.load_object(*r) {
                Ok(loaded) => self.deep(&loaded, depth + 1),
                Err(_) => Object::Null,
            },
            Object::Array(items) => Object::Array(items.iter().map(|i| self.deep(i, depth + 1)).collect()),
            Object::Dictionary(d) => Object::Dictionary(d.iter().map(|(k, v)| (k.clone(), self.deep(v, depth + 1))).collect()),
            Object::Stream { dict, body } => {
                let dict = dict.iter().map(|(k, v)| (k.clone(), self.deep(v, depth + 1))).collect();
                Object::Stream { dict, body: body.clone() }
            },
            other => other.clone(),
        }
    }

    /// 6.2.4.4: every use of a separation name has the same alternate space and tint transform.
    pub(super) fn separations(&mut self) {
        let mut names: Vec<String> = self.separations.keys().cloned().collect();
        names.sort();
        for name in names {
            let uses = &self.separations[&name];
            let first = &uses[0];
            if uses.iter().any(|other| other.0 != first.0 || !same_function(&other.1, &first.1)) {
                self.raise(
                    IssueKind::Graphics,
                    "6.2.4.4",
                    format!("The Separation arrays named {name} do not have the same alternate space and tint transform"),
                    None,
                );
            }
        }
    }

    /// The entry `name` of the category `category` (`ExtGState`, `ColorSpace`,
    /// `XObject`, `Font`, `Pattern`, `Shading`, `Properties`) of `resources`.
    pub(super) fn resource(&mut self, resources: &Node, category: &str, name: &str) -> Option<Node> {
        let table = self.entry(resources, category)?;
        self.entry(&table, name)
    }
}

/// Whether two tint transforms are the same function: streams are the same
/// when their dictionaries and their bodies are.
fn same_function(a: &Object, b: &Object) -> bool {
    match (a, b) {
        (Object::Stream { dict: da, body: ba }, Object::Stream { dict: db, body: bb }) => {
            da == db && stream_bytes(ba) == stream_bytes(bb)
        },
        _ => a == b,
    }
}

fn stream_bytes(body: &crate::object::StreamBody) -> Option<Vec<u8>> {
    use std::io::Read;
    let mut bytes = Vec::new();
    body.owned_reader().ok()?.take(1 << 20).read_to_end(&mut bytes).ok()?;
    Some(bytes)
}
