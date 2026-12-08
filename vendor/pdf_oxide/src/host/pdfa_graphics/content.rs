//! The walk over what a page draws: its content, the forms, patterns, shadings
//! and glyph procedures that content draws with, and the appearance streams
//! of its annotations.

use super::dicts::Cs;
use super::{dictionary_of, Devices, Edit, IssueKind, Key, Loc, Node, Patch, Walk};
use crate::content::operators::Operator;
use crate::error::Result;
use crate::host::file_facts::Recording;
use crate::object::Object;

/// The deepest nesting of forms, patterns and glyph procedures followed.
const DEPTH: usize = 16;

/// The operators ISO 32000-1 defines (Table 51), by the name they are written with.
const DEFINED: &[&str] = &[
    "b", "B", "b*", "B*", "BDC", "BI", "BMC", "BT", "BX", "c", "cm", "CS", "cs", "d", "d0", "d1", "Do", "DP", "EI", "EMC", "ET", "EX", "f", "F",
    "f*", "G", "g", "gs", "h", "i", "ID", "j", "J", "K", "k", "l", "m", "M", "MP", "n", "q", "Q", "re", "RG", "rg", "ri", "s", "S", "SC", "sc",
    "SCN", "scn", "sh", "T*", "Tc", "Td", "TD", "Tf", "Tj", "TJ", "TL", "Tm", "Tr", "Ts", "Tw", "Tz", "v", "w", "W", "W*", "y", "'", "\"",
];

const INTENTS: &[&str] = &["RelativeColorimetric", "AbsoluteColorimetric", "Perceptual", "Saturation"];

/// What a content stream is drawn with.
#[derive(Clone)]
pub(super) struct Ctx {
    /// The resources of the stream.
    pub resources: Node,
    /// The resources of what draws it, when the stream has none of its own.
    pub parent: Option<Node>,
    /// The default colour spaces the resources define.
    pub defaults: Devices,
    /// Whether colours set here are ignored (a glyph procedure that starts with `d1`).
    pub uncoloured: bool,
    pub depth: usize,
    /// The change that gives a page the resources it draws with, when it
    /// inherits them.
    pub fix: Option<Patch>,
    /// Where the stream is, for messages.
    pub place: &'static str,
}

/// The graphics state the walk follows.
#[derive(Clone, Default)]
struct GState {
    /// The fill and stroke colour spaces; `None` is the initial DeviceGray.
    fill: Option<Cs>,
    stroke: Option<Cs>,
    render: u8,
    fill_overprint: bool,
    stroke_overprint: bool,
    overprint_mode: i64,
    /// The font the text is shown with, when the glyph rules read it.
    font: Option<std::rc::Rc<super::glyphs::FontModel>>,
    /// The font dictionary the text is shown with.
    font_node: Option<std::rc::Rc<Node>>,
}

/// Walks every page of the document.
pub(super) fn pages(walk: &mut Walk) -> Result<()> {
    walk.output_intents();
    // One walk of the page tree: asking for each page's reference walks it again.
    let references = walk.document.all_page_refs_cancellable(walk.cancel)?;
    for (index, reference) in references.into_iter().enumerate() {
        walk.cancel.check()?;
        walk.page(index, reference)?;
    }
    walk.separations();
    walk.part1_font_listings();
    Ok(())
}

fn defaults_of(walk: &mut Walk, resources: &Node) -> Devices {
    let mut defaults = Devices::default();
    if let Some(spaces) = walk.entry(resources, "ColorSpace") {
        if let Some(dict) = dictionary_of(&spaces.object) {
            defaults.gray = dict.contains_key("DefaultGray");
            defaults.rgb = dict.contains_key("DefaultRGB");
            defaults.cmyk = dict.contains_key("DefaultCMYK");
        }
    }
    defaults
}

impl Walk<'_> {
    fn page(&mut self, index: usize, reference: crate::object::ObjectRef) -> Result<()> {
        let Ok(page_object) = self.document.get_page(index) else {
            return Ok(());
        };
        let at = Loc { root: Some(reference), path: Vec::new() };
        let page = Node { object: page_object, at };
        self.transparent = false;
        self.page_boxes(&page);
        let resources = self.entry(&page, "Resources").unwrap_or(Node { object: Object::Dictionary(Default::default()), at: Loc::default() });
        self.resource_dictionaries(&resources);
        // The page tree hands its resources down to a page that has none; the
        // page draws with them, which 6.2.2 forbids like any inherited resources.
        let inherits = at_root_lacks(self, &page, "Resources");
        let ctx = Ctx {
            defaults: defaults_of(self, &resources),
            resources: if inherits { empty_resources() } else { resources.clone() },
            parent: inherits.then(|| resources.clone()),
            uncoloured: false,
            depth: 0,
            fix: inherits.then(|| inherited_resources_patch(&page, &resources)).flatten(),
            place: "the page",
        };
        if let Ok(operators) = self.document.page_operators_as::<Recording>(index) {
            let operators = operators.with_cancel(self.cancel.clone());
            self.run(operators, &ctx, GState::default())?;
        }
        self.annotations(&page, &resources)?;
        let group = self.entry(&page, "Group");
        if self.part1 && group.as_ref().is_some_and(|g| Self::name_of(g, "S").as_deref() == Some("Transparency")) {
            self.raise(IssueKind::Graphics, "6.4", "A page has a Group entry of the type Transparency".into(), None);
        }
        let group_space = group.as_ref().and_then(|g| self.entry(g, "CS"));
        if self.transparent {
            if let Some(space) = &group_space {
                let cs = self.colour_space(space, &resources, 0);
                self.use_devices(cs.devices, ctx.defaults, "the blending colour space of the page");
            }
            if self.intent.space.is_none() && group_space.is_none() {
                self.raise(
                    IssueKind::MissingIntent,
                    "6.2.10",
                    "A page contains transparency, has no blending colour space in its Group entry, and the document has no PDF/A output intent".into(),
                    None,
                );
            }
        }
        Ok(())
    }

    /// The dictionary rules of what the resources hold: graphics states,
    /// colour spaces and XObjects.
    fn resource_dictionaries(&mut self, resources: &Node) {
        for (category, kind) in [("ExtGState", 0), ("ColorSpace", 1), ("XObject", 2), ("Font", 3)] {
            let Some(table) = self.entry(resources, category) else {
                continue;
            };
            let Some(dict) = dictionary_of(&table.object).cloned() else {
                continue;
            };
            // PDF/A-1 judges the XObjects a content stream draws, not the ones a
            // resource dictionary merely lists.
            if self.part1 && kind == 2 {
                continue;
            }
            let mut names: Vec<String> = dict.keys().cloned().collect();
            names.sort();
            for name in names {
                let Some(entry) = self.entry(&table, &name) else {
                    continue;
                };
                match kind {
                    0 => {
                        self.graphics_state(&entry);
                    },
                    1 => {
                        self.colour_space(&entry, resources, 0);
                    },
                    3 => self.font_dictionary(&entry),
                    _ => match Self::name_of(&entry, "Subtype").as_deref() {
                        Some("Image") => self.check_image(&entry),
                        _ => self.form_dictionary(&entry),
                    },
                }
            }
        }
    }

    /// Notes that device colour spaces are used, and raises what the output
    /// intent and the default colour spaces do not cover.
    pub(super) fn use_devices(&mut self, devices: Devices, defaults: Devices, place: &str) {
        let space = self.intent.space.clone();
        let described = space.as_deref().map_or("the document has no PDF/A output intent".to_string(), |s| {
            format!("the PDF/A output intent has a {} profile", s.trim())
        });
        let checks = [
            ("DeviceGray", devices.gray && !defaults.gray && space.is_none(), "6.2.4.3"),
            ("DeviceRGB", devices.rgb && !defaults.rgb && space.as_deref() != Some("RGB "), "6.2.4.3"),
            ("DeviceCMYK", devices.cmyk && !defaults.cmyk && space.as_deref() != Some("CMYK"), "6.2.4.3"),
        ];
        for (name, bad, clause) in checks {
            if bad {
                self.raise_device(name, clause, format!("{name} is used in {place}, and {described}"));
            }
        }
    }

    /// The resource `name` of `category` for the stream of `ctx`: its own, or
    /// the one it inherits, which 6.2.2 forbids.
    fn lookup(&mut self, ctx: &Ctx, category: &str, name: &str) -> Option<Node> {
        if let Some(found) = self.resource(&ctx.resources, category, name) {
            return Some(found);
        }
        let parent = ctx.parent.clone()?;
        let found = self.resource(&parent, category, name)?;
        self.raise(
            IssueKind::Graphics,
            "6.2.2",
            format!("The content stream of {} uses the {category} resource {name}, which only the resources it inherits define", ctx.place),
            ctx.fix.clone(),
        );
        Some(found)
    }

    /// Runs the operators of one content stream.
    fn run<I>(&mut self, operators: I, ctx: &Ctx, initial: GState) -> Result<()>
    where
        I: Iterator<Item = Result<Operator>>,
    {
        let mut state = initial;
        let mut stack: Vec<GState> = Vec::new();
        let mut first = true;
        let mut operators = operators;
        loop {
            // What the lexer notes of the bytes of the next operator.
            let next = operators.next();
            for found in crate::host::pdfa_file::lexical_issues(crate::host::file_facts::take(), "a content stream", self.part1) {
                self.raise(IssueKind::File, found.clause, found.message, None);
            }
            let Some(operator) = next else {
                break;
            };
            let Ok(operator) = operator else {
                self.cancel.check()?;
                continue;
            };
            let at_start = std::mem::replace(&mut first, false);
            let mut ctx_local;
            let mut ctx = ctx;
            if at_start {
                if let Operator::Other { name, .. } = &operator {
                    if name == "d1" {
                        ctx_local = ctx.clone();
                        ctx_local.uncoloured = true;
                        ctx = &ctx_local;
                    }
                }
            }
            match operator {
                Operator::SaveState => {
                    stack.push(state.clone());
                    if self.part1 && stack.len() > 28 {
                        self.raise(IssueKind::File, "6.1.12", "The graphics state nests deeper than 28 levels of q and Q".into(), None);
                    }
                },
                Operator::RestoreState => {
                    if let Some(saved) = stack.pop() {
                        state = saved;
                    }
                },
                Operator::SetFillGray { .. } => self.set_colour(ctx, &mut state, true, devices(true, false, false)),
                Operator::SetStrokeGray { .. } => self.set_colour(ctx, &mut state, false, devices(true, false, false)),
                Operator::SetFillRgb { .. } => self.set_colour(ctx, &mut state, true, devices(false, true, false)),
                Operator::SetStrokeRgb { .. } => self.set_colour(ctx, &mut state, false, devices(false, true, false)),
                Operator::SetFillCmyk { .. } => self.set_colour(ctx, &mut state, true, devices(false, false, true)),
                Operator::SetStrokeCmyk { .. } => self.set_colour(ctx, &mut state, false, devices(false, false, true)),
                Operator::SetFillColorSpace { name } => {
                    let cs = self.named_colour_space(ctx, &name);
                    self.set_space(ctx, &mut state, true, cs);
                },
                Operator::SetStrokeColorSpace { name } => {
                    let cs = self.named_colour_space(ctx, &name);
                    self.set_space(ctx, &mut state, false, cs);
                },
                Operator::SetFillColorN { name: Some(name), .. } | Operator::SetStrokeColorN { name: Some(name), .. } => {
                    self.pattern(ctx, &name)?;
                },
                Operator::Rectangle { .. } => {},
                Operator::Fill | Operator::FillEvenOdd => self.paint(ctx, &state, true, false),
                Operator::Stroke | Operator::CloseAndStroke => self.paint(ctx, &state, false, true),
                Operator::FillStroke | Operator::FillStrokeEvenOdd | Operator::CloseFillStroke | Operator::CloseFillStrokeEvenOdd => {
                    self.paint(ctx, &state, true, true)
                },
                Operator::Tr { render } => state.render = render,
                Operator::Tj { text } | Operator::Quote { text } | Operator::DoubleQuote { text, .. } => {
                    self.text(ctx, &state, &[&text]);
                },
                Operator::TJ { array } => {
                    let strings: Vec<&Vec<u8>> = array
                        .iter()
                        .filter_map(|element| match element {
                            crate::content::operators::TextElement::String(text) => Some(text),
                            _ => None,
                        })
                        .collect();
                    self.text(ctx, &state, &strings);
                },
                Operator::Tf { font, .. } => {
                    self.font(ctx, &font)?;
                    let node = self.lookup(ctx, "Font", &font);
                    state.font = node.as_ref().and_then(|node| self.font_model(node));
                    state.font_node = node.map(std::rc::Rc::new);
                },
                Operator::SetRenderingIntent { intent } => {
                    if !INTENTS.contains(&intent.as_str()) {
                        self.raise(IssueKind::Graphics, "6.2.6", format!("A ri operator sets the rendering intent {intent}"), None);
                    }
                },
                Operator::SetExtGState { dict_name } => {
                    if let Some(found) = self.lookup(ctx, "ExtGState", &dict_name) {
                        let info = self.graphics_state(&found);
                        self.transparent |= info.transparent && !ctx.uncoloured;
                        if let Some(op) = info.fill_overprint {
                            state.fill_overprint = op;
                        }
                        if let Some(op) = info.stroke_overprint {
                            state.stroke_overprint = op;
                        }
                        if let Some(mode) = info.overprint_mode {
                            state.overprint_mode = mode;
                        }
                    }
                },
                Operator::PaintShading { name } => {
                    if let Some(shading) = self.lookup(ctx, "Shading", &name) {
                        self.shading(ctx, &shading);
                    }
                },
                Operator::Do { name } => self.xobject(ctx, &name, &state)?,
                Operator::InlineImage { dict, .. } => self.inline_image(ctx, *dict),
                Operator::Other { name, .. } => {
                    if !DEFINED.contains(&name.as_str()) {
                        self.raise(
                            IssueKind::Graphics,
                            "6.2.2",
                            format!("A content stream contains the operator {name}, which ISO 32000-1 does not define"),
                            None,
                        );
                    }
                },
                _ => {},
            }
        }
        Ok(())
    }

    /// A colour set by `g`, `rg`, `k` or their stroking forms.
    fn set_colour(&mut self, ctx: &Ctx, state: &mut GState, fill: bool, set: Devices) {
        self.set_space(ctx, state, fill, Cs { devices: set, icc_cmyk: false });
    }

    fn set_space(&mut self, ctx: &Ctx, state: &mut GState, fill: bool, space: Cs) {
        if fill {
            state.fill = Some(space);
        } else {
            state.stroke = Some(space);
        }
        if !ctx.uncoloured {
            self.use_devices(space.devices, ctx.defaults, ctx.place);
        }
    }

    fn named_colour_space(&mut self, ctx: &Ctx, name: &str) -> Cs {
        let device = matches!(name, "DeviceGray" | "G" | "DeviceRGB" | "RGB" | "DeviceCMYK" | "CMYK" | "Pattern");
        if !device {
            let own = self.resource(&ctx.resources, "ColorSpace", name).is_some();
            if let Some(found) = self.lookup(ctx, "ColorSpace", name) {
                let scope = match (&ctx.parent, own) {
                    (Some(parent), false) => parent.clone(),
                    _ => ctx.resources.clone(),
                };
                return self.colour_space(&found, &scope, 0);
            }
        }
        let space = Node { object: Object::Name(name.to_string()), at: Loc::default() };
        self.colour_space(&space, &ctx.resources, 0)
    }

    /// A text-showing operator: it paints, and shows the glyphs of its strings.
    fn text<T: AsRef<[u8]>>(&mut self, ctx: &Ctx, state: &GState, strings: &[T]) {
        let fill = matches!(state.render, 0 | 2 | 4 | 6);
        let stroke = matches!(state.render, 1 | 2 | 5 | 6);
        self.paint(ctx, state, fill, stroke);
        if self.part1 && state.render != 3 {
            if let Some(node) = &state.font_node {
                self.note_rendered(node, strings.iter().map(|text| text.as_ref()));
            }
        }
        if let Some(model) = state.font.clone() {
            for text in strings {
                self.show_text(&model, text.as_ref(), state.render);
            }
        }
    }

    /// A painting operator: the default colour space is used when no colour was set.
    fn paint(&mut self, ctx: &Ctx, state: &GState, fill: bool, stroke: bool) {
        if ctx.uncoloured {
            return;
        }
        if fill && state.fill.is_none() {
            self.use_devices(devices(true, false, false), ctx.defaults, ctx.place);
        }
        if stroke && state.stroke.is_none() {
            self.use_devices(devices(true, false, false), ctx.defaults, ctx.place);
        }
        let mode_one = state.overprint_mode == 1;
        if (fill && mode_one && state.fill_overprint && state.fill.is_some_and(|c| c.icc_cmyk))
            || (stroke && mode_one && state.stroke_overprint && state.stroke.is_some_and(|c| c.icc_cmyk))
        {
            self.raise(
                IssueKind::Graphics,
                "6.2.4.2",
                "An ICCBased CMYK colour space is used with overprint mode 1 while overprinting is on".into(),
                None,
            );
        }
    }

    // ── what a page draws with ──

    fn xobject(&mut self, ctx: &Ctx, name: &str, state: &GState) -> Result<()> {
        let Some(node) = self.lookup(ctx, "XObject", name) else {
            return Ok(());
        };
        match Self::name_of(&node, "Subtype").as_deref() {
            Some("Image") => {
                let (cs, transparent) = self.image(&node, &ctx.resources);
                self.transparent |= transparent && !ctx.uncoloured;
                if !ctx.uncoloured {
                    self.use_devices(filtered(cs.devices, ctx.defaults), Devices::default(), ctx.place);
                }
            },
            Some("Form") | None => self.form(&node, ctx, state.clone(), "a form")?,
            _ => self.form_dictionary(&node),
        }
        Ok(())
    }

    /// Walks a form XObject once, with its own resources.
    fn form(&mut self, form: &Node, ctx: &Ctx, state: GState, place: &'static str) -> Result<()> {
        self.form_dictionary(form);
        let Some(reference) = form.at.root.filter(|_| form.at.path.is_empty()) else {
            return Ok(());
        };
        if ctx.depth >= DEPTH || !self.first_visit("form", form) {
            return Ok(());
        }
        if let Some(group) = self.entry(form, "Group") {
            if Self::name_of(&group, "S").as_deref() == Some("Transparency") {
                if self.part1 {
                    self.raise(IssueKind::Graphics, "6.4", "A form XObject has a Group entry of the type Transparency".into(), None);
                }
                self.transparent = true;
                if let Some(space) = self.entry(&group, "CS") {
                    let cs = self.colour_space(&space, &ctx.resources, 0);
                    self.use_devices(cs.devices, ctx.defaults, place);
                }
            }
        }
        // A form with no resources of its own draws with those of what draws
        // it, which 6.2.2 forbids, except an appearance stream.
        let (resources, parent) = match self.entry(form, "Resources") {
            Some(own) => (own, None),
            None if place == "an annotation" => (ctx.resources.clone(), None),
            None => (empty_resources(), Some(ctx.resources.clone())),
        };
        self.resource_dictionaries(&resources);
        let inner = Ctx {
            defaults: defaults_of(self, &resources),
            resources,
            parent,
            uncoloured: ctx.uncoloured,
            depth: ctx.depth + 1,
            fix: None,
            place,
        };
        if let Ok(operators) = self.document.form_operators_as::<Recording>(reference) {
            let operators = operators.with_cancel(self.cancel.clone());
            self.run(operators, &inner, state)?;
        }
        Ok(())
    }

    /// Walks the glyph procedures of a Type 3 font the first time it is selected.
    fn font(&mut self, ctx: &Ctx, name: &str) -> Result<()> {
        let Some(font) = self.lookup(ctx, "Font", name) else {
            return Ok(());
        };
        if Self::name_of(&font, "Subtype").as_deref() != Some("Type3") || !self.first_visit("type3", &font) || ctx.depth >= DEPTH {
            return Ok(());
        }
        let (resources, parent) = match self.entry(&font, "Resources") {
            Some(own) => (own, None),
            None => (empty_resources(), Some(ctx.resources.clone())),
        };
        self.resource_dictionaries(&resources);
        let inner = Ctx {
            defaults: defaults_of(self, &resources),
            resources: resources.clone(),
            parent,
            uncoloured: false,
            depth: ctx.depth + 1,
            fix: None,
            place: "a Type 3 glyph procedure",
        };
        let Some(procedures) = self.entry(&font, "CharProcs") else {
            return Ok(());
        };
        let Some(dict) = dictionary_of(&procedures.object).cloned() else {
            return Ok(());
        };
        let mut names: Vec<String> = dict.keys().cloned().collect();
        names.sort();
        for glyph in names {
            let Some(procedure) = self.entry(&procedures, &glyph) else {
                continue;
            };
            let Some(reference) = procedure.at.root.filter(|_| procedure.at.path.is_empty()) else {
                continue;
            };
            if !self.first_visit("charproc", &procedure) {
                continue;
            }
            if let Ok(operators) = self.document.form_operators_as::<Recording>(reference) {
                let operators = operators.with_cancel(self.cancel.clone());
                self.run(operators, &inner, GState::default())?;
            }
        }
        Ok(())
    }

    /// A pattern selected with `scn` or `SCN`.
    fn pattern(&mut self, ctx: &Ctx, name: &str) -> Result<()> {
        let Some(pattern) = self.lookup(ctx, "Pattern", name) else {
            return Ok(());
        };
        if ctx.depth >= DEPTH || !self.first_visit("pattern", &pattern) {
            return Ok(());
        }
        if let Some(state) = self.entry(&pattern, "ExtGState") {
            let info = self.graphics_state(&state);
            self.transparent |= info.transparent;
        }
        match dictionary_of(&pattern.object).and_then(|d| d.get("PatternType")).and_then(|o| o.as_integer()) {
            Some(2) => {
                if let Some(shading) = self.entry(&pattern, "Shading") {
                    self.shading(ctx, &shading);
                }
            },
            _ => {
                let Some(reference) = pattern.at.root.filter(|_| pattern.at.path.is_empty()) else {
                    return Ok(());
                };
                let (resources, parent) = match self.entry(&pattern, "Resources") {
                    Some(own) => (own, None),
                    None => (empty_resources(), Some(ctx.resources.clone())),
                };
                self.resource_dictionaries(&resources);
                let coloured = dictionary_of(&pattern.object).and_then(|d| d.get("PaintType")).and_then(|o| o.as_integer()) != Some(2);
                let inner = Ctx {
                    defaults: defaults_of(self, &resources),
                    resources,
                    parent,
                    uncoloured: !coloured,
                    depth: ctx.depth + 1,
                    fix: None,
                    place: "a tiling pattern",
                };
                if let Ok(operators) = self.document.form_operators_as::<Recording>(reference) {
                    let operators = operators.with_cancel(self.cancel.clone());
                    self.run(operators, &inner, GState::default())?;
                }
            },
        }
        Ok(())
    }

    /// The colour space of a shading.
    fn shading(&mut self, ctx: &Ctx, shading: &Node) {
        let cs = self.colour_space_entry(shading, "ColorSpace", &ctx.resources);
        self.use_devices(filtered(cs.devices, ctx.defaults), Devices::default(), "a shading");
    }

    /// An inline image: its colour space, its interpolation and its intent.
    fn inline_image(&mut self, ctx: &Ctx, dict: std::collections::HashMap<String, Object>) {
        let mut normal = std::collections::HashMap::new();
        for (key, value) in dict {
            let full = match key.as_str() {
                "BPC" => "BitsPerComponent",
                "CS" => "ColorSpace",
                "I" => "Interpolate",
                "IM" => "ImageMask",
                "F" => "Filter",
                other => other,
            };
            normal.insert(full.to_string(), value);
        }
        // 6.1.10: an inline image takes the filters of a stream but LZW.
        let filters: Vec<String> = match normal.get("Filter") {
            Some(Object::Name(name)) => vec![name.clone()],
            Some(Object::Array(names)) => names.iter().filter_map(|n| n.as_name().map(str::to_string)).collect(),
            _ => Vec::new(),
        };
        let allowed = ["ASCIIHexDecode", "AHx", "ASCII85Decode", "A85", "FlateDecode", "Fl", "RunLengthDecode", "RL", "CCITTFaxDecode", "CCF", "DCTDecode", "DCT"];
        if let Some(filter) = filters.iter().find(|f| !allowed.contains(&f.as_str())) {
            self.raise(IssueKind::File, "6.1.10", format!("An inline image uses the filter {filter}, which PDF/A does not allow"), None);
        }
        let mask = matches!(normal.get("ImageMask"), Some(Object::Boolean(true)));
        let node = Node { object: Object::Dictionary(normal.clone()), at: Loc::default() };
        self.image_dictionary(&node, &normal, mask);
        if !mask && !ctx.uncoloured {
            if let Some(space) = normal.get("ColorSpace") {
                let space = Node { object: space.clone(), at: Loc::default() };
                let cs = self.colour_space(&space, &ctx.resources, 0);
                self.use_devices(filtered(cs.devices, ctx.defaults), Devices::default(), "an inline image");
            }
        }
    }

    // ── annotations ──

    /// The appearance streams of the annotations of a page.
    fn annotations(&mut self, page: &Node, resources: &Node) -> Result<()> {
        let Some(list) = self.entry(page, "Annots") else {
            return Ok(());
        };
        let Object::Array(items) = list.object.clone() else {
            return Ok(());
        };
        for (index, item) in items.iter().enumerate() {
            self.cancel.check()?;
            let Some(annotation) = self.follow(item, &list.at, Key::Index(index)) else {
                continue;
            };
            let Some(appearance) = self.entry(&annotation, "AP") else {
                continue;
            };
            let Some(normal) = self.entry(&appearance, "N") else {
                continue;
            };
            let ctx = Ctx {
                resources: resources.clone(),
                parent: None,
                defaults: defaults_of(self, resources),
                uncoloured: false,
                depth: 0,
                fix: None,
                place: "an annotation",
            };
            let streams: Vec<Node> = match &normal.object {
                Object::Stream { .. } => vec![normal.clone()],
                Object::Dictionary(states) => {
                    let mut keys: Vec<String> = states.keys().cloned().collect();
                    keys.sort();
                    keys.into_iter().filter_map(|key| self.entry(&normal, &key)).collect()
                },
                _ => Vec::new(),
            };
            for stream in streams {
                if matches!(stream.object, Object::Stream { .. }) {
                    self.form(&stream, &ctx, GState::default(), "an annotation")?;
                }
            }
        }
        Ok(())
    }
}

/// The change that writes the resources a page inherits into the page: the
/// object they are stored as when they are one (pages that inherit the same
/// object then share it), a copy otherwise.
fn inherited_resources_patch(page: &Node, resources: &Node) -> Option<Patch> {
    dictionary_of(&resources.object)?;
    let value = match resources.at.root.filter(|_| resources.at.path.is_empty()) {
        Some(reference) => Object::Reference(reference),
        None => resources.object.clone(),
    };
    Some(Patch { at: page.at.clone(), edits: vec![Edit::Set("Resources", value)] })
}

/// Whether the object a node was read from has no entry `key` of its own.
fn at_root_lacks(walk: &mut Walk, node: &Node, key: &str) -> bool {
    let Some(root) = node.at.root.filter(|_| node.at.path.is_empty()) else {
        return false;
    };
    walk.document.load_object(root).ok().is_some_and(|raw| dictionary_of(&raw).is_some_and(|d| !d.contains_key(key)))
}

fn empty_resources() -> Node {
    Node { object: Object::Dictionary(Default::default()), at: Loc::default() }
}

fn devices(gray: bool, rgb: bool, cmyk: bool) -> Devices {
    Devices { gray, rgb, cmyk }
}

/// The device colour spaces of `found` that no default colour space replaces.
fn filtered(found: Devices, defaults: Devices) -> Devices {
    Devices { gray: found.gray && !defaults.gray, rgb: found.rgb && !defaults.rgb, cmyk: found.cmyk && !defaults.cmyk }
}
