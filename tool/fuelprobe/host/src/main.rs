//! Fuel probe host: runs every case of the guest in wasmtime with fuel
//! metering on and measures the work the engine does between two polls of its
//! cancel check.
//!
//! The guest (`tool/fuelprobe/guest`) calls `fuelprobe.poll` on every
//! `CancelCheck::is_cancelled`. The first poll of a run is the guest's mark
//! (the fixture is built and open); the last is its mark at the op's end. In
//! between, each poll records the fuel burnt since the one before. A loop that
//! never polls shows as one long gap, however many items it walks.
//!
//! One row per case: `op fixture max_gap total polls`. Fuel is wasmtime's:
//! about one unit per wasm instruction. Exit code 1 when any row's `max_gap`
//! exceeds `MAX_GAP`, any case does less than `MIN_TOTAL` work, or any case
//! fails to run.
//!
//! Each case's total is judged against tool/fuelprobe/totals.tsv (see
//! totals.rs: exact on CI's host triple, within a tolerance elsewhere, never
//! far past its release anchor), and every run writes what it measured to a
//! file of the same shape, which CI keeps as an artifact.
//!
//! Usage:
//!   fuelprobe-host <guest.wasm> <totals.tsv> <measured.tsv> <host-triple> <rust> [--write] [filter]
//!   fuelprobe-host --set-anchors <totals.tsv>
//! <host-triple> is the triple the guest was built on, <rust> RUST_VERSION.
//! `--write` rewrites totals.tsv from this run, on CI's triple only, keeping
//! the anchors; a filter keeps the cases whose `op fixture` contains it and is
//! refused with `--write`. `--set-anchors` sets every anchor to its total, for
//! a release.

mod totals;

use std::process::ExitCode;
use std::sync::{Arc, Mutex};
use wasmtime::{Caller, Config, Engine, Linker, Module, OptLevel, Store, UpdateDeadline, WasmBacktrace};
use wasmtime_wasi::p1::{self, WasiP1Ctx};
use wasmtime_wasi::p2::pipe::MemoryOutputPipe;
use wasmtime_wasi::{Deterministic, WasiCtxBuilder};

/// The widest gap between two polls any case may show, in fuel.
///
/// Derived from measurement on these fixtures, not from a model of the
/// engine: the largest gap of a run of the corpus after the loops it found were
/// polled was 273,182,144 (extractAll on a page of 1,000 lines, the layout
/// passes of one page), times 4, rounded up to the next 100,000,000. It is a
/// wall against regressions, not a statement of what a cancel costs.
const MAX_GAP: u64 = 1_100_000_000;

/// Each case must do at least this much work, or its fixture has shrunk
/// below what the wall is meant to see.
const MIN_TOTAL: u64 = 1_000_000_000;

/// A case that burns this much fuel is cut off and reported as too big: its
/// fixture has outgrown what a run of the wall should cost.
const MAX_TOTAL: u64 = 20_000_000_000;

/// The bytes every random draw of the guest cycles through.
const SEED: [u8; 16] = *b"fuelprobe-seed!!";

#[derive(Default)]
struct Probe {
    /// Fuel burnt at the last poll; `None` before the mark.
    last: Option<u64>,
    max_gap: u64,
    total: u64,
    polls: u64,
}

struct State {
    wasi: WasiP1Ctx,
    probe: Arc<Mutex<Probe>>,
    /// Stacks sampled while a gap was longer than `FUELPROBE_SAMPLE` milliseconds.
    samples: Arc<Mutex<std::collections::HashMap<String, u64>>>,
    /// When the guest last polled; a sample is taken when it was long ago.
    polled_at: Arc<Mutex<std::time::Instant>>,
}

struct Row {
    op: String,
    fixture: String,
    outcome: Result<Probe, String>,
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) == Some("--set-anchors") {
        return match set_anchors(args.get(1).map_or("", String::as_str)) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("fuelprobe-host: {e}");
                ExitCode::FAILURE
            },
        };
    }
    let write = args.iter().any(|a| a == "--write");
    let rest: Vec<&str> = args.iter().filter(|a| *a != "--write").map(String::as_str).collect();
    let [wasm, totals, out, host, rust, ..] = rest[..] else {
        eprintln!(
            "usage: fuelprobe-host <guest.wasm> <totals.tsv> <measured.tsv> <host-triple> <rust> [--write] [filter]"
        );
        return ExitCode::from(2);
    };
    let filter = rest.get(5).copied().unwrap_or("");
    if write && !filter.is_empty() {
        eprintln!("fuelprobe-host: --write rewrites every case; drop the filter");
        return ExitCode::from(2);
    }
    if write && host != totals::CANONICAL_HOST {
        eprintln!(
            "fuelprobe-host: only {} writes {totals}; this guest was built on {host}. \
             Push, let CI's fuel job fail, and run `make fuel-totals-from-ci RUN=<run id>`.",
            totals::CANONICAL_HOST
        );
        return ExitCode::from(2);
    }
    match run(wasm, totals, out, host, rust, write, filter) {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            eprintln!("fuelprobe-host: {e}");
            ExitCode::FAILURE
        },
    }
}

fn set_anchors(path: &str) -> Result<(), String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{path}: {e}"))?;
    let anchored = totals::anchored(&totals::parse(&text)?);
    std::fs::write(path, totals::render(&anchored)).map_err(|e| format!("{path}: {e}"))?;
    println!("anchored {} cases in {path}", anchored.rows.len());
    Ok(())
}

fn run(
    wasm: &str,
    totals_path: &str,
    out: &str,
    host: &str,
    rust: &str,
    write: bool,
    filter: &str,
) -> wasmtime::Result<bool> {
    let mut config = Config::new();
    config.consume_fuel(true);
    config.epoch_interruption(true);
    config.cranelift_opt_level(OptLevel::Speed);
    let engine = Engine::new(&config)?;
    let module = Module::from_file(&engine, wasm)?;
    // The sampler ticks the epoch every millisecond; it only acts when
    // FUELPROBE_SAMPLE names a gap length in milliseconds of wall time.
    let ticker = engine.clone();
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_millis(1));
        ticker.increment_epoch();
    });

    let listing = guest(&engine, &module, &["--list"])?.map_err(wasmtime::Error::msg)?;
    let cases: Vec<(String, String)> = String::from_utf8_lossy(&listing.0)
        .lines()
        .filter_map(|line| line.split_once(' '))
        .filter(|(op, fixture)| format!("{op} {fixture}").contains(filter))
        .map(|(op, fixture)| (op.to_string(), fixture.to_string()))
        .collect();
    if cases.is_empty() {
        return Err(wasmtime::Error::msg("no case matches"));
    }

    println!("{:<20} {:<12} {:>14} {:>16} {:>9}", "op", "fixture", "max_gap", "total", "polls");
    let mut ok = true;
    let workers = std::thread::available_parallelism().map_or(1, |n| n.get()).min(4);
    let next = Mutex::new(0usize);
    let rows: Mutex<Vec<Option<(bool, Option<u64>)>>> =
        Mutex::new((0..cases.len()).map(|_| None).collect());
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| loop {
                let index = {
                    let mut next = next.lock().unwrap();
                    let index = *next;
                    *next += 1;
                    index
                };
                let Some((op, fixture)) = cases.get(index) else { return };
                let outcome = guest(&engine, &module, &[op, fixture])
                    .map_err(|e| e.to_string())
                    .and_then(|run| run.map(|(_, probe)| probe));
                let row = Row { op: op.clone(), fixture: fixture.clone(), outcome };
                let passed = report(&row);
                let total = row.outcome.as_ref().ok().map(|p| p.total);
                rows.lock().unwrap()[index] = Some((passed, total));
            });
        }
    });
    let mut measured = Vec::new();
    for ((op, fixture), row) in cases.iter().zip(rows.into_inner().unwrap()) {
        let (passed, total) = row.unwrap_or((false, None));
        ok &= passed;
        if let Some(total) = total {
            measured.push((format!("{op} {fixture}"), total));
        }
    }
    let committed = match std::fs::read_to_string(totals_path) {
        Ok(text) => Some(totals::parse(&text).map_err(wasmtime::Error::msg)?),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(e.into()),
    };
    let this_run = totals::measured(committed.as_ref(), &measured, host, rust);
    std::fs::write(out, totals::render(&this_run))?;
    println!("measured totals of this run: {out}");
    if write {
        if !ok {
            eprintln!("fuelprobe-host: a case failed; {totals_path} is left as it was");
            return Ok(false);
        }
        for e in &this_run.rows {
            let old = committed.as_ref().and_then(|c| c.rows.iter().find(|o| o.case == e.case));
            match old {
                Some(o) if o.total != e.total => println!("{}: {} -> {}", e.case, o.total, e.total),
                Some(_) => {},
                None => println!("{}: new, {}", e.case, e.total),
            }
        }
        std::fs::write(totals_path, totals::render(&this_run))?;
        println!("wrote {} cases to {totals_path}", this_run.rows.len());
        return Ok(true);
    }
    let Some(committed) = committed else {
        println!("TOTALS: {totals_path} does not exist");
        return Ok(false);
    };
    let (notes, problems) = totals::judge(&committed, &measured, host, rust, !filter.is_empty());
    for note in &notes {
        println!("TOTALS (within tolerance): {note}");
    }
    for problem in &problems {
        println!("TOTALS: {problem}");
    }
    if !problems.is_empty() {
        println!(
            "TOTALS: if the change is meant, rebaseline on {}: `make fuel-totals` there, or \
             `make fuel-totals-from-ci RUN=<run id>` from CI's fuel job, and commit {totals_path}.",
            totals::CANONICAL_HOST
        );
    }
    Ok(ok && problems.is_empty())
}

/// Prints the row; false when it breaks the wall.
fn report(row: &Row) -> bool {
    match &row.outcome {
        Err(why) => {
            println!("{:<20} {:<12} FAILED TO RUN: {why}", row.op, row.fixture);
            false
        },
        Ok(probe) => {
            let verdict = if probe.total >= MAX_TOTAL {
                format!("  FAIL: cut off at {MAX_TOTAL}, fixture too big")
            } else if probe.max_gap > MAX_GAP {
                format!("  FAIL: gap above {MAX_GAP}")
            } else if probe.total < MIN_TOTAL {
                format!("  FAIL: total below {MIN_TOTAL}")
            } else {
                String::new()
            };
            println!(
                "{:<20} {:<12} {:>14} {:>16} {:>9}{verdict}",
                row.op, row.fixture, probe.max_gap, probe.total, probe.polls
            );
            verdict.is_empty()
        },
    }
}

/// Runs the guest once with `args`; its stdout and what the probe measured,
/// or why it did not finish.
fn guest(
    engine: &Engine,
    module: &Module,
    args: &[&str],
) -> wasmtime::Result<Result<(Vec<u8>, Probe), String>> {
    let probe = Arc::new(Mutex::new(Probe::default()));
    let stdout = MemoryOutputPipe::new(1 << 20);
    let stderr = MemoryOutputPipe::new(1 << 20);
    let mut builder = WasiCtxBuilder::new();
    builder.arg("fuelprobe-guest").args(args).stdout(stdout.clone()).stderr(stderr.clone());
    // A fixed random source: the guest's HashMaps seed from it, and a fresh
    // seed per run moved a case's total by up to 0.2% while its polls stayed
    // equal. With it fixed, a case burns the same fuel on every run, so the
    // totals compare exactly against tool/fuelprobe/totals.tsv.
    builder
        .secure_random(Deterministic::new(SEED.to_vec()))
        .insecure_random(Deterministic::new(SEED.to_vec()))
        .insecure_random_seed(u128::from_le_bytes(SEED));
    let samples = Arc::new(Mutex::new(std::collections::HashMap::new()));
    let mut store = Store::new(
        engine,
        State {
            wasi: builder.build_p1(),
            probe: probe.clone(),
            samples: samples.clone(),
            polled_at: Arc::new(Mutex::new(std::time::Instant::now())),
        },
    );
    store.set_fuel(u64::MAX)?;
    store.set_epoch_deadline(1);
    let threshold: Option<u64> = std::env::var("FUELPROBE_SAMPLE").ok().and_then(|v| v.parse().ok());
    store.epoch_deadline_callback(move |ctx| {
        if let Some(threshold) = threshold {
            let state = ctx.data();
            let marked = state.probe.lock().unwrap().last.is_some();
            let quiet = state.polled_at.lock().unwrap().elapsed().as_millis() as u64;
            if marked && quiet > threshold {
                let trace = WasmBacktrace::capture(&ctx);
                let names: Vec<String> = trace
                    .frames()
                    .iter()
                    .filter_map(|f| f.func_name().map(|n| format!("{:#}", rustc_demangle::demangle(n))))
                    .filter(|n| n.contains("pdf_oxide::") && !n.contains("lexer::") && !n.contains("parser::parse_"))
                    .take(6)
                    .collect();
                *state.samples.lock().unwrap().entry(names.join("\n    <- ")).or_insert(0) += 1;
            }
        }
        Ok(UpdateDeadline::Continue(1))
    });

    let mut linker: Linker<State> = Linker::new(engine);
    p1::add_to_linker_sync(&mut linker, |state: &mut State| &mut state.wasi)?;
    linker.func_wrap("fuelprobe", "poll", |mut caller: Caller<'_, State>| -> wasmtime::Result<()> {
        *caller.data().polled_at.lock().unwrap() = std::time::Instant::now();
        let marked = caller.data().probe.lock().unwrap().last.is_some();
        if !marked {
            // The mark: what the fixture cost is not the op's, so the meter restarts.
            caller.set_fuel(MAX_TOTAL)?;
            caller.data().probe.lock().unwrap().last = Some(0);
            return Ok(());
        }
        let burnt = MAX_TOTAL - caller.get_fuel()?;
        let mut probe = caller.data().probe.lock().unwrap();
        let gap = burnt - probe.last.unwrap_or(0);
        probe.max_gap = probe.max_gap.max(gap);
        probe.total += gap;
        probe.polls += 1;
        probe.last = Some(burnt);
        Ok(())
    })?;
    // The wasm-bindgen imports of the browser edge stay unlinked: nothing
    // on a probe's path calls them.
    linker.define_unknown_imports_as_traps(module)?;

    let instance = linker.instantiate(&mut store, module)?;
    let start = instance.get_typed_func::<(), ()>(&mut store, "_start")?;
    let result = start.call(&mut store, ());
    let exit = match result {
        Ok(()) => 0,
        Err(_) if probe.lock().unwrap().last.is_some() && store.get_fuel().is_ok_and(|left| left == 0) => {
            let mut measured = std::mem::take(&mut *probe.lock().unwrap());
            let tail = MAX_TOTAL - measured.last.unwrap_or(0);
            measured.max_gap = measured.max_gap.max(tail);
            measured.total = MAX_TOTAL;
            return Ok(Ok((Vec::new(), measured)));
        },
        Err(e) => match e.downcast_ref::<wasmtime_wasi::I32Exit>() {
            Some(code) => code.0,
            None => {
                return Ok(Err(format!(
                    "trap: {e}; stderr: {}",
                    String::from_utf8_lossy(&stderr.contents())
                )))
            },
        },
    };
    if exit != 0 {
        return Ok(Err(format!(
            "exit {exit}: {}",
            String::from_utf8_lossy(&stderr.contents()).trim()
        )));
    }
    if threshold.is_some() {
        let mut top: Vec<_> = samples.lock().unwrap().drain().collect();
        top.sort_by(|a, b| b.1.cmp(&a.1));
        let mut block = format!("== {}\n", args.join(" "));
        for (stack, count) in top.into_iter().take(5) {
            block.push_str(&format!("  [{count} samples]\n    {stack}\n"));
        }
        eprint!("{block}");
    }
    let mut measured = std::mem::take(&mut *probe.lock().unwrap());
    // The count is the polls between the two marks, the marks excluded.
    measured.polls = measured.polls.saturating_sub(1);
    Ok(Ok((stdout.contents().to_vec(), measured)))
}
