.PHONY: web-module-inputs support support-write support-lock keep-rows check analyze check-keep-sets check-bindings analyze-floor test-floor floors platforms lint-shell format fixtures test-guards notices check-notices check-licenses check-advisories bench bench-gate \
       build build-native build-wasm build-wasm-asyncify \
       compile-macos compile-ios compile-android compile-linux check-linux-glibc check-linux-unwind compile-windows compile-wasm compile-natives accept \
       test test-pkg-native test-unit test-audit test-rust test-rust-run test-keep-set test-keep-set-run test-memory test-fuel fuel-totals fuel-totals-from-ci fuel-anchor prune-target shake-audit verify-readme-sizes sizes-gate sizes-verify verify-tarball archive archive-write \
       example-web-setup test-ops test-ops-native test-ops-web test-ops-opfs test-ops-jspi test-ops-atomics test-ops-asyncify \
       test-example test-example-matrix test-example-macos test-example-trimmed test-example-linux test-example-windows \
       test-example-android test-example-ios test-example-device \
       test-example-web test-example-web-jspi test-example-web-atomics test-example-web-opfs test-example-web-asyncify test-example-web-wasm \
       verify verify-android verify-ios verify-macos \
       verify-linux verify-windows verify-web \
       clean hooks

# ═══════════════════════════════════════════════════════════════════
# SDK resolution
#
# Uses fvm by default (.fvmrc pins to stable). Contributors without
# fvm can override: make check DART=dart FLUTTER=flutter
# ═══════════════════════════════════════════════════════════════════

DART    ?= fvm dart
FLUTTER ?= fvm flutter
CARGO   ?= cargo
TEST_RESULTS_DIR ?= test-results
TIMEOUT := $(if $(CI),--timeout=30x,)
NEXTEST_PROFILE := $(if $(CI),--profile ci,)
VERBOSE := $(if $(CI),--verbose,)

# ═══════════════════════════════════════════════════════════════════
# § 1 — Gate
# ═══════════════════════════════════════════════════════════════════
#
# make check    Full local gate before PR.

check: lint-shell analyze check-keep-sets check-bindings test-floor platforms verify-tarball test-guards support test test-audit test-example

# make hooks    Install the commit-msg and pre-commit hooks into this clone
#               (whuppi/ci's, run through tool/ci_tool.sh). Run once after
#               cloning. Idempotent.
hooks:
	@bash tool/ci_tool.sh tool/ci/install_hooks.sh

# make support        tool/support.yaml, the model of what CI runs, checked
#                     against the files written from it: the rows of checks.yml.
# make support-write  Writes them again after a change of the model.
# The support tool runs from whuppi/ci's tree, outside this package, so
# tool/support_dart.sh runs its Dart from the package root.
SUPPORT_DART = bash $(CURDIR)/tool/support_dart.sh $(DART)
support:
	@DART="$(SUPPORT_DART)" bash tool/ci_tool.sh tool/support_matrix/support.sh check

support-write: keep-rows
	@DART="$(SUPPORT_DART)" bash tool/ci_tool.sh tool/support_matrix/support.sh write

# make keep-rows     Writes tool/keep_rows.tsv, the keep-sets the engine tests
#                     run on (tool/keep_sets.dart), one CI row each.
keep-rows:
	@rows=$$($(DART) tool/keep_sets.dart rows) && printf '%s\n' "$$rows" > tool/keep_rows.tsv

# make support-lock   Reads the pinned maker tables and the seam folders and
#                     writes tool/support.lock.json; needs the network. After
#                     it, `make support-write`.
support-lock:
	@DART="$(SUPPORT_DART)" bash tool/ci_tool.sh tool/support_matrix/lock.sh

# ═══════════════════════════════════════════════════════════════════
# § 2 — Analyze
# ═══════════════════════════════════════════════════════════════════
#
# make analyze  Dart + Rust static analysis. Depends on fixtures:
#               analyzing test/ requires the generated fixtures it
#               imports to exist (gitignored — absent on fresh checkout).

analyze: fixtures
	@DART="$(DART)" FLUTTER="$(FLUTTER)" bash tool/analyze.sh

# make check-keep-sets  Compiles every valid keep-set (`tool/keep_sets.dart`,
#                       from capabilities.dart's requires graph) against the
#                       vendored engine, for both targets. Catches a
#                       feature-gate break the full-set build in `analyze`
#                       hides. Builds into vendor/pdf_oxide/target/keep-sets,
#                       which the script prunes itself; prune-target then
#                       runs, pass or fail.
check-keep-sets:
	@DART="$(DART)" bash tool/check_keep_sets.sh; rc=$$?; \
	$(MAKE) --no-print-directory prune-target; exit $$rc

# make prune-target  Bounds the cargo target dirs (the three vendored crates'
#                    target/ and the memory probe's): removes every
#                    incremental folder and every file untouched for
#                    PRUNE_DAYS days (default 2), prints the sizes before and
#                    after. test-rust and check-keep-sets run it when they end.
#                    A reused artifact older than that is rebuilt next time.
prune-target:
	@bash tool/prune_target.sh

# make check-bindings  Compiles the carried language bindings (python, ffi,
#                      wasm) of the vendored engine. Needs Python headers and
#                      the wasm32 target; see tool/check_bindings.sh.
check-bindings:
	@bash tool/check_bindings.sh

# make analyze-floor  Resolve to the OLDEST in-range dependencies and analyze
#                     the shipped code (lib bin hook). The wide lower bounds
#                     (e.g. package_config >=2.1.0) are only honest if the code
#                     analyzes against them, not just the newest a fresh build
#                     resolves: the dependency half of "works for some, breaks
#                     for some". Static analysis only, so no fixtures and no
#                     native build. Tests are excluded on purpose; a consumer
#                     sees lib, never your tests. Snapshots and restores the lock
#                     so a local run leaves the tree clean.
analyze-floor:
	$(DART) tool/floor_finder.dart --check --analyze-only

# make test-floor  analyze-floor, then the Dart-only tests (test/hook) with the
#                  runtime dependencies at their floors. CI runs it on the
#                  oldest Flutter (FLUTTER_FLOOR_VERSION in tool/versions.env), so the
#                  Dart floor of pubspec.yaml is tested too. Both run the floor
#                  finder without the dev dependencies the guard tests need
#                  (a newer analyzer wants a newer Dart than the floor, and no
#                  consumer resolves dev dependencies).
# On CI the row installs the oldest SDK beside the pinned one (fvm-floor) and
# names its programs, and the checkout is first turned into the package that SDK
# can resolve (tool/ci/floor_tree.sh).
test-floor:
	$(if $(CI),bash tool/ci/floor_tree.sh)
	$(if $(CI),"$$FVM_FLOOR_DART",$(DART)) tool/floor_finder.dart --check

# make floors [NAME=...]  The floor finder: steps each runtime dependency's lower
#                  bound down one release at a time until a check breaks, and
#                  prints the lowest floor per dependency. FLOORS=--write puts
#                  them in pubspec.yaml. On demand: it needs the network and
#                  minutes, so it is in no gate. The SDK floor: run the finder
#                  with --dart=PATH once per Dart SDK, newest first (see the
#                  header of tool/floor_finder.dart).
floors:
	$(DART) tool/floor_finder.dart $(FLOORS) $(NAME)

# make platforms  Gate pub.dev platform support: pana (the exact analyzer
#                 pub.dev runs, pinned + radar-tracked) must still report all 6
#                 platforms pubspec.yaml's `platforms:` block claims, else a
#                 regression like an unconditional dart:io/ffi import silently
#                 drops web. whuppi/ci's gate; PANA_VERSION comes from this
#                 repo's tool/versions.env.
platforms:
	@DART="$(DART)" bash tool/ci_tool.sh tool/platforms_gate.sh

# make lint-shell  Shell portability gate: shellcheck + a bash 4.0+ scan
#                  that catches macOS bash 3.2 breaks in scripts and in
#                  workflow run: blocks. Mirrors the CI workflow-lint job.
lint-shell:
	@bash tool/ci_tool.sh tool/lint_shell.sh

# make format  Format all Dart (root + example), each from its own package root
#              so the resolved language version matches CI. make analyze formats
#              too; this is a standalone format-only pass.
format:
	@$(DART) pub get --no-example >/dev/null
	@( cd example && $(FLUTTER) pub get >/dev/null )
	@$(DART) format lib bin test tool hook
	@( cd example && $(DART) format lib integration_test )

# ═══════════════════════════════════════════════════════════════════
# § 2b — Fixtures + test-suite guards
# ═══════════════════════════════════════════════════════════════════
#
# make fixtures      Generate test fixtures (skips when the stamp matches
#                    the catalog — existence is never proof, the stamp is).
# make test-guards   Mechanical guards over the test suite and the changelogs:
#                      - API walls (test/guards): no handle outside _own, no
#                        void write on a sink but MemorySink, no enum index
#                        on the wire, one-shot membership, build pairing,
#                        README table, a documentation comment on every
#                        public API element pub.dev counts (implicit
#                        constructors included)
#                      - changelog bullets stay one sentence: at most 60 words
#                        (80 for a Breaking bullet), whuppi/ci's tool/check_changelog_shape.sh;
#                        migration coverage, tool/check_migration.sh and
#                        tool/check_migration_snippets.sh
#                      - no ignored or secret-like file is tracked, whuppi/ci's
#                        tool/ci/check_tracked.sh
#                      - fork tests: host/ unit tests for pure functions only;
#                        none in patched upstream files or tests/; an engine
#                        proof times on the thread's CPU clock, never the wall
#                        clock; a fork with no base tag to compare with
#                        fails, tool/check_fork_tests.sh
#                      - fork patch markers pair: no end without an open, no open
#                        left open or nested, no typo'd marker line in upstream
#                        code, tool/check_patch_markers.sh
#                      - each vendored fork keeps its upstream's licence and policy
#                        files byte for byte and opens its README with the fork
#                        banner, tool/check_fork_notices.sh against
#                        tool/fork_notices.tsv
#                      - NOTICES equals what `make notices` writes now, and every
#                        crate the release compiles is under a licence of
#                        tool/notices/notices.toml (the two prerequisites below)
#                      - loops over document-scale collections poll for a cancel,
#                        tool/check_cancel_polls.sh
#                      - no engine call reads a whole stream, file or page into
#                        one buffer unless it is a table by nature or no lane
#                        reaches it, tool/check_whole_buffers.sh
#                      - no image codec the API never accepts (TIFF) in a
#                        shipped engine's dependency graph,
#                        tool/check_codec_deps.sh
#                      - no internal task or decision id in a comment, doc or test
#                        name that ships, tool/check_internal_ids.sh
#                      - no dart:io in tests (fixtures are imported Dart
#                        source, so VM and browser consume identical
#                        bytes; exempt: the hybrid asset server, native
#                        process-death tests, and the VM-only
#                        source-parity guards that read repo source)
#                      - no byte-grep content assertions (content claims
#                        go through extract/search/render; %PDF- / ZIP
#                        magic / encrypted-leak checks pass, and a
#                        deliberate raw-bytes check carries an inline
#                        `bytegrep-exempt` marker with its reason; the
#                        builder battery is exempt wholesale — emitted
#                        PDF syntax IS its subject)

# Bare `dart`, NOT `dart run`. `dart run` fires every build hook in the
# dependency graph before the script starts, so generating 13 pure-Dart
# fixtures would first compile the native engine (fat-LTO cdylib, minutes)
# in every target that depends on `fixtures` — including `analyze` and the
# browser rows, which never load it. generate_fixtures.dart imports only
# dart:* + crypto + the catalog. The consumer hook path loses no coverage:
# `dart test` in test-unit / test-ops-native runs the hook on every PR.
# The explicit `pub get` replaces the implicit resolve `dart run` did, so a
# fresh clone still works; with an up-to-date lockfile it is a no-op.
# Do not put `run` back "for consistency".
fixtures:
	@$(DART) pub get --no-example >/dev/null
	$(DART) tool/generate_fixtures.dart

# Two static guards. Guard 1: tests run identically on VM and browser, so no
# dart:io; a test that genuinely needs it carries an 'io-exempt: <reason>'
# comment. Guard 2: content claims go through extract/search/render. Its
# exclusions are always-fine idioms (sublist(0, 5) is the %PDF magic check,
# isNot(contains ...)), not per-file opt-outs, so they stay positional;
# bytegrep-exempt is the per-line opt-out, and pdf_builder_battery is excluded
# whole rather than marked 15 times.
test-guards: check-notices check-licenses check-advisories
	@$(DART) test $(TIMEOUT) test/guards -p vm --concurrency=1
	@bash tool/ci_tool.sh tool/check_changelog_shape.sh
	@bash tool/ci_tool.sh tool/ci/check_tracked.sh
	@./tool/check_migration.sh
	@DART="$(DART)" FLUTTER="$(FLUTTER)" ./tool/check_migration_snippets.sh
	@./tool/check_fork_tests.sh
	@./tool/check_patch_markers.sh
	@./tool/check_fork_notices.sh
	@./tool/check_cancel_polls.sh
	@./tool/check_whole_buffers.sh
	@./tool/check_codec_deps.sh
	@./tool/check_internal_ids.sh
	@DART="$(DART)" ./tool/check_test_teardown.sh
	@./tool/check_device_fonts.sh
	@bash tool/ci/check_fork_tests_test.sh
	@bash tool/ci/inputs_changed_test.sh
	@bash tool/ci/floor_tree_test.sh
	@bash tool/ci/release_assets_test.sh
	@bash tool/ci/sizes_inputs_test.sh
	@bash tool/ci/merge_sizes_test.sh
	@bash tool/ci/notices_fetch_test.sh
	@bash tool/ci/keep_alive_test.sh
	@bad=$$(for f in $$(grep -rln "dart:io" test/ --include="*.dart"); do \
	  grep -q "io-exempt:" "$$f" || echo "$$f"; \
	done); \
	if [ -n "$$bad" ]; then \
	  echo "dart:io in a test. Tests run identically on VM and browser;"; \
	  echo "fixtures are imported Dart source, never file I/O. A test that"; \
	  echo "legitimately needs dart:io carries an 'io-exempt:' comment with"; \
	  echo "the reason. Missing it:"; \
	  echo "$$bad"; exit 1; fi
	@bad=$$(grep -rn "String.fromCharCodes" test/ops/ --include="*.dart" \
	  | grep -v "sublist(0, 5)" | grep -v "isNot(contains" | grep -v "bytegrep-exempt" \
	  | grep -v "pdf_builder_battery.dart" || true); \
	if [ -n "$$bad" ]; then \
	  echo "byte-grep content assertion: content claims go through"; \
	  echo "extract/search/render, or carry a bytegrep-exempt marker"; \
	  echo "with the reason:"; \
	  echo "$$bad"; exit 1; fi
	@bad=""; \
	for f in $$(find test -name "*_battery.dart"); do \
	  base=$$(basename "$$f"); \
	  grep -q "$$base" test/ops/runners/*_runner_test.dart || bad="$$bad$$f (imported by no runner — it runs nowhere)\n"; \
	done; \
	if [ -n "$$bad" ]; then \
	  echo "battery/runner completeness violation:"; \
	  printf "$$bad"; exit 1; fi
	@bad=$$(grep -rnE "SystemTime::now|Instant::now|format_pdf_date_utc" vendor/pdf_oxide/src/host \
	  --include="*.rs" | grep -v "^vendor/pdf_oxide/src/host/native/" \
	  | grep -v "^vendor/pdf_oxide/src/host/engine_proofs/" || true); \
	if [ -n "$$bad" ]; then \
	  echo "clock read in host code that runs on wasm32, where it panics"; \
	  echo "('unreachable'): take the time from the Dart request instead:"; \
	  echo "$$bad"; exit 1; fi

# make notices         Write NOTICES, the licence notices of the code the release
#                      is built from, in Flutter's licence file format (an app's
#                      licence page shows it). Input: tool/notices/notices.toml,
#                      the lockfile, build.json, RUST_VERSION. Run it after a
#                      lockfile, toolchain, font or notices.toml change.
# make check-notices   Fails when NOTICES differs from what `make notices` writes.
# make check-licenses  cargo-deny over the allowlist of notices.toml, for the
#                      release's crates and targets.
notices:
	@python3 -I tool/notices/generate.py write

check-notices:
	@python3 -I tool/notices/generate.py check

check-licenses:
	@python3 -I tool/notices/generate.py deny

check-advisories:
	@python3 -I tool/notices/generate.py advisories

# ═══════════════════════════════════════════════════════════════════
# § 3 — Build (dev iteration)
# ═══════════════════════════════════════════════════════════════════
#
# make build          Both native + WASM.
# make build-native   Native binary for current host.
# make build-wasm     WASM + JS glue.

build: build-native build-wasm

# Triggers the build hook to compile the native binary for the
# current host. Runs a non-existent test name so dart test starts
# (invoking the hook) but no actual test executes. A missing test
# match and a build-hook compile failure both exit non-zero and the
# tee pipe masks the code, so gate on the tooling's failure markers:
# a broken native build must not pass silently.
build-native:
	@tmp=$$(mktemp); \
	$(DART) test test/ops/runners/native_runner_test.dart --concurrency=1 --name='DOES_NOT_EXIST' 2>&1 | tee "$$tmp" || true; \
	if grep -qE 'Building assets for package .* failed|returned with exit code|could not compile' "$$tmp"; then \
		rm -f "$$tmp"; echo "build-native: native build hook failed (see output above)"; exit 1; \
	fi; \
	rm -f "$$tmp"

build-wasm:
	$(DART) tool/compile.dart wasm

# make build-wasm-asyncify   The Asyncify twin of the wasm (web_assets/
#                            pdf_manipulator_engine_asyncify_bg.<n>.wasm and its entry in
#                            pdf_manipulator_engine_manifest.json), from the normal one.
build-wasm-asyncify:
	$(DART) tool/compile.dart wasm-asyncify

# The wasm the web tests load: the normal module's first part stands for its
# parts and the manifest, which one cut writes together. A file target, so it
# rebuilds exactly when an engine input is newer: every Rust source and
# manifest of the engine crate and under vendor/ (the build output dirs
# excluded), the wasm feature list in build.json, and the Dart that drives the
# compile and the cut. `make build-wasm` forces a rebuild; the web test targets
# depend on this file, never on the phony target. CI keys its cache of the
# modules on these inputs (test/guards/web_module_key_test.dart).
WASM_OUT := web_assets/pdf_manipulator_engine_bg.0.wasm
WASM_INPUTS := $(shell find engine vendor \( -name target -o -name .git \) -prune -o \
		-type f \( -name '*.rs' -o -name Cargo.toml -o -name Cargo.lock \) -print) \
	build.json tool/compile.dart \
	$(wildcard lib/src/hook/*.dart lib/src/keep/*.dart)
ASYNCIFY_INPUTS := lib/src/hook/asyncify_list.dart vendor/pdf_oxide/bindgen_runner/src/main.rs

# A CI row's cache may have restored the modules. A restored file keeps the
# time it was saved at, so it looks older than the checkout: it is taken as
# built on an exact key hit alone, and with every part there and whole.
ifeq ($(CI) $(ARTIFACT_CACHE_CACHE_HIT),true true)
ifneq ($(filter whole,$(shell $(DART) tool/compile.dart web-whole)),)
WASM_INPUTS :=
ASYNCIFY_INPUTS :=
endif
endif

# The bundled faces a web engine fetches beside its worker, copies of the files
# the native engine compiles in. An order-only prerequisite of the wasm: the
# web test targets get them, and they never make the wasm rebuild.
WEB_FACES := $(patsubst vendor/pdf_oxide/src/compliance/fonts/%,web_assets/fonts/%,$(wildcard vendor/pdf_oxide/src/compliance/fonts/*.face))

web_assets/fonts/%.face: vendor/pdf_oxide/src/compliance/fonts/%.face
	@mkdir -p web_assets/fonts
	@cp $< $@

web-module-inputs:
	@printf '%s\n' $(WASM_INPUTS) $(ASYNCIFY_INPUTS)

$(WASM_OUT): $(WASM_INPUTS) | $(WEB_FACES)
	$(DART) tool/compile.dart wasm

# The Asyncify wasm is a function of the normal one and of the instrumentation
# code, so it rebuilds when either is newer.
ASYNCIFY_OUT := web_assets/pdf_manipulator_engine_asyncify_bg.0.wasm

# Every read of the Asyncify mode unwinds and rewinds the engine's stack, so
# its tests need more of the local one-second budget than the other modes;
# CI's 30x already absorbs it.
ASYNCIFY_TIMEOUT := $(if $(CI),--timeout=30x,--timeout=5x)

$(ASYNCIFY_OUT): $(WASM_OUT) $(ASYNCIFY_INPUTS)
	$(DART) tool/compile.dart wasm-asyncify

# ═══════════════════════════════════════════════════════════════════
# § 4 — Compile (release pipeline — one target per CI job)
# ═══════════════════════════════════════════════════════════════════
#
# make accept ROW=<row>  A user's build of one row from the pub archive of this
#                        tree, with no Rust: every release file it asks for must
#                        be downloaded. Rows: android, ios, ios-sim, macos,
#                        linux, windows, dart, web. ARCHIVE=<tar.gz> takes an
#                        archive already made, WORK=<dir> (empty or new) keeps the
#                        build, RECEIPTS=<dir> takes the receipts,
#                        RELEASE_DIR=<dir> serves <dir> as the release.
#                        The header of tool/accept.dart has the rest.
#
# make compile-macos     macOS arm64 + x64.
# make compile-ios       iOS device + simulators.
# make compile-android   Android arm64, arm, x64.
# make compile-linux     Linux x64 + arm64, linked by zig against the glibc floor
#                        of tool/versions.env; needs `bash tool/zig/install.sh`
#                        (CI installs it itself).
# make check-linux-glibc RELEASE=<dir>
#                        Fails when a linux-*.so of <dir> needs a newer glibc than
#                        README.md states. The release runs it before it uploads.
# make check-linux-unwind
#                        On a Linux host: an engine built the release's way
#                        survives a panic, the proof of zig's unwinder. Run it
#                        when zig, cargo-zigbuild or the Rust pin changes.
# make compile-windows   Windows x64 + arm64.
# make compile-wasm      WASM + JS glue.
# make compile-natives   All native targets the host can build.

# On CI the compile rows write their outputs where the release does.
ifdef CI
compile-macos compile-ios compile-android compile-linux compile-windows compile-wasm: export COMPILE_OUTPUT_DIR ?= out
endif

# --packages runs the script without the package's build hook, which would
# compile the engine in a source checkout.
ACCEPT = $(DART) --packages=.dart_tool/package_config.json tool/accept.dart

accept:
	@test -n "$(ROW)" || { echo "usage: make accept ROW=<row>"; exit 64; }
	$(DART) pub get --no-example
	$(ACCEPT) run $(ROW) \
	  $(if $(ARCHIVE),--archive=$(ARCHIVE)) $(if $(WORK),--work=$(WORK)) \
	  $(if $(RECEIPTS),--receipts=$(RECEIPTS)) \
	  $(if $(RELEASE_DIR),--release-dir=$(RELEASE_DIR))

# ARCH=arm64 or ARCH=x64 compiles one architecture, for the rows of a pull
# request: a cold compile of both does not fit one row on a slow hosted Mac.
# Without it both are compiled, as the release does.
compile-macos:
	$(DART) tool/compile.dart macos $(ARCH)

compile-ios:
	$(DART) tool/compile.dart ios

compile-android:
	$(DART) tool/compile.dart android

compile-linux:
	$(DART) tool/compile.dart linux

check-linux-glibc:
	bash tool/ci/release_check_glibc.sh $(or $(RELEASE),release)

check-linux-unwind:
	DART="$(DART)" bash tool/linux_unwind/check.sh

compile-windows:
	$(DART) tool/compile.dart windows

compile-wasm: build-wasm

compile-natives:
	$(DART) tool/compile.dart native

# ═══════════════════════════════════════════════════════════════════
# § 5 — Test
# ═══════════════════════════════════════════════════════════════════
#
# make test              Unit + all ops (native + 4 web modes) + the memory wall.
# make test-pkg-native   Unit + native ops only (CI fast gate).
# make test-unit         Every test/ folder but ops/, fixtures/ and guards/ (VM).
# make test-ops          All 5 ops runners.
# make test-ops-native   Ops: native FFI.
# make test-ops-web      Ops: all 4 web modes.
# make test-ops-opfs     Ops: web OPFS.
# make test-ops-jspi     Ops: web JSPI.
# make test-ops-atomics  Ops: web Atomics.
# make test-ops-asyncify Ops: web Asyncify (builds the Asyncify wasm first).
# make test-rust         Rust tests of the three vendored crates (cargo-nextest).
# make test-memory       The memory wall (tool/memprobe), release build.
# make test-fuel         The cancel fuel wall (tool/fuelprobe).

test: fixtures test-unit test-ops test-memory

test-pkg-native: fixtures test-unit test-ops-native

# The folders are derived, never listed: a new test/ folder runs here the
# day it lands. ops/ runs through its own runners; fixtures/ is data.
UNIT_TEST_DIRS := $(filter-out test/ops/ test/fixtures/ test/guards/,$(sort $(wildcard test/*/)))

test-unit:
	@echo "=== Unit: $(UNIT_TEST_DIRS) ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(DART) test $(TIMEOUT) $(UNIT_TEST_DIRS) -p vm --concurrency=1 --file-reporter json:$(TEST_RESULTS_DIR)/unit.json

test-ops: fixtures test-ops-native test-ops-web

# veraPDF is installed once into target/verapdf (Java needed). On CI the
# installer runs by itself; a dev machine gets the exact command instead of a
# surprise download. A shell fragment: it ends in a semicolon.
define ensure_verapdf
. tool/versions.env; [ -x "target/verapdf/$$VERAPDF_VERSION/verapdf" ] || { \
	if [ -n "$$CI" ]; then bash tool/audit/install_verapdf.sh; \
	else echo "Error: veraPDF $$VERAPDF_VERSION not found. Run: bash tool/audit/install_verapdf.sh"; exit 1; fi; };
endef

# The PDFium witness is a virtualenv under target/pdfium (pypdfium2 pinned in
# tool/versions.env), installed by tool/audit/install_pdfium.sh like veraPDF.
define ensure_pdfium
. tool/versions.env; [ -x "target/pdfium/$$PYPDFIUM2_VERSION/bin/python" ] || { \
	if [ -n "$$CI" ]; then bash tool/audit/install_pdfium.sh; \
	else echo "Error: pypdfium2 $$PYPDFIUM2_VERSION not found. Run: bash tool/audit/install_pdfium.sh"; exit 1; fi; };
endef

# The veraPDF test corpus is fetched once into target/verapdf-corpus/<commit>
# (pinned in tool/versions.env) by tool/audit/fetch_corpus.sh; CI fetches it,
# a dev machine gets the command.
define ensure_corpus
. tool/versions.env; [ -d "target/verapdf-corpus/$$VERAPDF_CORPUS_COMMIT/PDF_A-1b" ] || { \
	if [ -n "$$CI" ]; then bash tool/audit/fetch_corpus.sh; \
	else echo "Error: the veraPDF corpus is not fetched. Run: bash tool/audit/fetch_corpus.sh"; exit 1; fi; };
endef

# The tools the gate's selected sections declare, in the shell variable
# $$needs (one per line): each is checked on PATH, and CI installs what is
# missing. veraPDF, PDFium and the corpus are not on PATH and have their own
# fragments.
define ensure_audit_tools
for tool in $$needs; do \
	[ "$$tool" = verapdf ] && continue; \
	[ "$$tool" = pdfium ] && continue; \
	[ "$$tool" = corpus ] && continue; \
	if ! command -v $$tool >/dev/null 2>&1; then \
		if [ -n "$$CI" ]; then bash tool/audit/install_tools.sh; \
		else echo "Error: $$tool not found. Run: bash tool/audit/install_tools.sh"; exit 1; fi; \
	fi; \
done;
endef

# make test-audit [ONLY=redact,pdfa]
#                   Outside checks (qpdf, poppler-utils, openssl, veraPDF,
#                   PDFium through pypdfium2 in target/pdfium, the veraPDF
#                   test corpus in target/verapdf-corpus) over
#                   every case the tables in tool/audit/tables list, in
#                   sections. ONLY runs the named sections. The gate says which
#                   tools the selected sections need (`gate.dart --needs`); a
#                   section that needs verapdf (pinned in tool/versions.env)
#                   needs Java.
test-audit: fixtures
	@needs=$$($(DART) run tool/audit/gate.dart --needs $(if $(ONLY),--only $(ONLY))) || exit 1; \
	$(ensure_audit_tools) \
	case " $$(echo $$needs) " in *" verapdf "*) $(ensure_verapdf) esac; \
	case " $$(echo $$needs) " in *" pdfium "*) $(ensure_pdfium) esac; \
	case " $$(echo $$needs) " in *" corpus "*) $(ensure_corpus) esac; \
	. tool/versions.env; VERAPDF="$(CURDIR)/target/verapdf/$$VERAPDF_VERSION/verapdf" PDFIUM_PYTHON="$(CURDIR)/target/pdfium/$$PYPDFIUM2_VERSION/bin/python" VERAPDF_CORPUS="$(CURDIR)/target/verapdf-corpus/$$VERAPDF_CORPUS_COMMIT" $(DART) run tool/audit/gate.dart $(if $(ONLY),--only $(ONLY))

# Memory wall probe (tool/memprobe): release only — debug builds hold
# far more and would measure the profiler, not the engine. The probe's own
# tests run first: they prove its temp folder is removed however a run ends.
# The probes' Cargo.lock files are committed (.gitignore re-includes them) and
# every build is --locked, so a run measures the same
# crates on every machine and every day. A guard holds each crate a probe
# shares with the engine at the engine's version: the probe builds what the
# engine ships.
# Both probes build the engine on RUST_VERSION, the toolchain consumers get,
# never on whatever cargo is the machine's default: a newer compiler builds a
# different engine, which measured up to 9% more fuel on text ops.
test-memory:
	@bash -c '. tool/versions.env && source tool/build_lib.sh && ensure_toolchain "$$RUST_VERSION"'
	. tool/versions.env; CARGO_TARGET_DIR="$(CURDIR)/target/memprobe" rustup run "$$RUST_VERSION" cargo test --release --locked --manifest-path tool/memprobe/Cargo.toml
	. tool/versions.env; CARGO_TARGET_DIR="$(CURDIR)/target/memprobe" rustup run "$$RUST_VERSION" cargo run --release --locked --manifest-path tool/memprobe/Cargo.toml

# Cancel fuel wall (tool/fuelprobe): every engine op runs in wasmtime with fuel
# metering on a fixture of at least 10^9 units of work, and the work between
# two polls of its cancel check stays under MAX_GAP. wasm32-wasip1 builds the
# guest, the engine, on the engine's toolchain; the host binary runs it, built
# on its own toolchain (FUELPROBE_HOST_RUST_VERSION in tool/versions.env),
# since the wasmtime it embeds needs a newer Rust than the engine's floor.
test-fuel:
	@bash -c '. tool/versions.env && source tool/build_lib.sh && ensure_toolchain "$$RUST_VERSION" && rustup target add --toolchain "$$RUST_VERSION" wasm32-wasip1 >/dev/null'
	. tool/versions.env; CARGO_TARGET_DIR="$(CURDIR)/target/fuelprobe-guest" rustup run "$$RUST_VERSION" cargo build --release --locked --target wasm32-wasip1 --manifest-path tool/fuelprobe/guest/Cargo.toml
	@bash -c '. tool/versions.env && source tool/build_lib.sh && ensure_toolchain "$$FUELPROBE_HOST_RUST_VERSION"'
	. tool/versions.env; CARGO_TARGET_DIR="$(CURDIR)/target/fuelprobe-host" rustup run "$$FUELPROBE_HOST_RUST_VERSION" cargo test --release --locked --manifest-path tool/fuelprobe/host/Cargo.toml
	@{ lscpu 2>/dev/null | grep -m1 'Model name' || sysctl -n machdep.cpu.brand_string 2>/dev/null || true; } | sed 's/^/cpu: /'
	. tool/versions.env; host=$$(rustup run "$$RUST_VERSION" rustc -vV | sed -n 's/^host: //p'); \
	CARGO_TARGET_DIR="$(CURDIR)/target/fuelprobe-host" rustup run "$$FUELPROBE_HOST_RUST_VERSION" cargo run --release --locked --manifest-path tool/fuelprobe/host/Cargo.toml -- \
		"$(CURDIR)/target/fuelprobe-guest/wasm32-wasip1/release/fuelprobe-guest.wasm" \
		tool/fuelprobe/totals.tsv "$(CURDIR)/target/fuelprobe-totals.tsv" "$$host" "$$RUST_VERSION" $(FUEL_WRITE)

# The committed totals (tool/fuelprobe/totals.tsv) are written on CI's host
# triple only, x86_64-unknown-linux-gnu, where a run must match them exactly.
# fuel-totals       rewrites them from a run here; refused on any other triple.
# fuel-totals-from-ci RUN=<id>  takes them from CI's fuel job of that run, which
#                   uploads what it measured as the artifact fuel-totals.
# fuel-anchor       sets every anchor to its total; the release does it.
# Commit the file with the change that moved the engine's work.
fuel-totals:
	@$(MAKE) --no-print-directory test-fuel FUEL_WRITE=--write

fuel-totals-from-ci:
	@test -n "$(RUN)" || { echo "usage: make fuel-totals-from-ci RUN=<run id>"; exit 2; }
	@rm -rf "$(CURDIR)/target/fuel-ci" && mkdir -p "$(CURDIR)/target/fuel-ci"
	gh run download "$(RUN)" -R whuppi/pdf_manipulator -n fuel-totals -D "$(CURDIR)/target/fuel-ci"
	@grep -qx '# host: x86_64-unknown-linux-gnu' "$(CURDIR)/target/fuel-ci/fuelprobe-totals.tsv" || { echo "the artifact was not measured on x86_64-unknown-linux-gnu"; exit 1; }
	cp "$(CURDIR)/target/fuel-ci/fuelprobe-totals.tsv" tool/fuelprobe/totals.tsv
	@git diff --stat tool/fuelprobe/totals.tsv

fuel-anchor:
	. tool/versions.env; CARGO_TARGET_DIR="$(CURDIR)/target/fuelprobe-host" rustup run "$$FUELPROBE_HOST_RUST_VERSION" cargo run --release --locked --manifest-path tool/fuelprobe/host/Cargo.toml -- --set-anchors tool/fuelprobe/totals.tsv

test-ops-native:
	@echo "=== Ops: Native ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(DART) test $(TIMEOUT) test/ops/runners/native_runner_test.dart --concurrency=1 --file-reporter json:$(TEST_RESULTS_DIR)/ops-native.json

# The test runner started by its library, not by `dart test`: dartdev runs this
# package's native build hook before it reads any argument, which compiles the
# host engine no browser test loads (minutes on a cold row). Every `-p chrome`
# run goes through this; test/guards/web_test_runner_test.dart refuses `dart
# test` there and a test package that no longer has the library. Needs
# .dart_tool/package_config.json, which `fixtures` (a prerequisite of every web
# target) writes with `pub get`.
TEST_NO_HOOK = $(DART) --packages=.dart_tool/package_config.json package:test/src/executable.dart

# Each web mode runs its browser tests, then removes what killed browser
# launches left behind on any OS (tool/clean_browser_leftovers.dart: never
# while a Chrome runs). The command is an argument, so it holds no comma.
define run_browser_tests
	@$(FOLLOW_PHONE_LOG) $(1); rc=$$?; $(END_PHONE_LOG) \
	$(DART) tool/clean_browser_leftovers.dart; exit $$rc
endef

# BROWSER picks the browser the web targets run in: chrome (the default),
# firefox, safari on a Mac, or iphone-safari with an iOS simulator booted.
# VERSION=floor is the oldest release the support table claims for BROWSER.
# FIREFOX_EXECUTABLE names a Firefox that is not installed in the usual place.
BROWSER ?= chrome
VERSION ?= newest
# The modes each browser runs, per release: at its floor a browser lacks JSPI,
# and Chrome also the file handles OPFS mode needs. A listed mode that cannot
# start fails.
WEB_MODES_newest := opfs jspi atomics asyncify
WEB_MODES_floor_chrome := atomics asyncify
WEB_MODES_floor_firefox := opfs atomics asyncify
# Asyncify is not run on iPhone Safari 15.5: it fails there, its engine calls
# ending in a stack overflow a few seconds into the suite.
WEB_MODES_floor_iphone-safari := opfs atomics
# iOS 26: what a page gets there by default. Asyncify swapped the small runner
# to a standstill on its page, and the newest and the floor iPhone rows run it.
WEB_MODES_previous_iphone-safari := opfs atomics
WEB_MODES ?= $(if $(filter newest,$(VERSION)),$(or $(WEB_MODES_newest_$(BROWSER)),$(WEB_MODES_newest)),$(WEB_MODES_$(VERSION)_$(BROWSER)))
# The `-coi` platforms of Firefox, Safari and the iPhone run tool/coi_*.sh (on
# PATH, with whuppi/ci's phone_browser.sh), and FIREFOX_EXECUTABLE would override
# that program: it names the Firefox the wrapper starts instead.
BROWSER_TOOLS = $(CURDIR)/tool$(if $(filter iphone-safari,$(BROWSER)),:$$(bash tool/ci_tool.sh --root)/tool)
# What the phone's browser program says of each try to open the page, and of the
# page's connection, shows as it happens: tool/phone_open.sh writes it to
# PHONE_LOG, which is followed while the tests run.
PHONE_LOG = $(CURDIR)/$(TEST_RESULTS_DIR)/phone-open.log
ifeq ($(BROWSER),iphone-safari)
PHONE_ENV = PHONE_LOG="$(PHONE_LOG)"
FOLLOW_PHONE_LOG = : >"$(PHONE_LOG)"; tail -n 0 -f "$(PHONE_LOG)" & follow=$$!;
END_PHONE_LOG = kill $$follow;
endif
BROWSER_ENV = env PATH="$(BROWSER_TOOLS):$$PATH" $(PHONE_ENV)
COI_ENV = env -u FIREFOX_EXECUTABLE PATH="$(BROWSER_TOOLS):$$PATH" $(PHONE_ENV) \
	$(if $(filter firefox,$(BROWSER)),COI_BROWSER="$$FIREFOX_EXECUTABLE")

# Each browser run ends within WEB_LIMIT seconds, or fails: the tests' own
# timeouts are timers of the page, which a suspended page never runs.
# TEST_ARGS passes more arguments to the runner, such as a name filter.
WEB_LIMIT ?= 1800
TEST_ARGS ?=

test-ops-web: fixtures
ifneq ($(filter opfs,$(WEB_MODES)),)
test-ops-web: test-ops-opfs
endif
ifneq ($(filter jspi,$(WEB_MODES)),)
test-ops-web: test-ops-jspi
endif
ifneq ($(filter atomics,$(WEB_MODES)),)
test-ops-web: test-ops-atomics
endif
ifneq ($(filter asyncify,$(WEB_MODES)),)
test-ops-web: test-ops-asyncify
endif

test-ops-opfs: $(WASM_OUT)
	@echo "=== Ops: Web OPFS ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_opfs_runner_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-opfs.json)

test-ops-jspi: $(WASM_OUT)
	@echo "=== Ops: Web JSPI ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_jspi_runner_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-jspi.json)

test-ops-atomics: $(WASM_OUT)
	@echo "=== Ops: Web Atomics ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(COI_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_atomics_runner_test.dart -p $(BROWSER)-coi --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-atomics.json)

test-ops-asyncify: $(ASYNCIFY_OUT)
	@echo "=== Ops: Web Asyncify ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(ASYNCIFY_TIMEOUT) test/ops/runners/web_asyncify_runner_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-asyncify.json)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_auto_mode_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-auto-mode.json)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_content_policy_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-content-policy.json)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(BROWSER_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_insecure_page_test.dart -p $(BROWSER) --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-insecure-page.json)
	$(call run_browser_tests,bash tool/bounded_run.sh $(WEB_LIMIT) $(COI_ENV) $(TEST_NO_HOOK) $(TIMEOUT) test/ops/runners/web_auto_mode_test.dart -p $(BROWSER)-coi --concurrency=1 $(TEST_ARGS) --file-reporter json:$(TEST_RESULTS_DIR)/ops-auto-mode-coi.json)

# Keep guarantee verifier: core-only build must drop the heavy modules
# (symbols absent, size under ceiling) and excluded ops must answer the
# typed not-enabled error. SHAKE_AUDIT_WASM=1 is the full release measurement:
# it adds the wasm core + the opt-level-z `build: size` column (native + wasm)
# that feed the README size table.
shake-audit:
	DART="$(DART)" bash tool/shake_audit.sh
	@$(DART) tool/verify_readme_sizes.dart

# Asserts every size number in README.md matches measured reality (the
# shake-audit record + the wasm artifact). Run after shake-audit.
verify-readme-sizes:
	@$(DART) tool/verify_readme_sizes.dart

# The size gate: every engine the README quotes, built and measured, the
# core ceiling and the symbol checks included, then each README number read
# in its own place, with no number left unmeasured. One machine, in order.
sizes-gate: $(WASM_OUT) $(ASYNCIFY_OUT)
	SHAKE_AUDIT_WASM=1 SHAKE_AUDIT_CAPS=1 DART="$(DART)" bash tool/shake_audit.sh
	@$(DART) tool/verify_readme_sizes.dart --strict

# The same gate in parts, as CI's Sizes workflow runs it on parallel runners:
# `make sizes-part-<part>` measures one part into tool/.shake_sizes.json
# (guarantee, size-full, size-core, wasm, cap-render, cap-signatures,
# cap-pdfa, cap-extract, cap-office); the workflow merges the records and
# runs `make sizes-verify`, the strict README check.
sizes-part-wasm: $(WASM_OUT) $(ASYNCIFY_OUT)
	SHAKE_AUDIT_PART=wasm DART="$(DART)" bash tool/shake_audit.sh

sizes-part-%:
	SHAKE_AUDIT_PART=$* DART="$(DART)" bash tool/shake_audit.sh

sizes-verify:
	@$(DART) tool/verify_readme_sizes.dart --strict

# The pub archive must carry everything a consumer source build needs —
# pub's filtering honors vendored .gitignore files even for tracked paths.
verify-tarball:
	@$(DART) run tool/verify_tarball.dart

# make archive        The archive pub would upload, held to tool/archive.tsv; with
#                     ARCHIVE_OUT=<file> the release keeps and uploads that file.
# make archive-write  Writes the size row of that table from a fresh archive.
archive:
	@DART="$(DART)" bash tool/ci_tool.sh tool/check_archive.sh

archive-write:
	@DART="$(DART)" bash tool/ci_tool.sh tool/check_archive.sh --write-size

# Compression benchmark against pdf_document; downloads its corpus on first
# run. Not part of `make check`. Narrow it with BENCH_ARGS="--only id,id".
bench:
	@cd tool/bench && $(DART) pub get && $(DART) run bin/bench.dart $(BENCH_ARGS)

# `make bench`, then fail when pdf_document produced a smaller file than ours
# at the same or better quality, or our output lost pages, text or (lossless) pixels. Read by bench.yml.
bench-gate: bench
	@cd tool/bench && $(DART) run bin/gate.dart

# Rust unit + integration tests for the three vendored crates. Most of the
# engine's tests sit behind features we don't ship (ml / ocr / fips /
# python / wasm), which need ONNX / pdfium / Python / a wasm target and
# can't run natively here. pdf_oxide reuses build.json's native feature
# set — the SAME source the build and analyze read — plus test-support,
# so a feature added to build.json is tested automatically; office_oxide
# tiny_skia (with its path crate) and ttf_parser run default.
#
# Debug symbols dominate Rust test-binary size — a stock CI runner can't hold
# the full-debug build of both crates' test suites even after the free-disk
# capability runs (see the rust job in ci.yml). Strip debuginfo + the
# incremental cache for the test build: every test still compiles and runs
# identically; only interactive backtraces lose symbol names (CI prints the
# assertion output regardless).
test-rust-run: export CARGO_INCREMENTAL := 0
test-rust-run: export CARGO_PROFILE_DEV_DEBUG := 0
test-rust-run: export CARGO_PROFILE_TEST_DEBUG := 0
# The proofs crunch 64 MiB fixtures: at opt-level 0 the suite measures rustc,
# not the engine. Debug assertions and overflow checks stay on, since they
# follow debug-assertions and not opt-level.
test-rust-run: export CARGO_PROFILE_DEV_OPT_LEVEL := 1
test-rust-run: export CARGO_PROFILE_TEST_OPT_LEVEL := 1
# public-api + cjk-form-fonts are test-only: shipped builds (build.json
# feature lists) exclude the crate's own wasm/C API surfaces and the
# embedded fallback fonts, but the upstream test suites cover both (the
# CJK flatten tests are self-gated and silently SKIP without the feature),
# so tests compile and run WITH them.
#
# cargo-nextest runs every test as its own process across all cores.
# `cargo test` runs pdf_oxide's ~330 test binaries one after another (most
# hold a handful of tests), so the machine idles — measured 5 min vs 1.8 min
# for the same 9,078 tests. nextest skips doctests, so `cargo test --doc`
# runs beside it: same set, nothing lost. Required, never optional — a
# silent fallback to `cargo test` would make "the suite passed" mean two
# different things on two machines. CI-installed the same way GTK is (see
# ensure_gtk): pinned + sha256-verified through whuppi/ci's fetch_verified.sh; a dev
# machine gets the exact install command instead of a surprise download.
# (mold was tried for the ~330 links and measured no gain — the build half
# is rustc-bound on the runner's cores, not link-bound. Don't re-add it
# without a measurement.)
define ensure_nextest
	@$(CARGO) nextest --version >/dev/null 2>&1 || { \
		if [ -n "$$CI" ] && [ "$$(uname -s)" = Linux ] && [ "$$(uname -m)" = x86_64 ]; then \
			. tool/versions.env; \
			bash tool/ci_tool.sh tool/fetch_verified.sh \
			  "https://github.com/nextest-rs/nextest/releases/download/cargo-nextest-$$NEXTEST_VERSION/cargo-nextest-$$NEXTEST_VERSION-x86_64-unknown-linux-gnu.tar.gz" \
			  "$$NEXTEST_SHA256_LINUX_X64" /tmp/nextest.tar.gz && \
			tar -xzf /tmp/nextest.tar.gz -C "$$HOME/.cargo/bin" cargo-nextest; \
		else echo "Error: cargo-nextest not found. Run: cargo install cargo-nextest --locked"; exit 1; fi; }
endef

# make test-rust  The suites below (test-rust-run), then prune-target, pass or
#                 fail, so the target dirs stay bounded.
test-rust:
	@$(MAKE) --no-print-directory test-rust-run; rc=$$?; \
	$(MAKE) --no-print-directory prune-target; exit $$rc

# make test-keep-set KEEP=<id>  The engine's tests on one trimmed build: the
#                 keep-sets of tool/keep_rows.tsv, `core` by default. Ends with
#                 prune-target, pass or fail.
KEEP ?= core
test-keep-set:
	@$(MAKE) --no-print-directory test-keep-set-run; rc=$$?; \
	$(MAKE) --no-print-directory prune-target; exit $$rc

test-keep-set-run: export CARGO_INCREMENTAL := 0
test-keep-set-run: export CARGO_PROFILE_DEV_DEBUG := 0
test-keep-set-run: export CARGO_PROFILE_TEST_DEBUG := 0
test-keep-set-run: export CARGO_PROFILE_DEV_OPT_LEVEL := 1
test-keep-set-run: export CARGO_PROFILE_TEST_OPT_LEVEL := 1
test-keep-set-run:
	$(ensure_nextest)
	@DART="$(DART)" CARGO="$(CARGO)" NEXTEST_ARGS="$(NEXTEST_PROFILE)" bash tool/test_keep_set.sh "$(KEEP)"

test-rust-run:
	$(ensure_nextest)
	@echo "=== Rust: pdf_oxide ==="
	$(CARGO) nextest run --no-fail-fast --config-file tool/nextest.toml $(NEXTEST_PROFILE) --manifest-path vendor/pdf_oxide/Cargo.toml \
	  --features "$$($(DART) tool/compile.dart --features native),test-support,public-api,cjk-form-fonts,pdfa"
	$(CARGO) test --doc --manifest-path vendor/pdf_oxide/Cargo.toml \
	  --features "$$($(DART) tool/compile.dart --features native),test-support,public-api,cjk-form-fonts,pdfa"
	@echo "=== Rust: pdf_oxide without rendering (what a trimmed build refuses) ==="
	$(CARGO) test --lib --manifest-path vendor/pdf_oxide/Cargo.toml \
	  --no-default-features --features icc,legacy-crypto,native-bridge redact_refusal
	@echo "=== Rust: office_oxide ==="
	$(CARGO) nextest run --no-fail-fast --config-file tool/nextest.toml $(NEXTEST_PROFILE) --manifest-path vendor/office_oxide/Cargo.toml
	$(CARGO) test --doc --manifest-path vendor/office_oxide/Cargo.toml
	@echo "=== Rust: tiny_skia ==="
	$(CARGO) nextest run --no-fail-fast --config-file tool/nextest.toml $(NEXTEST_PROFILE) --workspace --manifest-path vendor/tiny_skia/Cargo.toml
	$(CARGO) test --doc --workspace --manifest-path vendor/tiny_skia/Cargo.toml
	@echo "=== Rust: ttf_parser ==="
	$(CARGO) nextest run --no-fail-fast --config-file tool/nextest.toml $(NEXTEST_PROFILE) --manifest-path vendor/ttf_parser/Cargo.toml
	$(CARGO) test --doc --manifest-path vendor/ttf_parser/Cargo.toml

# ═══════════════════════════════════════════════════════════════════
# § 6 — Integration tests (example app)
# ═══════════════════════════════════════════════════════════════════
#
# make test-example              matrix + macOS + all 4 web modes.
# make test-example-matrix       host VM: every journey × every device.
# make test-example-macos        macOS desktop.
# make test-example-linux        Linux desktop (needs GTK + display).
# make test-example-windows      Windows desktop.
# make test-example-android      Android (needs booted emulator).
# make test-example-ios          iOS (needs booted simulator).
# make test-example-device       Custom device (DEVICE=emulator-5554).
# make test-example-web          Chrome: all 4 web modes, and dart2wasm.
# make test-example-web-jspi     Chrome: JSPI mode.
# make test-example-web-atomics  Chrome: Atomics mode.
# make test-example-web-opfs     Chrome: OPFS mode.
# make test-example-web-asyncify Chrome: Asyncify mode.
# make test-example-web-wasm     Chrome: the app compiled by dart2wasm.

# GTK check — CI auto-installs, dev gets error with instructions.
define ensure_gtk
	@command -v pkg-config >/dev/null && pkg-config --exists gtk+-3.0 || { \
		if [ -n "$$CI" ]; then sudo apt-get update -qq && sudo apt-get install -y -qq ninja-build libgtk-3-dev; \
		else echo "Error: libgtk-3-dev not found. Run: sudo apt-get install -y ninja-build libgtk-3-dev"; exit 1; fi; }
endef

# Web test helpers.
define setup_example_web
	@echo "=== Example: clean + setup web assets ==="
	rm -rf example/web/pdf_manipulator
	cd example && $(FLUTTER) pub get && $(FLUTTER) pub run pdf_manipulator:setup --force web
endef

define run_example_web
	@echo "=== Example: Web $(1) ==="
	@./tool/run_web_test.sh $(2) $(FLUTTER)
endef

test-example: test-example-matrix test-example-macos test-example-trimmed test-example-web

# Host-VM device-matrix journeys — drives the app through every UI
# journey against every device profile in the harness (test/harness/
# device_profiles.dart), the smallest tighter than any CI emulator. The
# on-device suite can't resize the viewport (it hides the UI —
# flutter/flutter#149209), so size proof lives here. No device, runs
# anywhere `flutter test` runs: a small-screen layout regression fails
# locally on every run, never first in CI.
test-example-matrix:
	@echo "=== Example: device matrix (host VM, every profile) ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) test/journeys/ --file-reporter json:../$(TEST_RESULTS_DIR)/example-matrix.json

test-example-macos:
	@echo "=== Example: macOS ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) integration_test/pdf_smoke_test.dart -d macos --file-reporter json:../$(TEST_RESULTS_DIR)/int-macos.json

# The trimmed-engine contract, on a REAL trimmed binary: the shell's
# trim user_define makes the build hook compile keep:[render] from
# vendor source (needs Rust; first run pays the cargo build). The contract is
# about engine features, not the platform, so any desktop proves it: macOS
# locally, linux in CI (TRIMMED_DEVICE=linux), where it costs no macOS runner.
TRIMMED_DEVICE ?= $(if $(filter Linux,$(shell uname)),linux,macos)
test-example-trimmed:
	@echo "=== Example: $(TRIMMED_DEVICE) (trimmed engine) ==="
	$(if $(filter linux,$(TRIMMED_DEVICE)),$(call ensure_gtk))
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example_trimmed && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) integration_test/trimmed_smoke_test.dart -d $(TRIMMED_DEVICE) --file-reporter json:../$(TEST_RESULTS_DIR)/int-trimmed-$(TRIMMED_DEVICE).json

test-example-linux:
	@echo "=== Example: Linux ==="
	$(call ensure_gtk)
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) integration_test/pdf_smoke_test.dart -d linux --file-reporter json:../$(TEST_RESULTS_DIR)/int-linux.json

test-example-windows:
	@echo "=== Example: Windows ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) integration_test/pdf_smoke_test.dart -d windows --file-reporter json:../$(TEST_RESULTS_DIR)/int-windows.json

# Runs on the connected/booted device. CI boots the emulator via setup-android.
# The app's own output (Dart errors, native crashes) is on the device, not in
# `flutter test`'s report, so logcat for the run goes to logcat-android.txt
# beside it: a failure the report names without text has its text there.
# Impeller is off on an Intel Mac alone. Its emulator has no graphics card, and
# with Impeller a plain Flutter app draws one frame or none there and the whole
# phone stalls; with it off the app draws. A stopgap: Flutter has deprecated
# the opt-out. It goes when that emulator draws with Impeller, and has to be
# looked at before the Flutter that removes the flag. No test is left out.
test-example-android:
	@echo "=== Example: Android ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	@adb=$$(command -v adb || echo "$${ANDROID_HOME:-$$ANDROID_SDK_ROOT}/platform-tools/adb"); \
	"$$adb" logcat -c >/dev/null 2>&1 || true; \
	"$$adb" logcat -v time flutter:V AndroidRuntime:E DEBUG:V '*:S' > $(TEST_RESULTS_DIR)/logcat-android.txt 2>&1 & logcat=$$!; \
	renderer=; [ "$$(uname -sm)" != "Darwin x86_64" ] || renderer=--no-enable-impeller; \
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) $$renderer integration_test/pdf_smoke_test.dart --file-reporter json:../$(TEST_RESULTS_DIR)/int-android.json; \
	rc=$$?; kill $$logcat 2>/dev/null; exit $$rc

# Runs on the booted simulator. CI boots the simulator via setup-ios.
test-example-ios:
	@echo "=== Example: iOS ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	@# The first `simctl spawn` on a fresh simulator is slow on a CI Mac, slow enough that
	@# flutter_tools' log stream attaches after the app prints its VM Service URL; one spawn
	@# here warms it. A launch whose line is still missed is restarted by the launch
	@# watchdog of whuppi/ci's ios-simulator capability, which reads the `-v` trace.
	@xcrun simctl spawn booted log show --last 1s >/dev/null 2>&1 || true
	@set -o pipefail; R=$$PWD/$(TEST_RESULTS_DIR); \
	cd example && $(FLUTTER) test -v $(TIMEOUT) integration_test/pdf_smoke_test.dart --file-reporter json:../$(TEST_RESULTS_DIR)/int-ios.json 2>&1 | tee $$R/int-ios.log

test-example-device:
	@echo "=== Example: device=$(DEVICE) ==="
	@mkdir -p $(TEST_RESULTS_DIR)
	cd example && $(FLUTTER) test $(VERBOSE) $(TIMEOUT) integration_test/pdf_smoke_test.dart -d $(DEVICE) --file-reporter json:../$(TEST_RESULTS_DIR)/int-device.json

# One definition per mode; the aggregate is their union, and the setup runs
# once per make invocation however many modes it serves. The example's pubspec
# sets asyncify: true, so its setup needs both modules.
test-example-web: test-example-web-jspi test-example-web-atomics test-example-web-opfs test-example-web-asyncify test-example-web-wasm

example-web-setup: $(WASM_OUT) $(ASYNCIFY_OUT)
	$(call setup_example_web)

test-example-web-jspi: example-web-setup
	$(call run_example_web,JSPI,jspi)

test-example-web-atomics: example-web-setup
	$(call run_example_web,Atomics,atomics)

test-example-web-opfs: example-web-setup
	$(call run_example_web,OPFS,opfs)

test-example-web-asyncify: example-web-setup
	$(call run_example_web,Asyncify,asyncify)

# The same smoke test with the package and the example compiled by dart2wasm,
# whose interop differs from dart2js's, in every mode such an app can reach.
# The tool serves the build itself: `flutter drive` isolates every dart2wasm
# page.
test-example-web-wasm: example-web-setup
	$(DART) tool/web_wasm_smoke.dart $(FLUTTER)

# ═══════════════════════════════════════════════════════════════════
# § 7 — Verify (prove release builds work, output thrown away)
# ═══════════════════════════════════════════════════════════════════
#
# Debug and release builds exercise different code paths in the build
# hook; these prove the hook works in release mode.
#
# make verify          All 6 targets.
# make verify-android  Android APK.
# make verify-ios      iOS (no codesign).
# make verify-macos    macOS.
# make verify-linux    Linux (needs GTK).
# make verify-windows  Windows.
# make verify-web      Web (setup + build).

verify: verify-android verify-ios verify-macos verify-linux verify-windows verify-web

verify-android:
	@echo "=== Verify: Android ==="
	cd example && $(FLUTTER) build apk --release $(VERBOSE)
	@bash tool/check_alignment.sh example/build/app/outputs/flutter-apk/app-release.apk
	@bash tool/check_exports.sh example/build/app/outputs/flutter-apk/app-release.apk

verify-ios:
	@echo "=== Verify: iOS ==="
	cd example && $(FLUTTER) build ios --release --no-codesign $(VERBOSE)

verify-macos:
	@echo "=== Verify: macOS ==="
	cd example && $(FLUTTER) build macos --release $(VERBOSE)

verify-linux:
	@echo "=== Verify: Linux ==="
	$(call ensure_gtk)
	cd example && $(FLUTTER) build linux --release $(VERBOSE)

verify-windows:
	@echo "=== Verify: Windows ==="
	cd example && $(FLUTTER) build windows --release $(VERBOSE)

# In CI this row also saves the web modules the other rows restore: it drops
# whatever web_assets/ holds, so that `setup` compiles for itself, and takes
# `setup`'s modules back there once they passed. A local run touches neither.
verify-web:
	$(if $(CI),rm -f web_assets/pdf_manipulator_engine*_bg.*.wasm web_assets/pdf_manipulator_engine_manifest.json)
	$(call setup_example_web)
	@echo "=== Verify: Web ==="
	@FLUTTER="$(FLUTTER)" bash tool/ci_tool.sh tool/verify_web_gate.sh
	@bash tool/check_exports.sh example/web/pdf_manipulator/pdf_manipulator_engine_bg.*.wasm
	$(if $(CI),$(DART) tool/compile.dart web-take example/web/pdf_manipulator)

# ═══════════════════════════════════════════════════════════════════
# § 8 — Clean
# ═══════════════════════════════════════════════════════════════════
#
# make clean   Full clean — Dart build-hook artifacts, test results, and
#              the four vendored crates' cargo target/ (the bulk of the disk
#              use). Run deliberately; the next build recompiles fresh.

clean:
	rm -rf .dart_tool/hooks_runner/ .dart_tool/lib/ .dart_tool/native_assets/ build_output/ test-results/
	rm -rf vendor/pdf_oxide/target/ vendor/office_oxide/target/ vendor/tiny_skia/target/ vendor/ttf_parser/target/
