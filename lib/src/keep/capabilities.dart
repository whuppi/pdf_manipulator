// The keep vocabulary: user-facing capabilities → cargo features → the
// public API members that reach them. One artifact (a keep-set) feeds the
// whole keep pipeline, whether it came from the detector (`keep: auto`) or
// the user's keep-list (`keep: [...]`).
//
// Users never see cargo feature names — capabilities are named after the
// API they call and stay stable across engine bumps. Engine internals
// (native-bridge, wasm, icc, legacy-crypto) are deliberately not
// expressible here: not droppable, not a foot-gun.

/// One optional heavy module of the engine. Core (parse/write/edit/forms/
/// builder) is always included and has no capability.
enum PdfCapability {
  /// Page rasterization (`PdfDocument.render`), image re-compression
  /// (`PdfEdits.reduceImages`, the `compress` one-shot) and redaction
  /// (`PdfEdits.redact`, `PdfEditor.markRedaction`,
  /// `PdfEditor.applyRedactions`), which rewrites images and meshes.
  render('render', 'rendering'),

  /// Digital signatures: signing and verification.
  signatures('signatures', 'signatures'),

  /// PDF/A validation and conversion. The conversion embeds a face of
  /// `PdfConfig.fonts` for a font the file does not embed. With [render] also
  /// kept, it has the bundled substitutes for Helvetica, Times and Courier too.
  pdfa('pdfa', 'pdfa', mayNeed: {PdfCapability.render}),

  /// PDF ↔ office conversion (DOCX / PPTX / XLSX, both directions).
  /// Converting a PDF to office extracts its content first, so this
  /// capability requires [extract] — keep-lists expand it automatically.
  office(
    'office',
    'office',
    requires: {PdfCapability.extract},
    mayNeed: {PdfCapability.render},
  ),

  /// Text extraction and everything built on it: plain/markdown/HTML
  /// extraction, search, page/document classification (includes the CJK
  /// CID→Unicode tables).
  extract('extract', 'extract');

  const PdfCapability(
    this.wire,
    this.cargoFeature, {
    this.requires = const {},
    this.mayNeed = const {},
  });

  /// The name used in `keep: [...]`.
  final String wire;

  /// The engine feature this capability maps to (internal).
  final String cargoFeature;

  /// Capabilities this one cannot work without. Keep-lists and the
  /// detector expand these automatically — users never spell them out.
  /// Must mirror the engine's cargo feature dependencies (a parity test
  /// reads the engine manifest and fails on drift).
  final Set<PdfCapability> requires;

  /// What some files make this capability call for: a picture that only
  /// [render] decodes, or an appearance it draws. `keep: auto` keeps these;
  /// a `keep:` list does not, so the engine's message names what to add.
  final Set<PdfCapability> mayNeed;

  /// What `keep: auto` keeps for the capabilities an app reaches: them, and
  /// what each may need for some files.
  static Set<PdfCapability> underAuto(Set<PdfCapability> reached) => {
    ...reached,
    for (final c in expandRequires(reached)) ...c.mayNeed,
  };

  /// [set] closed over [requires], transitively — `{office}` becomes
  /// `{office, extract}`.
  static Set<PdfCapability> expandRequires(Set<PdfCapability> set) {
    final expanded = <PdfCapability>{};
    void add(PdfCapability c) {
      if (!expanded.add(c)) return;
      c.requires.forEach(add);
    }

    set.forEach(add);
    return expanded;
  }

  /// Public API members whose reachability implies this capability.
  /// Consumed by the detector. It must equal the `KeepRecord.op` calls in the
  /// members themselves, which a guard in `test/keep/` holds; the calls are
  /// verified against the engine's cfg gates.
  ///
  /// Key shapes document the API surface: `Class.member` for class
  /// members, bare names for extension and one-shot members. The text
  /// scan matches only the member part (the last segment), so both
  /// shapes behave identically to it — the qualified forms exist for
  /// readers and for the README drift guard, not for lookup precision.
  static const Map<String, PdfCapability> apiMembers = {
    'PdfDocument.render': PdfCapability.render,
    'PdfDocument.bitmap': PdfCapability.render,
    'PdfDocument.extractImages': PdfCapability.render,
    'PdfEdits.reduceImages': PdfCapability.render,
    'compress': PdfCapability.render,
    'PdfEdits.redact': PdfCapability.render,
    'PdfEditor.markRedaction': PdfCapability.render,
    'PdfEditor.applyRedactions': PdfCapability.render,
    'Pdf.sign': PdfCapability.signatures,
    'sign': PdfCapability.signatures,
    'PdfDocument.signatures': PdfCapability.signatures,
    'PdfDocument.verifySignatures': PdfCapability.signatures,
    'PdfDocument.validatePdfA': PdfCapability.pdfa,
    'PdfDocument.validatePdfUa': PdfCapability.pdfa,
    'PdfEdits.convertToPdfA': PdfCapability.pdfa,
    'Pdf.convertToOffice': PdfCapability.office,
    'convertToOffice': PdfCapability.office,
    'Pdf.convertFromOffice': PdfCapability.office,
    'convertFromOffice': PdfCapability.office,
    'PdfDocument.extractText': PdfCapability.extract,
    'PdfDocument.text': PdfCapability.extract,
    'PdfDocument.search': PdfCapability.extract,
    'PdfDocument.classifyPages': PdfCapability.extract,
    'PdfDocument.classifyDocument': PdfCapability.extract,
  };

  /// The capability whose [wire] name is [name], or null.
  static PdfCapability? byWire(String name) {
    for (final c in PdfCapability.values) {
      if (c.wire == name) return c;
    }
    return null;
  }
}

/// The parsed `keep:` user-define. Exactly three legal shapes:
/// absent or `all` → [KeepConfig.all] (keep every capability, the full
/// binary); `auto` → [KeepConfig.auto] (detector decides); `[render, ...]` →
/// a manual keep-set. Anything else throws [PdfConfigError] — a config
/// mistake must fail the build loudly, never silently produce a full binary.
class KeepConfig {
  const KeepConfig._(this.mode, this.keep);

  /// Manual keep-set (the full override). Expands [PdfCapability.requires]
  /// transitively, so `keep: [office]` also keeps `extract`.
  factory KeepConfig.keep(Set<PdfCapability> capabilities) {
    return KeepConfig._(
      KeepMode.manual,
      PdfCapability.expandRequires(capabilities),
    );
  }

  /// Keep everything: the full default binary (nothing removed).
  static const all = KeepConfig._(KeepMode.all, null);

  /// Detector-computed keep-set.
  static const auto = KeepConfig._(KeepMode.auto, null);

  /// Which of the three keep modes this config selects.
  final KeepMode mode;

  /// Non-null only for [KeepMode.manual].
  final Set<PdfCapability>? keep;

  static const _grammar =
      'Valid forms:\n'
      '  keep: all                      # (or omit `keep`) keep everything\n'
      '  keep: auto                     # a detector decides\n'
      '  keep: [render, signatures]     # exactly these capabilities\n'
      'Capabilities: render, signatures, pdfa, office, extract '
      '(and core, which is always included)';

  /// Parses the raw `keep` user-define value (YAML-decoded).
  static KeepConfig parse(Object? raw) {
    if (raw == null || raw == 'all') return all;
    if (raw == 'auto') return auto;
    // keep is not a boolean. A 3.x config carrying `keep: false` (or `no`,
    // which YAML decodes to false) predates this key — point it at the fix
    // rather than the generic error below.
    if (raw is bool) {
      throw PdfConfigError(
        'keep: $raw is not valid — keep is not a boolean. '
        'To keep everything, remove the keep key (or use `keep: all`); '
        'to keep only some, list them.\n$_grammar',
      );
    }
    if (raw is List) {
      final set_ = <PdfCapability>{};
      for (final item in raw) {
        // 'core' is always included — accepting it lets users state the
        // obvious without an error.
        if (item == 'core') continue;
        final cap = PdfCapability.byWire('$item');
        if (cap == null) {
          throw PdfConfigError(
            'unknown capability "$item" in keep.\n$_grammar',
          );
        }
        set_.add(cap);
      }
      return KeepConfig.keep(set_);
    }
    if (raw is Map) {
      throw PdfConfigError(
        'keep takes a list of capabilities directly, not a map.\n$_grammar',
      );
    }
    throw PdfConfigError('unrecognized keep value: $raw.\n$_grammar');
  }

  /// The cargo feature list for [keepSet], applied to [defaultFeatures]
  /// (the build.json set): capability features not in the keep-set are
  /// dropped; everything else passes through untouched.
  ///
  /// [keepSet] may be unexpanded — [PdfCapability.requires] is applied
  /// here, so a detector set holding only `office` still keeps `extract`.
  /// Callers never pre-expand.
  String featuresFor(String defaultFeatures, Set<PdfCapability> keepSet) {
    final kept = PdfCapability.expandRequires(keepSet);
    final dropped = PdfCapability.values
        .where((c) => !kept.contains(c))
        .map((c) => c.cargoFeature)
        .toSet();
    return defaultFeatures
        .split(',')
        .map((f) => f.trim())
        .where((f) => f.isNotEmpty && !dropped.contains(f))
        .join(',');
  }
}

/// Which of the three keep modes a config selects.
enum KeepMode {
  /// Keep everything — the full default binary.
  all,

  /// Detector-computed keep-set.
  auto,

  /// User-supplied keep-set.
  manual,
}

/// Which mechanism computes the keep-set for `keep: auto`.
///
/// Selected by the `detector` user-define. [scan] is the stable default;
/// [recordUse] and [compare] belong to the EXPERIMENTAL RecordUse lane
/// (see `record_use_shim.dart`).
enum KeepDetector {
  /// Dependency-free text scan over the app source (default, all
  /// platforms).
  scan('scan'),

  /// EXPERIMENTAL — the SDK's `@RecordUse` recording. Usage data only
  /// exists after AOT compilation (read by the link hook), which is too
  /// late to drive the native build — selecting this fails loudly until
  /// the SDK lane matures. Use [compare] to observe it.
  recordUse('record-use'),

  /// Trims with [scan]; the link hook additionally prints the
  /// RecordUse-recorded capability set so the two can be diffed.
  compare('compare');

  const KeepDetector(this.wire);

  /// The name used in the `detector` user-define.
  final String wire;

  /// Parses the raw `detector` user-define value. Absent → [scan];
  /// anything unrecognized throws [PdfConfigError].
  static KeepDetector parse(Object? raw) {
    if (raw == null) return scan;
    for (final d in KeepDetector.values) {
      if (d.wire == raw) return d;
    }
    throw PdfConfigError(
      'unknown detector "$raw". '
      'Valid: scan (default), record-use (EXPERIMENTAL), compare.',
    );
  }
}

/// A malformed pdf_manipulator config value. Fails the build with the grammar.
class PdfConfigError extends Error {
  /// Creates the error with [message] (includes the valid grammar).
  PdfConfigError(this.message);

  /// What was wrong plus the valid grammar.
  final String message;

  @override
  String toString() => 'pdf_manipulator config error: $message';
}
