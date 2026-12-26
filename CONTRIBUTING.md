# Contributing

Contributions are welcome.

---

## Setup

```bash
git clone --recursive https://github.com/whuppi/pdf_manipulator.git
cd pdf_manipulator
make hooks               # activates commit-msg + pre-commit (run once)
fvm install              # downloads the SDK version pinned in .fvmrc
fvm dart pub get
fvm dart test            # build hook compiles Rust from source automatically
```

**Requires:** [Rust](https://rustup.rs), [FVM](https://fvm.app)
(`.fvmrc` pins the exact Flutter version). `make lint-shell` also needs
[`shellcheck`](https://www.shellcheck.net) and mikefarah's
[`yq`](https://github.com/mikefarah/yq) (not the Python wrapper of the same
name). The build hook detects
`vendor/pdf_oxide/Cargo.toml` and runs `cargo build`. No manual
compilation step.

**Without FVM:** all Makefile commands accept `DART` and `FLUTTER`
overrides:

```bash
make check DART=dart FLUTTER=flutter
```

For web development:

```bash
make build-wasm              # compile Rust → WASM
make check                   # the full local gate (see Before submitting a PR)
```

---

## Before submitting a PR

```bash
make check
```

Runs `analyze` (format + Dart + Rust warnings) + `test-guards`
(mechanical test-suite rules) + `test` (unit + native + 4 web modes)
+ `test-audit` (outside checks with qpdf, poppler-utils, openssl and veraPDF over the PDF/A conversions; needs `bash tool/audit/install_tools.sh` (only what is missing), for the render section `bash tool/audit/install_pdfium.sh` and, for PDF/A, Java and `bash tool/audit/install_verapdf.sh`; `make test-audit ONLY=pdfa` runs one section)
+ `test-example` (macOS + 3 web modes). Must pass. Don't suppress
with `// ignore:` — fix the underlying issue (`make analyze` fails
on any ignore comment).

---

## Who authors a commit

A person authors a commit and answers for it: see https://github.com/whuppi/ci/blob/v15.0.0/docs/COMMIT_PEOPLE.md

---

## PR workflow

All PRs target `dev`. That's the only branch contributors touch.

```
your fork / feature branch ──PR──► dev
                                    ↓ CI: every row of checks.yml (analyze, package
                                      and integration tests, verify builds)
                                    ↓ PR title: Conventional Commits (feat: / fix: / etc.)
                                    ↓ squash-merge when "gate: Checks" is green
```

Each CI row runs a Makefile target, so the commands are the same locally and
in CI. The rows come from `tool/support.yaml` (`make support-write` writes
them); whuppi/ci's capability actions set up each runner.

You don't write changelog entries, bump versions, or touch `prod`.
The maintainer handles releases.

---

## Code style

- Match existing code in the repo.
- No `dart:io` in the public API barrel — must stay web-safe.
- **The adapters decide nothing.** Every decision lives in shared code —
  the Dart `Router` and `ExecutorPool` for orchestration, Rust `bridge_api.rs` and the op
  units under `host/ops/` for dispatch. The four platform adapter files (the native and
  web lease adapters) and `executor_worker.js` only translate verbs into platform calls; a
  routing `if` in any of them fails `runtime/adapter_decides_nothing_test.dart`.
- Tests in `test/` mirror the `lib/src/` structure. Read the test
  invariants in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) (the
  test-architecture section) before adding tests — foreign fixture
  diet, declared truths, semantic assertions, one charter per battery.
- `TestSource` returns views (not copies) — catches buffer-detach
  bugs in the runtime.
- Instance API shape: `final pdf = Pdf(); … await pdf.dispose();`

---

## Adding operations

Step-by-step checklists in [`docs/UPDATING.md`](docs/UPDATING.md).

---

## Vendored forks

Four git submodules at `vendor/`. Provenance and recipes in
[`docs/UPDATING.md`](docs/UPDATING.md).

**PRs to vendored forks**
([`whuppi/pdf_oxide`](https://github.com/whuppi/pdf_oxide),
[`whuppi/office_oxide`](https://github.com/whuppi/office_oxide),
[`whuppi/tiny-skia`](https://github.com/whuppi/tiny-skia),
[`whuppi/ttf-parser`](https://github.com/whuppi/ttf-parser)):
target the patches branch — never `main`, which is a clean mirror of
upstream. The current patch-branch names are listed in
[`docs/UPDATING.md`](docs/UPDATING.md).

After editing Rust in `vendor/`, commit AND push the submodule before
opening a PR.

---

## Releases

Handled by the maintainer. Details in [`docs/UPDATING.md`](docs/UPDATING.md).
