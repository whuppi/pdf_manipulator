//! What extractImages writes: the descriptor first, a JPEG or JPEG 2000
//! stream byte for byte, every other image as a PNG whose pixels are the ones
//! the extractor it replaced decoded.
//!
//! A Dart battery sees the bytes the host writes but not the decoder they
//! replace, so only here can the two be compared.

use super::band_proof::{bilevel, detailed_rgb, group4, jbig2, packed_bits};
use super::support::{pdf_from_objects, stream_object};
use crate::cancel::CancelCheck;
use crate::document::PdfDocument;
use crate::host::binary_codec::{kind_of, ErrorKind, Request};
use crate::host::chunked::DATA_FRAME_BYTES;
use crate::host::extract_stream::extract_images_streamed;
use crate::object::Object;
use std::io::Write;

/// One image of the fixture and what the wire must say of it.
struct Case {
    name: &'static str,
    dict: String,
    data: Vec<u8>,
    width: u32,
    height: u32,
    encoding: &'static str,
    color: &'static str,
    bits: i32,
    /// The soft mask this image names, its object written after it.
    smask: Option<(String, Vec<u8>)>,
}

fn flate(data: &[u8]) -> Vec<u8> {
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    z.write_all(data).expect("compresses");
    z.finish().expect("finishes")
}

fn cases() -> Vec<Case> {
    let case = |name, dict: &str, data: Vec<u8>, w, h, encoding, color, bits| Case {
        name,
        dict: dict.to_string(),
        data,
        width: w,
        height: h,
        encoding,
        color,
        bits,
        smask: None,
    };
    let gray = |w: u32, h: u32| -> Vec<u8> { (0..w * h).map(|i| (i * 7 % 251) as u8).collect() };
    let picture = bilevel(64, 48);
    let mut jpeg = Vec::new();
    jpeg_encoder::Encoder::new(&mut jpeg, 85)
        .encode(&detailed_rgb(24, 24), 24, 24, jpeg_encoder::ColorType::Rgb)
        .expect("encodes");
    let jp2: &[u8] = include_bytes!("../../../tests/fixtures/jpx/sample_gray.jp2");
    let decoded = crate::decoders::jpx::decode_jpx_at(jp2, None).expect("decodes");
    let palette: String = (0..16u8)
        .flat_map(|i| [i * 16, 255 - i * 16, i * 8])
        .map(|b| format!("{b:02x}"))
        .collect();
    let run_length = {
        let row = gray(16, 8);
        let mut out = vec![127u8];
        out.extend_from_slice(&row);
        out.push(128);
        out
    };
    let mut smasked = case(
        "smask",
        "/Width 16 /Height 16 /ColorSpace /DeviceRGB /BitsPerComponent 8",
        detailed_rgb(16, 16),
        16,
        16,
        "raw",
        "rgb",
        8,
    );
    smasked.smask = Some((
        "/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8".to_string(),
        (0..64u8).map(|i| i * 4).collect(),
    ));
    vec![
        case("rgb", "/Width 16 /Height 12 /ColorSpace /DeviceRGB /BitsPerComponent 8", detailed_rgb(16, 12), 16, 12, "raw", "rgb", 8),
        case("flate gray", "/Width 20 /Height 10 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode", flate(&gray(20, 10)), 20, 10, "raw", "gray", 8),
        case("run length", "/Width 16 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /RunLengthDecode", run_length, 16, 8, "raw", "gray", 8),
        case("ascii hex", "/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /ASCIIHexDecode", gray(8, 8).iter().map(|b| format!("{b:02x}")).collect::<String>().into_bytes(), 8, 8, "raw", "gray", 8),
        case("two bit gray", "/Width 16 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 2", (0..32u8).map(|i| i.wrapping_mul(37)).collect(), 16, 8, "raw", "gray", 2),
        case("indexed", &format!("/Width 16 /Height 8 /ColorSpace [/Indexed /DeviceRGB 15 <{palette}>] /BitsPerComponent 4"), (0..64u8).map(|i| i.wrapping_mul(53)).collect(), 16, 8, "raw", "rgb", 4),
        case("sixteen bit gray", "/Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 16", (0..128u8).map(|i| i.wrapping_mul(29)).collect(), 8, 8, "raw", "gray", 16),
        case("cmyk", "/Width 8 /Height 8 /ColorSpace /DeviceCMYK /BitsPerComponent 8", (0..256u32).map(|i| (i * 11 % 256) as u8).collect(), 8, 8, "raw", "cmyk", 8),
        case("ccitt", "/Width 64 /Height 48 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 64 /Rows 48 >>", group4(&picture), 64, 48, "ccitt", "bilevel", 1),
        case("jbig2", "/Width 64 /Height 48 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode", jbig2(&picture), 64, 48, "jbig2", "bilevel", 1),
        case("stencil", "/Width 64 /Height 48 /ImageMask true /BitsPerComponent 1", packed_bits(&picture, false), 64, 48, "raw", "bilevel", 1),
        case("dct", "/Width 24 /Height 24 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", jpeg, 24, 24, "jpeg", "rgb", 8),
        case("jpx", &format!("/Width {} /Height {} /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", decoded.width, decoded.height), jp2.to_vec(), decoded.width, decoded.height, "jpx", "gray", 8),
        smasked,
        case("colour key", "/Width 16 /Height 16 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask [0 80 0 255 0 255]", detailed_rgb(16, 16), 16, 16, "raw", "rgb", 8),
    ]
}

/// The PDF: one page that draws every case, in order.
fn pdf(cases: &[Case]) -> Vec<u8> {
    let mut objects = vec![
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
    ];
    let mut content = String::new();
    let mut names = String::new();
    let mut extra = Vec::new();
    let mut number = 5;
    for (i, case) in cases.iter().enumerate() {
        content.push_str(&format!("q 10 0 0 10 {} {} cm /Im{i} Do Q\n", 10 + i % 8 * 20, 10 + i / 8 * 20));
        names.push_str(&format!("/Im{i} {number} 0 R "));
        let smask = case.smask.as_ref().map(|_| format!("/SMask {} 0 R", number + 1)).unwrap_or_default();
        extra.push(stream_object(
            number,
            &format!("/Type /XObject /Subtype /Image {} {smask}", case.dict),
            &case.data,
        ));
        number += 1;
        if let Some((dict, data)) = &case.smask {
            extra.push(stream_object(number, &format!("/Type /XObject /Subtype /Image {dict}"), data));
            number += 1;
        }
    }
    objects.push(
        format!(
            "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R \
             /Resources << /XObject << {names}>> >> >>\nendobj\n"
        )
        .into_bytes(),
    );
    objects.push(stream_object(4, "", content.as_bytes()));
    objects.extend(extra);
    pdf_from_objects(&objects)
}

/// One image as the wire delivered it.
struct Item {
    page: i32,
    index: i32,
    width: i32,
    height: i32,
    bits: i32,
    encoding: String,
    color: String,
    frames: Vec<usize>,
    bytes: Vec<u8>,
}

/// Parses what `extract_images_streamed` wrote: items of header, data frames
/// and an end frame, then the zero-length terminator.
fn read_wire(wire: &[u8]) -> Vec<Item> {
    let mut items: Vec<Item> = Vec::new();
    let mut open = false;
    let mut at = 0;
    loop {
        let len = u32::from_le_bytes(wire[at..at + 4].try_into().unwrap()) as usize;
        at += 4;
        if len == 0 {
            assert_eq!(at, wire.len(), "nothing follows the terminator");
            assert!(!open, "the terminator came inside an image");
            return items;
        }
        let frame = &wire[at..at + len];
        at += len;
        assert_eq!(frame[0], 1, "an ok response");
        let mut as_request = vec![0u8];
        as_request.extend_from_slice(&frame[1..]);
        let fields = Request::parse(&as_request).expect("a frame parses");
        match fields.get_str("kind").expect("a frame has a kind") {
            "header" => {
                assert!(!open, "a header inside an image");
                open = true;
                items.push(Item {
                    page: fields.get_i32("page").unwrap(),
                    index: fields.get_i32("index").unwrap(),
                    width: fields.get_i32("width").unwrap(),
                    height: fields.get_i32("height").unwrap(),
                    bits: fields.get_i32("bitsPerComponent").unwrap(),
                    encoding: fields.get_str("encoding").unwrap().to_string(),
                    color: fields.get_str("color").unwrap().to_string(),
                    frames: Vec::new(),
                    bytes: Vec::new(),
                });
            },
            "data" => {
                assert!(open, "data outside an image");
                let data = fields.get_bytes("data").unwrap();
                let item = items.last_mut().unwrap();
                item.frames.push(data.len());
                item.bytes.extend_from_slice(data);
            },
            "end" => {
                assert!(open, "an end outside an image");
                open = false;
            },
            other => panic!("unknown frame kind {other}"),
        }
    }
}

fn extracted(doc: &PdfDocument) -> Vec<Item> {
    let mut out = Vec::new();
    extract_images_streamed(doc, &[0], &mut out, &CancelCheck::none()).expect("extracts");
    read_wire(&out)
}

/// Width, height, colour type and the 8-bit samples of a PNG.
fn decode(png: &[u8]) -> (u32, u32, png::ColorType, Vec<u8>) {
    let mut decoder = png::Decoder::new(std::io::Cursor::new(png));
    decoder.set_transformations(png::Transformations::EXPAND);
    let mut reader = decoder.read_info().expect("a PNG");
    let mut buf = vec![0; reader.output_buffer_size().unwrap()];
    let info = reader.next_frame(&mut buf).expect("a PNG frame");
    buf.truncate(info.buffer_size());
    (info.width, info.height, info.color_type, buf)
}

fn rgba_of(color: png::ColorType, samples: &[u8]) -> Vec<u8> {
    match color {
        png::ColorType::Grayscale => samples.iter().flat_map(|&g| [g, g, g, 255]).collect(),
        png::ColorType::Rgb => samples.chunks_exact(3).flat_map(|p| [p[0], p[1], p[2], 255]).collect(),
        png::ColorType::Rgba => samples.to_vec(),
        other => panic!("unexpected PNG colour type {other:?}"),
    }
}

/// Every image is described before its bytes, in the order drawn, with what
/// it is stored as and what its samples mean.
#[test]
fn every_image_is_described_in_the_order_it_is_drawn() {
    let cases = cases();
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let items = extracted(&doc);
    assert_eq!(items.len(), cases.len());
    for (i, (item, case)) in items.iter().zip(&cases).enumerate() {
        assert_eq!((item.page, item.index), (0, i as i32), "{}", case.name);
        assert_eq!((item.width, item.height), (case.width as i32, case.height as i32), "{}", case.name);
        assert_eq!(item.encoding, case.encoding, "{}", case.name);
        assert_eq!(item.color, case.color, "{}", case.name);
        assert_eq!(item.bits, case.bits, "{}", case.name);
        assert!(!item.bytes.is_empty(), "{} has bytes", case.name);
    }
}

/// A JPEG and a JPEG 2000 stream arrive as the file stores them.
#[test]
fn a_jpeg_and_a_jpx_stream_arrive_byte_for_byte() {
    let cases = cases();
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let items = extracted(&doc);
    for (item, case) in items.iter().zip(&cases) {
        if case.encoding == "jpeg" || case.encoding == "jpx" {
            assert_eq!(item.bytes, case.data, "{} is the stored stream", case.name);
        }
    }
}

/// Every other image is a PNG, and its pixels are those the extractor that
/// decoded each image whole gives: `PdfImageHandle::decode`.
#[test]
fn a_png_has_the_pixels_the_whole_image_decoder_gave() {
    let cases = cases();
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let items = extracted(&doc);
    let handles = doc.page_image_handles(0).expect("handles");
    for ((item, case), handle) in items.iter().zip(&cases).zip(&handles) {
        if case.encoding == "jpeg" || case.encoding == "jpx" {
            continue;
        }
        let (w, h, color, samples) = decode(&item.bytes);
        assert_eq!((w, h), (case.width, case.height), "{}", case.name);
        let rgba = rgba_of(color, &samples);
        if case.name == "stencil" {
            // The old extractor has no path for a stencil: its samples are
            // read here. A 0 sample marks the page, which is black.
            assert_eq!(color, png::ColorType::Grayscale, "a stencil is 1-bit gray");
            let packed = packed_bits(&bilevel(64, 48), false);
            for y in 0..48usize {
                for x in 0..64usize {
                    let bit = (packed[y * 8 + x / 8] >> (7 - x % 8)) & 1;
                    assert_eq!(rgba[(y * 64 + x) * 4], if bit == 0 { 0 } else { 255 }, "stencil ({x},{y})");
                }
            }
            continue;
        }
        let old = handle.decode().expect("the whole-image decoder").to_dynamic_image().expect("pixels").to_rgba8();
        assert_eq!(old.dimensions(), (w, h), "{}", case.name);
        for (i, (new, old)) in rgba.chunks_exact(4).zip(old.chunks_exact(4)).enumerate() {
            assert_eq!(&new[..3], &old[..3], "{}: pixel {i}", case.name);
        }
        // A mask arrives as the alpha channel; nothing else has one.
        match case.name {
            "smask" => {
                assert_eq!(color, png::ColorType::Rgba);
                assert!(rgba.chunks_exact(4).any(|p| p[3] == 0) && rgba.chunks_exact(4).any(|p| p[3] > 200));
            },
            "colour key" => {
                assert_eq!(color, png::ColorType::Rgba);
                assert!(rgba.chunks_exact(4).any(|p| p[3] == 0));
            },
            _ => assert_ne!(color, png::ColorType::Rgba, "{} has no mask", case.name),
        }
    }
}

/// The data frames carry at most 256 KiB and only the last is short.
#[test]
fn data_frames_are_at_most_256_kib_and_only_the_last_is_short() {
    let width = 1024u32;
    let height = 640u32;
    let mut noise = 0x1234_5678u32;
    let data: Vec<u8> = (0..width * height * 3)
        .map(|_| {
            noise ^= noise << 13;
            noise ^= noise >> 17;
            noise ^= noise << 5;
            noise as u8
        })
        .collect();
    let case = Case {
        name: "noise",
        dict: format!("/Width {width} /Height {height} /ColorSpace /DeviceRGB /BitsPerComponent 8"),
        data,
        width,
        height,
        encoding: "raw",
        color: "rgb",
        bits: 8,
        smask: None,
    };
    let doc = PdfDocument::from_bytes(pdf(std::slice::from_ref(&case))).expect("fixture parses");
    let items = extracted(&doc);
    let frames = &items[0].frames;
    assert!(frames.len() > 2, "noise does not compress into one frame");
    assert!(frames[..frames.len() - 1].iter().all(|&n| n == DATA_FRAME_BYTES));
    assert!(*frames.last().unwrap() <= DATA_FRAME_BYTES);
}

/// A writer that fails ends the extraction with its error.
#[test]
fn a_failing_writer_ends_the_extraction_with_an_io_error() {
    struct Failing;
    impl Write for Failing {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(std::io::Error::other("the sink refused the bytes"))
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let doc = PdfDocument::from_bytes(pdf(&cases())).expect("fixture parses");
    let result = extract_images_streamed(&doc, &[0], &mut Failing, &CancelCheck::none());
    assert!(matches!(result, Err(crate::error::Error::Io(_))), "{result:?}");
}

/// The page itself is not an image: the stream objects are untouched by it.
#[test]
fn the_source_streams_are_the_ones_the_page_names() {
    let cases = cases();
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let handles = doc.page_image_handles(0).expect("handles");
    assert_eq!(handles.len(), cases.len());
    let dct = handles[11].object_ref().expect("an XObject");
    let Object::Stream { body, .. } = doc.load_object(dct).expect("loads") else {
        panic!("a stream");
    };
    assert_eq!(body.read_whole_raw().expect("reads"), cases[11].data);
}

/// An image whose data cannot be decoded is left out and the call goes on:
/// the images before and after it arrive, and the one after takes the index
/// the broken one would have had. A Dart battery sees the same list, but not
/// that no header was written for the image it never got a sink for.
#[test]
fn an_undecodable_image_is_left_out_and_the_others_arrive() {
    let mut cases = cases();
    let jbig2_at = cases.iter().position(|c| c.name == "jbig2").expect("a jbig2 case");
    cases[jbig2_at].data = vec![0u8];
    cases[jbig2_at].name = "broken jbig2";
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let items = extracted(&doc);
    assert_eq!(items.len(), cases.len() - 1, "every image but the broken one");
    for (i, item) in items.iter().enumerate() {
        assert_eq!(item.index, i as i32, "indices run on without a gap");
    }
    let kept: Vec<_> = cases.iter().filter(|c| c.name != "broken jbig2").collect();
    for (item, case) in items.iter().zip(kept) {
        assert_eq!((item.width, item.height), (case.width as i32, case.height as i32), "{}", case.name);
    }
}

/// An image whose data yields no row at all is left out whatever its codec,
/// a stencil included, and its neighbours arrive with their indices
/// unbroken; no blank image stands in for it. A Dart battery sees the list,
/// not the header it must never have been given.
#[test]
fn an_image_that_yields_no_row_is_left_out_for_every_codec() {
    let bad = |name, dict: &str, data: Vec<u8>, w: u32, h: u32| Case {
        name,
        dict: dict.to_string(),
        data,
        width: w,
        height: h,
        encoding: "raw",
        color: "bilevel",
        bits: 1,
        smask: None,
    };
    let mut cases = cases();
    let good = cases.len();
    cases.extend([
        bad("flate", "/Width 16 /Height 16 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode", vec![0x78], 16, 16),
        bad("jbig2 stencil", "/Width 32 /Height 32 /ImageMask true /BitsPerComponent 1 /Filter /JBIG2Decode", vec![0], 32, 32),
        bad("ccitt", "/Width 64 /Height 48 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 64 /Rows 48 >>", vec![0], 64, 48),
        bad("short raw", "/Width 16 /Height 16 /ColorSpace /DeviceGray /BitsPerComponent 8", vec![7; 5], 16, 16),
        bad("dct", "/Width 24 /Height 24 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode", vec![0xFF, 0xD8, 0xFF], 24, 24),
        bad("jpx", "/Width 24 /Height 24 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode", vec![1, 2, 3], 24, 24),
    ]);
    // A good image after the broken ones takes the next index.
    let mut last = cases.remove(0);
    last.name = "last";
    cases.push(last);
    let doc = PdfDocument::from_bytes(pdf(&cases)).expect("fixture parses");
    let items = extracted(&doc);
    assert_eq!(items.len(), good, "the good images only: {} came", items.len());
    for (i, item) in items.iter().enumerate() {
        assert_eq!(item.index, i as i32, "indices run on without a gap");
    }
}

/// What does not say the image's own data is bad fails the call: a cancel
/// stops it where it stands, and a raster too large to allocate is a limit,
/// not a reason to leave the image out. The classifier's unit proof is in
/// `extract_stream`; here the whole call is run.
#[test]
fn a_cancel_and_a_size_limit_still_fail_the_call() {
    let doc = PdfDocument::from_bytes(pdf(&cases())).expect("fixture parses");
    let check = CancelCheck::tripping_at(3);
    let job = crate::cancel::enter(&check);
    let mut out = Vec::new();
    let cancelled = extract_images_streamed(&doc, &[0], &mut out, &check);
    assert!(matches!(&cancelled, Err(crate::error::Error::Io(e)) if e.to_string().contains("cancel")), "{cancelled:?}");
    drop(job);

    // A JBIG2 image whose dictionary names a raster no allocation can hold.
    let picture = bilevel(64, 48);
    let huge = Case {
        name: "huge",
        dict: format!(
            "/Width {} /Height {} /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode",
            u32::MAX,
            u32::MAX
        ),
        data: jbig2(&picture),
        width: u32::MAX,
        height: u32::MAX,
        encoding: "jbig2",
        color: "bilevel",
        bits: 1,
        smask: None,
    };
    let doc = PdfDocument::from_bytes(pdf(std::slice::from_ref(&huge))).expect("fixture parses");
    let mut out = Vec::new();
    let limited = extract_images_streamed(&doc, &[0], &mut out, &CancelCheck::none());
    let Err(limit) = &limited else { panic!("the call must fail: {limited:?}") };
    assert!(matches!(limit, crate::error::Error::ResourceLimit(_)), "{limit:?}");
    // The caller is told what an `Image` error told it before the limit had
    // a variant of its own: an engine failure, never an I/O failure.
    assert_eq!(kind_of(limit) as u8, kind_of(&crate::error::Error::Image(String::new())) as u8);
    assert_eq!(kind_of(limit) as u8, ErrorKind::Engine as u8);
}

/// The one-image page the colour space proofs draw: the image is object 5,
/// `function` object 6 when given.
fn one_image_pdf(dict: &str, data: &[u8], function: Option<Vec<u8>>) -> Vec<u8> {
    let mut objects = vec![
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R \
          /Resources << /XObject << /Im 5 0 R >> >> >>\nendobj\n"
            .to_vec(),
        stream_object(4, "", b"q 10 0 0 10 10 10 cm /Im Do Q\n"),
        stream_object(5, &format!("/Type /XObject /Subtype /Image {dict}"), data),
    ];
    objects.extend(function);
    pdf_from_objects(&objects)
}

/// Which images a call covers: an image a Form XObject draws is extracted,
/// and so is an inline `BI … EI` image of the page's own content. The
/// `extractImages` doc says so; no Dart battery draws both.
#[test]
fn the_images_of_a_form_and_the_inline_images_of_a_page_are_extracted() {
    let ramp: Vec<u8> = (0..64u8).collect();
    let mut inline = b"q 20 0 0 20 10 10 cm BI /W 8 /H 8 /CS /G /BPC 8 ID ".to_vec();
    inline.extend_from_slice(&ramp);
    inline.extend_from_slice(b"\nEI Q\nq 1 0 0 1 50 50 cm /Fm Do Q\n");
    let objects = vec![
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R \
          /Resources << /XObject << /Fm 6 0 R >> >> >>\nendobj\n"
            .to_vec(),
        stream_object(4, "", &inline),
        stream_object(
            5,
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8",
            &ramp,
        ),
        stream_object(
            6,
            "/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << /XObject << /Im 5 0 R >> >>",
            b"q 20 0 0 20 0 0 cm /Im Do Q\n",
        ),
    ];
    let doc = PdfDocument::from_bytes(pdf_from_objects(&objects)).expect("fixture parses");
    let items = extracted(&doc);
    assert_eq!(items.len(), 2, "the inline image and the form's image");
}

/// The RGBA pixels of the only image `doc` draws.
fn only_image(pdf: Vec<u8>) -> (Item, Vec<u8>) {
    let doc = PdfDocument::from_bytes(pdf).expect("fixture parses");
    let mut items = extracted(&doc);
    assert_eq!(items.len(), 1);
    let item = items.remove(0);
    let (_, _, color, pixels) = decode(&item.bytes);
    let rgba = rgba_of(color, &pixels);
    (item, rgba)
}

/// A Separation image of the `/All` colorant goes through its tint transform
/// as any other; the `/None` colorant paints nothing, so every pixel is
/// clear.
#[test]
fn the_all_and_none_colorants_of_a_separation_image() {
    let samples: Vec<u8> = (0..16 * 8).map(|i| (i * 2) as u8).collect();
    let space = |name: &str| {
        format!(
            "/Width 16 /Height 8 /BitsPerComponent 8 /ColorSpace [/Separation /{name} /DeviceGray \
             << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>]"
        )
    };
    let (_, all) = only_image(one_image_pdf(&space("All"), &samples, None));
    for (px, sample) in all.chunks_exact(4).zip(&samples) {
        assert!((i32::from(px[0]) - (255 - i32::from(*sample))).abs() <= 1, "/All: sample {sample} gave {}", px[0]);
        assert_eq!(px[3], 255);
    }
    let (_, none) = only_image(one_image_pdf(&space("None"), &samples, None));
    assert!(none.chunks_exact(4).all(|px| px[3] == 0), "/None paints nothing");
}

/// A `/None` colorant among real inks of a DeviceN image reaches the tint
/// transform with its sample, as ISO 32000-1, 8.6.6.5 says for a space that
/// reverts to its alternate: "those components shall be passed to the tint
/// transformation function, which may use them as desired". The function here
/// averages all three components, so the pixel is 85 where a reader that
/// dropped the `/None` sample would draw 170. A Dart battery sees only the PNG,
/// never the components the transform was given.
#[test]
fn a_none_colorant_among_the_inks_of_a_devicen_image_reaches_the_tint_transform() {
    let samples: Vec<u8> = (0..8 * 8).flat_map(|_| [255u8, 0, 255]).collect();
    let dict = "/Width 8 /Height 8 /BitsPerComponent 8 /ColorSpace [/DeviceN [/A /B /None] /DeviceGray 6 0 R]";
    let function = stream_object(6, "/FunctionType 4 /Domain [0 1 0 1 0 1] /Range [0 1]", b"{ add add 3 div 1 exch sub }");
    let (_, rgba) = only_image(one_image_pdf(dict, &samples, Some(function)));
    for px in rgba.chunks_exact(4) {
        assert!((i32::from(px[0]) - 85).abs() <= 2, "a pixel gave {}, want 85 with /None passed to the tint", px[0]);
        assert_eq!(px[3], 255, "the pixel paints");
    }
}

/// An Indexed image over a Separation base, and over a two-ink DeviceN base,
/// is written in the colours the tint transform gives each palette entry,
/// not the tint bytes read as RGB.
#[test]
fn an_indexed_image_over_a_separation_or_devicen_base_is_tinted() {
    let indices: Vec<u8> = (0..16 * 8).map(|i| (i % 4) as u8).collect();
    let separation = "/Width 16 /Height 8 /BitsPerComponent 8 /ColorSpace [/Indexed [/Separation /Spot \
                      /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] 3 \
                      <00 55 AA FF>]";
    let (item, rgba) = only_image(one_image_pdf(separation, &indices, None));
    assert_eq!(item.color, "other");
    for (px, index) in rgba.chunks_exact(4).zip(&indices) {
        let want = 255 - i32::from([0x00u8, 0x55, 0xAA, 0xFF][usize::from(*index)]);
        assert!((i32::from(px[0]) - want).abs() <= 1, "separation: index {index} gave {}, want {want}", px[0]);
    }
    // Two inks a palette entry; the function averages them and inverts.
    let devicen = "/Width 16 /Height 8 /BitsPerComponent 8 /ColorSpace [/Indexed [/DeviceN [/A /B] \
                   /DeviceGray 6 0 R] 3 <00 00  FF 00  FF FF  00 FF>]";
    let function = stream_object(6, "/FunctionType 4 /Domain [0 1 0 1] /Range [0 1]", b"{ add 2 div 1 exch sub }");
    let (_, rgba) = only_image(one_image_pdf(devicen, &indices, Some(function)));
    for (px, index) in rgba.chunks_exact(4).zip(&indices) {
        let want = [255, 128, 0, 128][usize::from(*index)];
        assert!((i32::from(px[0]) - want).abs() <= 2, "devicen: index {index} gave {}, want {want}", px[0]);
    }
}

/// A Separation image is written in the colour its tint transform gives each
/// sample, not as the samples themselves: with `/C0 [1] /C1 [0]` on a gray
/// alternate, sample 0 is no ink and so white. A Dart battery sees only the
/// PNG; the sample bytes the decoder read are not on any wire.
#[test]
fn a_separation_image_is_written_through_its_tint_transform() {
    let samples: Vec<u8> = (0..16 * 8).map(|i| (i * 2) as u8).collect();
    let case = Case {
        name: "separation",
        dict: "/Width 16 /Height 8 /ColorSpace [/Separation /Spot /DeviceGray \
               << /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] /BitsPerComponent 8"
            .to_string(),
        data: samples.clone(),
        width: 16,
        height: 8,
        encoding: "raw",
        color: "other",
        bits: 8,
        smask: None,
    };
    let doc = PdfDocument::from_bytes(pdf(std::slice::from_ref(&case))).expect("fixture parses");
    let items = extracted(&doc);
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].color, "other");
    let (w, h, color, pixels) = decode(&items[0].bytes);
    assert_eq!((w, h), (16, 8));
    let rgba = rgba_of(color, &pixels);
    for (i, (px, sample)) in rgba.chunks_exact(4).zip(&samples).enumerate() {
        let want = 255 - i32::from(*sample);
        for channel in &px[..3] {
            assert!((i32::from(*channel) - want).abs() <= 1, "pixel {i}: sample {sample} gave {channel}, want {want}");
        }
    }
}

/// A DeviceN image with no palette is written in the colour its tint
/// transform gives each pixel's inks, not as its samples read as CMYK: a
/// two-ink image (fewer inks than a pixel format holds) averages its inks and
/// inverts them, and a three-ink image with a PostScript tint transform
/// inverts each ink into one RGB channel. A Dart battery sees only the PNG;
/// the sample bytes the decoder read are not on any wire.
#[test]
fn a_devicen_image_is_written_through_its_tint_transform() {
    let pairs: Vec<u8> = (0..16 * 8).flat_map(|i| [(i * 2) as u8, 255 - (i * 3 % 256) as u8]).collect();
    let two = "/Width 16 /Height 8 /BitsPerComponent 8 /ColorSpace [/DeviceN [/A /B] /DeviceGray 6 0 R]";
    let function = stream_object(6, "/FunctionType 4 /Domain [0 1 0 1] /Range [0 1]", b"{ add 2 div 1 exch sub }");
    let (item, rgba) = only_image(one_image_pdf(two, &pairs, Some(function)));
    assert_eq!(item.color, "other");
    for (i, (px, ink)) in rgba.chunks_exact(4).zip(pairs.chunks_exact(2)).enumerate() {
        let want = 255.0 - (f64::from(ink[0]) + f64::from(ink[1])) / 2.0;
        for channel in &px[..3] {
            assert!((f64::from(*channel) - want).abs() <= 2.0, "two inks, pixel {i}: {ink:?} gave {channel}, want {want}");
        }
    }

    let triples: Vec<u8> =
        (0..16 * 8).flat_map(|i| [(i * 2) as u8, (i * 5 % 256) as u8, 255 - (i * 3 % 256) as u8]).collect();
    let three = "/Width 16 /Height 8 /BitsPerComponent 8 /ColorSpace [/DeviceN [/A /B /C] /DeviceRGB 6 0 R]";
    let invert = stream_object(
        6,
        "/FunctionType 4 /Domain [0 1 0 1 0 1] /Range [0 1 0 1 0 1]",
        b"{ 1 exch sub 3 1 roll 1 exch sub 3 1 roll 1 exch sub 3 1 roll }",
    );
    let (_, rgba) = only_image(one_image_pdf(three, &triples, Some(invert)));
    for (i, (px, ink)) in rgba.chunks_exact(4).zip(triples.chunks_exact(3)).enumerate() {
        for c in 0..3 {
            let want = 255 - i32::from(ink[c]);
            assert!((i32::from(px[c]) - want).abs() <= 2, "three inks, pixel {i} channel {c}: {ink:?} gave {}, want {want}", px[c]);
        }
    }
}
