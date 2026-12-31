//! The committed fuel totals of the cancel fuel wall
//! (tool/fuelprobe/totals.tsv), and how a run is judged against them.
//!
//! A case's total depends on the guest wasm, and the wasm on the host triple
//! that compiled it: cargo hashes `rustc -vV`, which names the host, into every
//! symbol, and a different hash moves code generation. On one triple, with the
//! guest's random source fixed, a total is exact from run to run, though an
//! edit elsewhere in the engine can still move it by a percent or two. So the
//! file is written on one
//! triple only, [CANONICAL_HOST], CI's; a run there must match exactly, and any
//! difference is a change in the engine's work. A run on another triple is
//! judged within [TOLERANCE]. On every triple a total may not rise past its
//! release `anchor` by more than [ANCHOR_CEILING], so small reviewed steps
//! cannot add up unseen between releases.

/// The host triple that writes the file and is judged exactly: CI's.
pub const CANONICAL_HOST: &str = "x86_64-unknown-linux-gnu";

/// The largest relative difference allowed on another host. The guest built on
/// aarch64-apple-darwin differed from CI's by at most 0.081% over the 40 cases
/// (classifyPages pages); this is about six times that.
pub const TOLERANCE: f64 = 0.005;

/// How far a total may rise above its anchor, the total at the last release.
pub const ANCHOR_CEILING: f64 = 0.10;

#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    /// `op fixture`.
    pub case: String,
    pub total: u64,
    pub anchor: u64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Totals {
    /// The host triple the guest was built on.
    pub host: String,
    /// RUST_VERSION of tool/versions.env when the file was written.
    pub rust: String,
    pub rows: Vec<Entry>,
}

pub fn parse(text: &str) -> Result<Totals, String> {
    let mut host = None;
    let mut rust = None;
    let mut rows = Vec::new();
    for (n, line) in text.lines().enumerate() {
        if let Some(v) = line.strip_prefix("# host: ") {
            host = Some(v.trim().to_string());
        } else if let Some(v) = line.strip_prefix("# rust: ") {
            rust = Some(v.trim().to_string());
        } else if line.trim().is_empty() || line.starts_with('#') {
            continue;
        } else {
            let fields: Vec<&str> = line.split('\t').collect();
            let [op, fixture, total, anchor] = fields[..] else {
                return Err(format!("totals line {}: expected op, fixture, total, anchor: {line}", n + 1));
            };
            let number = |s: &str| s.parse::<u64>().map_err(|_| format!("totals line {}: not a number: {s}", n + 1));
            rows.push(Entry { case: format!("{op} {fixture}"), total: number(total)?, anchor: number(anchor)? });
        }
    }
    Ok(Totals {
        host: host.ok_or("totals: no `# host:` line")?,
        rust: rust.ok_or("totals: no `# rust:` line")?,
        rows,
    })
}

pub fn render(totals: &Totals) -> String {
    let mut rows = totals.rows.clone();
    rows.sort_by(|a, b| a.case.cmp(&b.case));
    let mut out = format!(
        "# The fuel each case of the cancel fuel wall burns, and its anchor, the\n\
         # total at the last release. Written by `make fuel-totals` on {CANONICAL_HOST}\n\
         # (CI's) or fetched with `make fuel-totals-from-ci`; never by hand. A change\n\
         # of a total is a change in the engine's work: review it as one.\n\
         # host: {}\n\
         # rust: {}\n",
        totals.host, totals.rust
    );
    for e in rows {
        let (op, fixture) = e.case.split_once(' ').expect("a case is `op fixture`");
        out.push_str(&format!("{op}\t{fixture}\t{}\t{}\n", e.total, e.anchor));
    }
    out
}

/// This run's file: its totals, each case's anchor kept from [baseline] (a
/// new case is anchored at its own total).
pub fn measured(baseline: Option<&Totals>, run: &[(String, u64)], host: &str, rust: &str) -> Totals {
    let rows = run
        .iter()
        .map(|(case, total)| Entry {
            case: case.clone(),
            total: *total,
            anchor: baseline
                .and_then(|b| b.rows.iter().find(|e| &e.case == case))
                .map_or(*total, |e| e.anchor),
        })
        .collect();
    Totals { host: host.to_string(), rust: rust.to_string(), rows }
}

/// Every anchor set to its total, for the release.
pub fn anchored(totals: &Totals) -> Totals {
    let mut out = totals.clone();
    for e in &mut out.rows {
        e.anchor = e.total;
    }
    out
}

/// What a run on [host] with [rust] measured, against [baseline]: the lines to
/// print, and the ones that fail. With [filtered], a committed case the run
/// did not reach is not a failure.
pub fn judge(
    baseline: &Totals,
    run: &[(String, u64)],
    host: &str,
    rust: &str,
    filtered: bool,
) -> (Vec<String>, Vec<String>) {
    let mut notes = Vec::new();
    let mut problems = Vec::new();
    if baseline.host != CANONICAL_HOST {
        problems.push(format!(
            "the file was written on {}; only {CANONICAL_HOST} writes it",
            baseline.host
        ));
    }
    if baseline.rust != rust {
        problems.push(format!(
            "the file was written with Rust {}, this run builds with {rust}: rebaseline on {CANONICAL_HOST}",
            baseline.rust
        ));
    }
    let exact = host == CANONICAL_HOST;
    for (case, total) in run {
        let Some(e) = baseline.rows.iter().find(|e| &e.case == case) else {
            problems.push(format!("{case}: no committed total"));
            continue;
        };
        let delta = *total as f64 / e.total as f64 - 1.0;
        if *total != e.total {
            let rule = if exact { "exact".to_string() } else { format!("±{:.1}%", TOLERANCE * 100.0) };
            let line = format!("{case}: {total}, committed {} ({:+.3}%, {rule})", e.total, delta * 100.0);
            if exact || delta.abs() > TOLERANCE {
                problems.push(line);
            } else {
                notes.push(line);
            }
        }
        if *total as f64 > e.anchor as f64 * (1.0 + ANCHOR_CEILING) {
            problems.push(format!(
                "{case}: {total} is {:+.1}% over its release anchor {} (ceiling +{:.0}%)",
                (*total as f64 / e.anchor as f64 - 1.0) * 100.0,
                e.anchor,
                ANCHOR_CEILING * 100.0
            ));
        }
    }
    if !filtered {
        for e in &baseline.rows {
            if !run.iter().any(|(c, _)| c == &e.case) {
                problems.push(format!("{}: committed, but no such case ran", e.case));
            }
        }
    }
    (notes, problems)
}

#[cfg(test)]
mod tests {
    use super::*;

    const OTHER: &str = "aarch64-apple-darwin";

    fn base(rows: &[(&str, u64, u64)]) -> Totals {
        Totals {
            host: CANONICAL_HOST.into(),
            rust: "1.93".into(),
            rows: rows.iter().map(|(c, t, a)| Entry { case: c.to_string(), total: *t, anchor: *a }).collect(),
        }
    }

    fn run(rows: &[(&str, u64)]) -> Vec<(String, u64)> {
        rows.iter().map(|(c, t)| (c.to_string(), *t)).collect()
    }

    fn problems(b: &Totals, r: &[(&str, u64)], host: &str) -> Vec<String> {
        judge(b, &run(r), host, "1.93", false).1
    }

    #[test]
    fn equal_totals_pass_on_both_hosts() {
        let b = base(&[("open pages", 1000, 1000)]);
        assert!(problems(&b, &[("open pages", 1000)], CANONICAL_HOST).is_empty());
        assert!(problems(&b, &[("open pages", 1000)], OTHER).is_empty());
    }

    #[test]
    fn the_canonical_host_fails_on_one_unit() {
        let b = base(&[("open pages", 1_000_000, 1_000_000)]);
        assert_eq!(problems(&b, &[("open pages", 1_000_001)], CANONICAL_HOST).len(), 1);
        assert_eq!(problems(&b, &[("open pages", 999_999)], CANONICAL_HOST).len(), 1);
    }

    #[test]
    fn another_host_passes_within_the_tolerance_and_says_so() {
        let b = base(&[("open pages", 1_000_000, 1_000_000)]);
        let (notes, problems) = judge(&b, &run(&[("open pages", 1_004_000)]), OTHER, "1.93", false);
        assert!(problems.is_empty());
        assert_eq!(notes.len(), 1);
    }

    #[test]
    fn another_host_fails_past_the_tolerance_either_way() {
        let b = base(&[("open pages", 1_000_000, 1_000_000)]);
        assert_eq!(problems(&b, &[("open pages", 994_000)], OTHER).len(), 1);
        assert!(!problems(&b, &[("open pages", 2_000_000)], OTHER).is_empty());
    }

    #[test]
    fn a_total_past_its_anchor_ceiling_fails_though_it_matches() {
        let b = base(&[("open pages", 1_110_000, 1_000_000)]);
        let p = problems(&b, &[("open pages", 1_110_000)], CANONICAL_HOST);
        assert_eq!(p.len(), 1);
        assert!(p[0].contains("release anchor"));
    }

    #[test]
    fn a_case_without_a_total_and_a_total_without_a_case_fail() {
        let b = base(&[("open pages", 10, 10)]);
        assert_eq!(
            problems(&b, &[("merge pages", 10)], CANONICAL_HOST),
            vec!["merge pages: no committed total", "open pages: committed, but no such case ran"]
        );
    }

    #[test]
    fn a_filtered_run_skips_the_cases_it_did_not_reach() {
        let b = base(&[("open pages", 10, 10), ("merge pages", 20, 20)]);
        assert!(judge(&b, &run(&[("open pages", 10)]), CANONICAL_HOST, "1.93", true).1.is_empty());
    }

    #[test]
    fn a_file_from_another_host_or_toolchain_is_refused() {
        let mut b = base(&[("open pages", 10, 10)]);
        b.host = OTHER.into();
        assert!(problems(&b, &[("open pages", 10)], CANONICAL_HOST)[0].contains("only"));
        let b = base(&[("open pages", 10, 10)]);
        assert!(judge(&b, &run(&[("open pages", 10)]), CANONICAL_HOST, "1.94", false).1[0].contains("Rust"));
    }

    #[test]
    fn the_file_round_trips_and_keeps_anchors() {
        let b = base(&[("open pages", 12, 10), ("merge pages", 20, 20)]);
        let mut back = parse(&render(&b)).unwrap();
        back.rows.sort_by(|x, y| x.case.cmp(&y.case));
        let mut want = b.clone();
        want.rows.sort_by(|x, y| x.case.cmp(&y.case));
        assert_eq!(back, want);
        let m = measured(Some(&b), &run(&[("open pages", 13), ("new case", 5)]), CANONICAL_HOST, "1.93");
        assert_eq!(m.rows[0].anchor, 10);
        assert_eq!(m.rows[1].anchor, 5);
        assert!(anchored(&b).rows.iter().all(|e| e.anchor == e.total));
    }

    #[test]
    fn a_malformed_file_is_refused() {
        assert!(parse("# host: x\n# rust: 1\nopen\tpages\t10\n").is_err());
        assert!(parse("open\tpages\t10\t10\n").is_err());
    }
}
