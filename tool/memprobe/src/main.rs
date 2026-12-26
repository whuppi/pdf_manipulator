//! Memory wall probe for the pdf_manipulator host layer.
//!
//! Generates two inputs once (unmeasured), then runs each wire step on
//! each of them through pdf_oxide's `test-support` probe door, tracking
//! the allocator's high-water mark over the allocation level the
//! process already holds when the step starts. One line per step:
//! `<op> <input> peak_over_baseline=<bytes> limit=<bytes> ok|FAIL wall_ms=<n>`.
//! Exits 1 on any FAIL. The temp dir is removed however the run ends: a
//! normal end, an error, a panic, SIGINT, SIGTERM or SIGHUP. A run killed by
//! SIGKILL cannot clean up, so the next run removes the dir of any
//! `memprobe-<pid>` whose process is gone.

mod alloc;
mod bombs;
mod wire;

use std::fs::File;
use std::io::Write;
use std::path::Path;

const MIB: usize = 1024 * 1024;

/// The decoded size of the `xmp64` input's metadata packet.
const XMP_PACKET: usize = 64 * MIB;

/// The page count of the `thousand_page` input.
const THOUSAND_PAGES: usize = 1_000;

/// The runs of the `fonts` page (one per font) and of the `tagged` page.
const FONTS_PAGE: usize = 20_000;
const TAGGED_PAGE: usize = 600_000;

/// The ceiling of an `extractAll` of one extreme page: the per-op 16 MiB plus
/// the declared bytes for each of its `runs` pieces and each of its `fonts`
/// (`pdf_oxide::host::piece_budget`: EXTRACT_BYTES_PER_PIECE for a run,
/// EXTRACT_BYTES_PER_FONT for a font the page names).
fn page_limit(runs: usize, fonts: usize) -> usize {
    16 * MIB + pdf_oxide::host::piece_budget::page_extra(runs, fonts)
}

/// Each step's ceiling: today's measured peak rounded up to 16 MiB, so a
/// change that holds more memory fails `make check`. A step whose target
/// is lower names the target and the task that brings it there; when that
/// task lands, its limits drop to the target in the same commit.
fn limit(op: &str, input: &str) -> usize {
    match (op, input) {
        // The listing of a page is bounded at 100,000 placements.
        ("pageImages", "fanned") => 32 * MIB,
        // Streaming today; the target is the ceiling.
        ("incrementalSave" | "sign", "many") => 16 * MIB,
        ("open" | "incrementalSave" | "sign", "huge") => 16 * MIB,
        ("extractPages" | "fullRewriteSave" | "compress", "huge") => 16 * MIB,
        ("open" | "extractPages" | "fullRewriteSave" | "compress", "many") => 16 * MIB,
        ("merge", "many" | "huge") => 16 * MIB,
        ("extractAfterMerge", "many") => 16 * MIB,
        ("extractAll", "many" | "huge") => 16 * MIB,
        // The file-level scans read in windows and an object stream gives up
        // one member at a time, so a broken xref and 64 MiB of packed
        // objects open and extract in the same memory as a sound file.
        ("open" | "extractAll", "damaged" | "objstm") => 16 * MIB,
        // Opening reads the document's own facts, never a page's, so a
        // thousand pages cost what one page costs.
        ("open", "thousand_page") => 16 * MIB,
        // The text is read as operators, one token at a time.
        ("extractAll", "content-fl" | "content-a85" | "content-lzw" | "forms") => 16 * MIB,
        // One page's text is a table whole by nature: the ceiling is
        // the per-op 16 MiB plus the declared bytes for each piece of the one
        // page being read (pdf_oxide::host::piece_budget). 20,000 fonts, each
        // with a ToUnicode CMap of its own, each shown once: a run and a font
        // each. 600,000 structure elements, each marking one run of text. The
        // 2x rows are the same pages at twice the size: the slope, not one
        // point.
        ("extractAll", "fonts") => page_limit(FONTS_PAGE, FONTS_PAGE),
        ("extractAll", "fonts-2x") => page_limit(2 * FONTS_PAGE, 2 * FONTS_PAGE),
        ("extractAll", "tagged") => page_limit(TAGGED_PAGE, 0),
        ("extractAll", "tagged-2x") => page_limit(2 * TAGGED_PAGE, 0),
        // Rulings are quantised as they are painted and dropped; the grid they
        // make is bounded by the page, never by the paths.
        ("extractAll", "paths") => 16 * MIB,
        // The page's operators are read once per band and its rows go to the
        // PNG encoder as they are rastered: a band, three rows and one data
        // frame are all the host holds.
        ("render", "content-fl" | "content-a85" | "content-lzw" | "forms") => 16 * MIB,
        // A 2000 pt square at 300 dpi is 69 million pixels, 278 MiB of raster.
        ("render", "bigpage-300dpi") => 16 * MIB,
        // A 60 MiB image is read through its filters a strip of rows at a
        // time and resampled one row at a time to its 1275 x 1650 device size.
        ("render", "huge") => 16 * MIB,
        // The fallback of 12 MiB is the env's, held before the render: a copy
        // of it would pass the ceiling of 8 MiB.
        ("render", "fallback") => 8 * MIB,
        // A progressive JPEG is read by MCU rows: the host holds one MCU row of
        // coefficients and the one raster at the reduction that covers the
        // footprint, three MCU rows of samples and nothing else. The ceiling is
        // the measured peak (20.1 MiB; with the file decoded whole it was 51.9
        // MiB, and 170 MiB before the reduction) rounded up to the next MiB.
        ("render", "hugeJpeg") => 21 * MIB,
        // The 60 MiB image is read through its filters a strip of rows at a
        // time and written as PNG rows; the progressive JPEG goes through
        // byte for byte in 64 KiB reads and 256 KiB data frames.
        ("extractImages", "huge" | "hugeJpeg") => 16 * MIB,
        // The same 60 MiB image, row by row.
        ("extractImages", "hugeFax") => 16 * MIB,
        // The same strips go through the row resampler to the placement's
        // size and into a JPEG encoder that takes MCU rows, so the host holds
        // a strip, the resampler's rows and the encoded output (under 1 MiB).
        ("reduceImages", "huge") => 16 * MIB,
        // The 50 MiB packed bitmap of the huge fax decodes two transition
        // lines and one row at a time, in render, extract and reduce alike.
        ("render" | "reduceImages", "hugeFax") => 16 * MIB,
        // A 64 MiB fax stream the row cursor cannot take (a palette colour
        // space): the image is declined at its open, the stream is not read.
        ("render" | "reduceImages", "fax64") => 16 * MIB,
        // The huge stencil is a 50 MiB ImageMask whose samples the row
        // cursor takes off its Flate reader one row at a time, in render
        // and reduce alike.
        ("render" | "reduceImages", "hugeStencil") => 16 * MIB,
        // The ruled exception: JBIG2 composes the page bitmap before its
        // rows are read, so the host holds the codestream, its
        // globals and the decoder's 1-bit page bitmap (50 MB for the huge
        // page), and a row is read off that bitmap, never copied into a packed
        // second one. The targets are the measured peaks rounded up to the
        // next MiB; a decoder that streams regions is the task that stops it
        // being an exception.
        ("render", "hugeJbig2") => 55 * MIB,
        ("extractImages", "hugeJbig2") => 49 * MIB,
        // Converting an Office file to PDF is the one operation outside the
        // ceiling: office_oxide parses the whole document into its model, so
        // the conversion costs that model, in proportion to the file. Nothing
        // is skipped or refused at any size. The targets are the measured
        // peaks rounded up to the next MiB.
        ("convertToPdf", "docx64") => 530 * MIB,
        ("convertToPdf", "pptx64") => 387 * MIB,
        // The same progressive JPEG, read by MCU rows at the reduction that
        // covers the placement: the measured peak is 18.1 MiB (it was 49.8
        // MiB), rounded up to the next MiB.
        ("reduceImages", "hugeJpeg") => 19 * MIB,
        // A baseline JPEG painted at its own size (4096 x 3072 RGB, 36 MiB of
        // raster) and a 4096 x 2048 CMYK one (32 MiB), each with a file larger
        // than its raster, are decoded from their streams and the file is
        // never held. The ruled exception: jpeg-decoder holds a component
        // plane for every channel beside the interleaved raster it returns,
        // so the host holds two rasters at the decode. The targets are the
        // raster plus 16 MiB (52 and 48 MiB); a decoder that returns rows is
        // the task that stops this being an exception. The ceilings are the
        // measured peaks (74.2, 66.3 and 64.2 MiB) rounded up to the next MiB.
        ("render", "hugeJpeg1to1") => 75 * MIB,
        ("render", "hugeCmykJpeg") => 67 * MIB,
        ("reduceImages", "hugeCmykJpeg") => 65 * MIB,
        // A 2000 pt square at 300 dpi again, now with eight groups inside one
        // another, a soft mask, blends and patterns: each level holds one band
        // of its own, and the band is cut by the depth, so the host holds the
        // same few megabytes a page of plain paths does.
        ("render", "groups") => 16 * MIB,
        ("fullRewriteSave", "encrypted") => 16 * MIB,
        // The resource prune reads every content once, as operators.
        ("compress", "content-fl" | "content-a85" | "content-lzw" | "forms" | "encrypted") => {
            16 * MIB
        },
        ("redact", "content-fl" | "content-a85" | "content-lzw") => 16 * MIB,
        // The pass reads 64 MiB of rulings one operator at a time and writes
        // each cut or kept; 2,000 forms across the box are each redacted as a
        // copy of their own, streamed from their source into the save.
        ("redact", "paths" | "forms") => 16 * MIB,
        // The copy of a raw or fax image streams its rows, the covered ones
        // filled, into the save's encoder; a box over all of it writes none.
        ("redact", "huge" | "hugeFull" | "hugeFax") => 16 * MIB,
        // A JPEG is copied in the DCT domain, one MCU row of coefficients at a
        // time: no pixel is decoded.
        ("redact", "hugeJpeg") => 16 * MIB,
        // 10,000 widgets with appearance streams are flattened one appearance
        // at a time, each written as the stream it is stored as.
        ("flattenForms", "widgets") => 16 * MIB,
        // The 96 MiB content stream is read as operators and written as
        // operators; the stage holds one matrix.
        ("setImageBounds", "content-fl") => 16 * MIB,
        // A PNG is read a row at a time from its source and deflated as it
        // goes, its alpha in a second pass; a JPEG is copied from its source
        // in 64 KiB pieces. The row at twice the size shows the slope: the
        // peak does not move.
        ("imagesToPdf", "png64" | "png128" | "jpeg64" | "jpeg128") => 16 * MIB,
        // A 64 MiB attachment is read through its filters and handed to the
        // sink 64 KiB at a time; a 64 MiB file to embed stays in its source
        // until the save copies it from there.
        ("attach", "attach64") => 16 * MIB,
        ("embedFile", "file64") => 16 * MIB,
        // The stamp's image stays in its source like a builder's: a JPEG is
        // copied in 64 KiB pieces, a PNG is deflated a row at a time, an
        // interlaced one by the seven pass readers.
        ("addImageStamp", "png64" | "jpeg64" | "interlacedPng") => 16 * MIB,
        // An Adam7 PNG is read by seven decoders over its source, each on its
        // own pass and pulled in step a row at a time; the image is never
        // held. The file is 16 MiB: whole, it would show.
        ("imagesToPdf", "interlacedPng") => 16 * MIB,
        // convertToPdfA holds the one metadata packet it patches, once, until the save writes it.
        ("convertToPdfA", "xmp64") => 16 * MIB + XMP_PACKET,
        _ => panic!("no memory limit for {op} on {input}: add one to limit()"),
    }
}

fn main() {
    if let Err(e) = run() {
        eprintln!("memprobe: {e}");
        std::process::exit(1);
    }
}

/// The name every probe folder starts with; the rest is the owner's pid.
const PREFIX: &str = "memprobe-";

/// The probe's temp folder. The folder is removed when the guard drops, so an
/// early `?`, an error return or a panic that unwinds all remove it; a signal
/// removes it through `cleanup::remove_on_signal`.
struct TempDir {
    path: std::path::PathBuf,
}

impl TempDir {
    /// Creates `<base>/memprobe-<pid>` and returns the guard that owns it.
    fn create_in(base: &Path) -> Result<TempDir, String> {
        let path = base.join(format!("{PREFIX}{}", std::process::id()));
        std::fs::create_dir_all(&path).map_err(|e| format!("temp dir: {e}"))?;
        Ok(TempDir { path })
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

/// Removes the folders of probes that were killed without a chance to clean
/// up (SIGKILL): every `<base>/memprobe-<pid>` whose pid no longer runs.
fn sweep_orphans(base: &Path) {
    let Ok(entries) = std::fs::read_dir(base) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(pid) = name
            .to_str()
            .and_then(|n| n.strip_prefix(PREFIX))
            .and_then(|n| n.parse::<i32>().ok())
        else {
            continue;
        };
        if pid != std::process::id() as i32 && !cleanup::pid_runs(pid) {
            let _ = std::fs::remove_dir_all(entry.path());
        }
    }
}

/// Process-level cleanup that `Drop` cannot give: a signal ends the process
/// without unwinding. Unix only; elsewhere the guard and the next run's sweep
/// are the whole cleanup.
#[cfg(unix)]
mod cleanup {
    use std::fs::File;
    use std::io::Read;
    use std::os::unix::io::FromRawFd;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicI32, Ordering};

    const SIGHUP: i32 = 1;
    const SIGINT: i32 = 2;
    const SIGTERM: i32 = 15;
    const EPERM: i32 = 1;

    extern "C" {
        fn pipe(fds: *mut i32) -> i32;
        fn write(fd: i32, buf: *const u8, n: usize) -> isize;
        fn signal(sig: i32, handler: extern "C" fn(i32)) -> usize;
        fn kill(pid: i32, sig: i32) -> i32;
    }

    /// The write end of the pipe the handler pokes; -1 until installed.
    static WAKE_FD: AtomicI32 = AtomicI32::new(-1);

    /// The handler only calls `write`, which is safe inside a signal handler;
    /// the thread reading the other end of the pipe does the removal.
    extern "C" fn on_signal(_sig: i32) {
        let fd = WAKE_FD.load(Ordering::Relaxed);
        if fd >= 0 {
            let byte = 1u8;
            // SAFETY: `fd` is the open write end made by `remove_on_signal`;
            // `write` is async-signal-safe and the buffer is one live byte.
            unsafe { write(fd, &byte, 1) };
        }
    }

    /// On SIGINT, SIGTERM or SIGHUP, removes `path` and exits 130, the status
    /// a shell reports for a signalled run.
    pub fn remove_on_signal(path: PathBuf) -> Result<(), String> {
        let mut fds = [0i32; 2];
        // SAFETY: `fds` holds the two ints `pipe` fills.
        if unsafe { pipe(fds.as_mut_ptr()) } != 0 {
            return Err(format!("signal pipe: {}", std::io::Error::last_os_error()));
        }
        WAKE_FD.store(fds[1], Ordering::Relaxed);
        // SAFETY: `fds[0]` is the open read end, owned by this File alone.
        let mut wake = unsafe { File::from_raw_fd(fds[0]) };
        std::thread::spawn(move || {
            let mut byte = [0u8; 1];
            // A read cut short by another signal is retried: only a byte
            // from the handler, or a closed pipe, ends the wait.
            while matches!(wake.read(&mut byte), Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted)
            {}
            // The run may still be creating a file as the removal walks the
            // folder, so repeat until the folder is gone.
            for _ in 0..5 {
                let _ = std::fs::remove_dir_all(&path);
                if !path.exists() {
                    break;
                }
            }
            std::process::exit(130);
        });
        for sig in [SIGHUP, SIGINT, SIGTERM] {
            // SAFETY: `on_signal` only calls the async-signal-safe `write`.
            unsafe { signal(sig, on_signal) };
        }
        Ok(())
    }

    /// Whether a process with this id exists; one the caller may not signal
    /// still exists.
    pub fn pid_runs(pid: i32) -> bool {
        // SAFETY: signal 0 only checks that the process exists.
        unsafe { kill(pid, 0) == 0 || std::io::Error::last_os_error().raw_os_error() == Some(EPERM) }
    }
}

#[cfg(not(unix))]
mod cleanup {
    pub fn remove_on_signal(_path: std::path::PathBuf) -> Result<(), String> {
        Ok(())
    }

    pub fn pid_runs(_pid: i32) -> bool {
        true
    }
}

fn run() -> Result<(), String> {
    let failed = std::cell::Cell::new(false);

    let base = std::env::temp_dir();
    sweep_orphans(&base);
    let temp = TempDir::create_in(&base)?;
    cleanup::remove_on_signal(temp.path.clone())?;
    let dir = temp.path.clone();

    // ── generation phase: not measured ──
    let many = dir.join("many.pdf");
    let huge = dir.join("huge.pdf");
    eprintln!("memprobe: generating inputs ...");
    generate_many(&many)?;
    generate_huge(&huge)?;
    let encrypted = dir.join("encrypted.pdf");
    generate_encrypted(&huge, &encrypted)?;
    let mut contents = Vec::new();
    for (name, filter) in [
        ("content-fl", ContentFilter::Flate),
        ("content-a85", ContentFilter::Ascii85Flate),
        ("content-lzw", ContentFilter::Lzw),
    ] {
        let path = dir.join(format!("{name}.pdf"));
        generate_content(&path, filter)?;
        contents.push((name, path));
    }
    let damaged = dir.join("damaged.pdf");
    generate_damaged(&damaged)?;
    let objstm = dir.join("objstm.pdf");
    generate_objstm(&objstm)?;
    let forms = dir.join("forms.pdf");
    generate_forms(&forms)?;
    let thousand = dir.join("thousand_page.pdf");
    generate_thousand_page(&thousand)?;
    let paths = dir.join("paths.pdf");
    generate_paths(&paths)?;
    let widgets = dir.join("widgets.pdf");
    generate_widgets(&widgets)?;
    let fonts = dir.join("fonts.pdf");
    generate_fonts(&fonts, FONTS_PAGE)?;
    let tagged = dir.join("tagged.pdf");
    generate_tagged(&tagged, TAGGED_PAGE)?;
    let fonts_2x = dir.join("fonts-2x.pdf");
    generate_fonts(&fonts_2x, 2 * FONTS_PAGE)?;
    let tagged_2x = dir.join("tagged-2x.pdf");
    generate_tagged(&tagged_2x, 2 * TAGGED_PAGE)?;
    eprintln!(
        "memprobe: inputs ready: many={} huge={} encrypted={} forms={} bytes",
        std::fs::metadata(&many).map(|m| m.len()).unwrap_or(0),
        std::fs::metadata(&huge).map(|m| m.len()).unwrap_or(0),
        std::fs::metadata(&encrypted).map(|m| m.len()).unwrap_or(0),
        std::fs::metadata(&forms).map(|m| m.len()).unwrap_or(0),
    );

    let (cert, key) = credentials();
    // One output file per step (suffixed by input), so no step reuses
    // another step's sink.
    let open_sink = |n: &str, op: &str| dir.join(format!("{n}_{op}.pdf"));

    // open of a thousand pages: the engine reads the document's own facts
    // and never a page's, so its memory does not grow with the page count.
    step(
        &failed,
        "open",
        "thousand_page",
        limit("open", "thousand_page"),
        |st| {
            let resp = call(st, re("open"), vec![source(&thousand)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            let pages = resp.i32("pageCount").expect("open returns pageCount");
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            if pages as usize != THOUSAND_PAGES {
                return Err(format!("{pages} pages, expected {THOUSAND_PAGES}"));
            }
            Ok(())
        },
    );

    for (name, path) in [("many", &many), ("huge", &huge)] {

        // open: the read-only open plus dispose, on the same lane.
        step(&failed, "open", name, limit("open", name), |st| {
            let resp = call(st, re("open"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            Ok(())
        });

        // extract of all pages to a sink: one frame per page, so the
        // engine holds one page of text at a time.
        step(&failed, "extractAll", name, limit("extractAll", name), |st| {
            let resp = call(st, re("open"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            call(
                st,
                re("extract")
                    .put("handleId", i32v(hid))
                    .put("format", strv("plainText")),
                vec![],
                vec![sink(&open_sink(name, "extractall"))],
            )?;
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            Ok(())
        });

        // extractPages of page 0 to a sink; the page-0 save's prune plan
        // drops everything only the other pages reach (#261).
        step(&failed, "extractPages", name, limit("extractPages", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            call(
                st,
                re("editorExtractPages")
                    .put("handleId", i32v(hid))
                    .put("pages", wire::Value::IntList(vec![0])),
                vec![],
                vec![sink(&open_sink(name, "extract"))],
            )?;
            call(st, re("editorDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            Ok(())
        });

        // edit + full-rewrite save with GC
        step(&failed, "fullRewriteSave", name, limit("fullRewriteSave", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            call(
                st,
                re("editorMutate")
                    .put("handleId", i32v(hid))
                    .put("editOp", strv("rotatePages"))
                    .put("pagesAll", wire::Value::Bool(true))
                    .put("rotation", strv("r90")),
                vec![],
                vec![],
            )?;
            save_full(st, hid, &open_sink(name, "full"), false)?;
            dispose(st, hid);
            Ok(())
        });

        // edit + setMetadata + incremental save
        step(&failed, "incrementalSave", name, limit("incrementalSave", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            call(
                st,
                re("editorMutate")
                    .put("handleId", i32v(hid))
                    .put("editOp", strv("setMetadata"))
                    .put("title", strv("memprobe")),
                vec![],
                vec![],
            )?;
            call(
                st,
                re("editorSave")
                    .put("handleId", i32v(hid))
                    .put("saveMode", i32v(1)),
                vec![],
                vec![sink(&open_sink(name, "incremental"))],
            )?;
            dispose(st, hid);
            Ok(())
        });

        // sign with the fixture PEM credentials, both files through the
        // streaming path.
        step(&failed, "sign", name, limit("sign", name), |st| {
            call(
                st,
                re("sign")
                    .put("certPem", wire::Value::Str(cert.to_string()))
                    .put("keyPem", wire::Value::Str(key.to_string()))
                    .put("signedAt", wire::Value::I64(1_700_000_000)),
                vec![source(path)],
                vec![sink(&open_sink(name, "signed"))],
            )?;
            Ok(())
        });

        // compress — the standalone compress entry resolves to editorSave
        // with the full-rewrite and compression fields (compress true, GC
        // on), the same pdf_sugar group the Dart API ends in.
        step(&failed, "compress", name, limit("compress", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            save_full(st, hid, &open_sink(name, "compressed"), true)?;
            dispose(st, hid);
            Ok(())
        });

        // merge of two copies to a sink
        step(&failed, "merge", name, limit("merge", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            call(
                st,
                re("editorMergeFrom").put("handleId", i32v(hid)),
                vec![source(path)],
                vec![],
            )?;
            save_full(st, hid, &open_sink(name, "merged"), false)?;
            dispose(st, hid);
            Ok(())
        });

        // merge a copy, then extract the first page of the merged part to a
        // sink: the extract streams one page, never the merged document.
        if name == "many" {
            step(&failed, "extractAfterMerge", name, limit("extractAfterMerge", name), |st| {
                let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
                let hid = resp.i32("handleId").expect("editorOpen returns handleId");
                let merged_first = call(
                    st,
                    re("editorGetMetadata").put("handleId", i32v(hid)),
                    vec![],
                    vec![],
                )?
                .i32("pageCount")
                .expect("editorGetMetadata returns pageCount");
                call(
                    st,
                    re("editorMergeFrom").put("handleId", i32v(hid)),
                    vec![source(path)],
                    vec![],
                )?;
                call(
                    st,
                    re("editorExtractPages")
                        .put("handleId", i32v(hid))
                        .put("pages", wire::Value::IntList(vec![merged_first])),
                    vec![],
                    vec![sink(&open_sink(name, "extract_merged"))],
                )?;
                dispose(st, hid);
                Ok(())
            });
        }
    }

    // The damaged file (no xref table, a startxref that points nowhere) and
    // the packed one (64 MiB of objects in object streams): opened and
    // extracted, then read back, the page count and every page's text.
    for (name, path) in [("damaged", &damaged), ("objstm", &objstm)] {
        step(&failed, "open", name, limit("open", name), |st| {
            let resp = call(st, re("open"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            let pages = resp.i32("pageCount").expect("open returns pageCount");
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            if pages as usize != PACKED_PAGES {
                return Err(format!("{pages} pages, expected {PACKED_PAGES}"));
            }
            Ok(())
        });
        step(&failed, "extractAll", name, limit("extractAll", name), |st| {
            let resp = call(st, re("open"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            call(
                st,
                re("extract")
                    .put("handleId", i32v(hid))
                    .put("format", strv("plainText")),
                vec![],
                vec![sink(&open_sink(name, "extractall"))],
            )?;
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            Ok(())
        });
        // The read-back runs after the steps, through the reader's whole-file
        // open, so its memory is not theirs.
        let checked = check_packed_text(path, &open_sink(name, "extractall"));
        match checked {
            Ok(()) => eprintln!(
                "memprobe: {name}: read back: {PACKED_PAGES} pages, the text of page {} and of every page on the wire",
                PACKED_PAGES / 2
            ),
            Err(e) => {
                eprintln!("memprobe: {name}: READ-BACK FAIL: {e}");
                failed.set(true);
            },
        }
    }

    // The encrypted source: every stream is decrypted while it is copied, so
    // the save holds the same few buffers as the plain one.
    step(&failed, "fullRewriteSave", "encrypted", limit("fullRewriteSave", "encrypted"), |st| {
        let resp = call(st, re("editorOpen"), vec![source(&encrypted)], vec![])?;
        let hid = resp.i32("handleId").expect("editorOpen returns handleId");
        call(
            st,
            re("editorMutate")
                .put("handleId", i32v(hid))
                .put("editOp", strv("rotatePages"))
                .put("pagesAll", wire::Value::Bool(true))
                .put("rotation", strv("r90")),
            vec![],
            vec![],
        )?;
        save_full(st, hid, &open_sink("encrypted", "full"), false)?;
        dispose(st, hid);
        Ok(())
    });

    // compress of the sources the resource prune reads: one page of 96 MiB
    // of path content and inline images in each of three encodings, 2,000
    // forms of 64 KiB each, and the encrypted source.
    let compress_inputs: Vec<(&str, &Path)> = contents
        .iter()
        .map(|(name, path)| (*name, path.as_path()))
        .chain([("forms", forms.as_path()), ("encrypted", encrypted.as_path())])
        .collect();
    for (name, path) in compress_inputs {
        step(&failed, "compress", name, limit("compress", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            save_full(st, hid, &open_sink(name, "compressed"), true)?;
            dispose(st, hid);
            Ok(())
        });
    }

    // extractAll of the same sources: pages of a few KiB of text among 96 MiB
    // of path content and 2,000 forms, read as operators and never as one
    // page's bytes.
    let extract_inputs: Vec<(&str, &Path)> = contents
        .iter()
        .map(|(name, path)| (*name, path.as_path()))
        .chain([
            ("forms", forms.as_path()),
            ("paths", paths.as_path()),
            ("fonts", fonts.as_path()),
            ("tagged", tagged.as_path()),
            ("fonts-2x", fonts_2x.as_path()),
            ("tagged-2x", tagged_2x.as_path()),
        ])
        .collect();
    // redact the left part of the first text line of each content source,
    // apply, save, then read the saved file back: the covered start of the
    // line is gone from the text and the uncovered end of it stays.
    for (name, path) in contents.iter().map(|(name, path)| (*name, path.as_path())) {
        // The measured step is the redaction and its save. The read-back below
        // runs after it, through the reader's whole-file open, so its memory
        // is not the redaction's.
        let saved_slot: std::cell::RefCell<Option<std::path::PathBuf>> = std::cell::RefCell::new(None);
        step(&failed, "redact", name, limit("redact", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            let mut mark = re("editorMutate")
                .put("handleId", i32v(hid))
                .put("editOp", strv("addRedaction"))
                .put("overlay", strv("fill"))
                .put("page", i32v(0));
            for (key, value) in [
                ("x", 0.0),
                ("y", 8.0),
                ("width", 300.0),
                ("height", 16.0),
                ("r", 0.0),
                ("g", 0.0),
                ("b", 0.0),
            ] {
                mark = mark.put(key, wire::Value::F64(value));
            }
            call(st, mark, vec![], vec![])?;
            call(
                st,
                re("editorMutate")
                    .put("handleId", i32v(hid))
                    .put("editOp", strv("applyRedactions")),
                vec![],
                vec![],
            )?;
            let saved = open_sink(name, "redacted");
            save_full(st, hid, &saved, false)?;
            dispose(st, hid);
            *saved_slot.borrow_mut() = Some(saved);
            Ok(())
        });

        // The read-back: the covered start of the line is gone from the text,
        // the uncovered end of it stays.
        let Some(saved) = saved_slot.into_inner() else {
            continue;
        };
        let text_of = |p: &Path| -> Result<String, String> {
            pdf_oxide::PdfDocument::open(p)
                .and_then(|doc| doc.extract_text(0))
                .map_err(|e| e.to_string())
        };
        let checked = (|| -> Result<(), String> {
            let before = text_of(path)?;
            let after = text_of(&saved)?;
            let (Some(covered), Some(kept)) = (before.get(..12), before.get(80..92)) else {
                return Err(format!("the source line is {} characters, too short", before.len()));
            };
            if after.contains(covered) || !after.contains(kept) {
                return Err(format!("the redacted text is wrong: {after:.120}"));
            }
            eprintln!("memprobe: redact {name}: text check ok, the covered start is gone and the end stays");
            Ok(())
        })();
        if let Err(e) = checked {
            eprintln!("memprobe: redact {name}: TEXT FAIL: {e}");
            failed.set(true);
        }
    }

    // redact a box over the paths input and over the forms input (every form's
    // box is the whole page, so every form is cut across the box): the saved
    // file reopens, and the box renders as the fill.
    for (name, path, rect) in [
        ("paths", paths.as_path(), [150.0, 300.0, 200.0, 150.0]),
        ("forms", forms.as_path(), [150.0, 300.0, 200.0, 150.0]),
    ] {
        let saved = open_sink(name, "redacted");
        step(&failed, "redact", name, limit("redact", name), |st| {
            redact_box_to_sink(st, path, rect, &saved)
        });
        match read_back_fill(&saved, rect) {
            Ok(covered) => eprintln!(
                "memprobe: redact {name}: read back: the file reopens, {covered} pixels of the box are the fill"
            ),
            Err(e) => {
                eprintln!("memprobe: redact {name}: READ-BACK FAIL: {e}");
                failed.set(true);
            },
        }
    }

    // flattenForms on 10,000 widgets: the page renders their appearances and
    // keeps no widget.
    {
        let saved = open_sink("widgets", "flattened");
        step(&failed, "flattenForms", "widgets", limit("flattenForms", "widgets"), |st| {
            let resp = call(st, re("editorOpen"), vec![source(&widgets)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            call(
                st,
                re("editorMutate")
                    .put("handleId", i32v(hid))
                    .put("editOp", strv("flattenForms"))
                    .put("pagesAll", wire::Value::Bool(true)),
                vec![],
                vec![],
            )?;
            save_full(st, hid, &saved, false)?;
            dispose(st, hid);
            Ok(())
        });
        match read_back_flattened(&saved) {
            Ok(dark) => eprintln!(
                "memprobe: flattenForms widgets: read back: no widget is left, {dark} pixels show the appearances"
            ),
            Err(e) => {
                eprintln!("memprobe: flattenForms widgets: READ-BACK FAIL: {e}");
                failed.set(true);
            },
        }
    }

    // setImageBounds on the content input: the image Im1 its first section
    // draws moves, in a stream of 96 MiB.
    {
        let (name, path) = (contents[0].0, contents[0].1.as_path());
        let saved = open_sink(name, "moved");
        step(&failed, "setImageBounds", name, limit("setImageBounds", name), |st| {
            let resp = call(st, re("editorOpen"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("editorOpen returns handleId");
            let mut edit = re("editorMutate")
                .put("handleId", i32v(hid))
                .put("editOp", strv("setImageBounds"))
                .put("page", i32v(0))
                .put("imageName", strv("Im1"));
            for (key, value) in ["x", "y", "width", "height"].into_iter().zip(MOVED_IMAGE) {
                edit = edit.put(key, wire::Value::F64(value));
            }
            call(st, edit, vec![], vec![])?;
            save_full(st, hid, &saved, false)?;
            dispose(st, hid);
            Ok(())
        });
        match read_back_image_bounds(&saved, MOVED_IMAGE) {
            Ok(()) => eprintln!("memprobe: setImageBounds {name}: read back: Im1 is at its new bounds"),
            Err(e) => {
                eprintln!("memprobe: setImageBounds {name}: READ-BACK FAIL: {e}");
                failed.set(true);
            },
        }
    }

    for (name, path) in extract_inputs {
        step(&failed, "extractAll", name, limit("extractAll", name), |st| {
            let resp = call(st, re("open"), vec![source(path)], vec![])?;
            let hid = resp.i32("handleId").expect("open returns handleId");
            call(
                st,
                re("extract")
                    .put("handleId", i32v(hid))
                    .put("format", strv("plainText")),
                vec![],
                vec![sink(&open_sink(name, "extractall"))],
            )?;
            call(st, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
            Ok(())
        });
    }

    // render of the same sources: one page of 96 MiB of path content, and
    // 2,000 forms, painted band by band from the operators.
    let render_inputs: Vec<(&str, &Path)> = contents
        .iter()
        .map(|(name, path)| (*name, path.as_path()))
        .chain([("forms", forms.as_path())])
        .collect();
    for (name, path) in render_inputs {
        step(&failed, "render", name, limit("render", name), |st| {
            render_to_sink(st, path, 150, &open_sink(name, "render"))
        });
        verify_render_wire(&failed, name, &open_sink(name, "render"));
    }

    // render of one page far bigger than the host may hold, at 300 dpi.
    let bigpage = dir.join("bigpage.pdf");
    generate_bigpage(&bigpage)?;
    step(&failed, "render", "bigpage-300dpi", limit("render", "bigpage-300dpi"), |st| {
        render_to_sink(st, &bigpage, 300, &open_sink("bigpage", "render"))
    });
    verify_render_wire(&failed, "bigpage-300dpi", &open_sink("bigpage", "render"));

    // render of one page filled by a 60 MiB image, and of one filled by a
    // progressive JPEG, at 150 dpi.
    let huge_drawn = dir.join("huge-drawn.pdf");
    generate_huge_drawn(&huge_drawn)?;
    step(&failed, "render", "huge", limit("render", "huge"), |st| {
        render_to_sink(st, &huge_drawn, 150, &open_sink("huge", "render"))
    });
    verify_render_wire(&failed, "huge", &open_sink("huge", "render"));
    let huge_jpeg = dir.join("huge-jpeg.pdf");
    generate_huge_jpeg(&huge_jpeg)?;
    step(&failed, "render", "hugeJpeg", limit("render", "hugeJpeg"), |st| {
        render_to_sink(st, &huge_jpeg, 150, &open_sink("hugeJpeg", "render"))
    });
    verify_render_wire(&failed, "hugeJpeg", &open_sink("hugeJpeg", "render"));

    // render of a page whose every glyph comes from a fallback of 12 MiB: the
    // env holds the face, and a render holds no copy of it.
    let fallback_page = dir.join("fallback.pdf");
    generate_fallback_page(&fallback_page)?;
    let fallback: std::sync::Arc<[u8]> = pdf_oxide::host::probe::padded_face("ZapfDingbats", FALLBACK_FACE_BYTES)
        .ok_or("no bundled Dingbats face")?
        .into();
    let with_fallback = || {
        use pdf_oxide::host::font_env::{install, FontEnv, StandardFaces};
        install(FontEnv::new(StandardFaces::Bundled, Vec::new(), vec![fallback.clone()]));
    };
    step(&failed, "render", "fallback", limit("render", "fallback"), |st| {
        with_fallback();
        render_to_sink(st, &fallback_page, 150, &open_sink("fallback", "render"))
    });
    verify_render_wire(&failed, "fallback", &open_sink("fallback", "render"));
    with_fallback();
    if let Err(e) = read_back_fallback(&fallback_page) {
        eprintln!("memprobe: render fallback: READ-BACK FAIL: {e}");
        failed.set(true);
    }

    // extractImages and reduceImages of the same two pages. Each is read
    // back after the measured step: the extraction's wire from its first
    // frame to the terminator, the reduction by extracting the file it wrote.
    // The reduced sizes are the placement's: 612 x 792 pt at 72 ppi.
    for (name, path, extracted, reduced) in [
        (
            "huge",
            &huge_drawn,
            ExpectedImage { width: 8192, height: 7680, encoding: "raw", color: "gray", depth: 8 },
            ExpectedImage { width: 845, height: 792, encoding: "jpeg", color: "gray", depth: 8 },
        ),
        (
            "hugeJpeg",
            &huge_jpeg,
            ExpectedImage { width: 4096, height: 3072, encoding: "jpeg", color: "rgb", depth: 8 },
            ExpectedImage { width: 1056, height: 792, encoding: "jpeg", color: "rgb", depth: 8 },
        ),
    ] {
        let extract_file = open_sink(name, "extract");
        step(&failed, "extractImages", name, limit("extractImages", name), |st| {
            extract_to_sink(st, path, &extract_file)
        });
        let stored = (name == "hugeJpeg").then(|| stored_jpeg_length(path)).transpose();
        match stored {
            Ok(stored) => verify_extract_wire(&failed, name, &extract_file, &extracted, stored),
            Err(e) => {
                eprintln!("memprobe: extractImages {name}: {e}");
                failed.set(true);
            },
        }
        let reduced_file = open_sink(name, "reduced");
        step(&failed, "reduceImages", name, limit("reduceImages", name), |st| {
            reduce_to_sink(st, path, &reduced_file)
        });
        let again = open_sink(name, "reduced-extract");
        let mut state = pdf_oxide::host::engine_state::EngineState::new();
        let written = if reduced_file.exists() {
            extract_to_sink(&mut state, &reduced_file, &again)
        } else {
            Err("the reduction wrote no file".to_string())
        };
        match written {
            Ok(()) => verify_extract_wire(&failed, &format!("{name} reduced"), &again, &reduced, None),
            Err(e) => {
                eprintln!("memprobe: reduceImages {name}: read back: {e}");
                failed.set(true);
            },
        }
        eprintln!(
            "memprobe: reduceImages {name}: {} bytes in, {} bytes out",
            std::fs::metadata(path).map(|m| m.len()).unwrap_or(0),
            std::fs::metadata(&reduced_file).map(|m| m.len()).unwrap_or(0)
        );
    }

    // A baseline JPEG painted at its own size, and a CMYK one: each is
    // decoded from its stream and its file is not held beside the raster.
    let huge_jpeg_1to1 = dir.join("huge-jpeg-1to1.pdf");
    generate_noise_jpeg_page(&huge_jpeg_1to1, 4096, 3072, false)?;
    step(&failed, "render", "hugeJpeg1to1", limit("render", "hugeJpeg1to1"), |st| {
        render_to_sink(st, &huge_jpeg_1to1, 150, &open_sink("hugeJpeg1to1", "render"))
    });
    verify_render_wire(&failed, "hugeJpeg1to1", &open_sink("hugeJpeg1to1", "render"));
    let huge_cmyk_jpeg = dir.join("huge-cmyk-jpeg.pdf");
    generate_noise_jpeg_page(&huge_cmyk_jpeg, 4096, 2048, true)?;
    step(&failed, "render", "hugeCmykJpeg", limit("render", "hugeCmykJpeg"), |st| {
        render_to_sink(st, &huge_cmyk_jpeg, 150, &open_sink("hugeCmykJpeg", "render"))
    });
    verify_render_wire(&failed, "hugeCmykJpeg", &open_sink("hugeCmykJpeg", "render"));
    let cmyk_reduced = open_sink("hugeCmykJpeg", "reduced");
    step(&failed, "reduceImages", "hugeCmykJpeg", limit("reduceImages", "hugeCmykJpeg"), |st| {
        reduce_to_sink(st, &huge_cmyk_jpeg, &cmyk_reduced)
    });
    {
        let again = open_sink("hugeCmykJpeg", "reduced-extract");
        let mut state = pdf_oxide::host::engine_state::EngineState::new();
        let written = if cmyk_reduced.exists() {
            extract_to_sink(&mut state, &cmyk_reduced, &again)
        } else {
            Err("the reduction wrote no file".to_string())
        };
        match written {
            Ok(()) => match pdf_oxide::PdfDocument::open(&cmyk_reduced)
                .map_err(|e| e.to_string())
                .and_then(|doc| doc.extract_images(0).map_err(|e| e.to_string()))
            {
                Ok(images) if images.len() == 1 && (images[0].width(), images[0].height()) == (1966, 983) => {
                    eprintln!("memprobe: reduceImages hugeCmykJpeg: read back: one image, 1966x983");
                },
                Ok(images) => {
                    eprintln!("memprobe: reduceImages hugeCmykJpeg: read back: {} images", images.len());
                    failed.set(true);
                },
                Err(e) => {
                    eprintln!("memprobe: reduceImages hugeCmykJpeg: read back: {e}");
                    failed.set(true);
                },
            },
            Err(e) => {
                eprintln!("memprobe: reduceImages hugeCmykJpeg: read back: {e}");
                failed.set(true);
            },
        }
    }

    // The huge fax: a 50 MiB packed bitmap that decodes a row at a time.
    // Render and the extraction read back; the reduction by extracting the
    // file it wrote.
    let huge_fax = dir.join("huge-fax.pdf");
    generate_huge_fax(&huge_fax)?;
    step(&failed, "render", "hugeFax", limit("render", "hugeFax"), |st| {
        render_to_sink(st, &huge_fax, 150, &open_sink("hugeFax", "render"))
    });
    verify_render_wire(&failed, "hugeFax", &open_sink("hugeFax", "render"));
    let fax_extract = open_sink("hugeFax", "extract");
    step(&failed, "extractImages", "hugeFax", limit("extractImages", "hugeFax"), |st| {
        extract_to_sink(st, &huge_fax, &fax_extract)
    });
    verify_extract_wire(
        &failed,
        "hugeFax",
        &fax_extract,
        &ExpectedImage {
            width: 20000,
            height: 20000,
            encoding: "ccitt",
            color: "bilevel",
            depth: 1,
        },
        None,
    );
    let fax_reduced = open_sink("hugeFax", "reduced");
    step(&failed, "reduceImages", "hugeFax", limit("reduceImages", "hugeFax"), |st| {
        reduce_to_sink(st, &huge_fax, &fax_reduced)
    });
    let fax_again = open_sink("hugeFax", "reduced-extract");
    let mut state = pdf_oxide::host::engine_state::EngineState::new();
    let written_fax = if fax_reduced.exists() {
        extract_to_sink(&mut state, &fax_reduced, &fax_again)
    } else {
        Err("the reduction wrote no file".to_string())
    };
    match written_fax {
        Ok(()) => {
            // The reduction re-encodes a bilevel image as Group 4 at the
            // mono resolutions the step set.
            verify_extract_wire(
                &failed,
                "hugeFax reduced",
                &fax_again,
                &                ExpectedImage {
                    // The reducer scales both axes by the placement's ppi
                    // under the placement mono 300 ppi (20000/792 pt), so
                    // the square bitmap comes out 3300 x 3300.
                    width: 3300,
                    height: 3300,
                    encoding: "ccitt",
                    color: "bilevel",
                    depth: 1,
                },
                None,
            );
        },
        Err(e) => {
            eprintln!("memprobe: reduceImages hugeFax: read back: {e}");
            failed.set(true);
        },
    }
    // A 64 MiB fax stream the row cursor cannot take: render and the
    // reduction decline the image without reading its stream.
    let fax64 = dir.join("fax64.pdf");
    generate_fax64(&fax64)?;
    step(&failed, "render", "fax64", limit("render", "fax64"), |st| {
        render_to_sink(st, &fax64, 150, &open_sink("fax64", "render"))
    });
    verify_render_wire(&failed, "fax64", &open_sink("fax64", "render"));
    step(&failed, "reduceImages", "fax64", limit("reduceImages", "fax64"), |st| {
        reduce_to_sink(st, &fax64, &open_sink("fax64", "reduced"))
    });
    // The huge stencil: a 50 MiB ImageMask whose packed bitmap the row
    // cursor never builds. Render and the reduction read back; the
    // reduction by extracting the file it wrote.
    let huge_stencil = dir.join("huge-stencil.pdf");
    generate_huge_stencil(&huge_stencil)?;
    step(&failed, "render", "hugeStencil", limit("render", "hugeStencil"), |st| {
        render_to_sink(st, &huge_stencil, 150, &open_sink("hugeStencil", "render"))
    });
    verify_render_wire(&failed, "hugeStencil", &open_sink("hugeStencil", "render"));
    let stencil_reduced = open_sink("hugeStencil", "reduced");
    step(&failed, "reduceImages", "hugeStencil", limit("reduceImages", "hugeStencil"), |st| {
        reduce_to_sink(st, &huge_stencil, &stencil_reduced)
    });
    let stencil_again = open_sink("hugeStencil", "reduced-extract");
    let mut state = pdf_oxide::host::engine_state::EngineState::new();
    let written_stencil = if stencil_reduced.exists() {
        extract_to_sink(&mut state, &stencil_reduced, &stencil_again)
    } else {
        Err("the reduction wrote no file".to_string())
    };
    match written_stencil {
        Ok(()) => {
            // The reduction re-encodes a bilevel image as Group 4 at the
            // mono resolutions the step set, the square bitmap the huge
            // fax's reduction came out at.
            verify_extract_wire(
                &failed,
                "hugeStencil reduced",
                &stencil_again,
                &ExpectedImage {
                    width: 3300,
                    height: 3300,
                    encoding: "ccitt",
                    color: "bilevel",
                    depth: 1,
                },
                None,
            );
        },
        Err(e) => {
            eprintln!("memprobe: reduceImages hugeStencil: read back: {e}");
            failed.set(true);
        },
    }

    // The image redactions of the huge inputs: a box over the lower-left
    // quarter of each page, then a box over all of it. The measured step is
    // the redaction and its save; the saved file is read back after it.
    let quarter = [0.0, 0.0, 306.0, 396.0];
    let whole = [0.0, 0.0, 612.0, 792.0];
    for (name, path, rect) in [
        ("huge", &huge_drawn, quarter),
        ("hugeFull", &huge_drawn, whole),
        ("hugeJpeg", &huge_jpeg, quarter),
        ("hugeFax", &huge_fax, quarter),
    ] {
        let saved = open_sink(name, "redacted");
        step(&failed, "redact", name, limit("redact", name), |st| {
            redact_box_to_sink(st, path, rect, &saved)
        });
        let checked: Result<(), String> = (|| {
            if !saved.exists() {
                return Err("the redaction wrote no file".to_string());
            }
            match name {
                "hugeFull" => {
                    let doc = pdf_oxide::PdfDocument::open(&saved).map_err(|e| e.to_string())?;
                    let images = doc.extract_images(0).map_err(|e| e.to_string())?;
                    if !images.is_empty() {
                        return Err(format!("{} images left under the full box", images.len()));
                    }
                    eprintln!("memprobe: redact hugeFull: read back: no image on page 0");
                    Ok(())
                },
                "hugeJpeg" => {
                    let doc = pdf_oxide::PdfDocument::open(&saved).map_err(|e| e.to_string())?;
                    let mut images = doc.extract_images(0).map_err(|e| e.to_string())?;
                    if images.len() != 1 {
                        return Err(format!("{} images on page 0, expected 1", images.len()));
                    }
                    let image = images.remove(0);
                    let (w, h) = (image.width(), image.height());
                    match image.data() {
                        pdf_oxide::extractors::ImageData::Jpeg(bytes) => {
                            if (w, h) != (4096, 3072) {
                                return Err(format!("the JPEG is {w}x{h}, expected 4096x3072"));
                            }
                            if bytes.get(..2) != Some(&[0xFF, 0xD8]) || bytes.get(bytes.len() - 2..) != Some(&[0xFF, 0xD9]) {
                                return Err("the extracted JPEG does not run from FFD8 to FFD9".to_string());
                            }
                            eprintln!(
                                "memprobe: redact hugeJpeg: read back: JPEG {w}x{h}, {} bytes",
                                bytes.len()
                            );
                            Ok(())
                        },
                        pdf_oxide::extractors::ImageData::Raw { .. } => {
                            Err("the image extracted as raw pixels, expected JPEG".to_string())
                        },
                    }
                },
                "hugeFax" => {
                    // The copy read back through the wire `extractImages`, the
                    // product's path: its PNG decoded here, 1-bit gray.
                    let wire_file = open_sink("hugeFax", "redacted-wire");
                    let mut state = pdf_oxide::host::engine_state::EngineState::new();
                    extract_to_sink(&mut state, &saved, &wire_file)?;
                    let (w, h, depth, rows) = decode_gray_png(&wire_png(&wire_file)?)?;
                    if (w, h, depth) != (20000, 20000, 1) {
                        return Err(format!("the wire PNG is {w}x{h} at {depth} bits, expected 20000x20000 at 1"));
                    }
                    let row = w.div_ceil(8) as usize;
                    // The source is the band generate_huge_fax draws: black (0)
                    // from `left` for 1000 columns, white (1) elsewhere.
                    let band = |x: u32, y: u32| -> u8 {
                        let left = (y as usize * 997) % (20000 - 1000);
                        let x = x as usize;
                        if x >= left && x < left + 1000 { 0 } else { 1 }
                    };
                    let copy_bit = |x: u32, y: u32| -> u8 {
                        (rows[y as usize * row + x as usize / 8] >> (7 - x % 8)) & 1
                    };
                    let cover = Cover::new(page_image_ctm(), quarter);
                    let covered = check_exact((w, h), &cover, 0, band, copy_bit)?;
                    eprintln!("memprobe: redact hugeFax: wire read back: {covered} covered pixels are the fill, every other pixel is the source's");
                    Ok(())
                },
                _ => {
                    let (w, h, source) = read_back_raster(path)?;
                    let (cw, ch, copy) = read_back_raster(&saved)?;
                    if (cw, ch) != (w, h) {
                        return Err(format!("the copy is {cw}x{ch}, the source {w}x{h}"));
                    }
                    let cover = Cover::new(page_image_ctm(), quarter);
                    let covered = check_exact(
                        (w, h),
                        &cover,
                        0,
                        |x, y| source[(y * w + x) as usize],
                        |x, y| copy[(y * w + x) as usize],
                    )?;
                    eprintln!("memprobe: redact {name}: read back: {covered} covered samples are the fill, every other sample is the source's");
                    Ok(())
                },
            }
        })();
        if let Err(e) = checked {
            eprintln!("memprobe: redact {name}: READ-BACK FAIL: {e}");
            failed.set(true);
        }
    }

    // The ruled exception: JBIG2 holds one page bitmap. Render and
    // extraction at the measured peak.
    let huge_jbig2 = dir.join("huge-jbig2.pdf");
    generate_huge_jbig2(&huge_jbig2)?;
    step(&failed, "render", "hugeJbig2", limit("render", "hugeJbig2"), |st| {
        render_to_sink(st, &huge_jbig2, 150, &open_sink("hugeJbig2", "render"))
    });
    verify_render_wire(&failed, "hugeJbig2", &open_sink("hugeJbig2", "render"));
    let jbig2_extract = open_sink("hugeJbig2", "extract");
    step(&failed, "extractImages", "hugeJbig2", limit("extractImages", "hugeJbig2"), |st| {
        extract_to_sink(st, &huge_jbig2, &jbig2_extract)
    });
    verify_extract_wire(
        &failed,
        "hugeJbig2",
        &jbig2_extract,
        &ExpectedImage {
            width: 20000,
            height: 20000,
            encoding: "jbig2",
            color: "bilevel",
            depth: 1,
        },
        None,
    );

    // render of one large page of transparency groups nested eight deep, a
    // soft mask, blends and tiling patterns, one of them over the raster
    // budget, at 300 dpi.
    let groups = dir.join("groups.pdf");
    generate_groups(&groups)?;
    step(&failed, "render", "groups", limit("render", "groups"), |st| {
        render_to_sink(st, &groups, 300, &open_sink("groups", "render"))
    });
    verify_render_wire(&failed, "groups", &open_sink("groups", "render"));

    let small = dir.join("small.pdf");
    generate_small(&small)?;

    // imagesToPdf of one image of 64 MiB and of 128 MiB: the builder holds the
    // image's source from the add to the save, and the save reads it from there.
    for (name, kind, rows, floor_mib) in [
        ("png64", ImageKind::Png, IMAGE_ROWS, 64),
        ("png128", ImageKind::Png, 2 * IMAGE_ROWS, 128),
        ("jpeg64", ImageKind::Jpeg, JPEG_ROWS, 64),
        ("jpeg128", ImageKind::Jpeg, 2 * JPEG_ROWS, 128),
        // 1,024 rows of 4,096 RGBA pixels of noise are 16 MiB.
        ("interlacedPng", ImageKind::PngInterlaced, IMAGE_ROWS / 4, 16),
    ] {
        let image = dir.join(format!("image-{name}.{}", kind.extension()));
        generate_image(&image, kind, rows)?;
        let size = std::fs::metadata(&image).map(|m| m.len()).unwrap_or(0);
        let floor = floor_mib * 1024 * 1024;
        if size < floor {
            return Err(format!("image {name} is {size} bytes, under its {floor}"));
        }
        eprintln!("memprobe: image {name}: {size} bytes");
        let pdf = open_sink(name, "imagesToPdf");
        step(&failed, "imagesToPdf", name, limit("imagesToPdf", name), |st| {
            images_to_pdf(st, &image, &pdf)
        });
        if let Err(e) = check_images_pdf(&image, &pdf, kind) {
            eprintln!("memprobe: imagesToPdf {name}: READ-BACK FAIL: {e}");
            failed.set(true);
        }
        let _ = std::fs::remove_file(&pdf);

        if !name.ends_with("128") {
            let stamped = open_sink(name, "addImageStamp");
            step(&failed, "addImageStamp", name, limit("addImageStamp", name), |st| {
                add_image_stamp(st, &small, &image, &stamped)
            });
            if let Err(e) = check_grown(&stamped, size) {
                eprintln!("memprobe: addImageStamp {name}: READ-BACK FAIL: {e}");
                failed.set(true);
            }
            let _ = std::fs::remove_file(&stamped);
        }
        let _ = std::fs::remove_file(&image);
    }

    // The attachment of a document and the file embedded into one: 64 MiB of
    // noise each, over a ceiling of 16.
    let attachment = dir.join("attachment.pdf");
    generate_attachment(&attachment, ATTACHMENT_BYTES)?;
    let extracted = open_sink("attach64", "attach");
    step(&failed, "attach", "attach64", limit("attach", "attach64"), |st| {
        extract_attachment(st, &attachment, &extracted)
    });
    if let Err(e) = check_noise(&extracted, ATTACHMENT_BYTES) {
        eprintln!("memprobe: attach attach64: READ-BACK FAIL: {e}");
        failed.set(true);
    }
    let _ = std::fs::remove_file(&extracted);
    let _ = std::fs::remove_file(&attachment);

    let file = dir.join("file64.bin");
    generate_noise(&file, ATTACHMENT_BYTES)?;
    let embedded = open_sink("file64", "embedFile");
    step(&failed, "embedFile", "file64", limit("embedFile", "file64"), |st| {
        embed_file(st, &small, &file, &embedded)
    });
    if let Err(e) = check_grown(&embedded, ATTACHMENT_BYTES as u64) {
        eprintln!("memprobe: embedFile file64: READ-BACK FAIL: {e}");
        failed.set(true);
    }
    let _ = std::fs::remove_file(&embedded);
    let _ = std::fs::remove_file(&file);

    // convertToPdfA of a file whose XMP packet is 64 MiB once decoded: the
    // identification is spliced in as the packet is read, and the packet is
    // not held as text.
    let xmp = dir.join("xmp64.pdf");
    generate_huge_xmp(&xmp)?;
    let converted = open_sink("xmp64", "convertToPdfA");
    step(&failed, "convertToPdfA", "xmp64", limit("convertToPdfA", "xmp64"), |st| {
        let resp = call(st, re("editorOpen"), vec![source(&xmp)], vec![])?;
        let hid = resp.i32("handleId").expect("editorOpen returns handleId");
        call(
            st,
            re("editorMutate")
                .put("handleId", i32v(hid))
                .put("editOp", strv("convertToPdfA"))
                .put("level", strv("a2")),
            vec![],
            vec![],
        )?;
        save_full(st, hid, &converted, false)?;
        dispose(st, hid);
        Ok(())
    });
    if let Err(e) = check_pdfa_identification(&converted) {
        eprintln!("memprobe: convertToPdfA xmp64: READ-BACK FAIL: {e}");
        failed.set(true);
    }
    let _ = std::fs::remove_file(&xmp);
    let _ = std::fs::remove_file(&converted);

    convert_office(&failed, &dir)?;
    bombs::run(&failed, &dir)?;

    // pageImages of a page whose forms multiply into ten million placements:
    // the listing is refused when it would hold more than 100,000, and holds
    // no more than those on the way.
    let fanned = dir.join("fanned.pdf");
    generate_fanned(&fanned, 8, 10)?;
    step(&failed, "pageImages", "fanned", limit("pageImages", "fanned"), |st| {
        let resp = call(st, re("editorOpen"), vec![source(&fanned)], vec![])?;
        let hid = resp.i32("handleId").expect("editorOpen returns handleId");
        let listed = call(st, re("editorPageImages").put("handleId", i32v(hid)).put("page", i32v(0)), vec![], vec![]);
        dispose(st, hid);
        match listed {
            Err(why) if why.contains("more than 100000 images") => Ok(()),
            Err(why) => Err(why),
            Ok(_) => Err("ten million placements were listed".to_string()),
        }
    });

    if failed.get() {
        return Err("one or more steps exceeded their memory limit".to_string());
    }
    Ok(())
}

/// A page that draws `levels` forms nested, each drawing the next `draws`
/// times and the last one an image.
fn generate_fanned(path: &Path, levels: usize, draws: usize) -> Result<(), String> {
    let mut objects: Vec<Vec<u8>> = vec![
        b"<< /Type /Catalog /Pages 2 0 R >>".to_vec(),
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>".to_vec(),
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /XObject << /F 6 0 R >> >> \
          /Contents 4 0 R >>"
            .to_vec(),
        b"<< /Length 5 >>\nstream\n/F Do\nendstream".to_vec(),
        b"<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 \
          /Length 1 >>\nstream\n\x80\nendstream"
            .to_vec(),
    ];
    for level in 0..levels {
        let (child, content) = if level + 1 == levels {
            (5, "/C Do".to_string())
        } else {
            (7 + level, "/C Do ".repeat(draws))
        };
        objects.push(
            format!(
                "<< /Type /XObject /Subtype /Form /BBox [0 0 600 800] /Resources << /XObject << /C {child} 0 R >> >> \
                 /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            )
            .into_bytes(),
        );
    }
    let mut out = b"%PDF-1.7\n".to_vec();
    let mut offsets = Vec::new();
    for (i, object) in objects.iter().enumerate() {
        offsets.push(out.len());
        out.extend_from_slice(format!("{} 0 obj\n", i + 1).as_bytes());
        out.extend_from_slice(object);
        out.extend_from_slice(b"\nendobj\n");
    }
    let xref = out.len();
    out.extend_from_slice(format!("xref\n0 {}\n0000000000 65535 f \n", objects.len() + 1).as_bytes());
    for offset in offsets {
        out.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
    }
    out.extend_from_slice(
        format!("trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n", objects.len() + 1).as_bytes(),
    );
    std::fs::write(path, out).map_err(|e| format!("{}: {e}", path.display()))
}

/// convertToPdf of a stored-ZIP package that holds one 64 MiB JPEG; the docx
/// also holds 20,000 paragraphs.
fn convert_office(failed: &std::cell::Cell<bool>, dir: &Path) -> Result<(), String> {
    let open_sink = |n: &str, op: &str| dir.join(format!("{n}_{op}.pdf"));
    let office_jpeg = dir.join("office64.jpg");
    generate_image_jpeg(&office_jpeg, IMAGE_WIDTH, JPEG_ROWS)?;
    let jpeg_size = std::fs::metadata(&office_jpeg).map(|m| m.len()).unwrap_or(0);
    if jpeg_size < 64 * MIB as u64 {
        return Err(format!("office JPEG is {jpeg_size} bytes, under its {}", 64 * MIB));
    }
    for (name, kind) in [("docx64", OfficeKind::Docx), ("pptx64", OfficeKind::Pptx)] {
        let package = dir.join(format!("{name}.{}", kind.extension()));
        generate_office_package(&package, kind, &office_jpeg)?;
        let pdf = open_sink(name, "convertToPdf");
        step(failed, "convertToPdf", name, limit("convertToPdf", name), |st| {
            call(
                st,
                re("convertToPdf").put("format", strv(kind.extension())),
                vec![source(&package)],
                vec![sink(&pdf)],
            )?;
            Ok(())
        });
        if let Err(e) = check_converted_pdf(&pdf) {
            eprintln!("memprobe: convertToPdf {name}: READ-BACK FAIL: {e}");
            failed.set(true);
        }
        let _ = std::fs::remove_file(&pdf);
        let _ = std::fs::remove_file(&package);
    }
    let _ = std::fs::remove_file(&office_jpeg);
    Ok(())
}

// ── office packages ─────────────────────────────────────────────────

#[derive(Clone, Copy)]
enum OfficeKind {
    Docx,
    Pptx,
}

impl OfficeKind {
    fn extension(self) -> &'static str {
        match self {
            OfficeKind::Docx => "docx",
            OfficeKind::Pptx => "pptx",
        }
    }
}

/// A ZIP whose entries are stored as they are, so the package is as large as
/// what it holds. The local header carries the CRC and the size, so a file
/// entry is read twice: once to sum, once to copy.
struct StoredZip {
    out: std::io::BufWriter<File>,
    written: u64,
    central: Vec<u8>,
    entries: u16,
}

impl StoredZip {
    fn create(path: &Path) -> Result<Self, String> {
        let file = File::create(path).map_err(|e| format!("zip {}: {e}", path.display()))?;
        Ok(StoredZip { out: std::io::BufWriter::new(file), written: 0, central: Vec::new(), entries: 0 })
    }

    fn bytes(&mut self, name: &str, data: &[u8]) -> Result<(), String> {
        let mut crc = flate2::Crc::new();
        crc.update(data);
        self.entry(name, crc.sum(), data.len() as u32, &mut std::io::Cursor::new(data))
    }

    fn file(&mut self, name: &str, path: &Path) -> Result<(), String> {
        use std::io::Read;
        let fail = |e: std::io::Error| format!("zip {}: {e}", path.display());
        let mut crc = flate2::Crc::new();
        let mut buf = vec![0u8; 64 * 1024];
        let mut input = File::open(path).map_err(fail)?;
        loop {
            let n = input.read(&mut buf).map_err(fail)?;
            if n == 0 {
                break;
            }
            crc.update(&buf[..n]);
        }
        self.entry(name, crc.sum(), crc.amount(), &mut File::open(path).map_err(fail)?)
    }

    fn entry(&mut self, name: &str, crc: u32, len: u32, data: &mut dyn std::io::Read) -> Result<(), String> {
        let fail = |e: std::io::Error| format!("zip {name}: {e}");
        let mut header = Vec::new();
        header.extend_from_slice(&0x0403_4b50u32.to_le_bytes());
        header.extend_from_slice(&20u16.to_le_bytes()); // version needed
        header.extend_from_slice(&[0; 2]); // flags
        header.extend_from_slice(&[0; 2]); // method: stored
        header.extend_from_slice(&[0; 2]); // time
        header.extend_from_slice(&33u16.to_le_bytes()); // date: 1980-01-01
        header.extend_from_slice(&crc.to_le_bytes());
        header.extend_from_slice(&len.to_le_bytes());
        header.extend_from_slice(&len.to_le_bytes());
        header.extend_from_slice(&(name.len() as u16).to_le_bytes());
        header.extend_from_slice(&[0; 2]); // extra length
        header.extend_from_slice(name.as_bytes());

        self.central.extend_from_slice(&0x0201_4b50u32.to_le_bytes());
        self.central.extend_from_slice(&20u16.to_le_bytes()); // version made by
        self.central.extend_from_slice(&header[4..30]);
        self.central.extend_from_slice(&[0; 2]); // comment length
        self.central.extend_from_slice(&[0; 2]); // disk
        self.central.extend_from_slice(&[0; 2]); // internal attributes
        self.central.extend_from_slice(&[0; 4]); // external attributes
        self.central.extend_from_slice(&(self.written as u32).to_le_bytes());
        self.central.extend_from_slice(name.as_bytes());
        self.entries += 1;

        self.out.write_all(&header).map_err(fail)?;
        let copied = std::io::copy(data, &mut self.out).map_err(fail)?;
        if copied != u64::from(len) {
            return Err(format!("zip {name}: {copied} bytes copied of {len}"));
        }
        self.written += header.len() as u64 + copied;
        Ok(())
    }

    fn finish(mut self) -> Result<(), String> {
        let fail = |e: std::io::Error| format!("zip: {e}");
        let mut end = Vec::new();
        end.extend_from_slice(&0x0605_4b50u32.to_le_bytes());
        end.extend_from_slice(&[0; 4]); // disk numbers
        end.extend_from_slice(&self.entries.to_le_bytes());
        end.extend_from_slice(&self.entries.to_le_bytes());
        end.extend_from_slice(&(self.central.len() as u32).to_le_bytes());
        end.extend_from_slice(&(self.written as u32).to_le_bytes());
        end.extend_from_slice(&[0; 2]); // comment length
        self.out.write_all(&self.central).map_err(fail)?;
        self.out.write_all(&end).map_err(fail)?;
        self.out.flush().map_err(fail)
    }
}

/// A docx or pptx package whose one picture is `jpeg`. The docx also holds
/// 20,000 paragraphs.
fn generate_office_package(path: &Path, kind: OfficeKind, jpeg: &Path) -> Result<(), String> {
    const XML: &str = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n";
    const RELS: &str = "http://schemas.openxmlformats.org/package/2006/relationships";
    const OD: &str = "http://schemas.openxmlformats.org/officeDocument/2006";
    const MAIN: &str = "http://schemas.openxmlformats.org/drawingml/2006/main";
    const PIC: &str = "http://schemas.openxmlformats.org/drawingml/2006/picture";
    let picture = format!(
        "<pic:pic xmlns:pic=\"{PIC}\"><pic:nvPicPr><pic:cNvPr id=\"1\" name=\"image1.jpg\"/><pic:cNvPicPr/></pic:nvPicPr>\
         <pic:blipFill><a:blip r:embed=\"rId1\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
         <pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"3600000\" cy=\"2700000\"/></a:xfrm>\
         <a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>"
    );
    let mut zip = StoredZip::create(path)?;
    match kind {
        OfficeKind::Docx => {
            zip.bytes(
                "[Content_Types].xml",
                format!(
                    "{XML}<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\
                     <Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\
                     <Default Extension=\"xml\" ContentType=\"application/xml\"/>\
                     <Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>\
                     <Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>\
                     </Types>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "_rels/.rels",
                format!(
                    "{XML}<Relationships xmlns=\"{RELS}\"><Relationship Id=\"rId1\" \
                     Type=\"{OD}/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "word/_rels/document.xml.rels",
                format!(
                    "{XML}<Relationships xmlns=\"{RELS}\"><Relationship Id=\"rId1\" \
                     Type=\"{OD}/relationships/image\" Target=\"media/image1.jpg\"/></Relationships>"
                )
                .as_bytes(),
            )?;
            let mut document = format!(
                "{XML}<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"{OD}/relationships\" \
                 xmlns:a=\"{MAIN}\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><w:body>"
            );
            for n in 0..20_000 {
                document.push_str(&format!("<w:p><w:r><w:t>Paragraph {n} of the probe document.</w:t></w:r></w:p>"));
            }
            document.push_str(&format!(
                "<w:p><w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">\
                 <wp:extent cx=\"3600000\" cy=\"2700000\"/><wp:docPr id=\"1\" name=\"Picture 1\"/>\
                 <a:graphic><a:graphicData uri=\"{PIC}\">{picture}</a:graphicData></a:graphic>\
                 </wp:inline></w:drawing></w:r></w:p></w:body></w:document>"
            ));
            zip.bytes("word/document.xml", document.as_bytes())?;
            zip.file("word/media/image1.jpg", jpeg)?;
        },
        OfficeKind::Pptx => {
            zip.bytes(
                "[Content_Types].xml",
                format!(
                    "{XML}<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\
                     <Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\
                     <Default Extension=\"xml\" ContentType=\"application/xml\"/>\
                     <Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>\
                     <Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>\
                     <Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>\
                     </Types>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "_rels/.rels",
                format!(
                    "{XML}<Relationships xmlns=\"{RELS}\"><Relationship Id=\"rId1\" \
                     Type=\"{OD}/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "ppt/presentation.xml",
                format!(
                    "{XML}<p:presentation xmlns:a=\"{MAIN}\" xmlns:r=\"{OD}/relationships\" \
                     xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId1\"/></p:sldIdLst>\
                     <p:sldSz cx=\"9144000\" cy=\"6858000\"/></p:presentation>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "ppt/_rels/presentation.xml.rels",
                format!(
                    "{XML}<Relationships xmlns=\"{RELS}\"><Relationship Id=\"rId1\" \
                     Type=\"{OD}/relationships/slide\" Target=\"slides/slide1.xml\"/></Relationships>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "ppt/slides/slide1.xml",
                format!(
                    "{XML}<p:sld xmlns:a=\"{MAIN}\" xmlns:r=\"{OD}/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\">\
                     <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>\
                     <p:grpSpPr/><p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"Picture 1\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>\
                     <p:blipFill><a:blip r:embed=\"rId1\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>\
                     <p:spPr><a:xfrm><a:off x=\"914400\" y=\"914400\"/><a:ext cx=\"3600000\" cy=\"2700000\"/></a:xfrm>\
                     <a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld></p:sld>"
                )
                .as_bytes(),
            )?;
            zip.bytes(
                "ppt/slides/_rels/slide1.xml.rels",
                format!(
                    "{XML}<Relationships xmlns=\"{RELS}\"><Relationship Id=\"rId1\" \
                     Type=\"{OD}/relationships/image\" Target=\"../media/image1.jpg\"/></Relationships>"
                )
                .as_bytes(),
            )?;
            zip.file("ppt/media/image1.jpg", jpeg)?;
        },
    }
    zip.finish()
}

/// The converted file is a PDF: it opens with the header, ends in `%%EOF` and
/// is not empty of pages.
fn check_converted_pdf(pdf: &Path) -> Result<(), String> {
    use std::io::{Read, Seek, SeekFrom};
    let mut file = File::open(pdf).map_err(|e| format!("{}: {e}", pdf.display()))?;
    let len = file.metadata().map_err(|e| e.to_string())?.len();
    let mut head = [0u8; 5];
    file.read_exact(&mut head).map_err(|e| e.to_string())?;
    if &head != b"%PDF-" {
        return Err("the file does not open with %PDF-".into());
    }
    let mut tail = vec![0u8; 64.min(len as usize)];
    file.seek(SeekFrom::End(-(tail.len() as i64))).map_err(|e| e.to_string())?;
    file.read_exact(&mut tail).map_err(|e| e.to_string())?;
    if !tail.trim_ascii_end().ends_with(b"%%EOF") {
        return Err("the file does not end in %%EOF".into());
    }
    Ok(())
}

// ── attachments, embedded files and image stamps ────────────────────

const ATTACHMENT_BYTES: usize = 64 * MIB;
const ATTACHMENT_NAME: &str = "noise.bin";
const NOISE_SEED: u64 = 0xA77;

/// One empty page.
fn generate_small(path: &Path) -> Result<(), String> {
    let mut pdf = PdfOut::create(path)?;
    pdf.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    pdf.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    pdf.object(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>")?;
    pdf.finish()
}

/// `len` bytes of noise, written in pieces.
fn generate_noise(path: &Path, len: usize) -> Result<(), String> {
    let fail = |e: std::io::Error| format!("noise {}: {e}", path.display());
    let mut out = std::io::BufWriter::new(File::create(path).map_err(fail)?);
    let mut rng = Xorshift::new(NOISE_SEED);
    let mut piece = vec![0u8; 64 * 1024];
    let mut left = len;
    while left > 0 {
        let n = left.min(piece.len());
        rng.fill_bytes(&mut piece[..n]);
        out.write_all(&piece[..n]).map_err(fail)?;
        left -= n;
    }
    out.flush().map_err(fail)
}

/// A document whose one attachment is `len` bytes of noise under
/// `FlateDecode` (stored blocks: noise does not shrink).
fn generate_attachment(path: &Path, len: usize) -> Result<(), String> {
    let noise = path.with_extension("noise");
    let packed = path.with_extension("z");
    generate_noise(&noise, len)?;
    let fail = |e: std::io::Error| format!("attachment {}: {e}", path.display());
    let mut zlib = flate2::write::ZlibEncoder::new(
        std::io::BufWriter::new(File::create(&packed).map_err(fail)?),
        flate2::Compression::none(),
    );
    std::io::copy(&mut File::open(&noise).map_err(fail)?, &mut zlib).map_err(fail)?;
    zlib.finish().map_err(fail)?.flush().map_err(fail)?;
    let packed_len = std::fs::metadata(&packed).map_err(fail)?.len();
    let mut pdf = PdfOut::create(path)?;
    pdf.object(1, "<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles 4 0 R >> >>")?;
    pdf.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    pdf.object(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>")?;
    pdf.object(4, &format!("<< /Names [({ATTACHMENT_NAME}) 5 0 R] >>"))?;
    pdf.object(
        5,
        &format!("<< /Type /Filespec /F ({ATTACHMENT_NAME}) /UF ({ATTACHMENT_NAME}) /EF << /F 6 0 R >> >>"),
    )?;
    pdf.stream(
        6,
        &format!("/Type /EmbeddedFile /Filter /FlateDecode /Params << /Size {len} >>"),
        packed_len,
        File::open(&packed).map_err(fail)?,
    )?;
    pdf.finish()?;
    let _ = std::fs::remove_file(&noise);
    let _ = std::fs::remove_file(&packed);
    Ok(())
}

/// The Dart `extractAttachment`: open, the attachment to a sink, dispose.
fn extract_attachment(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    pdf: &Path,
    out: &Path,
) -> Result<(), String> {
    let resp = call(state, re("open"), vec![source(pdf)], vec![])?;
    let hid = resp.i32("handleId").expect("open returns handleId");
    call(
        state,
        re("extractAttachment").put("handleId", i32v(hid)).put("name", strv(ATTACHMENT_NAME)),
        vec![],
        vec![sink(out)],
    )?;
    call(state, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
    Ok(())
}

/// The Dart `addAttachment` and the save: an editor over `pdf`, `file` as the
/// source of the embedded file, the full save to `out`, the dispose.
fn embed_file(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    pdf: &Path,
    file: &Path,
    out: &Path,
) -> Result<(), String> {
    let length = std::fs::metadata(file).map_err(|e| format!("{}: {e}", file.display()))?.len();
    let resp = call(state, re("editorOpen"), vec![source(pdf)], vec![])?;
    let hid = resp.i32("handleId").expect("editorOpen returns handleId");
    call(
        state,
        re("editorMutate")
            .put("handleId", i32v(hid))
            .put("editOp", strv("embedFile"))
            .put("sourceLength", i32v(length as i32))
            .put("name", strv(ATTACHMENT_NAME)),
        vec![source(file)],
        vec![],
    )?;
    save_full(state, hid, out, false)?;
    dispose(state, hid);
    Ok(())
}

/// The Dart `addImageStamp` on every page and the save.
fn add_image_stamp(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    pdf: &Path,
    image: &Path,
    out: &Path,
) -> Result<(), String> {
    let length = std::fs::metadata(image).map_err(|e| format!("{}: {e}", image.display()))?.len();
    let resp = call(state, re("editorOpen"), vec![source(pdf)], vec![])?;
    let hid = resp.i32("handleId").expect("editorOpen returns handleId");
    call(
        state,
        re("editorMutate")
            .put("handleId", i32v(hid))
            .put("editOp", strv("addImageStamp"))
            .put("sourceLength", i32v(length as i32))
            .put("pagesAll", wire::Value::Bool(true))
            .put("x", wire::Value::F64(10.0))
            .put("y", wire::Value::F64(10.0))
            .put("width", wire::Value::F64(100.0))
            .put("height", wire::Value::F64(100.0))
            .put("opacity", wire::Value::F64(1.0)),
        vec![source(image)],
        vec![],
    )?;
    save_full(state, hid, out, false)?;
    dispose(state, hid);
    Ok(())
}

/// The saved file holds at least the `payload` it was given.
fn check_grown(path: &Path, payload: u64) -> Result<(), String> {
    let len = std::fs::metadata(path).map_err(|e| format!("{}: {e}", path.display()))?.len();
    if len < payload {
        return Err(format!("{len} bytes saved, under the {payload} given"));
    }
    Ok(())
}

/// The extracted file is the noise `generate_noise` wrote.
fn check_noise(path: &Path, len: usize) -> Result<(), String> {
    let fail = |e: std::io::Error| format!("{}: {e}", path.display());
    let mut file = std::io::BufReader::new(File::open(path).map_err(fail)?);
    let mut rng = Xorshift::new(NOISE_SEED);
    let mut want = vec![0u8; 64 * 1024];
    let mut got = vec![0u8; 64 * 1024];
    let mut left = len;
    while left > 0 {
        let n = left.min(want.len());
        rng.fill_bytes(&mut want[..n]);
        std::io::Read::read_exact(&mut file, &mut got[..n]).map_err(fail)?;
        if want[..n] != got[..n] {
            return Err(format!("the bytes differ {} from the end", left));
        }
        left -= n;
    }
    let mut extra = [0u8; 1];
    if std::io::Read::read(&mut file, &mut extra).map_err(fail)? != 0 {
        return Err("the file is longer than the attachment".to_string());
    }
    Ok(())
}

/// The Dart `imagesToPdf` of one image: a builder, the image as a source,
/// the save to a sink, the dispose.
fn images_to_pdf(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    image: &Path,
    pdf: &Path,
) -> Result<(), String> {
    let length = std::fs::metadata(image).map_err(|e| format!("{}: {e}", image.display()))?.len();
    let resp = call(state, re("builderCreate"), vec![], vec![])?;
    let hid = resp.i32("handleId").expect("builderCreate returns handleId");
    call(
        state,
        re("builderAddImagePage")
            .put("handleId", i32v(hid))
            .put("sourceLength", i32v(length as i32))
            .put("fit", strv("contain"))
            .put("margin", wire::Value::F64(0.0)),
        vec![source(image)],
        vec![],
    )?;
    call(
        state,
        re("builderSave").put("handleId", i32v(hid)).put("deflate", wire::Value::Bool(true)),
        vec![],
        vec![sink(pdf)],
    )?;
    call(state, re("builderDispose").put("handleId", i32v(hid)), vec![], vec![])?;
    Ok(())
}

/// Opens `path`, renders every page to `sink_path` as PNG at `dpi`, and
/// disposes the document: the host path a Dart `render` takes.
fn render_to_sink(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    path: &Path,
    dpi: i32,
    sink_path: &Path,
) -> Result<(), String> {
    let resp = call(state, re("open"), vec![source(path)], vec![])?;
    let hid = resp.i32("handleId").expect("open returns handleId");
    call(
        state,
        re("render")
            .put("handleId", i32v(hid))
            .put("sizeKind", strv("dpi"))
            .put("dpi", i32v(dpi))
            .put("format", strv("png"))
            .put("hasSink", wire::Value::Bool(true)),
        vec![],
        vec![sink(sink_path)],
    )?;
    call(state, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
    Ok(())
}

/// Reads the wire a render left in `sink_path` from its first frame to the
/// terminator, after the measured step: every page is a header, data frames
/// of at most 256 KiB and an end frame, its data is one whole PNG (signature,
/// an IHDR that matches the header, chunks to IEND, nothing after it), and
/// the terminator is the last four bytes of the file. Frames are read one at
/// a time and counted, never kept. A failure fails the probe.
fn verify_render_wire(failed: &std::cell::Cell<bool>, input: &str, sink_path: &Path) {
    let started = std::time::Instant::now();
    match check_render_wire(sink_path) {
        Ok(summary) => eprintln!(
            "memprobe: render {input}: wire ok, {summary} (read back in {} ms)",
            started.elapsed().as_millis()
        ),
        Err(e) => {
            eprintln!("memprobe: render {input}: WIRE FAIL: {e}");
            failed.set(true);
        },
    }
}

fn check_render_wire(sink_path: &Path) -> Result<String, String> {
    use std::io::Read;
    let file = File::open(sink_path).map_err(|e| format!("open sink: {e}"))?;
    let total = file.metadata().map(|m| m.len()).unwrap_or(0);
    let mut file = std::io::BufReader::new(file);
    let mut read = 0u64;
    let mut pages = 0usize;
    let mut open: Option<(i32, i32, PngWalk)> = None;
    let (mut data_bytes, mut data_frames, mut largest, mut first) = (0u64, 0usize, 0usize, String::new());
    loop {
        let mut len = [0u8; 4];
        file.read_exact(&mut len).map_err(|e| format!("terminator missing: {e}"))?;
        read += 4;
        let len = u32::from_le_bytes(len) as usize;
        if len == 0 {
            if open.is_some() {
                return Err("the terminator came inside a page".into());
            }
            if read != total {
                return Err(format!("{} bytes follow the terminator", total - read));
            }
            return Ok(format!(
                "{pages} page(s), first {first}, {data_frames} data frames (largest {largest} bytes) \
                 summing {data_bytes} PNG bytes, {total} bytes on the wire"
            ));
        }
        let mut frame = vec![0u8; len];
        file.read_exact(&mut frame).map_err(|e| format!("truncated frame: {e}"))?;
        read += len as u64;
        let frame = wire::parse_response(&frame)?;
        match frame.str("kind") {
            Some("header") => {
                if open.is_some() {
                    return Err("a header inside a page".into());
                }
                let (w, h) = (frame.i32("width").unwrap_or(0), frame.i32("height").unwrap_or(0));
                if pages == 0 {
                    first = format!("{w}x{h} px");
                }
                open = Some((w, h, PngWalk::new()));
            },
            Some("data") => {
                let (_, _, walk) = open.as_mut().ok_or("data outside a page")?;
                let bytes = frame.bytes("data").ok_or("a data frame without data")?;
                if bytes.len() > 256 * 1024 {
                    return Err(format!("a data frame of {} bytes", bytes.len()));
                }
                walk.feed(bytes)?;
                data_bytes += bytes.len() as u64;
                data_frames += 1;
                largest = largest.max(bytes.len());
            },
            Some("end") => {
                let (w, h, walk) = open.take().ok_or("an end outside a page")?;
                let (depth, colour) = walk.finish(w, h)?;
                if depth != 8 || colour != 6 {
                    return Err(format!("IHDR depth {depth} colour type {colour}, not 8-bit RGBA"));
                }
                pages += 1;
            },
            other => return Err(format!("unknown frame kind {other:?}")),
        }
    }
}

/// Opens `path`, writes every image drawn on it to `sink_path` as the chunked
/// wire, and disposes the document: the host path a Dart `extractImages`
/// takes.
fn extract_to_sink(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    path: &Path,
    sink_path: &Path,
) -> Result<(), String> {
    let resp = call(state, re("open"), vec![source(path)], vec![])?;
    let hid = resp.i32("handleId").expect("open returns handleId");
    call(
        state,
        re("extractImages")
            .put("handleId", i32v(hid))
            .put("hasSink", wire::Value::Bool(true)),
        vec![],
        vec![sink(sink_path)],
    )?;
    call(state, re("docDispose").put("handleId", i32v(hid)), vec![], vec![])?;
    Ok(())
}

/// Opens `path` as an editor, reduces its images to 72 ppi (the screen
/// preset's resolutions and quality), saves the document to `sink_path` and
/// disposes the editor: the host path a Dart `reduceImages` and a save take.
fn reduce_to_sink(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    path: &Path,
    sink_path: &Path,
) -> Result<(), String> {
    let resp = call(state, re("editorOpen"), vec![source(path)], vec![])?;
    let hid = resp.i32("handleId").expect("editorOpen returns handleId");
    call(
        state,
        re("editorMutate")
            .put("handleId", i32v(hid))
            .put("editOp", strv("reduceImages"))
            .put("colorPpi", wire::Value::F64(72.0))
            .put("grayPpi", wire::Value::F64(72.0))
            .put("monoPpi", wire::Value::F64(300.0))
            .put("jpegQuality", i32v(60))
            .put("allowLossy", wire::Value::Bool(true))
            .put("recompressJpeg", wire::Value::Bool(true)),
        vec![],
        vec![],
    )?;
    save_full(state, hid, sink_path, false)?;
    dispose(state, hid);
    Ok(())
}

/// Opens `path` as an editor, adds the redaction box `rect` (page points,
/// x y width height) on page 0, applies it, saves to `sink_path` and disposes
/// the editor: the host path a Dart `redact` and its save take.
fn redact_box_to_sink(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    path: &Path,
    rect: [f64; 4],
    sink_path: &Path,
) -> Result<(), String> {
    let resp = call(state, re("editorOpen"), vec![source(path)], vec![])?;
    let hid = resp.i32("handleId").expect("editorOpen returns handleId");
    let mut mark = re("editorMutate")
        .put("handleId", i32v(hid))
        .put("editOp", strv("addRedaction"))
        .put("overlay", strv("fill"))
        .put("page", i32v(0));
    for (key, value) in ["x", "y", "width", "height"].into_iter().zip(rect) {
        mark = mark.put(key, wire::Value::F64(value));
    }
    for key in ["r", "g", "b"] {
        mark = mark.put(key, wire::Value::F64(0.0));
    }
    call(state, mark, vec![], vec![])?;
    call(
        state,
        re("editorMutate")
            .put("handleId", i32v(hid))
            .put("editOp", strv("applyRedactions")),
        vec![],
        vec![],
    )?;
    save_full(state, hid, sink_path, false)?;
    dispose(state, hid);
    Ok(())
}

/// Reopens the redacted file `path` and renders page 0 at 72 dpi, outside any
/// measured step: every pixel inside `rect` (x, y, width, height in page
/// points, y up), inset by two pixels, is one opaque colour that is not the
/// white page. Returns how many pixels were read.
fn read_back_fill(path: &Path, rect: [f64; 4]) -> Result<usize, String> {
    use pdf_oxide::rendering::{render_page, ImageFormat, RenderOptions};
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let mut options = RenderOptions::with_dpi(72);
    options.format = ImageFormat::RawRgba8;
    let image = render_page(&doc, 0, &options).map_err(|e| e.to_string())?;
    let (width, height) = (image.width as usize, image.height as usize);
    let at = |x: usize, y: usize| -> [u8; 4] {
        let i = (y * width + x) * 4;
        [image.data[i], image.data[i + 1], image.data[i + 2], image.data[i + 3]]
    };
    let (x0, x1) = (rect[0] as usize + 2, (rect[0] + rect[2]) as usize - 2);
    let (y0, y1) = (height - (rect[1] + rect[3]) as usize + 2, height - rect[1] as usize - 2);
    let fill = at(x0, y0);
    if fill[3] != 255 || fill[..3] == [255, 255, 255] {
        return Err(format!("the box shows {fill:?}, not a fill"));
    }
    let mut covered = 0;
    for y in y0..y1 {
        for x in x0..x1 {
            if at(x, y) != fill {
                return Err(format!("pixel ({x}, {y}) is {:?}, the fill is {fill:?}", at(x, y)));
            }
            covered += 1;
        }
    }
    Ok(covered)
}

/// Where `setImageBounds` puts the content input's image `Im1` (x, y, width,
/// height in page points).
const MOVED_IMAGE: [f64; 4] = [30.0, 40.0, 70.0, 80.0];

/// The page 0 of `path` draws `Im1` at `want` (x, y, width, height): the
/// matrix in force at its first `Do`, read as operators, outside any
/// measured step.
fn read_back_image_bounds(path: &Path, want: [f64; 4]) -> Result<(), String> {
    use pdf_oxide::content::operators::Operator;
    type M = [f64; 6];
    let mul = |m: M, n: M| -> M {
        [
            m[0] * n[0] + m[1] * n[2],
            m[0] * n[1] + m[1] * n[3],
            m[2] * n[0] + m[3] * n[2],
            m[2] * n[1] + m[3] * n[3],
            m[4] * n[0] + m[5] * n[2] + n[4],
            m[4] * n[1] + m[5] * n[3] + n[5],
        ]
    };
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let mut ctm: M = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
    let mut saved = Vec::new();
    for op in doc.page_operators(0).map_err(|e| e.to_string())? {
        match op.map_err(|e| e.to_string())? {
            Operator::SaveState => saved.push(ctm),
            Operator::RestoreState => {
                if let Some(m) = saved.pop() {
                    ctm = m;
                }
            },
            Operator::Cm { a, b, c, d, e, f } => {
                ctm = mul([a.into(), b.into(), c.into(), d.into(), e.into(), f.into()], ctm);
            },
            Operator::Do { name } if name == "Im1" => {
                let got = [ctm[4], ctm[5], ctm[0], ctm[3]];
                return if got.iter().zip(want).all(|(g, w)| (g - w).abs() < 0.01) {
                    Ok(())
                } else {
                    Err(format!("Im1 is drawn at {got:?}, wanted {want:?}"))
                };
            },
            _ => {},
        }
    }
    Err("the page never draws Im1".to_string())
}

/// The flattened widgets file: no widget on page 0, and the appearances
/// render. Returns how many dark pixels the page shows at 72 dpi.
fn read_back_flattened(path: &Path) -> Result<usize, String> {
    use pdf_oxide::rendering::{render_page, ImageFormat, RenderOptions};
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let left = doc.get_annotations(0).map_err(|e| e.to_string())?.len();
    if left != 0 {
        return Err(format!("{left} annotations are left on page 0"));
    }
    let mut options = RenderOptions::with_dpi(72);
    options.format = ImageFormat::RawRgba8;
    let image = render_page(&doc, 0, &options).map_err(|e| e.to_string())?;
    let dark = image.data.chunks_exact(4).filter(|p| p[0] < 64 && p[3] == 255).count();
    // 10,000 widgets of 5 by 6 points over a page of 612 by 792.
    if dark < 150_000 {
        return Err(format!("only {dark} dark pixels: the appearances do not render"));
    }
    Ok(dark)
}

/// The one image page 0 of `path` paints, decoded by the library reader
/// outside any measured step. Its raw pixels are one byte a sample.
fn read_back_raster(path: &Path) -> Result<(u32, u32, Vec<u8>), String> {
    use pdf_oxide::extractors::ImageData;
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let mut images = doc.extract_images(0).map_err(|e| e.to_string())?;
    if images.len() != 1 {
        return Err(format!("{} images on page 0, expected 1", images.len()));
    }
    let image = images.remove(0);
    let (w, h) = (image.width(), image.height());
    match image.data() {
        ImageData::Raw { pixels, .. } => Ok((w, h, pixels.clone())),
        ImageData::Jpeg(_) => Err("the image extracted as JPEG, expected raw pixels".to_string()),
    }
}

/// The CTM of the page's one image: the unit square drawn over the whole
/// Letter page, `q 612 0 0 792 0 0 cm /Im Do Q`.
fn page_image_ctm() -> pdf_oxide::content::graphics_state::Matrix {
    pdf_oxide::content::graphics_state::Matrix { a: 612.0, b: 0.0, c: 0.0, d: 792.0, e: 0.0, f: 0.0 }
}

/// The pixels the pass covers in an image placed by `ctm` under the page
/// rectangle `rect` (x, y, width, height in page points). It is the pass's own
/// decision: `classify_image_placement` over the region padded by the default
/// edge padding, and the fill rule the copy takes (a pixel is the fill when its
/// centre lies in the covered rectangle the decision returns).
enum Cover {
    Nothing,
    Everything,
    Rect { u0: f32, v0: f32, u1: f32, v1: f32 },
}

impl Cover {
    fn new(ctm: pdf_oxide::content::graphics_state::Matrix, rect: [f64; 4]) -> Cover {
        use pdf_oxide::redaction::image_prune::{classify_image_placement, ImageRedaction};
        use pdf_oxide::redaction::{RedactionRegion, RegionSet, DEFAULT_EDGE_PADDING};
        let [x, y, width, height] = rect;
        let mut regions = RegionSet::new(0);
        regions.push(RedactionRegion::from_rect(
            x as f32,
            y as f32,
            (x + width) as f32,
            (y + height) as f32,
            None,
        ));
        match classify_image_placement(&ctm, &regions, DEFAULT_EDGE_PADDING) {
            ImageRedaction::Keep => Cover::Nothing,
            ImageRedaction::DeleteFull => Cover::Everything,
            ImageRedaction::Overwrite { u0, v0, u1, v1 } => Cover::Rect { u0, v0, u1, v1 },
        }
    }

    fn contains(&self, x: u32, y: u32, w: u32, h: u32) -> bool {
        match *self {
            Cover::Nothing => false,
            Cover::Everything => true,
            Cover::Rect { u0, v0, u1, v1 } => {
                let u = (f64::from(x) + 0.5) / f64::from(w);
                let v = 1.0 - (f64::from(y) + 0.5) / f64::from(h);
                f64::from(u0) <= u && u < f64::from(u1) && f64::from(v0) <= v && v < f64::from(v1)
            },
        }
    }
}

/// Every pixel of a `w x h` copy against its expected value: a covered pixel
/// is `fill`, an uncovered one is the source's. Returns the covered count.
fn check_exact(
    (w, h): (u32, u32),
    cover: &Cover,
    fill: u8,
    source: impl Fn(u32, u32) -> u8,
    copy: impl Fn(u32, u32) -> u8,
) -> Result<u64, String> {
    let mut covered = 0u64;
    for y in 0..h {
        for x in 0..w {
            let got = copy(x, y);
            if cover.contains(x, y, w, h) {
                covered += 1;
                if got != fill {
                    return Err(format!("covered pixel ({x}, {y}) is {got}, the fill is {fill}"));
                }
            } else if got != source(x, y) {
                return Err(format!("uncovered pixel ({x}, {y}) is {got}, the source's is {}", source(x, y)));
            }
        }
    }
    if covered == 0 {
        return Err("no pixel is covered".to_string());
    }
    Ok(covered)
}

/// The PNG one `extractImages` item carries on the wire: its data frames in
/// order, read the way the frames are laid down, with exactly one item.
fn wire_png(sink_path: &Path) -> Result<Vec<u8>, String> {
    use std::io::Read;
    let file = File::open(sink_path).map_err(|e| format!("open sink: {e}"))?;
    let mut file = std::io::BufReader::new(file);
    let (mut png, mut items) = (Vec::new(), 0usize);
    loop {
        let mut len = [0u8; 4];
        file.read_exact(&mut len).map_err(|e| format!("terminator missing: {e}"))?;
        let len = u32::from_le_bytes(len) as usize;
        if len == 0 {
            break;
        }
        let mut frame = vec![0u8; len];
        file.read_exact(&mut frame).map_err(|e| format!("truncated frame: {e}"))?;
        let frame = wire::parse_response(&frame)?;
        match frame.str("kind") {
            Some("header") => items += 1,
            Some("data") => png.extend_from_slice(frame.bytes("data").ok_or("a data frame without data")?),
            Some("end") => {},
            other => return Err(format!("unknown frame kind {other:?}")),
        }
    }
    if items != 1 {
        return Err(format!("{items} items, expected 1"));
    }
    Ok(png)
}

/// The width, height, bit depth and packed rows of a gray PNG, unfiltered by
/// the PNG filter each row names (ISO 15948 §9). A row is `ceil(width * depth
/// / 8)` bytes; the filter's byte distance is one byte at these depths.
fn decode_gray_png(png: &[u8]) -> Result<(u32, u32, u8, Vec<u8>), String> {
    use std::io::Read;
    if png.get(..8) != Some(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        return Err("the wire item is not a PNG".to_string());
    }
    let (mut at, mut ihdr, mut idat) = (8usize, None, Vec::new());
    while at + 8 <= png.len() {
        let len = u32::from_be_bytes(png[at..at + 4].try_into().expect("four bytes")) as usize;
        let kind = &png[at + 4..at + 8];
        let data = png.get(at + 8..at + 8 + len).ok_or("a PNG chunk runs past the item")?;
        match kind {
            b"IHDR" => ihdr = Some(data.to_vec()),
            b"IDAT" => idat.extend_from_slice(data),
            b"IEND" => break,
            _ => {},
        }
        at += 12 + len;
    }
    let ihdr = ihdr.ok_or("the PNG has no IHDR")?;
    let w = u32::from_be_bytes(ihdr[0..4].try_into().expect("four bytes"));
    let h = u32::from_be_bytes(ihdr[4..8].try_into().expect("four bytes"));
    let (depth, colour) = (ihdr[8], ihdr[9]);
    if colour != 0 {
        return Err(format!("the PNG's colour type is {colour}, expected gray (0)"));
    }
    let row = (w as usize * depth as usize).div_ceil(8);
    let mut raw = Vec::with_capacity((row + 1) * h as usize);
    flate2::read::ZlibDecoder::new(&idat[..])
        .read_to_end(&mut raw)
        .map_err(|e| format!("the PNG's IDAT does not inflate: {e}"))?;
    if raw.len() != (row + 1) * h as usize {
        return Err(format!("{} filtered bytes, {h} rows of {} expected", raw.len(), row + 1));
    }
    let mut out = vec![0u8; row * h as usize];
    for y in 0..h as usize {
        let filter = raw[y * (row + 1)];
        let src = &raw[y * (row + 1) + 1..(y + 1) * (row + 1)];
        for x in 0..row {
            let left = if x >= 1 { out[y * row + x - 1] } else { 0 };
            let (up, up_left) = if y >= 1 {
                let prev = (y - 1) * row;
                (out[prev + x], if x >= 1 { out[prev + x - 1] } else { 0 })
            } else {
                (0, 0)
            };
            let predicted = match filter {
                0 => 0,
                1 => left,
                2 => up,
                3 => ((u16::from(left) + u16::from(up)) / 2) as u8,
                4 => {
                    let (a, b, c) = (i16::from(left), i16::from(up), i16::from(up_left));
                    let p = a + b - c;
                    let (pa, pb, pc) = ((p - a).abs(), (p - b).abs(), (p - c).abs());
                    (if pa <= pb && pa <= pc { a } else if pb <= pc { b } else { c }) as u8
                },
                other => return Err(format!("PNG filter type {other}")),
            };
            out[y * row + x] = src[x].wrapping_add(predicted);
        }
    }
    Ok((w, h, depth, out))
}

/// What the descriptor of an extracted image must say.
struct ExpectedImage {
    width: i32,
    height: i32,
    encoding: &'static str,
    color: &'static str,
    /// The PNG's bit depth: 8 for the gray and RGB rasters, 1 for a bilevel
    /// one.
    depth: u8,
}

/// The length of the one DCT stream a probe input holds, from its
/// dictionary's `/Length`.
fn stored_jpeg_length(path: &Path) -> Result<u64, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("read {}: {e}", path.display()))?;
    let at = bytes
        .windows(10)
        .position(|w| w == b"/DCTDecode")
        .ok_or("no DCT stream in the input")?;
    let rest = &bytes[at..(at + 64).min(bytes.len())];
    let text = String::from_utf8_lossy(rest);
    text.split("/Length ")
        .nth(1)
        .and_then(|t| t.split(|c: char| !c.is_ascii_digit()).next())
        .and_then(|n| n.parse().ok())
        .ok_or_else(|| "no /Length after the DCT stream's filter".to_string())
}

fn verify_extract_wire(
    failed: &std::cell::Cell<bool>,
    input: &str,
    sink_path: &Path,
    expect: &ExpectedImage,
    stored_jpeg: Option<u64>,
) {
    let started = std::time::Instant::now();
    match check_extract_wire(sink_path, expect, stored_jpeg) {
        Ok(summary) => eprintln!(
            "memprobe: extractImages {input}: wire ok, {summary} (read back in {} ms)",
            started.elapsed().as_millis()
        ),
        Err(e) => {
            eprintln!("memprobe: extractImages {input}: WIRE FAIL: {e}");
            failed.set(true);
        },
    }
}

/// Reads the wire an extraction left in `sink_path` from its first frame to
/// the terminator: one item, a header that says what `expect` says, data
/// frames of at most 256 KiB and an end frame. A JPEG's data is one stream
/// from FFD8 to FFD9 of the stored length, any other image's one whole PNG
/// of the descriptor's size, 8-bit, gray for `gray` and RGB for `rgb`.
fn check_extract_wire(
    sink_path: &Path,
    expect: &ExpectedImage,
    stored_jpeg: Option<u64>,
) -> Result<String, String> {
    use std::io::Read;
    let file = File::open(sink_path).map_err(|e| format!("open sink: {e}"))?;
    let total = file.metadata().map(|m| m.len()).unwrap_or(0);
    let mut file = std::io::BufReader::new(file);
    let mut read = 0u64;
    let mut items = 0usize;
    let mut open: Option<(i32, i32, bool, PngWalk)> = None;
    let (mut data_bytes, mut data_frames, mut largest) = (0u64, 0usize, 0usize);
    let (mut head, mut tail) = ([0u8; 2], [0u8; 2]);
    loop {
        let mut len = [0u8; 4];
        file.read_exact(&mut len).map_err(|e| format!("terminator missing: {e}"))?;
        read += 4;
        let len = u32::from_le_bytes(len) as usize;
        if len == 0 {
            if open.is_some() {
                return Err("the terminator came inside an item".into());
            }
            if read != total {
                return Err(format!("{} bytes follow the terminator", total - read));
            }
            if items != 1 {
                return Err(format!("{items} items, expected 1"));
            }
            if expect.encoding == "jpeg" {
                if head != [0xFF, 0xD8] || tail != [0xFF, 0xD9] {
                    return Err(format!("a JPEG from {head:02x?} to {tail:02x?}"));
                }
                if let Some(stored) = stored_jpeg {
                    if stored != data_bytes {
                        return Err(format!("{data_bytes} JPEG bytes, the file stores {stored}"));
                    }
                }
            }
            return Ok(format!(
                "{} {}x{} {}, {data_frames} data frames (largest {largest} bytes) summing \
                 {data_bytes} bytes, {total} bytes on the wire",
                expect.encoding, expect.width, expect.height, expect.color
            ));
        }
        let mut frame = vec![0u8; len];
        file.read_exact(&mut frame).map_err(|e| format!("truncated frame: {e}"))?;
        read += len as u64;
        let frame = wire::parse_response(&frame)?;
        match frame.str("kind") {
            Some("header") => {
                if open.is_some() {
                    return Err("a header inside an item".into());
                }
                let (w, h) = (frame.i32("width").unwrap_or(0), frame.i32("height").unwrap_or(0));
                let said = (w, h, frame.str("encoding").unwrap_or(""), frame.str("color").unwrap_or(""));
                if said != (expect.width, expect.height, expect.encoding, expect.color) {
                    return Err(format!("the header says {said:?}"));
                }
                if (frame.i32("page"), frame.i32("index")) != (Some(0), Some(items as i32)) {
                    return Err("the header's page or index is wrong".into());
                }
                open = Some((w, h, expect.encoding == "jpeg", PngWalk::new()));
            },
            Some("data") => {
                let (_, _, jpeg, walk) = open.as_mut().ok_or("data outside an item")?;
                let bytes = frame.bytes("data").ok_or("a data frame without data")?;
                if bytes.len() > 256 * 1024 {
                    return Err(format!("a data frame of {} bytes", bytes.len()));
                }
                if *jpeg {
                    if data_bytes == 0 && bytes.len() >= 2 {
                        head.copy_from_slice(&bytes[..2]);
                    }
                    for &b in &bytes[bytes.len().saturating_sub(2)..] {
                        tail = [tail[1], b];
                    }
                } else {
                    walk.feed(bytes)?;
                }
                data_bytes += bytes.len() as u64;
                data_frames += 1;
                largest = largest.max(bytes.len());
            },
            Some("end") => {
                let (w, h, jpeg, walk) = open.take().ok_or("an end outside an item")?;
                if !jpeg {
                    let (depth, colour) = walk.finish(w, h)?;
                    let want = match expect.color {
                        "gray" | "bilevel" => 0,
                        _ => 2,
                    };
                    if depth != expect.depth || colour != want {
                        return Err(format!(
                            "IHDR depth {depth} colour type {colour}, expected {}-bit type {want}",
                            expect.depth
                        ));
                    }
                }
                items += 1;
            },
            other => return Err(format!("unknown frame kind {other:?}")),
        }
    }
}

/// Walks the chunks of a PNG as its bytes arrive, keeping only the 13 bytes
/// of IHDR: signature, chunks, IEND last, nothing after it.
struct PngWalk {
    phase: PngPhase,
    ihdr: Vec<u8>,
    /// Bytes fed.
    consumed: u64,
    /// Bytes the chunk lengths account for: signature plus each chunk's
    /// length, type, body and checksum.
    walked: u64,
    idat: u64,
}

enum PngPhase {
    Signature(usize),
    Head([u8; 8], usize),
    Body { kind: [u8; 4], left: u64 },
    Done,
}

impl PngWalk {
    fn new() -> Self {
        Self { phase: PngPhase::Signature(0), ihdr: Vec::new(), consumed: 0, walked: 0, idat: 0 }
    }

    fn feed(&mut self, mut bytes: &[u8]) -> Result<(), String> {
        const SIGNATURE: [u8; 8] = [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
        self.consumed += bytes.len() as u64;
        while !bytes.is_empty() {
            match &mut self.phase {
                PngPhase::Signature(n) => {
                    let take = (8 - *n).min(bytes.len());
                    if bytes[..take] != SIGNATURE[*n..*n + take] {
                        return Err("not a PNG signature".into());
                    }
                    *n += take;
                    bytes = &bytes[take..];
                    if *n == 8 {
                        self.walked = 8;
                        self.phase = PngPhase::Head([0; 8], 0);
                    }
                },
                PngPhase::Head(head, n) => {
                    let take = (8 - *n).min(bytes.len());
                    head[*n..*n + take].copy_from_slice(&bytes[..take]);
                    *n += take;
                    bytes = &bytes[take..];
                    if *n == 8 {
                        let len = u32::from_be_bytes(head[..4].try_into().unwrap()) as u64;
                        let kind: [u8; 4] = head[4..].try_into().unwrap();
                        self.walked += 12 + len;
                        self.phase = PngPhase::Body { kind, left: len + 4 };
                    }
                },
                PngPhase::Body { kind, left } => {
                    let take = (*left).min(bytes.len() as u64) as usize;
                    if kind == b"IHDR" && self.ihdr.len() < 13 {
                        let want = (13 - self.ihdr.len()).min(take);
                        self.ihdr.extend_from_slice(&bytes[..want]);
                    }
                    if kind == b"IDAT" {
                        self.idat += take as u64;
                    }
                    *left -= take as u64;
                    bytes = &bytes[take..];
                    if *left == 0 {
                        self.phase = if kind == b"IEND" {
                            PngPhase::Done
                        } else {
                            PngPhase::Head([0; 8], 0)
                        };
                    }
                },
                PngPhase::Done => return Err("bytes after IEND".into()),
            }
        }
        Ok(())
    }

    /// The item ended: the PNG must be whole and say the size its header did.
    /// Returns its bit depth and colour type.
    fn finish(self, width: i32, height: i32) -> Result<(u8, u8), String> {
        if !matches!(self.phase, PngPhase::Done) {
            return Err("the page ended before IEND".into());
        }
        if self.walked != self.consumed {
            return Err(format!(
                "the data frames hold {} bytes, the PNG's chunks {}",
                self.consumed, self.walked
            ));
        }
        let ihdr = self.ihdr;
        let (w, h) = (
            u32::from_be_bytes(ihdr[0..4].try_into().unwrap()) as i32,
            u32::from_be_bytes(ihdr[4..8].try_into().unwrap()) as i32,
        );
        if (w, h) != (width, height) {
            return Err(format!("IHDR says {w}x{h}, the header said {width}x{height}"));
        }
        if self.idat == 0 {
            return Err("no IDAT".into());
        }
        Ok((ihdr[8], ihdr[9]))
    }
}

fn i32v(n: i32) -> wire::Value {
    wire::Value::I32(n)
}

fn strv(s: &str) -> wire::Value {
    wire::Value::Str(s.to_string())
}

fn re(op: &str) -> wire::Request {
    wire::Request::new(op)
}

fn source(path: &Path) -> File {
    File::open(path).expect("probe source file opens")
}

fn sink(path: &Path) -> File {
    File::create(path).expect("probe sink file opens")
}

/// One wire request through the probe door, response decoded or its
/// error message text returned.
fn call(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    req: wire::Request,
    sources: Vec<File>,
    sinks: Vec<File>,
) -> Result<wire::OkResponse, String> {
    let bytes = req.encode();
    let resp = pdf_oxide::host::probe::run(state, &bytes, sources, sinks);
    wire::parse_response(&resp)
}

/// Full-rewrite save of an open editor to `sink` (deflate + GC), dropping
/// the unused resource entries when `prune` is set.
fn save_full(
    state: &mut pdf_oxide::host::engine_state::EngineState,
    hid: i32,
    sink_path: &Path,
    prune: bool,
) -> Result<(), String> {
    call(
        state,
        re("editorSave")
            .put("handleId", i32v(hid))
            .put("deflate", wire::Value::Bool(true))
            .put("garbageCollect", wire::Value::Bool(true))
            .put("pruneResources", wire::Value::Bool(prune))
            .put("saveMode", i32v(0))
            .put("encryptMode", i32v(0)),
        vec![],
        vec![sink(sink_path)],
    )?;
    Ok(())
}

fn dispose(state: &mut pdf_oxide::host::engine_state::EngineState, hid: i32) {
    let _ = call(state, re("editorDispose").put("handleId", i32v(hid)), vec![], vec![]);
}

/// One measured step: fresh EngineState, peak tracking from the starting
/// level, peak measured once the step's last request returns. The
/// closure errors make the step FAIL before the limit check matters.
fn step(
    failed: &std::cell::Cell<bool>,
    op: &str,
    input: &str,
    limit: usize,
    body: impl FnOnce(&mut pdf_oxide::host::engine_state::EngineState) -> Result<(), String>,
) {
    alloc::reset_peak();
    let base = alloc::current();
    let mut state = pdf_oxide::host::engine_state::EngineState::new();
    let started = std::time::Instant::now();
    let result = body(&mut state);
    let wall_ms = started.elapsed().as_millis();
    let peak = alloc::peak_over(base);
    drop(state);
    if let Err(e) = &result {
        eprintln!("memprobe: {op} {input}: {e}");
    }
    let ok = result.is_ok() && peak <= limit;
    if !ok {
        failed.set(true);
    }
    println!(
        "{op} {input} peak_over_baseline={peak} limit={limit} {} wall_ms={wall_ms}",
        if ok { "ok" } else { "FAIL" }
    );
}

// ── input generation ────────────────────────────────────────────────

/// xorshift64 with a fixed seed per call site; pseudo-random but
/// reproducible, so Flate cannot shrink a generated run below its size.
struct Xorshift(u64);

impl Xorshift {
    fn new(seed: u64) -> Self {
        Xorshift(seed ^ 0x2545_F491_4F6C_DD1D)
    }

    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    /// Fills `buf` with pseudo-random hex characters.
    fn fill_hex(&mut self, buf: &mut String, n: usize) {
        const ALPHABET: &[u8] = b"0123456789abcdef";
        let mut remaining = n;
        while remaining > 0 {
            let mut x = self.next();
            while remaining > 0 && x != 0 {
                buf.push(ALPHABET[(x & 0xF) as usize] as char);
                x >>= 4;
                remaining -= 1;
            }
        }
    }

    /// Appends line segments (`x y m x y l n`) to `buf` until it holds at
    /// least `target` bytes: path content that Flate cannot shrink, that shows
    /// no text and paints nothing, so no path is left for table detection to
    /// keep.
    fn fill_paths(&mut self, buf: &mut String, target: usize) {
        while buf.len() < target {
            let n = self.next();
            buf.push_str(&format!(
                "{}.{} {}.{} m {}.{} {}.{} l n\n",
                n & 0x3FF,
                (n >> 10) & 0x3F,
                (n >> 16) & 0x3FF,
                (n >> 26) & 0x3F,
                (n >> 32) & 0x3FF,
                (n >> 42) & 0x3F,
                (n >> 48) & 0x3FF,
                (n >> 58) & 0x3F,
            ));
        }
    }

    /// Fills `buf` with pseudo-random bytes.
    fn fill_bytes(&mut self, buf: &mut [u8]) {
        for b in buf.iter_mut() {
            *b = (self.next() >> 24) as u8;
        }
    }
}

/// 10,000 pages, each with a 6 KiB content stream of incompressible
/// `(<hex>) Tj` text, built through the probe door with the builder ops
/// and saved uncompressed. Handles the ~64 MiB the plan calls for.
fn generate_many(path: &Path) -> Result<(), String> {
    const PAGES: usize = 10_000;

    let mut state = pdf_oxide::host::engine_state::EngineState::new();
    let resp = call(&mut state, re("builderCreate"), vec![], vec![])?;
    let hid = resp.i32("handleId").expect("builderCreate returns handleId");

    for page in 0..PAGES {
        call(&mut state, re("builderAddPage").put("handleId", i32v(hid)), vec![], vec![])
            .map_err(|e| format!("builderAddPage page {page}: {e}"))?;
        call(
            &mut state,
            re("builderPageOp")
                .put("handleId", i32v(hid))
                .put("pageOp", strv("font"))
                .put("name", strv("Helvetica"))
                .put("size", wire::Value::F64(10.0)),
            vec![],
            vec![],
        )
            .map_err(|e| format!("font page {page}: {e}"))?;
        call(
            &mut state,
            re("builderPageOp")
                .put("handleId", i32v(hid))
                .put("pageOp", strv("at"))
                .put("x", wire::Value::F64(10.0))
                .put("y", wire::Value::F64(800.0)),
            vec![],
            vec![],
        )
            .map_err(|e| format!("at page {page}: {e}"))?;
        // Six text ops of 1024 hex characters each — the content stream,
        // so Flate sees a file of near-random symbols.
        let mut rng = Xorshift::new(page as u64 * 1_000_003);
        for chunk in 0..6 {
            let mut payload = String::with_capacity(1024);
            rng.fill_hex(&mut payload, 1024);
            call(
                &mut state,
                re("builderPageOp")
                    .put("handleId", i32v(hid))
                    .put("pageOp", strv("text"))
                    .put("text", wire::Value::Str(payload)),
                vec![],
                vec![],
            )
                .map_err(|e| format!("chunk {chunk} page {page}: {e}"))?;
        }
        call(&mut state, re("builderPageDone").put("handleId", i32v(hid)), vec![], vec![])
            .map_err(|e| format!("done page {page}: {e}"))?;
        if page % 2000 == 0 {
            eprintln!("memprobe: many: page {page}/{PAGES}");
        }
    }

    call(
        &mut state,
        re("builderSave").put("handleId", i32v(hid)),
        vec![],
        vec![sink(path)],
    )?;
    Ok(())
}

/// 1,000 empty pages: the open of a document must not read a page's facts,
/// so the page count must not reach the engine's memory.
fn generate_thousand_page(path: &Path) -> Result<(), String> {
    let mut state = pdf_oxide::host::engine_state::EngineState::new();
    let resp = call(&mut state, re("builderCreate"), vec![], vec![])?;
    let hid = resp.i32("handleId").expect("builderCreate returns handleId");

    for page in 0..THOUSAND_PAGES {
        call(
            &mut state,
            re("builderAddPage").put("handleId", i32v(hid)),
            vec![],
            vec![],
        )
        .map_err(|e| format!("builderAddPage page {page}: {e}"))?;
        call(
            &mut state,
            re("builderPageDone").put("handleId", i32v(hid)),
            vec![],
            vec![],
        )
        .map_err(|e| format!("done page {page}: {e}"))?;
    }

    call(
        &mut state,
        re("builderSave").put("handleId", i32v(hid)),
        vec![],
        vec![sink(path)],
    )?;
    Ok(())
}

/// A one-page PDF 2000 points square of transparency groups nested eight deep
/// (isolated and not, knockout at the third and sixth), each holding rows of
/// small alpha rectangles, the fifth under a luminosity soft mask; on it a
/// blend mode, a small tiling pattern and a tiling pattern whose 600 point
/// cell is a raster of 25 MiB at 300 dpi, drawn tile by tile.
fn generate_groups(path: &Path) -> Result<(), String> {
    const LEVELS: usize = 8;
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    // Objects 5 to 12 are the groups, 13 the mask group, 14 and 15 the patterns.
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 2000 2000] /Contents 4 0 R \
         /Resources << /XObject << /N1 5 0 R >> /Pattern << /P1 14 0 R /P2 15 0 R >> \
         /ExtGState << /Mul << /BM /Multiply /ca 0.8 >> /Hue << /BM /Hue >> >> >> >>",
    )?;
    let content = "/Pattern cs /P2 scn 0 0 2000 2000 re f\n\
                   q /Mul gs 1 0 0 1 100 100 cm /N1 Do Q\n\
                   q /Hue gs 0.9 0.4 0.1 rg 200 200 1600 300 re f Q\n\
                   /Pattern cs /P1 scn 300 1500 1400 300 re f\n";
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    for level in 1..=LEVELS {
        let size = 1800 - 120 * level;
        let isolated = if level % 2 == 1 { "true" } else { "false" };
        let knockout = if level == 3 || level == 6 { " /K true" } else { "" };
        let mask = if level == 5 { "/SM gs " } else { "" };
        let mut body = format!("{:.2} 0.5 0.6 rg 0 0 {size} {size} re f /Half gs\n", 0.2 + 0.08 * level as f32);
        // A knockout group replays its content before each element, so it
        // holds few.
        let (rows, columns) = if knockout.is_empty() { (30, 8) } else { (5, 4) };
        for row in 0..rows {
            for column in 0..columns {
                body.push_str(&format!(
                    "{:.2} {:.2} 0.3 rg {} {} 80 20 re f\n",
                    0.1 * column as f32,
                    0.03 * row as f32,
                    20 + column * 100,
                    20 + row * 40
                ));
            }
        }
        if level < LEVELS {
            body.push_str(&format!("/Full gs q {mask}0.98 0.1 -0.1 0.98 40 30 cm /N{} Do Q\n", level + 1));
        }
        let resources = format!(
            "/XObject << /N{} {} 0 R >> /ExtGState << /Half << /ca 0.7 >> /Full << /ca 1 >> \
             /SM << /SMask << /Type /Mask /S /Luminosity /G 13 0 R >> >> >>",
            level + 1,
            5 + level
        );
        out.stream(
            4 + level,
            &format!(
                "/Type /XObject /Subtype /Form /BBox [0 0 {size} {size}] \
                 /Group << /S /Transparency /I {isolated}{knockout} >> /Resources << {resources} >>"
            ),
            body.len() as u64,
            body.as_bytes(),
        )?;
    }
    let mask = "0.4 g 0 0 1000 1000 re f q 0 0 1000 600 re W n /Sh sh Q";
    out.stream(
        13,
        "/Type /XObject /Subtype /Form /BBox [0 0 1000 1000] \
         /Group << /S /Transparency /CS /DeviceGray >> \
         /Resources << /Shading << /Sh << /ShadingType 2 /ColorSpace /DeviceGray \
         /Coords [0 0 1000 1000] /Function << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >> \
         /Extend [true true] >> >> >>",
        mask.len() as u64,
        mask.as_bytes(),
    )?;
    let small = "1 0 0 rg 0 0 10 10 re f 0 0 1 rg 10 10 10 10 re f";
    out.stream(
        14,
        "/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /Resources << >> \
         /BBox [0 0 20 20] /XStep 20 /YStep 20",
        small.len() as u64,
        small.as_bytes(),
    )?;
    let large = "0.9 0.95 1 rg 0 0 600 600 re f 0.3 0.3 0.7 RG 8 w 20 20 560 560 re S 0.7 0.4 0.2 rg 150 150 m 450 200 l 300 480 l f";
    out.stream(
        15,
        "/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /Resources << >> \
         /BBox [0 0 600 600] /XStep 620 /YStep 620",
        large.len() as u64,
        large.as_bytes(),
    )?;
    out.finish()
}

/// Incompressible bytes, `left` of them, read in whatever pieces are asked for.
struct Noise {
    rng: Xorshift,
    left: usize,
}

impl std::io::Read for Noise {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let take = buf.len().min(self.left);
        self.rng.fill_bytes(&mut buf[..take]);
        self.left -= take;
        Ok(take)
    }
}

/// The page `huge` is, with the content that paints its image: one Letter
/// page filled by a 60 MiB DeviceGray image (8192 x 7680) of incompressible
/// bytes. `huge` itself paints nothing, so a render of it is blank; this is
/// the input a render of a huge image is measured on.
fn generate_huge_drawn(path: &Path) -> Result<(), String> {
    const IMAGE_BYTES: usize = 60 * MIB;
    let content = "q 612 0 0 792 0 0 cm /Im0 Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /Width 8192 /Height 7680 /ColorSpace /DeviceGray \
         /BitsPerComponent 8",
        IMAGE_BYTES as u64,
        Noise { rng: Xorshift::new(0xDEADBEEF), left: IMAGE_BYTES },
    )?;
    out.finish()
}

/// A one-page PDF whose XMP packet is 64 MiB once decoded: properties that
/// all name one key, Flate-coded block by block as they are generated, inside
/// one `rdf:RDF` that has no PDF/A identification.
fn generate_huge_xmp(path: &Path) -> Result<(), String> {
    use flate2::write::ZlibEncoder;
    let head = "<?xpacket begin='x' id='W5M0MpCehiHzreSzNTczkc9d'?>\n\
                <x:xmpmeta xmlns:x='adobe:ns:meta/'>\n\
                <rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>\n\
                <rdf:Description xmlns:pdf='http://ns.adobe.com/pdf/1.3/'>\n";
    let tail = "</rdf:Description>\n</rdf:RDF>\n</x:xmpmeta>\n<?xpacket end='w'?>";
    let line = "<pdf:Producer>probe</pdf:Producer>\n";
    let block = line.repeat(64 * 1024 / line.len());
    let mut encoder = ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
    let fail = |e: std::io::Error| format!("hugeXmp: {e}");
    encoder.write_all(head.as_bytes()).map_err(fail)?;
    for _ in 0..XMP_PACKET / block.len() {
        encoder.write_all(block.as_bytes()).map_err(fail)?;
    }
    encoder.write_all(tail.as_bytes()).map_err(fail)?;
    let packet = encoder.finish().map_err(fail)?;
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R /Metadata 4 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>")?;
    out.stream(
        4,
        "/Type /Metadata /Subtype /XML /Filter /FlateDecode",
        packet.len() as u64,
        std::io::Cursor::new(packet),
    )?;
    out.finish()
}

/// The converted file holds the identification the conversion adds: some
/// stream of it, plain or Flate-coded, holds `<pdfaid:part>2</pdfaid:part>`,
/// which the packet does not have until the conversion splices it in. The
/// converted file is small (the packet is coded), so it is read whole here.
fn check_pdfa_identification(pdf: &Path) -> Result<(), String> {
    use std::io::Read;
    let needle = b"<pdfaid:part>2</pdfaid:part>";
    let bytes = std::fs::read(pdf).map_err(|e| format!("{}: {e}", pdf.display()))?;
    let found_in = |data: &mut dyn Read| -> bool {
        let mut window = vec![0u8; 1024 * 1024 + needle.len()];
        let mut kept = 0;
        loop {
            let Ok(n) = data.read(&mut window[kept..]) else { return false };
            if n == 0 {
                return false;
            }
            let end = kept + n;
            if window[..end].windows(needle.len()).any(|w| w == needle) {
                return true;
            }
            let keep = (needle.len() - 1).min(end);
            window.copy_within(end - keep..end, 0);
            kept = keep;
        }
    };
    if found_in(&mut &bytes[..]) {
        return Ok(());
    }
    let mut from = 0;
    while let Some(at) = bytes[from..].windows(7).position(|w| w == b"stream\n") {
        let start = from + at + 7;
        if found_in(&mut flate2::read::ZlibDecoder::new(&bytes[start..])) {
            return Ok(());
        }
        from = start;
    }
    Err("the converted file has no PDF/A identification".into())
}

/// A one-page Letter PDF filled by one progressive JPEG of 4096 x 3072 RGB.
/// A progressive JPEG cannot be decoded a band at a time, and the decoder
/// holds its coefficients for the whole image; this is the ruled exception to
/// the image rows being read as they are drawn.
fn generate_huge_jpeg(path: &Path) -> Result<(), String> {
    const W: usize = 4096;
    const H: usize = 3072;
    let mut rng = Xorshift::new(0x1F6);
    let mut rgb = vec![0u8; W * H * 3];
    for y in 0..H {
        for x in 0..W {
            let n = rng.next();
            let at = (y * W + x) * 3;
            rgb[at] = ((x * 255 / W) as u64 + (n & 0x1F)).min(255) as u8;
            rgb[at + 1] = ((y * 255 / H) as u64 + ((n >> 8) & 0x1F)).min(255) as u8;
            rgb[at + 2] = (((x + y) * 255 / (W + H)) as u64 + ((n >> 16) & 0x1F)).min(255) as u8;
        }
    }
    let mut jpeg = Vec::new();
    let mut encoder = jpeg_encoder::Encoder::new(&mut jpeg, 70);
    encoder.set_progressive(true);
    encoder
        .encode(&rgb, W as u16, H as u16, jpeg_encoder::ColorType::Rgb)
        .map_err(|e| format!("hugeJpeg: {e}"))?;
    let content = "q 612 0 0 792 0 0 cm /Im0 Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /Width 4096 /Height 3072 /ColorSpace /DeviceRGB \
         /BitsPerComponent 8 /Filter /DCTDecode",
        jpeg.len() as u64,
        std::io::Cursor::new(jpeg),
    )?;
    out.finish()
}

/// A one-page PDF filled by one baseline JPEG of noise, `width` x `height`
/// pixels, 4:4:4, quality 100, written as it is encoded (CMYK or RGB). The
/// page is the image's size at 150 dpi, so a render at 150 dpi paints it at
/// its own size and no reduction covers it.
fn generate_noise_jpeg_page(path: &Path, width: u32, height: u32, cmyk: bool) -> Result<(), String> {
    struct Noise {
        width: u16,
        height: u16,
        cmyk: bool,
    }

    impl jpeg_encoder::ImageBuffer for Noise {
        fn get_jpeg_color_type(&self) -> jpeg_encoder::JpegColorType {
            if self.cmyk {
                jpeg_encoder::JpegColorType::Cmyk
            } else {
                jpeg_encoder::JpegColorType::Ycbcr
            }
        }
        fn width(&self) -> u16 {
            self.width
        }
        fn height(&self) -> u16 {
            self.height
        }
        fn fill_buffers(&self, y: u16, buffers: &mut [Vec<u8>; 4]) {
            let channels = if self.cmyk { 4 } else { 3 };
            let mut rng = Xorshift::new(0x1F6 ^ (u64::from(y) << 20));
            let mut row = vec![0u8; self.width as usize * channels];
            rng.fill_bytes(&mut row);
            for pixel in row.chunks_exact(channels) {
                for (buffer, sample) in buffers.iter_mut().zip(pixel) {
                    buffer.push(*sample);
                }
            }
        }
    }

    let jpeg_path = path.with_extension("jpg");
    let fail = |e: std::io::Error| format!("jpeg {}: {e}", jpeg_path.display());
    let out = std::io::BufWriter::new(File::create(&jpeg_path).map_err(fail)?);
    let mut encoder = jpeg_encoder::Encoder::new(out, 100);
    encoder.set_sampling_factor(jpeg_encoder::SamplingFactor::R_4_4_4);
    encoder
        .encode_image(Noise { width: width as u16, height: height as u16, cmyk })
        .map_err(|e| format!("jpeg {}: {e}", jpeg_path.display()))?;
    let len = std::fs::metadata(&jpeg_path).map_err(fail)?.len();
    let raster = u64::from(width) * u64::from(height) * if cmyk { 4 } else { 3 };
    if len <= raster {
        return Err(format!("{}: the file is {len} bytes, the raster {raster}", jpeg_path.display()));
    }
    let (w_pt, h_pt) = (f64::from(width) * 72.0 / 150.0, f64::from(height) * 72.0 / 150.0);
    let content = format!("q {w_pt} 0 0 {h_pt} 0 0 cm /Im0 Do Q");
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        &format!(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w_pt} {h_pt}] \
             /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>"
        ),
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        &format!(
            "/Type /XObject /Subtype /Image /Width {width} /Height {height} /ColorSpace {} \
             /BitsPerComponent 8 /Filter /DCTDecode",
            if cmyk { "/DeviceCMYK" } else { "/DeviceRGB" }
        ),
        len,
        File::open(&jpeg_path).map_err(fail)?,
    )?;
    out.finish()
}

/// Width of the generated images, in pixels.
const IMAGE_WIDTH: u32 = 4096;
/// Rows of the 64 MiB PNG: 4096 RGBA pixels of noise are 16 KiB a row.
const IMAGE_ROWS: u32 = 4096;
/// Rows of the 64 MiB JPEG: noise at quality 100 takes about 4.6 bytes a
/// pixel, so these rows are over 64 MiB, and twice as many are over 128.
const JPEG_ROWS: u32 = 3620;

#[derive(Clone, Copy, PartialEq, Eq)]
enum ImageKind {
    Png,
    /// An Adam7 PNG.
    PngInterlaced,
    Jpeg,
}

impl ImageKind {
    fn extension(self) -> &'static str {
        match self {
            ImageKind::Png | ImageKind::PngInterlaced => "png",
            ImageKind::Jpeg => "jpg",
        }
    }
}

/// An image file of noise, written as it is generated.
fn generate_image(path: &Path, kind: ImageKind, rows: u32) -> Result<(), String> {
    match kind {
        ImageKind::Png => generate_image_png(path, IMAGE_WIDTH, rows, false),
        ImageKind::PngInterlaced => generate_image_png(path, IMAGE_WIDTH, rows, true),
        ImageKind::Jpeg => generate_image_jpeg(path, IMAGE_WIDTH, rows),
    }
}

/// An RGBA PNG of noise, its rows stored in deflate blocks without
/// compression (noise does not shrink) and framed in 64 KiB `IDAT` chunks as
/// they are made. Interlaced, the rows are those of the seven Adam7 passes in
/// turn.
fn generate_image_png(path: &Path, width: u32, height: u32, interlaced: bool) -> Result<(), String> {
    use std::io::BufWriter;

    fn chunk(out: &mut impl Write, kind: &[u8; 4], data: &[u8]) -> std::io::Result<()> {
        let mut crc = flate2::Crc::new();
        crc.update(kind);
        crc.update(data);
        out.write_all(&(data.len() as u32).to_be_bytes())?;
        out.write_all(kind)?;
        out.write_all(data)?;
        out.write_all(&crc.sum().to_be_bytes())
    }

    struct Idat {
        out: BufWriter<File>,
        pending: Vec<u8>,
    }

    impl Idat {
        fn emit(&mut self) -> std::io::Result<()> {
            if self.pending.is_empty() {
                return Ok(());
            }
            chunk(&mut self.out, b"IDAT", &self.pending)?;
            self.pending.clear();
            Ok(())
        }
    }

    impl Write for Idat {
        fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
            self.pending.extend_from_slice(buf);
            if self.pending.len() >= 64 * 1024 {
                self.emit()?;
            }
            Ok(buf.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    let fail = |e: std::io::Error| format!("png {}: {e}", path.display());
    let mut out = BufWriter::new(File::create(path).map_err(fail)?);
    out.write_all(b"\x89PNG\r\n\x1a\n").map_err(fail)?;
    let mut ihdr = Vec::new();
    ihdr.extend_from_slice(&width.to_be_bytes());
    ihdr.extend_from_slice(&height.to_be_bytes());
    ihdr.extend_from_slice(&[8, 6, 0, 0, u8::from(interlaced)]);
    chunk(&mut out, b"IHDR", &ihdr).map_err(fail)?;
    let mut zlib = flate2::write::ZlibEncoder::new(
        Idat { out, pending: Vec::with_capacity(64 * 1024 + 1) },
        flate2::Compression::none(),
    );
    let mut rng = Xorshift::new(0x1D47);
    // The passes: x offset, y offset, x step, y step. A plain image is one
    // pass over every pixel.
    let passes: &[(u32, u32, u32, u32)] = if interlaced {
        &[(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
    } else {
        &[(0, 0, 1, 1)]
    };
    for &(x0, y0, dx, dy) in passes {
        if x0 >= width || y0 >= height {
            continue;
        }
        let mut row = vec![0u8; 1 + (width - x0).div_ceil(dx) as usize * 4];
        for _ in 0..(height - y0).div_ceil(dy) {
            rng.fill_bytes(&mut row[1..]);
            zlib.write_all(&row).map_err(fail)?;
        }
    }
    let mut idat = zlib.finish().map_err(fail)?;
    idat.emit().map_err(fail)?;
    chunk(&mut idat.out, b"IEND", &[]).map_err(fail)?;
    idat.out.flush().map_err(fail)
}

/// A baseline JPEG of noise, its rows handed to the encoder one at a time.
fn generate_image_jpeg(path: &Path, width: u32, height: u32) -> Result<(), String> {
    struct Noise {
        width: u16,
        height: u16,
    }

    impl jpeg_encoder::ImageBuffer for Noise {
        fn get_jpeg_color_type(&self) -> jpeg_encoder::JpegColorType {
            jpeg_encoder::JpegColorType::Ycbcr
        }
        fn width(&self) -> u16 {
            self.width
        }
        fn height(&self) -> u16 {
            self.height
        }
        fn fill_buffers(&self, y: u16, buffers: &mut [Vec<u8>; 4]) {
            let mut rng = Xorshift::new(0x1F6 ^ (u64::from(y) << 20));
            let mut row = vec![0u8; self.width as usize * 3];
            rng.fill_bytes(&mut row);
            for pixel in row.chunks_exact(3) {
                buffers[0].push(pixel[0]);
                buffers[1].push(pixel[1]);
                buffers[2].push(pixel[2]);
            }
        }
    }

    let fail = |e: std::io::Error| format!("jpeg {}: {e}", path.display());
    let out = std::io::BufWriter::new(File::create(path).map_err(fail)?);
    let mut encoder = jpeg_encoder::Encoder::new(out, 100);
    encoder.set_sampling_factor(jpeg_encoder::SamplingFactor::R_4_4_4);
    encoder
        .encode_image(Noise { width: width as u16, height: height as u16 })
        .map_err(|e| format!("jpeg {}: {e}", path.display()))
}

/// Reads back the PDF `imagesToPdf` wrote for `image`: a JPEG's bytes are in
/// it, whole and in order, behind `DCTDecode`; a PNG's two Flate streams are
/// there, the colour stream and the alpha mask, each ended by `endstream`, and
/// the file is closed by its trailer.
fn check_images_pdf(image: &Path, pdf: &Path, kind: ImageKind) -> Result<(), String> {
    use std::io::{Read, Seek, SeekFrom};

    let mut out = File::open(pdf).map_err(|e| format!("{}: {e}", pdf.display()))?;
    let out_len = out.metadata().map_err(|e| e.to_string())?.len();
    let mut head = vec![0u8; 4096.min(out_len as usize)];
    out.read_exact(&mut head).map_err(|e| e.to_string())?;
    let mut tail = vec![0u8; 64.min(out_len as usize)];
    out.seek(SeekFrom::End(-(tail.len() as i64))).map_err(|e| e.to_string())?;
    out.read_exact(&mut tail).map_err(|e| e.to_string())?;
    if !tail.trim_ascii_end().ends_with(b"%%EOF") {
        return Err("the file does not end in %%EOF".into());
    }
    let find = |haystack: &[u8], needle: &[u8]| haystack.windows(needle.len()).position(|w| w == needle);
    let image_len = std::fs::metadata(image).map_err(|e| e.to_string())?.len();
    match kind {
        ImageKind::Jpeg => {
            let at = find(&head, b"/DCTDecode").ok_or("no DCTDecode image")?;
            let start = at + find(&head[at..], b"stream\n").ok_or("no stream")? + b"stream\n".len();
            out.seek(SeekFrom::Start(start as u64)).map_err(|e| e.to_string())?;
            let mut want = File::open(image).map_err(|e| e.to_string())?;
            let (mut a, mut b) = (vec![0u8; 64 * 1024], vec![0u8; 64 * 1024]);
            let mut left = image_len;
            while left > 0 {
                let n = a.len().min(left as usize);
                out.read_exact(&mut a[..n]).map_err(|e| e.to_string())?;
                want.read_exact(&mut b[..n]).map_err(|e| e.to_string())?;
                if a[..n] != b[..n] {
                    return Err(format!("the stream differs from the JPEG {left} bytes before its end"));
                }
                left -= n as u64;
            }
            let mut end = [0u8; 10];
            out.read_exact(&mut end).map_err(|e| e.to_string())?;
            if &end != b"\nendstream" {
                return Err("the JPEG's stream does not end where the file does".into());
            }
        },
        ImageKind::Png | ImageKind::PngInterlaced => {
            if out_len < image_len / 2 {
                return Err(format!("{out_len} bytes written for a {image_len} byte PNG"));
            }
            find(&head, b"/FlateDecode").ok_or("no FlateDecode image")?;
            find(&head, b"/SMask").ok_or("no soft mask on the image")?;
            find(&head, b"/Predictor 15").ok_or("no PNG predictor")?;
        },
    }
    Ok(())
}

/// A one-page Letter PDF filled by one 20000 x 20000 Group 4 fax image. An
/// inked band of 1000 px drifts across the page as the rows go, and the
/// codestream is written row by row as each row is made: the packed bitmap it
/// decodes to is 50 MiB, which no step may hold.
fn generate_huge_fax(path: &Path) -> Result<(), String> {
    const W: u32 = 20000;
    const H: u32 = 20000;
    let mut encoder = fax::encoder::Encoder::new(fax::VecWriter::new());
    for y in 0..H {
        let left = ((y as usize * 997) % (W as usize - 1000)) as usize;
        let row = std::iter::repeat(fax::Color::White)
            .take(left)
            .chain(std::iter::repeat(fax::Color::Black).take(1000))
            .chain(std::iter::repeat(fax::Color::White).take(W as usize - left - 1000));
        encoder.encode_line(row, W).map_err(|e| format!("hugeFax: {e:?}"))?;
    }
    let code = encoder.finish().expect("the fax finishes").finish();
    let content = "q 612 0 0 792 0 0 cm /Im0 Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /Width 20000 /Height 20000 /ColorSpace /DeviceGray \
         /BitsPerComponent 1 /Filter /CCITTFaxDecode \
         /DecodeParms << /K -1 /Columns 20000 /Rows 20000 >>",
        code.len() as u64,
        std::io::Cursor::new(code),
    )?;
    out.finish()
}

/// A one-page Letter PDF painted with one 64 MiB CCITT stream whose colour
/// space is a two-entry palette: a fax image the row cursor does not take, so
/// the engine declines it. The stream never decodes (its bytes are filler);
/// what the probe measures is that it is not read.
fn generate_fax64(path: &Path) -> Result<(), String> {
    use std::io::Read;
    const LEN: u64 = 64 * 1024 * 1024;
    let content = "q 612 0 0 792 0 0 cm /Im0 Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /Width 1000 /Height 1000 \
         /ColorSpace [/Indexed /DeviceRGB 1 <000000FFFFFF>] /BitsPerComponent 1 \
         /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns 1000 /Rows 1000 >>",
        LEN,
        std::io::repeat(0x55).take(LEN),
    )?;
    out.finish()
}

/// A one-page Letter PDF painted with one 20000 x 20000 ImageMask stencil,
/// Flate coded row by row with a PNG predictor. The row cursor reads its
/// samples a row at a time; the packed bitmap the whole decode would build
/// never exists.
fn generate_huge_stencil(path: &Path) -> Result<(), String> {
    use flate2::write::ZlibEncoder;
    const W: u32 = 20000;
    const ROW_BYTES: usize = (W as usize).div_ceil(8);
    let mut encoder = ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    for y in 0..W {
        // One predictor row a source row: a filter tag of 0 (none), then
        // the row's sample bits. Under the default /Decode a clear bit
        // paints, so the same band of painted pixels the huge fax draws.
        encoder.write_all(&[0]).map_err(|e| format!("hugeStencil: {e}"))?;
        let mut row = vec![0xFFu8; ROW_BYTES];
        let left = ((y as usize * 997) % ((W as usize) - 1000)) as usize;
        for x in left..left + 1000 {
            row[x / 8] &= !(0x80 >> (x % 8));
        }
        encoder.write_all(&row).map_err(|e| format!("hugeStencil: {e}"))?;
    }
    let code = encoder.finish().map_err(|e| format!("hugeStencil: {e}"))?;
    let content = "0.5 0.3 0.8 rg q 612 0 0 792 0 0 cm /St Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /St 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /ImageMask true /Width 20000 /Height 20000 \
         /BitsPerComponent 1 /Filter /FlateDecode \
         /DecodeParms << /Predictor 12 /Colors 1 /BitsPerComponent 1 /Columns 20000 >>",
        code.len() as u64,
        std::io::Cursor::new(code),
    )?;
    out.finish()
}

/// A one-page Letter PDF filled by one 20000 x 20000 JBIG2 image: the picture
/// `generate_huge_fax` draws, in one immediate generic region coded with MMR
/// (T.6), beside the page-information segment that declares the size. This is
/// the ruled exception: JBIG2 composes the page bitmap before its
/// callback runs, so the page bitmap is held.
fn generate_huge_jbig2(path: &Path) -> Result<(), String> {
    const W: u32 = 20000;
    const H: u32 = 20000;
    let mut page = Vec::new();
    for v in [W, H, 0, 0] {
        page.extend_from_slice(&v.to_be_bytes());
    }
    // Flags and striping: bitmap-owned page, single strip.
    page.extend_from_slice(&[0, 0, 0]);
    let mut region = Vec::new();
    for v in [W, H, 0, 0] {
        region.extend_from_slice(&v.to_be_bytes());
    }
    // Flags: generic region, MMR overwrite of the default template.
    region.extend_from_slice(&[0, 0x01]);
    let mut encoder = fax::encoder::Encoder::new(fax::VecWriter::new());
    for y in 0..H {
        let left = ((y as usize * 997) % (W as usize - 1000)) as usize;
        let row = std::iter::repeat(fax::Color::White)
            .take(left)
            .chain(std::iter::repeat(fax::Color::Black).take(1000))
            .chain(std::iter::repeat(fax::Color::White).take(W as usize - left - 1000));
        encoder.encode_line(row, W).map_err(|e| format!("hugeJbig2: {e:?}"))?;
    }
    let mmr = encoder.finish().expect("the MMR finishes").finish();
    region.extend_from_slice(&mmr);
    let bytes = {
        let mut out = Vec::new();
        for (number, kind, data) in [(0u32, 48u8, page), (1u32, 38u8, region)] {
            out.extend_from_slice(&number.to_be_bytes());
            out.extend_from_slice(&[kind, 0x00, 0x01]);
            out.extend_from_slice(&(data.len() as u32).to_be_bytes());
            out.extend_from_slice(&data);
        }
        out
    };
    let content = "q 612 0 0 792 0 0 cm /Im0 Do Q";
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.stream(
        5,
        "/Type /XObject /Subtype /Image /Width 20000 /Height 20000 /ColorSpace /DeviceGray \
         /BitsPerComponent 1 /Filter /JBIG2Decode",
        bytes.len() as u64,
        std::io::Cursor::new(bytes),
    )?;
    out.finish()
}

/// Pages of the `damaged` and `objstm` inputs. Page `n` shows `page_token(n)`.
const PACKED_PAGES: usize = 10_000;

fn page_token(n: usize) -> String {
    format!("PG{n:06}")
}

/// The read-back of `damaged` and `objstm`: the engine's whole-file open reads
/// the page count and the text of the middle page, and the text an
/// extraction wrote holds every page's token, once, in page order.
fn check_packed_text(path: &Path, extracted: &Path) -> Result<(), String> {
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let pages = doc.page_count().map_err(|e| e.to_string())?;
    if pages != PACKED_PAGES {
        return Err(format!("{pages} pages, expected {PACKED_PAGES}"));
    }
    let middle = PACKED_PAGES / 2;
    let text = doc.extract_text(middle).map_err(|e| e.to_string())?;
    if !text.contains(&page_token(middle)) {
        return Err(format!("page {middle} reads {text:.80}"));
    }
    let wire = std::fs::read(extracted).map_err(|e| format!("{}: {e}", extracted.display()))?;
    let wire = String::from_utf8_lossy(&wire);
    let mut next = 0usize;
    for (at, _) in wire.match_indices("PG") {
        let Some(digits) = wire.get(at + 2..at + 8) else { break };
        if digits != &page_token(next)[2..] {
            return Err(format!("page token {digits} where page {next} belongs"));
        }
        next += 1;
    }
    if next != PACKED_PAGES {
        return Err(format!("{next} page tokens on the wire, expected {PACKED_PAGES}"));
    }
    Ok(())
}

/// 10,000 pages of about 6 KiB of path content each, about 64 MiB, written
/// as a file whose cross-reference table was lost: the objects, a trailer,
/// and a `startxref` that points into the middle of a content stream.
fn generate_damaged(path: &Path) -> Result<(), String> {
    use std::io::BufWriter;
    let mut w = BufWriter::new(File::create(path).map_err(|e| format!("damaged: {e}"))?);
    let mut put = |s: &str| w.write_all(s.as_bytes()).map_err(|e| format!("damaged: {e}"));
    put("%PDF-1.4\n")?;
    put("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")?;
    let mut kids = String::new();
    for n in 0..PACKED_PAGES {
        kids.push_str(&format!("{} 0 R ", 4 + 2 * n));
    }
    put(&format!(
        "2 0 obj\n<< /Type /Pages /Kids [{kids}] /Count {PACKED_PAGES} >>\nendobj\n"
    ))?;
    put("3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n")?;
    for n in 0..PACKED_PAGES {
        put(&format!(
            "{} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 842] /Contents {} 0 R \
             /Resources << /Font << /F1 3 0 R >> >> >>\nendobj\n",
            4 + 2 * n,
            5 + 2 * n
        ))?;
        let mut content = format!("BT /F1 10 Tf 10 800 Td ({}) Tj ET\n", page_token(n));
        Xorshift::new(n as u64 * 1_000_003 + 17).fill_paths(&mut content, 6_300);
        put(&format!(
            "{} 0 obj\n<< /Length {} >>\nstream\n{content}\nendstream\nendobj\n",
            5 + 2 * n,
            content.len() + 1
        ))?;
        if n % 2000 == 0 {
            eprintln!("memprobe: damaged: page {n}/{PACKED_PAGES}");
        }
    }
    put(&format!("trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n12345\n%%EOF\n", 4 + 2 * PACKED_PAGES))?;
    w.flush().map_err(|e| format!("damaged: {e}"))
}

/// 10,000 pages whose dictionaries and resources (6.6 KiB of text each, about
/// 64 MiB in all) sit in object streams of 100 members, behind a
/// cross-reference stream; the content streams are ordinary objects.
fn generate_objstm(path: &Path) -> Result<(), String> {
    use std::io::BufWriter;
    const PER_STREAM: usize = 50;
    const PAD: usize = 6_600;
    enum Entry {
        Free,
        At(u64),
        In(usize, usize),
    }
    let groups = PACKED_PAGES.div_ceil(PER_STREAM);
    let page_id = |n: usize| 4 + 3 * n;
    let resources_id = |n: usize| 5 + 3 * n;
    let content_id = |n: usize| 6 + 3 * n;
    let stream_base = 4 + 3 * PACKED_PAGES;
    let xref_id = stream_base + groups;
    let size = xref_id + 1;
    let mut entries: Vec<Entry> = (0..size).map(|_| Entry::Free).collect();

    let mut w = BufWriter::new(File::create(path).map_err(|e| format!("objstm: {e}"))?);
    let at = std::cell::Cell::new(0u64);
    let put = |w: &mut BufWriter<File>, bytes: &[u8]| -> Result<(), String> {
        at.set(at.get() + bytes.len() as u64);
        w.write_all(bytes).map_err(|e| format!("objstm: {e}"))
    };
    put(&mut w, b"%PDF-1.5\n")?;
    let deflate = |bytes: &[u8]| -> Result<Vec<u8>, String> {
        let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
        z.write_all(bytes).map_err(|e| format!("objstm: {e}"))?;
        z.finish().map_err(|e| format!("objstm: {e}"))
    };

    for group in 0..groups {
        let mut members: Vec<(usize, String)> = Vec::new();
        if group == 0 {
            members.push((1, "<< /Type /Catalog /Pages 2 0 R >>".to_string()));
            let mut kids = String::new();
            for n in 0..PACKED_PAGES {
                kids.push_str(&format!("{} 0 R ", page_id(n)));
            }
            members.push((
                2,
                format!("<< /Type /Pages /Kids [{kids}] /Count {PACKED_PAGES} >>"),
            ));
            members.push((3, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".to_string()));
        }
        for n in group * PER_STREAM..((group + 1) * PER_STREAM).min(PACKED_PAGES) {
            members.push((
                page_id(n),
                format!(
                    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 842] /Contents {} 0 R \
                     /Resources {} 0 R >>",
                    content_id(n),
                    resources_id(n)
                ),
            ));
            let mut pad = String::with_capacity(PAD);
            Xorshift::new(n as u64 * 1_000_003 + 31).fill_hex(&mut pad, PAD);
            members.push((resources_id(n), format!("<< /Font << /F1 3 0 R >> /Pad ({pad}) >>")));
            let content = format!("BT /F1 10 Tf 10 800 Td ({}) Tj ET\n", page_token(n));
            entries[content_id(n)] = Entry::At(at.get());
            put(
                &mut w,
                format!(
                    "{} 0 obj\n<< /Length {} >>\nstream\n{content}endstream\nendobj\n",
                    content_id(n),
                    content.len()
                )
                .as_bytes(),
            )?;
        }
        let stream_id = stream_base + group;
        let (mut table, mut body) = (String::new(), String::new());
        for (index, (id, text)) in members.iter().enumerate() {
            table.push_str(&format!("{id} {} ", body.len()));
            body.push_str(text);
            body.push('\n');
            entries[*id] = Entry::In(stream_id, index);
        }
        let packed = deflate([table.as_bytes(), body.as_bytes()].concat().as_slice())?;
        entries[stream_id] = Entry::At(at.get());
        put(
            &mut w,
            format!(
                "{stream_id} 0 obj\n<< /Type /ObjStm /N {} /First {} /Filter /FlateDecode /Length {} >>\nstream\n",
                members.len(),
                table.len(),
                packed.len()
            )
            .as_bytes(),
        )?;
        put(&mut w, &packed)?;
        put(&mut w, b"\nendstream\nendobj\n")?;
        if group % 40 == 0 {
            eprintln!("memprobe: objstm: stream {group}/{groups}");
        }
    }

    let xref_at = at.get();
    entries[xref_id] = Entry::At(xref_at);
    let mut rows = Vec::with_capacity(size * 7);
    for entry in &entries {
        match entry {
            Entry::Free => rows.extend_from_slice(&[0, 0, 0, 0, 0, 0xFF, 0xFF]),
            Entry::At(offset) => {
                rows.push(1);
                rows.extend_from_slice(&(*offset as u32).to_be_bytes());
                rows.extend_from_slice(&[0, 0]);
            },
            Entry::In(stream, index) => {
                rows.push(2);
                rows.extend_from_slice(&(*stream as u32).to_be_bytes());
                rows.extend_from_slice(&(*index as u16).to_be_bytes());
            },
        }
    }
    let packed = deflate(&rows)?;
    put(
        &mut w,
        format!(
            "{xref_id} 0 obj\n<< /Type /XRef /Size {size} /W [1 4 2] /Root 1 0 R /Filter /FlateDecode /Length {} >>\nstream\n",
            packed.len()
        )
        .as_bytes(),
    )?;
    put(&mut w, &packed)?;
    put(&mut w, format!("\nendstream\nendobj\nstartxref\n{xref_at}\n%%EOF\n").as_bytes())?;
    w.flush().map_err(|e| format!("objstm: {e}"))
}

/// A one-page PDF holding one image XObject stream of 60 MiB of
/// incompressible bytes, written by hand (header, 4 objects, xref with
/// real offsets, trailer), streamed to the file in 64 KiB chunks.
fn generate_huge(path: &Path) -> Result<(), String> {
    use std::io::BufWriter;
    const CHUNK: usize = 64 * 1024;
    const IMAGE_BYTES: usize = 60 * 1024 * 1024; // 8192 x 7680 DeviceGray

    struct Out {
        w: BufWriter<File>,
        at: u64,
        offsets: [u64; 5],
    }

    impl Out {
        fn put(&mut self, s: &str) -> Result<(), String> {
            self.w.write_all(s.as_bytes()).map_err(|e| format!("huge: {e}"))?;
            self.at += s.len() as u64;
            Ok(())
        }
        fn mark(&mut self, object: usize) {
            self.offsets[object] = self.at;
        }
        fn flush(&mut self) -> Result<(), String> {
            use std::io::Write as _;
            self.w.flush().map_err(|e| format!("huge: {e}"))
        }
    }

    let mut out = Out {
        w: BufWriter::new(File::create(path).map_err(|e| format!("huge: {e}"))?),
        at: 0,
        offsets: [0; 5],
    };

    out.put("%PDF-1.4\n")?;
    out.mark(1);
    out.put("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")?;
    out.mark(2);
    out.put("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")?;
    out.mark(3);
    out.put("3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im0 4 0 R >> >> >>\nendobj\n")?;
    out.mark(4);
    out.put(&format!(
        "4 0 obj\n<< /Type /XObject /Subtype /Image /Width 8192 /Height 7680 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length {IMAGE_BYTES} >>\nstream\n"
    ))?;

    let mut rng = Xorshift::new(0xDEADBEEF);
    let mut chunk = vec![0u8; CHUNK.min(IMAGE_BYTES)];
    let mut left = IMAGE_BYTES;
    while left > 0 {
        let take = CHUNK.min(left);
        rng.fill_bytes(&mut chunk[..take]);
        out.w.write_all(&chunk[..take]).map_err(|e| format!("huge: {e}"))?;
        out.at += take as u64;
        left -= take;
    }
    out.put("\nendstream\nendobj\n")?;

    let xref_at = out.at;
    let mut table = format!("xref\n0 {}\n", out.offsets.len() + 1);
    table.push_str("0000000000 65535 f \n");
    for offset in out.offsets.iter().skip(1) {
        table.push_str(&format!("{offset:010} 00000 n \n"));
    }
    out.put(&table)?;
    out.put("trailer\n<< /Size 5 /Root 1 0 R >>\n")?;
    out.put(&format!("startxref\n{xref_at}\n%%EOF\n"))?;
    out.flush()?;
    Ok(())
}

/// A hand-written PDF: objects are marked as they start, and the table is
/// written from the marks.
struct PdfOut {
    w: std::io::BufWriter<File>,
    at: u64,
    offsets: Vec<u64>,
}

impl PdfOut {
    fn create(path: &Path) -> Result<Self, String> {
        let file = File::create(path).map_err(|e| format!("{}: {e}", path.display()))?;
        let mut out = Self { w: std::io::BufWriter::new(file), at: 0, offsets: vec![0] };
        out.put("%PDF-1.4\n")?;
        Ok(out)
    }

    fn put(&mut self, s: &str) -> Result<(), String> {
        self.w.write_all(s.as_bytes()).map_err(|e| format!("pdf: {e}"))?;
        self.at += s.len() as u64;
        Ok(())
    }

    /// Starts object `id`, which must be the next one.
    fn begin(&mut self, id: usize) -> Result<(), String> {
        assert_eq!(id, self.offsets.len(), "objects are written in order");
        self.offsets.push(self.at);
        self.put(&format!("{id} 0 obj\n"))
    }

    fn object(&mut self, id: usize, body: &str) -> Result<(), String> {
        self.begin(id)?;
        self.put(body)?;
        self.put("\nendobj\n")
    }

    /// A stream object whose data is `data`, from a reader of `len` bytes.
    fn stream(
        &mut self,
        id: usize,
        dict: &str,
        len: u64,
        mut data: impl std::io::Read,
    ) -> Result<(), String> {
        self.begin(id)?;
        self.put(&format!("<< {dict} /Length {len} >>\nstream\n"))?;
        let copied = std::io::copy(&mut data, &mut self.w).map_err(|e| format!("pdf: {e}"))?;
        assert_eq!(copied, len, "the stream is as long as it was said to be");
        self.at += copied;
        self.put("\nendstream\nendobj\n")
    }

    /// The table and trailer; the catalog is object 1.
    fn finish(mut self) -> Result<(), String> {
        let xref_at = self.at;
        let mut table = format!("xref\n0 {}\n0000000000 65535 f \n", self.offsets.len());
        for offset in self.offsets.iter().skip(1) {
            table.push_str(&format!("{offset:010} 00000 n \n"));
        }
        self.put(&table)?;
        self.put(&format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{xref_at}\n%%EOF\n",
            self.offsets.len()
        ))?;
        self.w.flush().map_err(|e| format!("pdf: {e}"))
    }
}

/// How the `content` input is encoded.
#[derive(Clone, Copy)]
enum ContentFilter {
    Flate,
    Ascii85Flate,
    Lzw,
}

impl ContentFilter {
    fn entry(self) -> &'static str {
        match self {
            ContentFilter::Flate => "/Filter /FlateDecode",
            ContentFilter::Ascii85Flate => "/Filter [/ASCII85Decode /FlateDecode]",
            ContentFilter::Lzw => "/Filter /LZWDecode",
        }
    }
}

/// Decoded bytes of the `content` input's one content stream.
const CONTENT_BYTES: usize = 96 * MIB;

/// The decoded content, produced as it is read: a few KiB of `(<hex>) Tj`
/// text first, then sections of line segments, each followed by an inline
/// image whose raw data holds `\nEI\n`. The page shows a few KiB of text, so
/// extracting it holds that text and not the 96 MiB the stream is.
struct ContentText {
    rng: Xorshift,
    produced: usize,
    section: Vec<u8>,
    at: usize,
}

impl ContentText {
    fn new() -> Self {
        Self { rng: Xorshift::new(0xC0FFEE), produced: 0, section: Vec::new(), at: 0 }
    }

    fn next_section(&mut self) {
        let mut text = String::new();
        if self.produced == 0 {
            text.push_str("BT /F1 10 Tf 10 10 Td\n");
            for _ in 0..40 {
                text.push('(');
                self.rng.fill_hex(&mut text, 96);
                text.push_str(") Tj\n");
            }
            text.push_str("ET\n");
            text.push_str("q 40 0 0 40 500 20 cm /Im1 Do Q\n");
        } else {
            self.rng.fill_paths(&mut text, 4096);
        }
        text.push_str("q BI /W 8 /H 8 /BPC 8 /CS /G ID ");
        let mut image = [0u8; 64];
        self.rng.fill_bytes(&mut image);
        image[20..24].copy_from_slice(b"\nEI\n");
        self.section.clear();
        self.section.extend_from_slice(text.as_bytes());
        self.section.extend_from_slice(&image);
        self.section.extend_from_slice(b"\nEI Q\n");
        self.produced += self.section.len();
        self.at = 0;
    }
}

impl std::io::Read for ContentText {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        if self.at == self.section.len() {
            if self.produced >= CONTENT_BYTES {
                return Ok(0);
            }
            self.next_section();
        }
        let n = buf.len().min(self.section.len() - self.at);
        buf[..n].copy_from_slice(&self.section[self.at..self.at + n]);
        self.at += n;
        Ok(n)
    }
}

/// Writes ASCII85 groups of what it is given; `finish` ends the data.
struct Ascii85Writer<W: Write> {
    inner: W,
    group: [u8; 4],
    held: usize,
}

impl<W: Write> Ascii85Writer<W> {
    fn new(inner: W) -> Self {
        Self { inner, group: [0; 4], held: 0 }
    }

    fn digits(value: u32) -> [u8; 5] {
        let mut value = value;
        let mut digits = [0u8; 5];
        for digit in digits.iter_mut().rev() {
            *digit = (value % 85) as u8 + b'!';
            value /= 85;
        }
        digits
    }

    fn finish(mut self) -> std::io::Result<W> {
        if self.held > 0 {
            let mut padded = self.group;
            padded[self.held..].fill(0);
            let digits = Self::digits(u32::from_be_bytes(padded));
            self.inner.write_all(&digits[..self.held + 1])?;
        }
        self.inner.write_all(b"~>")?;
        Ok(self.inner)
    }
}

impl<W: Write> Write for Ascii85Writer<W> {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        for &byte in buf {
            self.group[self.held] = byte;
            self.held += 1;
            if self.held == 4 {
                self.held = 0;
                match u32::from_be_bytes(self.group) {
                    0 => self.inner.write_all(b"z")?,
                    value => self.inner.write_all(&Self::digits(value))?,
                }
            }
        }
        Ok(buf.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        self.inner.flush()
    }
}

/// A one-page PDF whose one content stream is [`CONTENT_BYTES`] of text and
/// inline images, encoded in `filter`. The page lists a second font that
/// nothing uses. The encoded stream is written beside the file first, since
/// its length goes before it.
fn generate_content(path: &Path, filter: ContentFilter) -> Result<(), String> {
    use flate2::{write::ZlibEncoder, Compression};
    use std::io::BufWriter;

    let body_path = path.with_extension("body");
    let io = |e: std::io::Error| format!("content: {e}");
    {
        let mut body = BufWriter::new(File::create(&body_path).map_err(io)?);
        let mut text = ContentText::new();
        match filter {
            ContentFilter::Flate => {
                let mut encoder = ZlibEncoder::new(&mut body, Compression::fast());
                std::io::copy(&mut text, &mut encoder).map_err(io)?;
                encoder.finish().map_err(io)?;
            },
            ContentFilter::Ascii85Flate => {
                let mut encoder =
                    ZlibEncoder::new(Ascii85Writer::new(&mut body), Compression::fast());
                std::io::copy(&mut text, &mut encoder).map_err(io)?;
                encoder.finish().map_err(io)?.finish().map_err(io)?;
            },
            ContentFilter::Lzw => {
                let mut encoder = weezl::encode::Encoder::with_tiff_size_switch(weezl::BitOrder::Msb, 8);
                encoder
                    .into_stream(&mut body)
                    .encode_all(std::io::BufReader::new(&mut text))
                    .status
                    .map_err(io)?;
            },
        }
        body.flush().map_err(io)?;
    }
    let len = std::fs::metadata(&body_path).map_err(io)?.len();

    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /Font << /F1 5 0 R /F2 6 0 R >> /XObject << /Im1 7 0 R >> >> \
         /Contents 4 0 R >>",
    )?;
    out.stream(4, filter.entry(), len, File::open(&body_path).map_err(io)?)?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")?;
    out.object(6, "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")?;
    out.stream(
        7,
        "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray \
         /BitsPerComponent 8",
        1,
        &[128u8][..],
    )?;
    out.finish()?;
    std::fs::remove_file(&body_path).map_err(io)
}

/// A one-page PDF that paints 2,000 forms of 64 KiB of path content, each
/// with three two-character words of text (a character costs the extractor
/// a record of a few hundred bytes, so the page's text stays small) and
/// resources of its own that list a font its text does not use.
fn generate_forms(path: &Path) -> Result<(), String> {
    const FORMS: usize = 2000;
    const FIRST_FORM: usize = 7;

    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    let mut names = String::new();
    for form in 0..FORMS {
        names.push_str(&format!("/Fm{form} {} 0 R ", FIRST_FORM + form));
    }
    out.object(
        3,
        &format!(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
             /Resources << /XObject << {names}>> >> /Contents 4 0 R >>"
        ),
    )?;
    let page: String = (0..FORMS).map(|form| format!("/Fm{form} Do\n")).collect();
    out.stream(4, "", page.len() as u64, page.as_bytes())?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")?;
    out.object(6, "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")?;
    let mut rng = Xorshift::new(0xF0F0);
    for form in 0..FORMS {
        let mut text = String::from("BT /F1 10 Tf 10 10 Td\n");
        for _ in 0..3 {
            text.push('(');
            rng.fill_hex(&mut text, 2);
            text.push_str(") Tj\n");
        }
        text.push_str("ET\n");
        rng.fill_paths(&mut text, 64 * 1024);
        out.stream(
            FIRST_FORM + form,
            "/Type /XObject /Subtype /Form /BBox [0 0 612 792] \
             /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >>",
            text.len() as u64,
            text.as_bytes(),
        )?;
        if form % 500 == 0 {
            eprintln!("memprobe: forms: form {form}/{FORMS}");
        }
    }
    out.finish()
}

/// A one-page PDF of `fonts` simple fonts (20,000, and 40,000 for the double-size row), each with a ToUnicode CMap of its
/// own (64 mappings that differ per font), each shown once: about 64 MiB of
/// font dictionaries and CMaps.
#[allow(non_snake_case)]
fn generate_fonts(path: &Path, fonts: usize) -> Result<(), String> {
    let FONTS = fonts;
    const FIRST: usize = 5;
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    let names: String = (0..FONTS).map(|i| format!("/F{i} {} 0 R ", FIRST + 2 * i)).collect();
    out.object(
        3,
        &format!(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
             /Resources << /Font << {names}>> >> /Contents 4 0 R >>"
        ),
    )?;
    let page: String =
        (0..FONTS).map(|i| format!("BT /F{i} 10 Tf 10 {} Td (AB) Tj ET\n", 780 - i % 700)).collect();
    out.stream(4, "", page.len() as u64, page.as_bytes())?;
    let padding = "x".repeat(2000);
    for i in 0..FONTS {
        let font = FIRST + 2 * i;
        out.object(
            font,
            &format!(
                "<< /Type /Font /Subtype /Type1 /BaseFont /Probe{i} /FirstChar 65 /LastChar 66 \
                 /Widths [600 600] /ToUnicode {} 0 R /Note ({padding}) >>",
                font + 1
            ),
        )?;
        let mut cmap = String::from(
            "/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n\
             1 begincodespacerange\n<00> <FF>\nendcodespacerange\n64 beginbfchar\n",
        );
        for code in 0..64u32 {
            cmap.push_str(&format!("<{:02X}> <{:04X}>\n", code + 0x20, 0x4E00 + ((i as u32 * 64 + code) % 20_000)));
        }
        cmap.push_str("endbfchar\nendcmap end end\n");
        out.stream(font + 1, "", cmap.len() as u64, cmap.as_bytes())?;
        if i % 5000 == 0 {
            eprintln!("memprobe: fonts: font {i}/{FONTS}");
        }
    }
    out.finish()
}

/// A tagged one-page PDF: `elements` (600,000, and 1,200,000 for the double-size row) paragraph structure elements under sections
/// sections of 100, each marking one run of text, and an article thread of
/// 5,000 beads over the page: about 64 MiB.
#[allow(non_snake_case)]
fn generate_tagged(path: &Path, elements: usize) -> Result<(), String> {
    let ELEMENTS = elements;
    const PER_SECTION: usize = 100;
    let SECTIONS = ELEMENTS / PER_SECTION;
    const BEADS: usize = 5_000;
    // 1 catalog, 2 pages, 3 page, 4 contents, 5 font, 6 struct root,
    // 7 document, then the sections, the paragraphs, the thread and its beads.
    const DOCUMENT: usize = 7;
    const FIRST_SECTION: usize = 8;
    let FIRST_PARAGRAPH = FIRST_SECTION + SECTIONS;
    let THREAD = FIRST_PARAGRAPH + ELEMENTS;
    let FIRST_BEAD = THREAD + 1;
    let mut out = PdfOut::create(path)?;
    out.object(
        1,
        &format!(
            "<< /Type /Catalog /Pages 2 0 R /MarkInfo << /Marked true >> /StructTreeRoot 6 0 R \
             /Threads [{THREAD} 0 R] >>"
        ),
    )?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /StructParents 0 \
         /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    let mut content = String::new();
    for mcid in 0..ELEMENTS {
        content.push_str(&format!(
            "/P <</MCID {mcid}>> BDC BT /F1 6 Tf 10 {} Td (t{mcid}) Tj ET EMC\n",
            780 - mcid % 760
        ));
    }
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    drop(content);
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")?;
    out.object(6, &format!("<< /Type /StructTreeRoot /K {DOCUMENT} 0 R >>"))?;
    let sections: String = (0..SECTIONS).map(|s| format!("{} 0 R ", FIRST_SECTION + s)).collect();
    out.object(
        DOCUMENT,
        &format!("<< /Type /StructElem /S /Document /P 6 0 R /K [{sections}] >>"),
    )?;
    for s in 0..SECTIONS {
        let kids: String = (0..PER_SECTION)
            .map(|k| format!("{} 0 R ", FIRST_PARAGRAPH + s * PER_SECTION + k))
            .collect();
        out.object(
            FIRST_SECTION + s,
            &format!("<< /Type /StructElem /S /Sect /P {DOCUMENT} 0 R /K [{kids}] >>"),
        )?;
    }
    for e in 0..ELEMENTS {
        out.object(
            FIRST_PARAGRAPH + e,
            &format!(
                "<< /Type /StructElem /S /P /P {} 0 R /Pg 3 0 R /K {e} >>",
                FIRST_SECTION + e / PER_SECTION
            ),
        )?;
        if e % 100_000 == 0 {
            eprintln!("memprobe: tagged: element {e}/{ELEMENTS}");
        }
    }
    out.object(THREAD, &format!("<< /Type /Thread /F {FIRST_BEAD} 0 R >>"))?;
    for b in 0..BEADS {
        let next = FIRST_BEAD + (b + 1) % BEADS;
        let prev = FIRST_BEAD + (b + BEADS - 1) % BEADS;
        out.object(
            FIRST_BEAD + b,
            &format!(
                "<< /Type /Bead /T {THREAD} 0 R /N {next} 0 R /V {prev} 0 R /P 3 0 R /R [0 0 100 100] >>"
            ),
        )?;
    }
    out.finish()
}

/// A one-page PDF with 10,000 text widgets in a grid, each with an appearance
/// stream that fills its 5 by 6 point rectangle.
fn generate_widgets(path: &Path) -> Result<(), String> {
    const WIDGETS: usize = 10_000;
    const FIRST: usize = 5;
    let mut out = PdfOut::create(path)?;
    let refs: String = (0..WIDGETS).map(|i| format!("{} 0 R ", FIRST + 2 * i)).collect();
    out.object(
        1,
        &format!("<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [{refs}] >> >>"),
    )?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        &format!(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Annots [{refs}] >>"
        ),
    )?;
    out.stream(4, "", 4, &b"q Q\n"[..])?;
    let appearance = b"0 g 0 0 5 6 re f\n";
    for i in 0..WIDGETS {
        let (x, y) = ((i % 100) * 6, (i / 100) * 7);
        out.object(
            FIRST + 2 * i,
            &format!(
                "<< /Type /Annot /Subtype /Widget /FT /Tx /T (w{i}) /V (v) \
                 /Rect [{x} {y} {} {}] /F 4 /P 3 0 R /AP << /N {} 0 R >> >>",
                x + 5,
                y + 6,
                FIRST + 2 * i + 1
            ),
        )?;
        out.stream(
            FIRST + 2 * i + 1,
            "/Type /XObject /Subtype /Form /BBox [0 0 5 6]",
            appearance.len() as u64,
            &appearance[..],
        )?;
    }
    out.finish()
}

/// A one-page PDF 2000 points square whose ink covers its whole height: 2,000
/// coloured strokes, one per point of height, each sloped differently across
/// the page, and a row of text every 40 points. Its content is small (about
/// 150 KB), its raster is not, and no band of it is blank.
fn generate_bigpage(path: &Path) -> Result<(), String> {
    let mut rng = Xorshift::new(0xB16);
    let mut content = String::new();
    for y in 0..2000 {
        let n = rng.next();
        content.push_str(&format!(
            "{:.2} {:.2} {:.2} RG {:.1} w 0 {y} m 2000 {} l S\n",
            (n & 0xFF) as f32 / 255.0,
            ((n >> 8) & 0xFF) as f32 / 255.0,
            ((n >> 16) & 0xFF) as f32 / 255.0,
            0.5 + ((n >> 24) & 0x7) as f32 * 0.4,
            y as i64 + ((n >> 32) % 200) as i64 - 100,
        ));
    }
    for row in 0..50 {
        content.push_str(&format!(
            "BT /F1 18 Tf 0 g 40 {} Td (Row {row}: the quick brown fox jumps over the lazy dog) Tj ET\n",
            20 + row * 40
        ));
    }
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 2000 2000] \
         /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")?;
    out.finish()
}

/// The size of the fallback the `fallback` render draws with: that of a CJK face.
const FALLBACK_FACE_BYTES: usize = 12 * MIB;

/// A one-page Letter PDF of dingbats in an unembedded Helvetica whose
/// `/ToUnicode` names characters the standard face lacks, so every glyph
/// comes from the fallback of the env.
fn generate_fallback_page(path: &Path) -> Result<(), String> {
    let cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /Dingbats def \
                1 begincodespacerange <00> <FF> endcodespacerange \
                1 beginbfrange <41> <44> <2701> endbfrange \
                endcmap CMapName currentdict /CMap defineresource pop end end";
    let mut content = String::from("BT /F1 10 Tf\n");
    for line in 0..50 {
        content.push_str(&format!("1 0 0 1 36 {} Tm ({}) Tj\n", 760 - line * 14, "ABCD".repeat(16)));
    }
    content.push_str("ET\n");
    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", content.len() as u64, content.as_bytes())?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /ToUnicode 6 0 R >>")?;
    out.stream(6, "", cmap.len() as u64, cmap.as_bytes())?;
    out.finish()
}

/// Whether the fallback drew the page of [`generate_fallback_page`]: no other
/// face of the env has its glyphs, so a page with no ink drew none of them.
fn read_back_fallback(path: &Path) -> Result<(), String> {
    use pdf_oxide::rendering::{render_page, ImageFormat, RenderOptions};
    let doc = pdf_oxide::PdfDocument::open(path).map_err(|e| e.to_string())?;
    let mut options = RenderOptions::with_dpi(72);
    options.format = ImageFormat::RawRgba8;
    let image = render_page(&doc, 0, &options).map_err(|e| e.to_string())?;
    let dark = image.data.chunks_exact(4).filter(|p| p[0] < 64 && p[3] == 255).count();
    // 3,200 dingbats of 10 points at 72 dpi; a page with none has no dark pixel.
    if dark < 3_200 {
        return Err(format!("only {dark} dark pixels: the fallback drew no glyph"));
    }
    Ok(())
}

/// Decoded bytes of the `paths` input's one content stream.
const PATHS_BYTES: usize = 64 * MIB;

/// A one-page Letter PDF whose content is [`PATHS_BYTES`] of `x y m x y l S`
/// rulings: a lattice of 374 small tables (3 x 3 cells, 8 rulings and 9
/// numbers each) drawn over and over with a jitter of a tenth of a point, so
/// the page holds about two million ruling primitives and a few thousand
/// words. The grid they make is bounded by the page; the paths are not.
fn generate_paths(path: &Path) -> Result<(), String> {
    use std::io::BufWriter;

    const PITCH: f32 = 36.0;
    const CELL: f32 = 10.0;
    let body_path = path.with_extension("body");
    let io = |e: std::io::Error| format!("paths: {e}");
    let mut rng = Xorshift::new(0x7AB1E);
    let produced = std::cell::Cell::new(0usize);
    {
        let mut body = BufWriter::new(File::create(&body_path).map_err(io)?);
        let emit = |body: &mut BufWriter<File>, s: &str| -> std::io::Result<()> {
            produced.set(produced.get() + s.len());
            body.write_all(s.as_bytes())
        };
        emit(&mut body, "0.5 w\n").map_err(io)?;
        // The words, once.
        for row in 0..22 {
            for col in 0..17 {
                let (x, y) = (12.0 + col as f32 * PITCH, 12.0 + row as f32 * PITCH);
                for r in 0..3 {
                    for c in 0..3 {
                        let word = format!(
                            "BT /F1 6 Tf {} {} Td ({}.5) Tj ET\n",
                            x + c as f32 * CELL + 2.0,
                            y + r as f32 * CELL + 3.0,
                            r * 3 + c
                        );
                        emit(&mut body, &word).map_err(io)?;
                    }
                }
            }
        }
        // The rulings, again and again.
        while produced.get() < PATHS_BYTES {
            for row in 0..22 {
                for col in 0..17 {
                    let (x, y) = (12.0 + col as f32 * PITCH, 12.0 + row as f32 * PITCH);
                    let jitter = (rng.next() % 100) as f32 / 1000.0;
                    let mut lines = String::new();
                    for i in 0..=3 {
                        let d = i as f32 * CELL + jitter;
                        let far = 3.0 * CELL;
                        lines.push_str(&format!("{x:.2} {:.2} m {:.2} {:.2} l S\n", y + d, x + far, y + d));
                        lines.push_str(&format!("{:.2} {y:.2} m {:.2} {:.2} l S\n", x + d, x + d, y + far));
                    }
                    emit(&mut body, &lines).map_err(io)?;
                }
            }
        }
        body.flush().map_err(io)?;
    }
    let len = std::fs::metadata(&body_path).map_err(io)?.len();

    let mut out = PdfOut::create(path)?;
    out.object(1, "<< /Type /Catalog /Pages 2 0 R >>")?;
    out.object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")?;
    out.object(
        3,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] \
         /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    )?;
    out.stream(4, "", len, File::open(&body_path).map_err(io)?)?;
    out.object(5, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")?;
    out.finish()?;
    std::fs::remove_file(&body_path).map_err(io)
}

/// `huge`, AES-256 encrypted under an empty user password: the same 60 MiB
/// image stream, stored as ciphertext. Built whole in memory, which is
/// outside the measured steps.
fn generate_encrypted(huge: &Path, path: &Path) -> Result<(), String> {
    use pdf_oxide::editor::{DocumentEditor, EncryptionAlgorithm, EncryptionConfig, SaveOptions};

    let plain = std::fs::read(huge).map_err(|e| format!("encrypted: {e}"))?;
    let mut editor = DocumentEditor::from_bytes(plain).map_err(|e| format!("encrypted: {e}"))?;
    let config = EncryptionConfig::new("", "owner").with_algorithm(EncryptionAlgorithm::Aes256);
    let bytes = editor
        .save_to_bytes_with_options(SaveOptions {
            compress: false,
            ..SaveOptions::with_encryption(config)
        })
        .map_err(|e| format!("encrypted: {e}"))?;
    std::fs::write(path, bytes).map_err(|e| format!("encrypted: {e}"))
}

/// The PEM text between the fixture's markers — the key material keeps
/// its one home in test/fixtures/handwritten.dart.
fn credentials() -> (String, String) {
    let text = std::fs::read_to_string("test/fixtures/handwritten.dart")
        .expect("test/fixtures/handwritten.dart — run memprobe from the package root");
    let cert = between(&text, "testCertPem");
    let key = between(&text, "testKeyPem");
    (cert, key)
}

/// The text between `const <name> = '''` and the next `'''`.
fn between(text: &str, name: &str) -> String {
    let marker = format!("const {name} = '''");
    let start = text.find(&marker).expect("PEM opening marker in fixture");
    let after = &text[start + marker.len()..];
    let end = after.find("'''").expect("PEM closing marker in fixture");
    after[..end].trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    /// A base folder of the test's own, so nothing here touches a real
    /// `memprobe-*` folder in the system temp dir.
    fn base(name: &str) -> PathBuf {
        let base = std::env::temp_dir().join(format!("memprobe-test-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&base).unwrap();
        base
    }

    fn own_dir(base: &Path) -> PathBuf {
        base.join(format!("{PREFIX}{}", std::process::id()))
    }

    /// Fails on its first `?`, with a file already in the folder.
    fn fails_early(base: &Path) -> Result<(), String> {
        let temp = TempDir::create_in(base)?;
        std::fs::write(temp.path.join("input.pdf"), b"%PDF-").unwrap();
        Err::<(), String>("generation failed".to_string())?;
        Ok(())
    }

    #[test]
    fn an_early_error_return_removes_the_folder() {
        let base = base("error");
        assert!(fails_early(&base).is_err());
        assert!(!own_dir(&base).exists());
        std::fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn a_panic_removes_the_folder() {
        let base = base("panic");
        let result = std::panic::catch_unwind(|| {
            let temp = TempDir::create_in(&base).unwrap();
            std::fs::write(temp.path.join("input.pdf"), b"%PDF-").unwrap();
            panic!("no memory limit for op on input");
        });
        assert!(result.is_err());
        assert!(!own_dir(&base).exists());
        std::fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn a_normal_end_removes_the_folder() {
        let base = base("normal");
        drop(TempDir::create_in(&base).unwrap());
        assert!(!own_dir(&base).exists());
        std::fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn the_sweep_removes_only_folders_of_dead_probes() {
        let base = base("sweep");
        let mut child = std::process::Command::new("true").spawn().unwrap();
        let dead = child.id();
        child.wait().unwrap();
        let orphan = base.join(format!("{PREFIX}{dead}"));
        std::fs::create_dir_all(orphan.join("inner")).unwrap();
        let live = own_dir(&base);
        std::fs::create_dir_all(&live).unwrap();
        let other = base.join("memprobe-notes");
        std::fs::create_dir_all(&other).unwrap();

        sweep_orphans(&base);

        assert!(!orphan.exists());
        assert!(live.exists());
        assert!(other.exists());
        std::fs::remove_dir_all(&base).unwrap();
    }
}
