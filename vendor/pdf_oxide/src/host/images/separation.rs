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
