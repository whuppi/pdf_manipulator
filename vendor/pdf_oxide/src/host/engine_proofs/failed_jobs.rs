//! A job whose source read failed or was cancelled leaves its handle as if the
//! job had never run, keeps no reader of the job's own source, and does not
//! answer success.
//!
//! No Dart battery sees this: it needs one chosen read of the engine to fail,
//! every read in turn, and a look at whether the reader was dropped. The
//! channels are never freed here.

use crate::cancel::CancelCheck;
use crate::host::bridge_api::{handle_request, BoxedReader, BoxedWriter};
use crate::host::engine_state::EngineState;
use crate::host::native::callback_reader::CallbackReader;
use crate::host::native::callback_writer::CallbackWriter;
use crate::host::native::cancel::CancelFlags;
use crate::host::native::shared_buffer::{self as sb, read_channel as rc, write_channel as wc};
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, AtomicPtr, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

const OWN: usize = 0;
const DATA: usize = 1;
const CANCELLED: u8 = 2;

static CHANNEL: [AtomicPtr<u8>; 2] = [AtomicPtr::new(std::ptr::null_mut()), AtomicPtr::new(std::ptr::null_mut())];
static SOURCE: Mutex<[Vec<u8>; 2]> = Mutex::new([Vec::new(), Vec::new()]);
static SINK: AtomicPtr<u8> = AtomicPtr::new(std::ptr::null_mut());
static SAVED: Mutex<Vec<u8>> = Mutex::new(Vec::new());
/// Trips of the op under test, both channels, counted from 1.
static TRIPS: AtomicUsize = AtomicUsize::new(0);
static BAD_TRIP: AtomicUsize = AtomicUsize::new(usize::MAX);
/// Whether the chosen trip is cancelled rather than failed.
static CANCEL: AtomicBool = AtomicBool::new(false);

unsafe fn serve(which: usize) {
    let channel = CHANNEL[which].load(Ordering::SeqCst);
    let offset = sb::read_i64(channel, rc::OFFSET_REQUEST_OFFSET) as usize;
    let count = sb::read_i64(channel, rc::OFFSET_REQUEST_COUNT) as usize;
    let trip = TRIPS.fetch_add(1, Ordering::SeqCst) + 1;
    if trip == BAD_TRIP.load(Ordering::SeqCst) {
        if CANCEL.load(Ordering::SeqCst) {
            sb::set_cancelled(channel, rc::OFFSET_CANCEL);
        } else {
            sb::host_respond(channel, rc::OFFSET_REQUEST_SEQ, rc::OFFSET_RESPONSE, sb::FLAG_ERROR);
        }
        return;
    }
    let sources = SOURCE.lock().unwrap();
    let source = &sources[which];
    let n = count.min(source.len() - offset);
    std::ptr::copy_nonoverlapping(source[offset..].as_ptr(), sb::data_ptr(channel, rc::OFFSET_DATA), n);
    sb::write_i64(channel, rc::OFFSET_RESPONSE_LENGTH, n as i64);
    sb::host_respond(channel, rc::OFFSET_REQUEST_SEQ, rc::OFFSET_RESPONSE, sb::FLAG_READY);
}

unsafe extern "C" fn serve_own() {
    serve(OWN);
}

unsafe extern "C" fn serve_data() {
    serve(DATA);
}

unsafe extern "C" fn take_chunk() {
    let sink = SINK.load(Ordering::SeqCst);
    let length = sb::read_i64(sink, wc::OFFSET_CHUNK_LENGTH) as usize;
    let chunk = std::slice::from_raw_parts(sb::data_ptr(sink, wc::OFFSET_DATA), length);
    SAVED.lock().unwrap().extend_from_slice(chunk);
    sb::host_respond(sink, wc::OFFSET_REQUEST_SEQ, wc::OFFSET_RESPONSE, sb::FLAG_ACK);
}

/// The reader of the job's own source, telling whether it was dropped.
struct Tracked {
    inner: CallbackReader,
    dropped: Arc<AtomicBool>,
}

impl Read for Tracked {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.inner.read(buf)
    }
}

impl Seek for Tracked {
    fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
        self.inner.seek(pos)
    }
}

impl Drop for Tracked {
    fn drop(&mut self) {
        self.dropped.store(true, Ordering::SeqCst);
    }
}

fn channel(size: usize, sync_offset: usize) -> *mut u8 {
    // Leaked: a reader a failed test left behind must stay safe to call.
    let buf = Box::leak(vec![0u64; size.div_ceil(8)].into_boxed_slice());
    let ptr = buf.as_mut_ptr().cast::<u8>();
    unsafe { sb::init_sync(ptr, sync_offset) };
    ptr
}

fn reader(which: usize, notify: unsafe extern "C" fn()) -> CallbackReader {
    let buf = channel(rc::TOTAL_SIZE, rc::OFFSET_SYNC_PTR);
    CHANNEL[which].store(buf, Ordering::SeqCst);
    let len = SOURCE.lock().unwrap()[which].len() as u64;
    unsafe { CallbackReader::new(buf, notify, len, CancelFlags::unconnected()) }
}

// ── Requests ──

#[derive(Clone, Copy)]
enum Field {
    I32(i32),
    F64(f64),
    Bool(bool),
    Str(&'static str),
    Pages(&'static [i32]),
}

type Fields = &'static [(&'static str, Field)];

fn request(op: &str, handle: Option<i32>, fields: Fields) -> Vec<u8> {
    let mut all: Vec<(&str, Field)> = handle.map(|h| ("handleId", Field::I32(h))).into_iter().collect();
    all.extend_from_slice(fields);
    let mut out = vec![op.len() as u8];
    out.extend_from_slice(op.as_bytes());
    out.extend_from_slice(&(all.len() as u16).to_le_bytes());
    for (key, value) in all {
        out.push(key.len() as u8);
        out.extend_from_slice(key.as_bytes());
        match value {
            Field::I32(n) => {
                out.push(1);
                out.extend_from_slice(&n.to_le_bytes());
            },
            Field::F64(n) => {
                out.push(3);
                out.extend_from_slice(&n.to_le_bytes());
            },
            Field::Bool(b) => {
                out.push(4);
                out.push(u8::from(b));
            },
            Field::Str(s) => {
                out.push(5);
                out.extend_from_slice(&(s.len() as u32).to_le_bytes());
                out.extend_from_slice(s.as_bytes());
            },
            Field::Pages(pages) => {
                out.push(7);
                out.extend_from_slice(&(pages.len() as u32).to_le_bytes());
                for page in pages {
                    out.extend_from_slice(&page.to_le_bytes());
                }
            },
        }
    }
    out
}

fn run(state: &mut EngineState, request: Vec<u8>, sources: Vec<BoxedReader>) -> Vec<u8> {
    handle_request(state, &request, None, sources, Vec::new(), &CancelCheck::none())
}

// ── Documents ──

/// The objects in file order, each followed by filler longer than one trip,
/// so that reading an object takes a trip of its own.
fn spread_pdf(objects: &[(usize, &str)]) -> Vec<u8> {
    let mut out = b"%PDF-1.7\n".to_vec();
    let mut offsets = vec![0usize; objects.len() + 1];
    for (id, body) in objects {
        offsets[*id] = out.len();
        out.extend_from_slice(format!("{id} 0 obj\n{body}\nendobj\n%").as_bytes());
        out.extend_from_slice(&vec![b'f'; 70_000]);
        out.push(b'\n');
    }
    let xref = out.len();
    out.extend_from_slice(format!("xref\n0 {}\n0000000000 65535 f \n", offsets.len()).as_bytes());
    for offset in &offsets[1..] {
        out.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
    }
    out.extend_from_slice(
        format!("trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n", offsets.len()).as_bytes(),
    );
    out
}

const CONTENT: &str = "<< /Length 43 >>\nstream\nBT /F1 12 Tf 10 10 Td (hello world) Tj ET \nendstream";

/// Two pages with text, annotations in objects of their own, and one form
/// field.
fn own_document() -> Vec<u8> {
    spread_pdf(&[
        (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm 9 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 2 >>"),
        (3, "<< /Type /Pages /Parent 2 0 R /Kids [4 0 R 5 0 R] /Count 2 >>"),
        (4, "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 100 100] /Annots 6 0 R /Contents 10 0 R /Resources 11 0 R >>"),
        (5, "<< /Type /Page /Parent 3 0 R /MediaBox [0 0 100 100] /Annots 7 0 R /Contents 10 0 R /Resources 11 0 R >>"),
        (6, "[8 0 R 12 0 R]"),
        (7, "[]"),
        (8, "<< /Type /Annot /Subtype /Text /Rect [0 0 10 10] /Contents (note) >>"),
        (9, "<< /Fields [12 0 R] /DR << /Font << /Helv 13 0 R >> >> /DA (/Helv 0 Tf 0 g) >>"),
        (10, CONTENT),
        (11, "<< /Font << /F1 13 0 R >> >>"),
        (12, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (old) /Rect [20 20 60 30] /P 4 0 R >>"),
        (13, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
    ])
}

/// A form of one field, every part of it indirect.
fn merged_document() -> Vec<u8> {
    spread_pdf(&[
        (1, "<< /Type /Catalog /Pages 2 0 R /AcroForm 5 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R 10 0 R] /Count 2 /Resources 9 0 R >>"),
        (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] /Contents 11 0 R >>"),
        (4, "<< /Type /Annot /Subtype /Widget /FT /Tx /T (a) /Rect [0 0 10 10] /P 3 0 R >>"),
        (5, "<< /Fields 6 0 R /DR 7 0 R /DA (/F1 0 Tf 0 g) >>"),
        (6, "[4 0 R]"),
        (7, "<< /Font << /F1 8 0 R >> >>"),
        (8, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
        (9, "<< /Font << /F2 8 0 R >> >>"),
        (10, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>"),
        (11, "<< /Length 0 >>\nstream\n\nendstream"),
    ])
}

/// [`merged_document`] without `/DR`, so no read follows the one of `/Fields`.
fn merged_document_without_resources() -> Vec<u8> {
    let whole = String::from_utf8(merged_document()).unwrap();
    whole.replace("/DR 7 0 R ", "          ").into_bytes()
}

/// A page whose content reference names an object the xref does not have, so
/// the engine scans the file for it.
fn merged_document_with_a_dangling_reference() -> Vec<u8> {
    spread_pdf(&[
        (1, "<< /Type /Catalog /Pages 2 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 99 0 R >>"),
    ])
}

/// The same with the content object marked free in the xref.
fn merged_document_with_a_free_reference() -> Vec<u8> {
    let mut bytes = spread_pdf(&[
        (1, "<< /Type /Catalog /Pages 2 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R >>"),
        (4, "<< /Length 0 >>\nstream\n\nendstream"),
    ]);
    let entry = bytes.windows(9).rposition(|w| w == b" 00000 n ").unwrap() - 10;
    bytes[entry..entry + 19].copy_from_slice(b"0000000000 00001 f ");
    bytes
}

/// A JPEG header whose frame sits past two long application segments.
fn jpeg() -> Vec<u8> {
    let mut out = vec![0xFF, 0xD8];
    for _ in 0..2 {
        out.extend_from_slice(&[0xFF, 0xE1, 0xFF, 0xFF]);
        out.extend_from_slice(&vec![0u8; 0xFFFD]);
    }
    out.extend_from_slice(&[0xFF, 0xC0, 0, 17, 8, 0, 8, 0, 8, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0]);
    out.extend_from_slice(&[0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 0x3F, 0]);
    out.extend_from_slice(&vec![0u8; 200_000]);
    out.extend_from_slice(&[0xFF, 0xD9]);
    out
}

/// A PNG with alpha whose pixels span several trips.
fn png() -> Vec<u8> {
    let mut out = Vec::new();
    let mut encoder = png::Encoder::new(&mut out, 256, 256);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::NoCompression);
    let mut writer = encoder.write_header().unwrap();
    writer.write_image_data(&vec![7u8; 256 * 256 * 4]).unwrap();
    writer.finish().unwrap();
    out
}

// ── The sweep ──

#[derive(Clone, Copy, PartialEq)]
enum Handle {
    Doc,
    Editor,
    Builder,
}

#[derive(Clone, Copy)]
struct Scenario {
    name: &'static str,
    handle: Handle,
    op: &'static str,
    fields: Fields,
    /// The job's own source, when the op takes one.
    data: Option<fn() -> Vec<u8>>,
}

const fn editor(name: &'static str, op: &'static str, fields: Fields) -> Scenario {
    Scenario { name, handle: Handle::Editor, op, fields, data: None }
}

const fn doc(name: &'static str, op: &'static str, fields: Fields) -> Scenario {
    Scenario { name, handle: Handle::Doc, op, fields, data: None }
}

const fn with(scenario: Scenario, data: fn() -> Vec<u8>) -> Scenario {
    Scenario { data: Some(data), ..scenario }
}

const ALL: Field = Field::Bool(true);
const PLACED: Fields = &[
    ("editOp", Field::Str("addImageStamp")),
    ("pagesAll", ALL),
    ("x", Field::F64(1.0)),
    ("y", Field::F64(1.0)),
    ("width", Field::F64(10.0)),
    ("height", Field::F64(10.0)),
];
const EMBED: Fields = &[("editOp", Field::Str("embedFile")), ("name", Field::Str("a.bin"))];
const PAGE_IMAGE: Fields = &[("pageOp", Field::Str("image")), ("width", Field::F64(10.0)), ("height", Field::F64(10.0))];

const SCENARIOS: &[Scenario] = &[
    with(editor("merge", "editorMergeFrom", &[]), merged_document),
    with(editor("merge without DR", "editorMergeFrom", &[]), merged_document_without_resources),
    with(editor("merge dangling reference", "editorMergeFrom", &[]), merged_document_with_a_dangling_reference),
    with(editor("merge free reference", "editorMergeFrom", &[]), merged_document_with_a_free_reference),
    with(editor("image stamp jpeg", "editorMutate", PLACED), jpeg),
    with(editor("image stamp png", "editorMutate", PLACED), png),
    with(editor("embed file", "editorMutate", EMBED), jpeg),
    editor("text stamp", "editorMutate", &[("editOp", Field::Str("addStamp")), ("pagesAll", ALL)]),
    editor("watermark", "editorMutate", &[("editOp", Field::Str("watermark")), ("pagesAll", ALL), ("posType", Field::I32(0))]),
    editor("flatten forms", "editorMutate", &[("editOp", Field::Str("flattenForms")), ("pagesAll", ALL)]),
    editor("flatten annotations", "editorMutate", &[("editOp", Field::Str("flattenAnnotations")), ("pagesAll", ALL)]),
    editor(
        "set field value",
        "editorMutate",
        &[("editOp", Field::Str("setFormFieldValue")), ("fieldName", Field::Str("name")), ("value", Field::Str("new"))],
    ),
    editor("crop margins", "editorMutate", &[("editOp", Field::Str("cropMargins"))]),
    editor("unembed fonts", "editorMutate", &[("editOp", Field::Str("unembedStandardFonts"))]),
    #[cfg(feature = "rendering")]
    editor("reduce images", "editorMutate", &[("editOp", Field::Str("reduceImages")), ("pagesAll", ALL)]),
    editor("scrub metadata", "editorMutate", &[("editOp", Field::Str("scrubMetadata"))]),
    editor("sanitize", "editorMutate", &[("editOp", Field::Str("sanitize"))]),
    editor("remove field", "editorMutate", &[("editOp", Field::Str("removeFormField")), ("name", Field::Str("name"))]),
    editor("page info", "editorPageInfo", &[("pagesAll", ALL)]),
    editor("save", "editorSave", &[]),
    doc("extract", "extract", &[("page", Field::I32(1))]),
    doc("search", "search", &[("query", Field::Str("hello"))]),
    doc("page info of a document", "pageInfo", &[("pagesAll", ALL)]),
    doc("annotations", "annotations", &[("page", Field::I32(0))]),
    doc("form fields", "formFields", &[]),
    with(Scenario { name: "builder image page", handle: Handle::Builder, op: "builderAddImagePage", fields: &[], data: None }, jpeg),
    with(Scenario { name: "builder page image jpeg", handle: Handle::Builder, op: "builderPageOp", fields: PAGE_IMAGE, data: None }, jpeg),
    with(Scenario { name: "builder page image png", handle: Handle::Builder, op: "builderPageOp", fields: PAGE_IMAGE, data: None }, png),
];

fn open(scenario: Scenario, state: &mut EngineState) -> i32 {
    let opened = match scenario.handle {
        Handle::Builder => {
            let opened = run(state, request("builderCreate", None, &[]), Vec::new());
            let page = request("builderAddPage", Some(handle_of(&opened)), &[("width", Field::F64(100.0)), ("height", Field::F64(100.0))]);
            assert_eq!(run(state, page, Vec::new())[0], 1, "the builder takes a page");
            opened
        },
        Handle::Doc | Handle::Editor => {
            let op = if scenario.handle == Handle::Doc { "open" } else { "editorOpen" };
            run(state, request(op, None, &[]), vec![BoxedReader(Box::new(reader(OWN, serve_own)))])
        },
    };
    assert_eq!(opened[0], 1, "{}: the handle opens: {}", scenario.name, message(&opened));
    handle_of(&opened)
}

/// The `handleId` of an ok response.
fn handle_of(response: &[u8]) -> i32 {
    let at = response.windows(8).position(|w| w == b"handleId").expect("a handle id") + 8;
    i32::from_le_bytes(response[at + 1..at + 5].try_into().unwrap())
}

fn message(response: &[u8]) -> String {
    String::from_utf8_lossy(response).chars().filter(|c| !c.is_control()).collect()
}

/// Runs the op with the chosen trip failed or cancelled; returns its answer and
/// whether the reader of its own source was dropped.
fn run_op(scenario: Scenario, state: &mut EngineState, handle: i32, bad_trip: usize) -> (Vec<u8>, bool) {
    TRIPS.store(0, Ordering::SeqCst);
    BAD_TRIP.store(bad_trip, Ordering::SeqCst);
    let dropped = Arc::new(AtomicBool::new(false));
    let mut sources = Vec::new();
    if scenario.data.is_some() {
        let data = Tracked { inner: reader(DATA, serve_data), dropped: dropped.clone() };
        sources.push(BoxedReader(Box::new(data)));
    } else {
        dropped.store(true, Ordering::SeqCst);
    }
    let mut sinks = Vec::new();
    if scenario.op == "editorSave" {
        sinks.push(sink());
    }
    let answer = handle_request(state, &request(scenario.op, Some(handle), scenario.fields), None, sources, sinks, &CancelCheck::none());
    BAD_TRIP.store(usize::MAX, Ordering::SeqCst);
    // A cancel is sticky on a channel; the next job's lane revives it.
    for channel in &CHANNEL {
        let channel = channel.load(Ordering::SeqCst);
        if !channel.is_null() {
            sb::clear_cancelled(channel, rc::OFFSET_CANCEL);
        }
    }
    (answer, dropped.load(Ordering::SeqCst))
}

fn sink() -> BoxedWriter {
    let buf = channel(wc::TOTAL_SIZE, wc::OFFSET_SYNC_PTR);
    SINK.store(buf, Ordering::SeqCst);
    BoxedWriter::buffered(unsafe { CallbackWriter::new(buf, take_chunk, CancelFlags::unconnected()) })
}

/// What a caller sees of the handle: its saved bytes without the file
/// identifier, or for a document the answer of the op itself.
fn observe(scenario: Scenario, state: &mut EngineState, handle: i32) -> Vec<u8> {
    let save = match scenario.handle {
        Handle::Doc => return run_op(scenario, state, handle, usize::MAX).0,
        Handle::Editor => "editorSave",
        Handle::Builder => "builderSave",
    };
    SAVED.lock().unwrap().clear();
    let answer = handle_request(state, &request(save, Some(handle), &[]), None, Vec::new(), vec![sink()], &CancelCheck::none());
    assert_eq!(answer[0], 1, "{}: the handle saves: {}", scenario.name, message(&answer));
    let mut bytes = SAVED.lock().unwrap().clone();
    if let Some(at) = bytes.windows(4).rposition(|w| w == b"/ID ") {
        let end = at + bytes[at..].iter().position(|&b| b == b']').unwrap();
        bytes.drain(at..end);
    }
    bytes
}

/// No Dart battery sees it: it needs each read of each op to fail or be
/// cancelled in turn, and whether the job's reader was dropped, which no
/// answer of the engine carries.
#[test]
fn a_failed_or_cancelled_job_leaves_its_handle_as_it_was() {
    let mut wrong = Vec::new();
    for &scenario in SCENARIOS {
        *SOURCE.lock().unwrap() = [own_document(), scenario.data.map_or_else(Vec::new, |data| data())];
        CANCEL.store(false, Ordering::SeqCst);

        // What the op answers, and what the handle looks like, without it.
        let mut state = EngineState::new();
        let handle = open(scenario, &mut state);
        let untouched = observe(scenario, &mut state, handle);
        let mut state = EngineState::new();
        let handle = open(scenario, &mut state);
        assert!(observe(scenario, &mut state, handle) == untouched, "{}: two runs differ", scenario.name);

        let mut state = EngineState::new();
        let handle = open(scenario, &mut state);
        let (clean, _) = run_op(scenario, &mut state, handle, usize::MAX);
        let trips = TRIPS.load(Ordering::SeqCst);
        assert_eq!(clean[0], 1, "{}: the op succeeds on sound sources: {}", scenario.name, message(&clean));

        for cancel in [false, true] {
            let how = if cancel { "cancelled" } else { "failed" };
            for trip in 1..=trips {
                CANCEL.store(cancel, Ordering::SeqCst);
                let mut state = EngineState::new();
                let handle = open(scenario, &mut state);
                let (answer, dropped) = run_op(scenario, &mut state, handle, trip);
                let at = format!("{}: read {trip} of {trips} {how}", scenario.name);
                let ok_status = if cancel { answer[0] == CANCELLED } else { answer[0] == 0 };
                if !ok_status {
                    wrong.push(format!("{at}: answered {} {}", answer[0], message(&answer)));
                }
                if !dropped {
                    wrong.push(format!("{at}: the job's reader is kept"));
                }
                let after = observe(scenario, &mut state, handle);
                if after != untouched {
                    wrong.push(format!("{at}: the handle changed"));
                    if scenario.handle == Handle::Doc {
                        println!("{at}: was {:?} now {:?}", message(&untouched), message(&after));
                    }
                }
            }
        }
        println!("{}: {trips} reads, failed and cancelled", scenario.name);
    }
    assert!(wrong.is_empty(), "{} wrong\n{}", wrong.len(), wrong.join("\n"));
}
