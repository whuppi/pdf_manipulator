//! How an image is resampled when it is drawn at another size than its own.
//!
//! An image enlarged four times or more takes the sample under each pixel
//! unless its `/Interpolate` is true; a smaller enlargement is smoothed; a
//! reduced one is the average of the area each pixel covers. These are the
//! pixels `pdftoppm` draws, and PDFium's for a reduction.

use super::band_proof::Fixture;
use super::support::stream_object;
use crate::document::PdfDocument;
use crate::rendering::{render_page, RenderOptions};

/// A page with one `width x height` gray image under `cm`, with `extra` in its
/// dictionary.
fn image_page(cm: &str, width: u32, height: u32, extra: &str, samples: &[u8]) -> Vec<u8> {
    let mut fixture = Fixture::new("resample", &format!("q {cm} cm /Im Do Q\n"));
    fixture.resources = "/XObject << /Im 5 0 R >>".to_string();
    fixture.extra = vec![stream_object(
        5,
        &format!(
            "/Type /XObject /Subtype /Image /Width {width} /Height {height} \
             /ColorSpace /DeviceGray /BitsPerComponent 8 {extra}"
        ),
        samples,
    )];
    fixture.pdf()
}

fn gray_rows(pdf: Vec<u8>) -> Vec<Vec<u8>> {
    gray_rows_at(pdf, 72)
}

fn gray_rows_at(pdf: Vec<u8>, dpi: u32) -> Vec<Vec<u8>> {
    let doc = PdfDocument::from_bytes(pdf).expect("fixture parses");
    let rendered = render_page(&doc, 0, &RenderOptions::with_dpi(dpi)).expect("renders");
    let pixels = image::load_from_memory(&rendered.data).expect("PNG decodes").to_rgba8();
    pixels
        .rows()
        .map(|row| row.map(|p| p.0[0]).collect())
        .collect()
}

/// Two black and two white samples, as a checkerboard.
const CHECKER: [u8; 4] = [0, 255, 255, 0];

/// No Dart battery sees it: the audit's rows compare whole pages with other
/// renderers within a tolerance, which a few smoothed pixels along an edge
/// stay inside.
#[test]
fn an_enlarged_image_without_interpolate_keeps_its_samples_crisp() {
    let rows = gray_rows(image_page("200 0 0 200 0 0", 2, 2, "", &CHECKER));
    let smoothed = rows.iter().flatten().filter(|&&v| v != 0 && v != 255).count();
    assert_eq!(smoothed, 0, "every pixel is one of the image's own samples");
    assert_eq!((rows[50][50], rows[50][150], rows[150][50], rows[150][150]), (0, 255, 255, 0));
}

/// No Dart battery sees it, for the reason of the proof above.
#[test]
fn an_image_enlarged_under_four_times_is_smoothed_without_interpolate() {
    let rows = gray_rows(image_page("6 0 0 6 0 194", 2, 2, "", &CHECKER));
    let smoothed = rows.iter().flatten().filter(|&&v| v != 0 && v != 255).count();
    assert!(smoothed > 0, "a three-fold enlargement blends the samples: {smoothed} pixels");
    let rows = gray_rows(image_page("8 0 0 8 0 192", 2, 2, "", &CHECKER));
    let smoothed = rows.iter().flatten().filter(|&&v| v != 0 && v != 255).count();
    assert_eq!(smoothed, 0, "a four-fold enlargement takes the samples as they are");
}

/// No Dart battery sees it, for the reason of the proof above.
#[test]
fn an_enlarged_image_with_interpolate_true_is_smoothed() {
    let rows = gray_rows(image_page("200 0 0 200 0 0", 2, 2, "/Interpolate true", &CHECKER));
    let smoothed = rows.iter().flatten().filter(|&&v| v != 0 && v != 255).count();
    assert!(smoothed > 1000, "the edge between the samples is blended: {smoothed} pixels");
}

/// No Dart battery sees it, for the reason of the proof above.
#[test]
fn a_reduced_image_is_the_average_of_the_area_each_pixel_covers() {
    // 64 samples wide, the left 20 black: each of the four pixels covers 16
    // samples, so the second holds 4 black and 12 white.
    let samples: Vec<u8> =
        (0..64 * 64).map(|i| if i % 64 < 20 { 0 } else { 255 }).collect();
    let rows = gray_rows(image_page("4 0 0 4 0 196", 64, 64, "", &samples));
    assert_eq!(&rows[1][..4], &[0, 191, 255, 255]);
}

/// No Dart battery sees it, for the reason of the proof above.
#[test]
fn a_reduced_image_covers_every_device_pixel_its_edges_touch() {
    // 16 points at 150 dpi is 33.33 pixels: the image reaches into the 34th.
    let rows = gray_rows_at(image_page("16 0 0 16 0 184", 64, 64, "", &[0; 64 * 64]), 150);
    assert_eq!((rows[10][32], rows[10][33], rows[10][34]), (0, 0, 255));
    assert_eq!((rows[32][10], rows[33][10], rows[34][10]), (0, 0, 255));
}
