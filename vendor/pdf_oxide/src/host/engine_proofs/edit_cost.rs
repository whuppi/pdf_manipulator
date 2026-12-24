//! What one edit costs after many earlier edits. An edit of a live editor
//! runs all or nothing, so what it keeps for the way back must follow what it
//! touches, not what the editor has staged.

use crate::cancel::CancelCheck;
use crate::host::bridge_api::{handle_request, BoxedReader};
use crate::host::engine_state::EngineState;
use crate::host::heap;
use std::io::Cursor;

/// One more page than the most edits measured, each with one text field.
const PAGES: usize = 5001;
const AT: [usize; 3] = [10, 1000, 5000];

enum Field<'a> {
    I32(i32),
    F64(f64),
    Str(&'a str),
    Bytes(&'a [u8]),
    Pages(i32),
}

fn request(op: &str, fields: &[(&str, Field)]) -> Vec<u8> {
    let mut out = vec![op.len() as u8];
    out.extend_from_slice(op.as_bytes());
    out.extend_from_slice(&(fields.len() as u16).to_le_bytes());
    for (key, value) in fields {
        out.push(key.len() as u8);
        out.extend_from_slice(key.as_bytes());
        let (tag, body): (u8, Vec<u8>) = match value {
            Field::I32(n) => (1, n.to_le_bytes().to_vec()),
            Field::F64(n) => (3, n.to_le_bytes().to_vec()),
            Field::Str(s) => (5, [&(s.len() as u32).to_le_bytes()[..], s.as_bytes()].concat()),
            Field::Bytes(b) => (6, [&(b.len() as u32).to_le_bytes()[..], b].concat()),
            Field::Pages(page) => (7, [1u32.to_le_bytes(), page.to_le_bytes()].concat()),
        };
        out.push(tag);
        out.extend_from_slice(&body);
    }
    out
}

fn document() -> Vec<u8> {
    let mut kids = String::new();
    let mut fields = String::new();
    for i in 0..PAGES {
        kids += &format!("{} 0 R ", 3 + 2 * i);
        fields += &format!("{} 0 R ", 4 + 2 * i);
    }
    let mut objects = vec![
        format!("1 0 obj\n<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [{fields}] >> >>\nendobj\n"),
        format!("2 0 obj\n<< /Type /Pages /Kids [{kids}] /Count {PAGES} >>\nendobj\n"),
    ];
    for i in 0..PAGES {
        objects.push(format!(
            "{} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [{} 0 R] >>\nendobj\n",
            3 + 2 * i,
            4 + 2 * i
        ));
        objects.push(format!(
            "{} 0 obj\n<< /Type /Annot /Subtype /Widget /FT /Tx /T (f{i}) /Rect [0 0 10 10] >>\nendobj\n",
            4 + 2 * i
        ));
    }
    let objects: Vec<Vec<u8>> = objects.into_iter().map(String::into_bytes).collect();
    super::support::pdf_from_objects(&objects)
}

fn png() -> Vec<u8> {
    let mut out = Vec::new();
    let mut encoder = png::Encoder::new(&mut out, 1, 1);
    encoder.set_color(png::ColorType::Rgb);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header().unwrap();
    writer.write_image_data(&[1, 2, 3]).unwrap();
    writer.finish().unwrap();
    out
}

/// The request of the edit numbered `n`, on page `n`.
fn edit(kind: &str, handle: i32, n: usize, image: &[u8]) -> Vec<u8> {
    let page = n as i32;
    let name = format!("f{n}");
    let (op_name, mut fields): (&str, Vec<(&str, Field)>) = match kind {
        "page property" => ("setRotation", vec![("pages", Field::Pages(page)), ("rotation", Field::Str("r90"))]),
        "image stamp" => (
            "addImageStamp",
            vec![("pages", Field::Pages(page)), ("imageData", Field::Bytes(image)), ("width", Field::F64(5.0))],
        ),
        "text stamp (added objects)" => ("addStamp", vec![("pages", Field::Pages(page))]),
        "background watermark" => (
            "watermark",
            vec![("pages", Field::Pages(page)), ("layer", Field::Str("background")), ("posType", Field::I32(0))],
        ),
        "form field value" => ("setFormFieldValue", vec![("fieldName", Field::Str(&name)), ("value", Field::Str("x"))]),
        _ => unreachable!(),
    };
    fields.insert(0, ("handleId", Field::I32(handle)));
    fields.insert(1, ("editOp", Field::Str(op_name)));
    request("editorMutate", &fields)
}

/// Bytes held above the start, and allocations made, by an edit after `AT`
/// earlier edits of the pages before it. The measured edit goes on the last
/// page, which holds the undo alone to account, or with `spread` on page `n`
/// after `n` edits, which also holds finding the page to account.
fn costs(kind: &str, spread: bool, document: &[u8]) -> Vec<(usize, usize)> {
    let image = png();
    let mut state = EngineState::new();
    let source = BoxedReader(Box::new(Cursor::new(document.to_vec())));
    let opened = handle_request(&mut state, &request("editorOpen", &[]), None, vec![source], Vec::new(), &CancelCheck::none());
    assert_eq!(opened[0], 1, "the editor opens");
    let at = opened.windows(8).position(|w| w == b"handleId").unwrap() + 9;
    let handle = i32::from_le_bytes(opened[at..at + 4].try_into().unwrap());

    let mut run = |n: usize| {
        let request = edit(kind, handle, n, &image);
        let answer = handle_request(&mut state, &request, None, Vec::new(), Vec::new(), &CancelCheck::none());
        assert_eq!(answer[0], 1, "{kind} {n}: {}", String::from_utf8_lossy(&answer));
    };
    let mut measured = Vec::new();
    // The first edit of the last page reads every page before it.
    if !spread {
        run(PAGES - 1);
    }
    let mut done = 0;
    for count in AT {
        while done < count {
            run(done);
            done += 1;
        }
        let page = if spread { done } else { PAGES - 1 };
        let calls = heap::allocations();
        let ((), grew) = heap::growth(|| run(page));
        measured.push((grew, heap::allocations() - calls));
        done += usize::from(spread);
    }
    measured
}

/// No Dart battery sees it: it counts the engine's own allocations, which no
/// wire op reads.
#[test]
fn an_edit_costs_what_it_touches_not_what_is_staged() {
    let document = document();
    let mut wrong = Vec::new();
    let kinds = ["page property", "image stamp", "text stamp (added objects)", "form field value", "background watermark"];
    for (kind, spread) in kinds.iter().flat_map(|&kind| [(kind, false), (kind, true)]) {
        let measured = costs(kind, spread, &document);
        let kind = format!("{kind}{}", if spread { ", page n" } else { "" });
        for (&count, &(bytes, calls)) in AT.iter().zip(&measured) {
            println!("COST {kind:36} after {count:5} edits: {calls:7} allocations, {bytes:9} bytes");
        }
        let (first, last) = (measured[0], measured[measured.len() - 1]);
        // Drawing under a page's content reads that page. Reading the whole
        // page tree for it, on each call, is many times this bound.
        if kind.starts_with("background watermark") && last.1 > 5_000 {
            wrong.push(format!("{kind}: {} allocations for one page of {PAGES}", last.1));
        }
        // The margin covers a staged map doubling on the measured edit and the
        // page-bounded copies, not a copy of what is staged.
        if last.1 > first.1 + 200 {
            wrong.push(format!("{kind}: {} allocations after {} edits, {} after {}", last.1, AT[2], first.1, AT[0]));
        }
        if last.0 > first.0 + 256 * 1024 {
            wrong.push(format!("{kind}: {} bytes after {} edits, {} after {}", last.0, AT[2], first.0, AT[0]));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
