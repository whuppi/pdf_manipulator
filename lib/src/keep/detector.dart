// The stable keep detector: a dependency-free text scan over the app's
// source. Once any file of the app imports or exports pdf_manipulator,
// every file is searched for capability member names: a call can stand in a
// file that no chain of imports leads to from the package, on a `dynamic`
// value or through an interface.
//
// The scan errs toward OVER-keeping (a same-named identifier anywhere in
// the app keeps a capability the app never calls), so it never drops a
// capability that a call in the app names or may need for some file: the
// worst case is a bigger binary. A call site always spells the member name
// in the text, including dynamic calls that resolution-based analysis
// silently skips. Users who want the exact minimum state `keep: [...]`.
//
// Two things it cannot know. The text a call draws is data: without
// `render` there are no bundled faces, so text that the standard fonts cannot
// write needs a face in `PdfConfig.fonts`. And an app that imports the
// package only through another package's re-export shows no import, so
// nothing is kept.
//
// Deliberately NOT built on package:analyzer: a runtime package must
// never put the analyzer in a consumer's dependency graph (it fights
// the app's own codegen/lint tooling — issue #171). Do not reintroduce
// it here.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:pdf_manipulator/src/keep/capabilities.dart';

/// What a scan concluded. [resolved] false means the scan could not read
/// part of the app — callers MUST fall back to the full binary and
/// surface [unresolvedPaths].
class DetectorResult {
  /// Creates a result; see field docs for the contract.
  const DetectorResult({
    required this.keep,
    required this.resolved,
    required this.unresolvedPaths,
    required this.matchedMembers,
    required this.matchSites,
    required this.scannedDirs,
    required this.scannedFiles,
  });

  /// EVERY directory walked, not just the roots. A caller running inside a
  /// build hook must register all of them, because the runner hashes a
  /// directory's immediate child names only: registering `lib/` alone
  /// notices a file added directly in `lib/`, but not one added in
  /// `lib/models/` — that leaves `lib/`'s child names untouched, and the
  /// stale keep decision stands.
  final List<String> scannedDirs;

  /// Every `.dart` file read. Registering the directories alone is not
  /// enough: an edit to an existing file changes no directory's child
  /// names, so the decision would survive it.
  final List<String> scannedFiles;

  /// Capabilities the app can reach. Meaningful only when [resolved].
  final Set<PdfCapability> keep;

  /// True when every scanned file was readable — the keep-set is proven.
  final bool resolved;

  /// Files the scan could not read (drives the fail-closed path).
  final List<String> unresolvedPaths;

  /// The member names that matched, for `compare` mode and logs.
  final Set<String> matchedMembers;

  /// First place each matched member was seen, member → `path:line`
  /// (path relative to the app root) — the diagnostic for "why is this
  /// capability kept".
  final Map<String, String> matchSites;
}

/// Directories owned by a tool, never by the app. Skipped wherever they
/// appear: each is generated, holds no app source, and churns on every build
/// — `.fvm/` in particular carries a whole Flutter SDK, which would both
/// flood the scan and register thousands of volatile dependencies.
const _toolDirs = {'.dart_tool', '.git', '.fvm'};

/// Scans the app rooted at [appRoot] for reachable pdf_manipulator
/// capabilities: its `lib/` and `bin/`, plus any [extraDirs].
///
/// Only those directories are read, and only the app's own source — a
/// capability reached from a package the app depends on is invisible. So
/// `resolved` means "nothing was unreadable", never "every capability the
/// app uses was seen": an app whose source lives elsewhere scans clean and
/// under-keeps. Callers that cannot widen the scan should say so in their
/// own docs and point users at an explicit keep-set.
DetectorResult detectCapabilities(
  String appRoot, {
  List<String> extraDirs = const [],
}) {
  // Named source directories only — NEVER the bare app root. The root
  // holds `.dart_tool/`, which the build itself rewrites, and these roots
  // become hook dependencies: the runner's staleness check takes a
  // directory's lastModified RECURSIVELY, sees a timestamp after its
  // cutoff, and stores a sentinel hash that forces the hook to re-run on
  // every single build (a full engine recompile under `keep: auto`).
  // Scanning it also reads generated `.dart` and over-keeps.
  final roots = <String>[
    for (final dir in const ['lib', 'bin'])
      if (Directory('$appRoot/$dir').existsSync()) '$appRoot/$dir',
    for (final d in extraDirs)
      if (Directory(d).existsSync()) d,
  ];

  // Member name → capabilities it implies. Qualified apiMembers keys
  // collapse to their member part: text has no resolution, `doc.extract`
  // and a bare `extract` read the same.
  final byMember = <String, Set<PdfCapability>>{};
  for (final e in PdfCapability.apiMembers.entries) {
    byMember.putIfAbsent(e.key.split('.').last, () => {}).add(e.value);
  }
  final patterns = {
    for (final m in byMember.keys) m: RegExp('\\b${RegExp.escape(m)}\\b'),
  };

  final unresolved = <String>[];

  // A configured extra dir that is not there is a typo, not an empty
  // directory — dropping it silently scans less than the user asked for and
  // under-keeps. Record it so the caller falls closed instead.
  for (final d in extraDirs) {
    if (!Directory(d).existsSync()) unresolved.add(d);
  }
  final sources = <String, String>{}; // canonical path → contents
  final scannedDirs = <String>[];

  // Manual walk: an unreadable directory records itself and skips its
  // subtree instead of aborting the whole listing with a throw —
  // filesystem-level failures fall closed like unreadable files do.
  void walk(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on IOException {
      unresolved.add(dir.path);
      return;
    }
    // Every directory we could read, whether or not it holds `.dart` today:
    // a directory with none still has to invalidate when the first one
    // appears in it, and only its OWN child-name hash sees that.
    scannedDirs.add(dir.path);
    for (final entry in entries) {
      if (entry is Directory) {
        // Skip tool-owned trees ONLY, and by name: they hold no app source,
        // and their contents churn on every build, so registering one as a
        // dependency re-runs the hook forever. Skipping every `.`-prefixed
        // directory instead would be wider than the hazard — a dot directory
        // the USER made (`lib/.generated/`) is their source, and dropping it
        // silently trims away a capability they call.
        final name = p.basename(entry.path);
        if (_toolDirs.contains(name)) continue;
        // `build/` is the SDK's output directory AT THE APP ROOT. Anywhere
        // else — `lib/build/` — it is the app's own code.
        if (p.equals(entry.path, p.join(appRoot, 'build'))) continue;
        walk(entry);
      } else if (entry is File && entry.path.endsWith('.dart')) {
        try {
          sources[p.canonicalize(entry.path)] = entry.readAsStringSync();
        } on IOException {
          unresolved.add(entry.path);
        }
      }
    }
  }

  // No source directory at all is NOT "the app uses nothing" — it is a
  // scan that could not run. Record it so the caller falls closed.
  if (roots.isEmpty) unresolved.add('$appRoot/lib');

  for (final root in roots) {
    walk(Directory(root));
  }

  // Match against comment-blanked source: a member name or an import in a
  // `//` or `/* */` comment is prose, and kept capabilities it caused were
  // pure over-keep (issue #175). Blanking preserves offsets, so match
  // positions map straight to source lines.
  final code = {
    for (final e in sources.entries) e.key: _blankComments(e.value),
  };

  final keep = <PdfCapability>{};
  final matched = <String>{};
  final sites = <String, String>{};
  final searched = code.values.any(_importsPackage)
      ? code.entries
      : const <MapEntry<String, String>>[];
  for (final MapEntry(key: path, value: source) in searched) {
    for (final e in patterns.entries) {
      final m = e.value.firstMatch(source);
      if (m != null) {
        keep.addAll(byMember[e.key]!);
        matched.add(e.key);
        sites.putIfAbsent(e.key, () {
          final line = '\n'.allMatches(source.substring(0, m.start)).length + 1;
          return '${p.relative(path, from: appRoot)}:$line';
        });
      }
    }
  }

  return DetectorResult(
    keep: PdfCapability.underAuto(keep),
    resolved: unresolved.isEmpty,
    unresolvedPaths: unresolved,
    matchedMembers: matched,
    matchSites: sites,
    scannedDirs: scannedDirs,
    scannedFiles: sources.keys.toList(),
  );
}

/// Renders [result]'s matches as `member (path:line)` entries, sorted, then
/// each capability kept only because another may need it for some files —
/// the shared shape for "why is this capability kept" output.
String describeMatches(DetectorResult result) {
  final members = result.matchedMembers.toList()..sort();
  final named = PdfCapability.expandRequires({
    for (final e in PdfCapability.apiMembers.entries)
      if (result.matchedMembers.contains(e.key.split('.').last)) e.value,
  });
  return [
    for (final m in members)
      result.matchSites.containsKey(m) ? '$m (${result.matchSites[m]})' : m,
    for (final c in named)
      for (final needed in c.mayNeed)
        if (!named.contains(needed))
          '${needed.wire} (${c.wire} may need it for some files)',
  ].join(', ');
}

/// Replaces every comment in Dart [source] with same-length whitespace
/// (newlines kept), leaving all other text — string contents included —
/// verbatim. Comments cannot contain call sites, so blanking them can
/// only remove over-keep; strings stay because interpolations carry real
/// calls (`'${doc.render(0)}'`) and dropping them would under-keep.
String _blankComments(String source) => _CommentBlanker(source).run();

class _CommentBlanker {
  _CommentBlanker(this.src);

  final String src;
  final StringBuffer out = StringBuffer();
  int i = 0;

  String run() {
    _code(insideInterpolation: false);
    return out.toString();
  }

  String? _peek(int ahead) => i + ahead < src.length ? src[i + ahead] : null;

  void _blank(String char) => out.write(char == '\n' ? '\n' : ' ');

  /// Lexes code. Inside a `${...}` interpolation, returns at the
  /// matching `}` (consumed by the caller's string state).
  void _code({required bool insideInterpolation}) {
    var braceDepth = 0;
    while (i < src.length) {
      final c = src[i];
      if (insideInterpolation) {
        if (c == '{') braceDepth++;
        if (c == '}') {
          if (braceDepth == 0) return;
          braceDepth--;
        }
      }
      if (c == '/' && _peek(1) == '/') {
        while (i < src.length && src[i] != '\n') {
          _blank(src[i]);
          i++;
        }
      } else if (c == '/' && _peek(1) == '*') {
        _blockComment();
      } else if (c == "'" || c == '"') {
        _string(raw: false);
      } else if (c == 'r' && (_peek(1) == "'" || _peek(1) == '"')) {
        out.write('r');
        i++;
        _string(raw: true);
      } else {
        out.write(c);
        i++;
      }
    }
  }

  /// `/* */` blocks nest in Dart — track depth, don't stop at the
  /// first `*/`.
  void _blockComment() {
    var depth = 0;
    while (i < src.length) {
      if (src[i] == '/' && _peek(1) == '*') {
        depth++;
        _blank(src[i]);
        _blank(src[i + 1]);
        i += 2;
      } else if (src[i] == '*' && _peek(1) == '/') {
        depth--;
        _blank(src[i]);
        _blank(src[i + 1]);
        i += 2;
        if (depth == 0) return;
      } else {
        _blank(src[i]);
        i++;
      }
    }
  }

  /// Copies a string literal verbatim so `//` inside it is never taken
  /// for a comment. Handles `'`/`"`, their `'''`/`"""` triple forms,
  /// escapes, and `${...}` interpolations (recursing into code state so
  /// quotes and comments inside the expression lex correctly). Raw
  /// strings have neither escapes nor interpolation. An unterminated
  /// literal consumes to EOF — every char stays matchable either way.
  void _string({required bool raw}) {
    final quote = src[i];
    final triple = _peek(1) == quote && _peek(2) == quote;
    final closer = triple ? quote * 3 : quote;
    out.write(closer);
    i += closer.length;

    while (i < src.length) {
      if (src.startsWith(closer, i)) {
        out.write(closer);
        i += closer.length;
        return;
      }
      final c = src[i];
      if (!triple && c == '\n') {
        // Dart's grammar ends single-line literals at the newline; a
        // stray quote must not put the rest of the file in string state.
        return;
      }
      if (!raw && c == r'\' && i + 1 < src.length) {
        out.write(src[i]);
        out.write(src[i + 1]);
        i += 2;
      } else if (!raw && c == r'$' && _peek(1) == '{') {
        out.write(r'${');
        i += 2;
        _code(insideInterpolation: true);
        if (i < src.length) {
          out.write('}');
          i++;
        }
      } else {
        out.write(c);
        i++;
      }
    }
  }
}

// A whole directive, keyword to semicolon. Its body may carry several
// URIs (conditional imports: `import 'a.dart' if (x) 'b.dart';`) —
// every one is a potential path to the API, so all are extracted.
final _directive = RegExp(
  r'''^\s*(import|export)\s+([^;]*);''',
  multiLine: true,
);
final _directiveUri = RegExp(r'''['"]([^'"]+)['"]''');

/// Whether [source] imports or exports pdf_manipulator, under any branch of
/// a conditional directive.
bool _importsPackage(String source) => _directive
    .allMatches(source)
    .expand((d) => _directiveUri.allMatches(d[2]!))
    .any((u) => u[1]!.startsWith('package:pdf_manipulator/'));
