//! An op on a handle that holds sources from earlier ops is given its own
//! sources alone, and one that needs data and brought none answers the error.
//!
//! No Dart battery sees the second half: the bridge never sends such a job
//! without its source, so only the request door can be asked.

use crate::cancel::CancelCheck;
use crate::host::bridge_api::{handle_request, own_sources, BoxedReader};
use crate::host::engine_state::EngineState;
use std::io::Cursor;

#[derive(Clone, Copy)]
enum Field<'a> {
    I32(i32),
    Str(&'a str),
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
            Field::Str(s) => (5, [&(s.len() as u32).to_le_bytes()[..], s.as_bytes()].concat()),
        };
        out.push(tag);
        out.extend_from_slice(&body);
    }
    out
}

/// The sources a web job would be given on a handle that holds two, with
/// `own` bytes of its own behind them.
fn job_sources(own: &[&[u8]]) -> Vec<BoxedReader> {
    let lengths: Vec<u8> = [5, 7]
        .into_iter()
        .chain(own.iter().map(|data| data.len()))
        .flat_map(|length| (length as f64).to_le_bytes())
        .collect();
    own_sources(&lengths, 2)
        .zip(own)
        .map(|((_, length), data)| {
            assert_eq!(length, data.len() as u64);
            BoxedReader(Box::new(Cursor::new(data.to_vec())))
        })
        .collect()
}

fn run(state: &mut EngineState, op: &str, fields: &[(&str, Field)], sources: Vec<BoxedReader>) -> Vec<u8> {
    handle_request(state, &request(op, fields), None, sources, Vec::new(), &CancelCheck::none())
}

fn handle_of(answer: &[u8]) -> i32 {
    assert_eq!(answer[0], 1, "{}", String::from_utf8_lossy(answer));
    let at = answer.windows(8).position(|w| w == b"handleId").unwrap() + 9;
    i32::from_le_bytes(answer[at..at + 4].try_into().unwrap())
}

/// The indices and lengths of a job's own sources, whatever its handle holds
/// in front of them.
#[test]
fn the_held_sources_are_not_the_ops() {
    let lengths: Vec<u8> = [5.0f64, 7.0, 9.0].into_iter().flat_map(f64::to_le_bytes).collect();
    let own = |held| own_sources(&lengths, held).collect::<Vec<_>>();
    assert_eq!(own(0), [(0, 5), (1, 7), (2, 9)]);
    assert_eq!(own(2), [(2, 9)]);
    assert_eq!(own(3), []);
}

/// Every op that takes data, on a handle holding sources, with none of its own.
#[test]
fn an_op_without_its_source_answers_the_error() {
    let mut state = EngineState::new();
    let document = super::support::pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>\nendobj\n".to_vec(),
    ]);
    let source = BoxedReader(Box::new(Cursor::new(document)));
    let editor = handle_of(&run(&mut state, "editorOpen", &[], vec![source]));
    let builder = handle_of(&run(&mut state, "builderCreate", &[], Vec::new()));

    let mut refused = |op: &str, fields: &[(&str, Field)]| {
        let answer = run(&mut state, op, fields, job_sources(&[]));
        let text = String::from_utf8_lossy(&answer);
        assert!(answer[0] != 1 && text.contains("source"), "{op}: {text}");
    };
    let editor = ("handleId", Field::I32(editor));
    let on_builder = ("handleId", Field::I32(builder));
    refused("editorMutate", &[editor, ("editOp", Field::Str("embedFile")), ("name", Field::Str("a.bin"))]);
    refused("editorMutate", &[editor, ("editOp", Field::Str("addImageStamp"))]);
    refused("editorMergeFrom", &[editor]);
    refused("builderAddImagePage", &[on_builder]);

    let begun = run(&mut state, "builderAddPage", &[on_builder], Vec::new());
    assert_eq!(begun[0], 1, "{}", String::from_utf8_lossy(&begun));
    for kind in ["image", "imageArtifact"] {
        let fields = [on_builder, ("pageOp", Field::Str(kind))];
        let answer = run(&mut state, "builderPageOp", &fields, job_sources(&[]));
        let text = String::from_utf8_lossy(&answer);
        assert!(answer[0] != 1 && text.contains("source"), "{kind}: {text}");
    }
}
