//! Files of a few megabytes that ask for gigabytes. No stream or object of one
//! may expand past the limit; refusing with a typed error or reading on without
//! what was refused are both right.

use std::path::Path;

use pdf_oxide::host::heap::EXPANSION_LIMIT_BYTES;

use super::{call, i32v, re, sink, source, step, strv, PdfOut, MIB};

/// Decoded bytes of the zero bomb: twice what a job may hold.
const BOMB: u64 = 2 * EXPANSION_LIMIT_BYTES as u64;

/// What a job over one of these may peak at: the limit, and what it reads besides.
const CEILING: usize = EXPANSION_LIMIT_BYTES + 64 * MIB;

/// A zlib stream of `head` followed by `len` bytes of `unit` repeated.
fn deflated(head: &[u8], unit: &[u8], len: u64) -> Result<Vec<u8>, String> {
    use std::io::Write;
    let chunk = unit.repeat(MIB / unit.len());
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
    z.write_all(head).map_err(|e| format!("bomb: {e}"))?;
    let mut left = len;
    while left > 0 {
        let n = chunk.len().min(left as usize);
        z.write_all(&chunk[..n]).map_err(|e| format!("bomb: {e}"))?;
        left -= n as u64;
    }
    z.finish().map_err(|e| format!("bomb: {e}"))
}

/// One page that shows text in a font whose ToUnicode map is `cmap`.
fn page_with_cmap(path: &Path, cmap: &[u8]) -> Result<(), String> {
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    let content = b"BT /F1 10 Tf 10 700 Td (AB) Tj ET\n";
    out.stream(4, "", content.len() as u64, content.as_slice())?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Bomb /ToUnicode 6 0 R >>")?;
    out.stream(6, "/Filter /FlateDecode", cmap.len() as u64, cmap)?;
    out.finish()
}

/// One page whose resources are a member of an object stream: an array of
/// integers that is 1 GiB of text once decoded, several times that as
/// objects. The table is a cross-reference stream, which alone can name a
/// packed member.
fn page_with_packed_array(path: &Path) -> Result<(), String> {
    let table = b"6 0 ";
    let mut head = table.to_vec();
    head.extend_from_slice(b"<< /Font << >> /X [");
    let packed = deflated(&head, b"0 ", BOMB / 2)?;
    let mut bytes = b"%PDF-1.5\n".to_vec();
    let mut offsets = Vec::new();
    for (id, body) in [
        (1, "<< /Type /Catalog /Pages 2 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        (
            3,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources 6 0 R /Contents 4 0 R >>",
        ),
        (4, "<< /Length 4 >>\nstream\nq Q\n\nendstream"),
    ] {
        offsets.push(bytes.len() as u32);
        bytes.extend_from_slice(format!("{id} 0 obj\n{body}\nendobj\n").as_bytes());
    }
    offsets.push(bytes.len() as u32);
    bytes.extend_from_slice(
        format!(
            "5 0 obj\n<< /Type /ObjStm /N 1 /First {} /Filter /FlateDecode /Length {} >>\nstream\n",
            table.len(),
            packed.len()
        )
        .as_bytes(),
    );
    bytes.extend_from_slice(&packed);
    bytes.extend_from_slice(b"\nendstream\nendobj\n");
    let xref_at = bytes.len() as u32;
    // Object 0 is free; 1 to 5 sit in the file; 6 is member 0 of stream 5.
    let mut rows = vec![0, 0, 0, 0, 0, 0xFF, 0xFF];
    let mut row = |kind: u8, second: u32, third: u16| {
        rows.push(kind);
        rows.extend_from_slice(&second.to_be_bytes());
        rows.extend_from_slice(&third.to_be_bytes());
    };
    for offset in &offsets {
        row(1, *offset, 0);
    }
    row(2, 5, 0);
    row(1, xref_at, 0);
    bytes.extend_from_slice(
        format!(
            "7 0 obj\n<< /Type /XRef /Size 8 /W [1 4 2] /Root 1 0 R /Length {} >>\nstream\n",
            rows.len()
        )
        .as_bytes(),
    );
    bytes.extend_from_slice(&rows);
    bytes.extend_from_slice(format!("\nendstream\nendobj\nstartxref\n{xref_at}\n%%EOF\n").as_bytes());
    std::fs::write(path, bytes).map_err(|e| format!("bomb: {e}"))
}

/// A content stream whose `/Length` claims terabytes.
fn page_with_lying_length(path: &Path) -> Result<(), String> {
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>")?;
    out.object(4, "<< /Length 999999999999 >>\nstream\nq Q\nendstream")?;
    out.finish()
}

/// Opens `path`, extracts its text to `sink_path` and disposes. A refusal of
/// either is allowed, and is what `must_refuse` asks for.
fn read_text(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    path: &Path,
    sink_path: &Path,
    must_refuse: bool,
) -> Result<(), String> {
    // A refusal names the limit; any other error is a broken probe.
    let refused = |e: String| match e.contains("expands past") {
        true => {
            eprintln!("memprobe: refused: {e}");
            Ok(())
        }
        false => Err(e),
    };
    let resp = match call(state, re("open"), vec![source(path)], vec![]) {
        Ok(resp) => resp,
        Err(e) => return refused(e),
    };
    let hid = resp.i32("handleId").expect("open returns handleId");
    let text = re("extract").put("handleId", i32v(hid)).put("format", strv("plainText"));
    match call(state, text, vec![], vec![sink(sink_path)]) {
        Err(e) => refused(e)?,
        Ok(_) if must_refuse => return Err("read on past an object it cannot hold".to_string()),
        Ok(_) => {}
    }
    call(state, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
    Ok(())
}

pub(super) fn run(failed: &std::cell::Cell<bool>, dir: &Path) -> Result<(), String> {
    let cmap = dir.join("bomb_cmap.pdf");
    page_with_cmap(&cmap, &deflated(b"", &[0], BOMB)?)?;
    let packed = dir.join("bomb_objstm.pdf");
    page_with_packed_array(&packed)?;
    let lying = dir.join("bomb_length.pdf");
    page_with_lying_length(&lying)?;
    // What is refused is part of the file's meaning, so its refusal is the
    // op's: an oversized font map changes the text as much as a packed object.
    for (name, path, ceiling, must_refuse) in [
        ("bomb-cmap", &cmap, CEILING, true),
        ("bomb-objstm", &packed, CEILING, true),
        ("bomb-length", &lying, 16 * MIB, false),
    ] {
        let text = dir.join(format!("{name}_extractAll.txt"));
        step(failed, "extractAll", name, ceiling, |st| read_text(st, path, &text, must_refuse));
        let _ = std::fs::remove_file(&text);
        let _ = std::fs::remove_file(path);
    }
    Ok(())
}
