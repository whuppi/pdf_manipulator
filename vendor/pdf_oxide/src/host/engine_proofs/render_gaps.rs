//! What a render owes after it, and what a mask that cannot be read does.
//!
//! A render keeps its images open from band to band, so it must give them up
//! on every way out; a JPEG 2000 image's colour-key `/Mask` is tested against
//! its samples like any other; and a mask the file gives that cannot be read
//! hides nothing of the picture it was meant to refine.

use super::band_proof::Fixture;
use super::support::stream_object;
use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::error::Error;
use crate::rendering::{render_page, PageRenderer, RenderOptions};

fn raw_rgb(width: u32, height: u32) -> Vec<u8> {
    (0..width * height)
        .flat_map(|i| [(i % width * 255 / width) as u8, (i / width * 255 / height) as u8, 90])
        .collect()
}

/// A page whose one image is turned, so that every band reads a rectangle of
/// it and the image stays open from band to band.
fn turned_image_page() -> Vec<u8> {
    let mut fixture = Fixture::new("gap", "q 120 90 -90 120 100 20 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        "/Type /XObject /Subtype /Image /Width 200 /Height 200 /ColorSpace /DeviceRGB \
         /BitsPerComponent 8",
        &raw_rgb(200, 200),
    )];
    fixture.pdf()
}

/// Renders `pdf` in bands of 17 rows and fails in the callback of the band
/// after the first, as a failed write to a sink or a cancel would; returns what
/// the renderer still held.
fn bytes_held_after_a_render_that_fails(pdf: Vec<u8>) -> usize {
    let doc = PdfDocument::from_bytes(pdf).expect("fixture parses");
    let mut renderer = PageRenderer::new(RenderOptions::with_dpi(72).with_transparent_background());
    renderer.forced_rows = Some(17);
    let mut bands = 0;
    let result = renderer.render_bands(&doc, 0, &|_, height| 0..height, &CancelCheck::none(), &mut |_, _| {
        bands += 1;
        if bands == 4 {
            return Err(Error::InvalidPdf("the sink refused the band".to_string()));
        }
        Ok(())
    });
    assert!(result.is_err(), "the render was meant to fail");
    assert_eq!(bands, 4, "the render stopped where it was made to");
    renderer.open_image_bytes()
}

/// No Dart battery sees it: the renderer's own memory after a failed render is
/// not visible through the API.
#[test]
fn a_render_that_fails_leaves_no_open_image_behind() {
    assert_eq!(bytes_held_after_a_render_that_fails(turned_image_page()), 0);
}

fn page_pixels(pdf: Vec<u8>) -> image::RgbaImage {
    let doc = PdfDocument::from_bytes(pdf).expect("fixture parses");
    let rendered =
        render_page(&doc, 0, &RenderOptions::with_dpi(72).with_transparent_background()).expect("renders");
    image::load_from_memory(&rendered.data).expect("PNG decodes").to_rgba8()
}

/// A page of a red backdrop and the JPEG 2000 gray image over it, keyed by `key`.
fn jpx_page(key: &str) -> Vec<u8> {
    let jp2: &[u8] = include_bytes!("../../../tests/fixtures/jpx/sample_gray.jp2");
    let decoded = crate::decoders::jpx::decode_jpx_at(jp2, None).expect("decodes");
    let mut fixture =
        Fixture::new("jpxkey", "1 0 0 rg 0 0 200 200 re f q 200 0 0 200 0 0 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        &format!(
            "/Type /XObject /Subtype /Image /Width {} /Height {} /ColorSpace /DeviceGray \
             /BitsPerComponent 8 /Filter /JPXDecode {key}",
            decoded.width, decoded.height
        ),
        jp2,
    )];
    fixture.pdf()
}

fn backdrop_pixels(pixels: &image::RgbaImage) -> usize {
    pixels.pixels().filter(|p| p.0 == [255, 0, 0, 255]).count()
}

/// No Dart battery sees it: it needs a JPEG 2000 image with a colour key, which
/// no fixture the Dart tests build has.
#[test]
fn a_jpx_colour_key_clears_the_pixels_whose_samples_are_in_range() {
    let plain = backdrop_pixels(&page_pixels(jpx_page("")));
    let all = backdrop_pixels(&page_pixels(jpx_page("/Mask [0 255]")));
    // The picture is a page of mostly white: a key below 255 clears its ink only.
    let some = backdrop_pixels(&page_pixels(jpx_page("/Mask [0 254]")));
    assert_eq!(plain, 0, "the image covers the backdrop");
    assert_eq!(all, 200 * 200, "a key that spans every sample clears every pixel");
    assert!(some > 0 && some < all, "a key below white clears some pixels, not all: {some}");
}

/// The page of a gray image, masked by the stencil `mask` stream with `dict`.
fn masked_page(dict: &str, mask: &[u8]) -> Vec<u8> {
    let mut fixture = Fixture::new("stencil", "1 0 0 rg 0 0 200 200 re f q 200 0 0 200 0 0 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![
        stream_object(
            5,
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray \
             /BitsPerComponent 8 /Mask 6 0 R",
            &[0x80u8; 64],
        ),
        stream_object(6, dict, mask),
    ];
    fixture.pdf()
}

/// No Dart battery sees it: a mask whose stream cannot be decoded is not
/// something the Dart tests can write.
#[test]
fn a_stencil_mask_that_cannot_be_decoded_masks_nothing() {
    let unmasked = page_pixels({
        let mut fixture = Fixture::new("plain", "1 0 0 rg 0 0 200 200 re f q 200 0 0 200 0 0 cm /Im Do Q\n");
        fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
        fixture.extra = vec![stream_object(
            5,
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray \
             /BitsPerComponent 8",
            &[0x80u8; 64],
        )];
        fixture.pdf()
    });
    assert_eq!(backdrop_pixels(&unmasked), 0);
    for (what, dict, data) in [
        (
            "a JBIG2 stream that is not one",
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ImageMask true /Filter /JBIG2Decode",
            b"not a JBIG2 stream".as_slice(),
        ),
        (
            "a Flate stream that is not one",
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ImageMask true /Filter /FlateDecode",
            b"not a Flate stream".as_slice(),
        ),
    ] {
        let masked = page_pixels(masked_page(dict, data));
        assert_eq!(masked, unmasked, "{what} must leave the picture as it is");
    }
}

/// A render skips an image too large to allocate and draws the rest of the
/// page, whatever error variant the limit is: the renderer logs and goes on,
/// so the caller is told nothing of it, as before the limit had a variant of
/// its own. No Dart battery builds a raster no allocation can hold.
#[test]
fn a_render_skips_an_image_too_large_to_allocate() {
    let picture = super::band_proof::bilevel(64, 48);
    let mut fixture = Fixture::new("huge", "q 100 0 0 100 20 20 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        &format!(
            "/Type /XObject /Subtype /Image /Width {} /Height {} /ColorSpace /DeviceGray \
             /BitsPerComponent 1 /Filter /JBIG2Decode",
            u32::MAX,
            u32::MAX
        ),
        &super::band_proof::jbig2(&picture),
    )];
    let doc = PdfDocument::from_bytes(fixture.pdf()).expect("fixture parses");
    let rendered = render_page(&doc, 0, &RenderOptions::with_dpi(72));
    assert!(rendered.is_ok(), "the page renders without the image: {:?}", rendered.err());
}

/// A Separation image is drawn in the colour its tint transform gives each
/// sample: with `/C0 [1] /C1 [0]` on a gray alternate, a ramp that runs from 0
/// on the left to 255 on the right is white on the left and black on the
/// right. The render shares its row reader with `extractImages`, and no Dart
/// battery knows the ramp that went into the page.
#[test]
fn a_render_draws_a_separation_image_through_its_tint_transform() {
    let width = 64u32;
    let ramp: Vec<u8> = (0..width * 8).map(|i| (i % width * 255 / (width - 1)) as u8).collect();
    let mut fixture = Fixture::new("sep", "q 128 0 0 128 20 20 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        "/Type /XObject /Subtype /Image /Width 64 /Height 8 /ColorSpace [/Separation /Spot \
         /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] /BitsPerComponent 8",
        &ramp,
    )];
    let pixels = page_pixels(fixture.pdf());
    // The image spans x 20..148 and, from the page's top, y 52..180.
    let red = |x: u32| pixels.get_pixel(x, 116)[0];
    assert!(red(24) > 230, "the low samples are white, got {}", red(24));
    assert!(red(144) < 25, "the high samples are black, got {}", red(144));
    assert!((i32::from(red(84)) - 128).abs() < 24, "the middle is gray, got {}", red(84));
}

/// The page of one image stored in the colour space `space`, drawn 128 points
/// wide, with the object `function` after it when given.
fn space_page(space: &str, filter: &str, size: (u32, u32), data: &[u8], function: Option<Vec<u8>>) -> Vec<u8> {
    let mut fixture = Fixture::new("space", "q 128 0 0 128 20 20 cm /Im Do Q\n");
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        &format!(
            "/Type /XObject /Subtype /Image /Width {} /Height {} /ColorSpace {space} \
             /BitsPerComponent 8 {filter}",
            size.0, size.1
        ),
        data,
    )];
    fixture.extra.extend(function);
    fixture.pdf()
}

/// The mean absolute difference per channel between the pixels of `page` and
/// the colours `want` gives, over the area the image covers.
fn mean_difference(page: &image::RgbaImage, want: impl Fn(u32, u32) -> [i32; 3]) -> f64 {
    let (mut total, mut count) = (0i64, 0i64);
    for y in 52..180u32 {
        for x in 20..148u32 {
            let expected = want(x, y);
            for (c, expected) in expected.iter().enumerate() {
                total += i64::from((i32::from(page.get_pixel(x, y)[c]) - expected).abs());
                count += 1;
            }
        }
    }
    total as f64 / count as f64
}

/// A DeviceN image with no palette is drawn in the colour its tint transform
/// gives each pixel's inks: two inks that the function averages and inverts
/// make a gray that runs from white on the left to black on the right. The
/// render shares its row reader with `extractImages`, and no Dart battery
/// knows the samples that went into the page.
#[test]
fn a_render_draws_a_devicen_image_through_its_tint_transform() {
    let width = 64u32;
    let pairs: Vec<u8> = (0..width * 8)
        .flat_map(|i| {
            let ramp = (i % width * 255 / (width - 1)) as u8;
            [ramp, ramp]
        })
        .collect();
    let function = stream_object(6, "/FunctionType 4 /Domain [0 1 0 1] /Range [0 1]", b"{ add 2 div 1 exch sub }");
    let pixels = page_pixels(space_page("[/DeviceN [/A /B] /DeviceGray 6 0 R]", "", (width, 8), &pairs, Some(function)));
    let red = |x: u32| pixels.get_pixel(x, 116)[0];
    assert!(red(24) > 230, "the low inks are white, got {}", red(24));
    assert!(red(144) < 25, "the high inks are black, got {}", red(144));
    assert!((i32::from(red(84)) - 128).abs() < 24, "the middle is gray, got {}", red(84));
}

/// A gray image of a DCT or a JPEG 2000 stream in a Separation space takes
/// the colour its tint transform gives each decoded sample: with the tint
/// `/C0 [1] /C1 [0]` the page shows the inverse of the same stream drawn as
/// DeviceGray.
#[test]
fn a_render_draws_a_dct_and_a_jpx_separation_image_through_its_tint_transform() {
    let separation = "[/Separation /Spot /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>]";
    let mut jpeg = Vec::new();
    let gray: Vec<u8> = (0..64u32 * 64).map(|i| (i % 64 * 4 + i / 64 % 3) as u8).collect();
    jpeg_encoder::Encoder::new(&mut jpeg, 95)
        .encode(&gray, 64, 64, jpeg_encoder::ColorType::Luma)
        .expect("encodes");
    let jp2: &[u8] = include_bytes!("../../../tests/fixtures/jpx/sample_gray.jp2");
    let decoded = crate::decoders::jpx::decode_jpx_at(jp2, None).expect("decodes");
    for (what, filter, size, data) in [
        ("DCT", "/Filter /DCTDecode", (64, 64), jpeg.as_slice()),
        ("JPX", "/Filter /JPXDecode", (decoded.width, decoded.height), jp2),
    ] {
        let plain = page_pixels(space_page("/DeviceGray", filter, size, data, None));
        let tinted = page_pixels(space_page(separation, filter, size, data, None));
        let difference = mean_difference(&tinted, |x, y| [255 - i32::from(plain.get_pixel(x, y)[0]); 3]);
        assert!(difference < 3.0, "{what}: the tint inverts the decoded samples, mean difference {difference}");
        let untinted = mean_difference(&plain, |x, y| [i32::from(tinted.get_pixel(x, y)[0]); 3]);
        assert!(untinted > 30.0, "{what}: the plain and the tinted page differ, mean difference {untinted}");
    }
}
