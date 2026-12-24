//! The colours of a Separation image: what its tint transform makes of each
//! sample.
//!
//! This file is fork-only code (NOT upstream).
//!
//! The extractor keeps a Separation image's samples as a gray ramp, the
//! shape the plate renderer reads ink coverage from. A page, and a file an
//! image is extracted to, show the colour the tint transform gives each
//! sample instead, so the row readers map the ramp through the table built
//! here. An Indexed image over a Separation or DeviceN base has its palette
//! mapped the same way ([`palette_to_rgb`]).

use std::collections::HashMap;

use image::DynamicImage;

use crate::document::PdfDocument;
use crate::extractors::images::resolve_image_color_space;
use crate::object::Object;
use crate::rendering::resolution::color::{cmyk_to_rgb_via_intent, ColorResolver};
use crate::rendering::resolution::{LogicalColor, ResolutionContext, ResolvedColor};

/// The colour of `space` at `components`, as straight RGBA bytes: the
/// resolver's colour in sRGB, with the alpha the reserved `/None` colorant
/// makes 0. `None` for a colour the resolver does not give as RGB or CMYK.
fn resolve_rgba(
    ctx: &ResolutionContext<'_>,
    space: &Object,
    components: &[f32],
) -> Option<[u8; 4]> {
    let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    let color = LogicalColor::Spaced { space, components: components.iter().copied().collect() };
    Some(match ColorResolver::new().resolve(&color, ctx, 1.0).ok()? {
        ResolvedColor::Rgba { r, g, b, a } => [byte(r), byte(g), byte(b), byte(a)],
        ResolvedColor::IccCmyk { r, g, b, .. } => [byte(r), byte(g), byte(b), 255],
        ResolvedColor::Cmyk { c, m, y, k, .. } => {
            let (r, g, b) = cmyk_to_rgb_via_intent(c, m, y, k, ctx);
            [byte(r), byte(g), byte(b), 255]
        },
        ResolvedColor::PerChannel { .. } => return None,
    })
}

/// The straight RGBA colour of each of the 256 8-bit samples of a Separation
/// image (the reserved `/None` colorant is transparent, `/All` goes through
/// its tint transform like any other), or `None` for any other colour space
/// and for a space whose tint cannot be evaluated.
pub(crate) fn tint_table(
    doc: &PdfDocument,
    dict: &HashMap<String, Object>,
    color_spaces: &HashMap<String, Object>,
) -> Option<Vec<[u8; 4]>> {
    let space = resolve_image_color_space(Some(doc), dict, Some(color_spaces)).ok()?;
    if space.as_array()?.first()?.as_name() != Some("Separation") {
        return None;
    }
    let ctx = ResolutionContext::new(doc, color_spaces);
    (0..=255u32).map(|sample| resolve_rgba(&ctx, &space, &[sample as f32 / 255.0])).collect()
}

/// Whether any colour of `table` is not opaque.
pub(crate) fn has_alpha(table: &[[u8; 4]]) -> bool {
    table.iter().any(|color| color[3] < 255)
}

/// `raster`, the gray ramp of a Separation image (one gray byte a pixel, or
/// the same byte three times as the extractor stores it), in the colours of
/// `table`: RGB when every colour is opaque, RGBA when one is not. Any other
/// raster is returned as it is.
pub(crate) fn tinted(raster: DynamicImage, table: &[[u8; 4]]) -> DynamicImage {
    let (width, height) = (raster.width(), raster.height());
    let samples: Vec<u8> = match &raster {
        DynamicImage::ImageLuma8(gray) => gray.as_raw().clone(),
        DynamicImage::ImageRgb8(ramp) => ramp.as_raw().chunks_exact(3).map(|px| px[0]).collect(),
        _ => return raster,
    };
    if has_alpha(table) {
        let rgba: Vec<u8> = samples.iter().flat_map(|&s| table[usize::from(s)]).collect();
        return match image::RgbaImage::from_raw(width, height, rgba) {
            Some(image) => DynamicImage::ImageRgba8(image),
            None => raster,
        };
    }
    let rgb: Vec<u8> = samples.iter().flat_map(|&s| {
        let [r, g, b, _] = table[usize::from(s)];
        [r, g, b]
    }).collect();
    match image::RgbImage::from_raw(width, height, rgb) {
        Some(image) => DynamicImage::ImageRgb8(image),
        None => raster,
    }
}

/// Colours a [`DeviceNTint`] keeps before it empties its cache: a bound on
/// the memory a strip-by-strip read holds, whatever the image.
const CACHE_LIMIT: usize = 1 << 16;

/// A non-indexed DeviceN image: every pixel holds one sample for each ink,
/// and the tint transform maps the tuple to the alternate space, through the
/// same resolver a page's colours go through.
///
/// A tuple's colour is kept in a cache, since the same few tuples repeat in
/// most images; the cache is emptied at [`CACHE_LIMIT`] entries and never
/// holds more than that.
pub(crate) struct DeviceNTint {
    space: Object,
    /// The number of inks, which is the number of samples a pixel holds.
    pub(crate) inks: usize,
    bits: usize,
    /// The `/Decode` range of each ink.
    decode: Vec<(f32, f32)>,
    /// Every colorant is the reserved `/None`: the image paints nothing.
    clear: bool,
    cache: HashMap<Vec<u16>, [u8; 3]>,
}

impl DeviceNTint {
    /// The tint of the image `dict` when its colour space is DeviceN with a
    /// tint transform the resolver evaluates, else `None` and the image is
    /// read as any other.
    pub(crate) fn open(
        doc: &PdfDocument,
        dict: &HashMap<String, Object>,
        color_spaces: &HashMap<String, Object>,
    ) -> Option<Self> {
        let space = resolve_image_color_space(Some(doc), dict, Some(color_spaces)).ok()?;
        let array = space.as_array()?;
        if array.first()?.as_name() != Some("DeviceN") {
            return None;
        }
        let names = array.get(1)?.as_array()?;
        let inks = names.len();
        let bits = dict.get("BitsPerComponent").and_then(Object::as_integer).unwrap_or(8);
        let bits = usize::try_from(bits).ok().filter(|b| matches!(b, 1 | 2 | 4 | 8 | 16))?;
        let number = |o: &Object| o.as_real().or_else(|| o.as_integer().map(|i| i as f64));
        let decode = match dict.get("Decode").and_then(Object::as_array) {
            Some(values) if values.len() == inks * 2 => values
                .as_chunks::<2>()
                .0
                .iter()
                .map(|pair| Some((number(&pair[0])? as f32, number(&pair[1])? as f32)))
                .collect::<Option<Vec<_>>>()?,
            _ => vec![(0.0, 1.0); inks],
        };
        let clear = names.iter().all(|name| name.as_name() == Some("None"));
        let tint = Self { space, inks, bits, decode, clear, cache: HashMap::new() };
        let ctx = ResolutionContext::new(doc, color_spaces);
        resolve_rgba(&ctx, &tint.space, &vec![0.0; inks])?;
        Some(tint)
    }

    /// Whether the image paints nothing at all.
    pub(crate) fn is_clear(&self) -> bool {
        self.clear
    }

    /// The raw sample `index` of a row, as the stream stores it.
    fn sample(&self, row: &[u8], index: usize) -> u16 {
        match self.bits {
            8 => u16::from(row[index]),
            16 => u16::from_be_bytes([row[index * 2], row[index * 2 + 1]]),
            bits => {
                let at = index * bits;
                (u16::from(row[at / 8]) >> (8 - bits - at % 8)) & ((1 << bits) - 1)
            },
        }
    }

    /// The rows of `data` (`rows` rows of `row_bytes` bytes, `width` pixels
    /// each) in the colours of the tint transform. With `key`, a pixel whose
    /// samples lie in every range is clear, for an image of 8-bit samples.
    pub(crate) fn paint(
        &mut self,
        doc: &PdfDocument,
        color_spaces: &HashMap<String, Object>,
        data: &[u8],
        (width, rows, row_bytes): (u32, u32, usize),
        key: Option<&[(u32, u32)]>,
    ) -> crate::error::Result<DynamicImage> {
        let ctx = ResolutionContext::new(doc, color_spaces);
        let top = ((1u32 << self.bits) - 1) as f32;
        let key = key.filter(|_| self.bits == 8);
        let alpha = self.clear || key.is_some();
        let mut out = Vec::with_capacity(width as usize * rows as usize * if alpha { 4 } else { 3 });
        let mut raw = vec![0u16; self.inks];
        let mut bytes = vec![0u8; self.inks];
        for row in data.chunks_exact(row_bytes).take(rows as usize) {
            crate::cancel::poll()?;
            for x in 0..width as usize {
                for (ink, value) in raw.iter_mut().enumerate() {
                    *value = self.sample(row, x * self.inks + ink);
                }
                let rgb = match self.cache.get(raw.as_slice()) {
                    Some(rgb) => *rgb,
                    None => {
                        let tints: Vec<f32> = raw
                            .iter()
                            .zip(&self.decode)
                            .map(|(&v, &(lo, hi))| lo + f32::from(v) / top * (hi - lo))
                            .collect();
                        let [r, g, b, _] = resolve_rgba(&ctx, &self.space, &tints).ok_or_else(|| {
                            crate::error::Error::Image("DeviceN tint transform cannot be evaluated".to_string())
                        })?;
                        if self.cache.len() >= CACHE_LIMIT {
                            self.cache.clear();
                        }
                        self.cache.insert(raw.clone(), [r, g, b]);
                        [r, g, b]
                    },
                };
                out.extend_from_slice(&rgb);
                if alpha {
                    for (byte, &value) in bytes.iter_mut().zip(&raw) {
                        *byte = value as u8;
                    }
                    let masked = key.is_some_and(|ranges| {
                        crate::rendering::page_renderer::color_key_pixel_masked(&bytes, ranges)
                    });
                    out.push(if self.clear || masked { 0 } else { 255 });
                }
            }
        }
        let shape = || crate::error::Error::Image("DeviceN strip does not fit its rows".to_string());
        if alpha {
            image::RgbaImage::from_raw(width, rows, out).map(DynamicImage::ImageRgba8).ok_or_else(shape)
        } else {
            image::RgbImage::from_raw(width, rows, out).map(DynamicImage::ImageRgb8).ok_or_else(shape)
        }
    }
}

/// The palette of an Indexed image whose base is the Separation or DeviceN
/// space `base`, as RGB bytes: each entry's `inks` tint bytes go through the
/// tint transform. `None` when the base is neither, or a tint cannot be
/// evaluated, and the palette is then left as it is.
pub(crate) fn palette_to_rgb(
    doc: &PdfDocument,
    base: &Object,
    palette: &[u8],
    inks: usize,
) -> Option<Vec<u8>> {
    if !matches!(base.as_array()?.first()?.as_name(), Some("Separation" | "DeviceN")) || inks == 0 {
        return None;
    }
    let no_spaces = HashMap::new();
    let ctx = ResolutionContext::new(doc, &no_spaces);
    let mut rgb = Vec::with_capacity(palette.len() / inks * 3);
    for entry in palette.chunks_exact(inks) {
        let tints: Vec<f32> = entry.iter().map(|&b| f32::from(b) / 255.0).collect();
        let [r, g, b, _] = resolve_rgba(&ctx, base, &tints)?;
        rgb.extend_from_slice(&[r, g, b]);
    }
    Some(rgb)
}
