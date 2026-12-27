// Test teardown: every document, editor or builder a test opens into a variable
// is disposed by `addTearDown`, so a failing assertion cannot leave it open for
// the tests that follow.
//
// A test that opens a document and disposes it on its last line leaves it open
// when an assertion fails in between. An open document keeps its source's
// blocks and its lane busy, and the tests after it then time out booting
// workers: one such failure in the JSPI suite made five later tests fail and
// the run take three times as long.
//
//     dart run tool/test_teardown.dart check test   the wall
//                                                   (tool/check_test_teardown.sh,
//                                                   in `make test-guards`): lists
//                                                   what is not guarded, exits 1
//     dart run tool/test_teardown.dart fix test     the codemod: adds
//                                                   `addTearDown(x.dispose);`
//                                                   after each such open
//
// The codemod is deterministic and idempotent: it only adds a line where the
// wall would fail, and running it twice changes nothing. A dispose is safe to
// repeat (the lifecycle battery holds "double dispose is safe" for a document,
// an editor and a builder), so the explicit dispose a test already ends with
// stays.
//
// When a branch that edits the batteries is rebased onto this one, resolve the
// conflicts in the test files by taking that branch's side of the file, then
// run `fix` again: the wall is red until the lines it added are there again,
// and no line it added needs a hand merge.
//
// A document is exempt when the test hands it to something else that releases
// it: the instance it was opened on, when the same block disposes that
// instance (`pdf.open(...)` and then `pdf.dispose()`), and a line before the
// open that reads `// teardown-exempt: <reason>`, for a test whose subject is a
// handle nobody disposed. Disposing a handle after its instance or its backstop
// released it is an error, which is why these are not guarded.
//
// What the wall sees: `final|var NAME = await RECEIVER.open(|edit(|build(` at
// the start of a line, in a test, a setUp or a helper that a test calls, in a
// file that imports `package:test`. It skips `FileSink` (a sink), a variable
// named `_`, `test/guards` (the wall's own fixtures as strings), and
// `setUpAll`/`tearDownAll`/`main` bodies, where `addTearDown` is not allowed.
// A helper declared to return a `Future` of a document, editor or builder that
// opens one has to hold its `addTearDown` itself, since the wall cannot tell
// an open from any other call at its callers. It does not see a document held
// in a field (`doc = await ...`), returned by a helper in a record, or opened
// in a helper file that does not import `package:test`. `fix` adds nothing to
// a helper.
import 'dart:io';
import 'dart:math' as math;

final _open = RegExp(
  r'^([ \t]*)(?:final|var)\s+(\w+)\s*=\s*await\s+([\w.()\[\]!?]+?)\.(open|edit|build)\(',
  multiLine: true,
);
final _outsideATest = RegExp(
  r'\b(?:setUpAll|tearDownAll)\s*\(|\bvoid\s+main\s*\(',
);
const _skipReceivers = {'FileSink'};
const _skipDirs = ['test/guards/'];

/// A file that can call `addTearDown` imports the test package.
final _testImport = RegExp(r"import\s+'package:(?:test|flutter_test)/");

/// The index of the `;` that ends the statement whose first bracket is at
/// [start].
int _statementEnd(String text, int start) {
  var depth = 0;
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (c == '(' || c == '[' || c == '{') {
      depth++;
    } else if (c == ')' || c == ']' || c == '}') {
      depth--;
    } else if (c == ';' && depth <= 0) {
      return i;
    }
  }
  return text.length;
}

/// The `}` that closes the block the index [at] is in.
int _blockEnd(String text, int at) {
  var depth = 0;
  for (var i = at; i < text.length; i++) {
    final c = text[i];
    if (c == '{') {
      depth++;
    } else if (c == '}') {
      if (depth == 0) return i;
      depth--;
    }
  }
  return text.length;
}

/// What stands before the `{` that opens the block the index [at] is in.
String _blockHead(String text, int at) {
  var depth = 0;
  for (var i = at - 1; i >= 0; i--) {
    final c = text[i];
    if (c == '}') {
      depth++;
    } else if (c == '{') {
      if (depth == 0) {
        final before = text.substring(math.max(0, i - 240), i);
        return before.split(RegExp(r'[;{}]')).last;
      }
      depth--;
    }
  }
  return '';
}

/// The line before [at] is `// teardown-exempt: <reason>`.
bool _exempt(String text, int at) {
  final before = text.substring(0, at).trimRight();
  final line = before.substring(before.lastIndexOf('\n') + 1);
  return line.contains('teardown-exempt:');
}

bool _guarded(String block, String name) {
  final v = RegExp.escape(name);
  return RegExp(
        'addTearDown\\(\\s*$v\\.(?:dispose|close|terminate)\\b',
      ).hasMatch(block) ||
      RegExp(
        'addTearDown\\(\\s*\\(\\)\\s*(?:async\\s*)?(?:=>|\\{)\\s*(?:await\\s+)?$v\\.dispose',
      ).hasMatch(block) ||
      RegExp('\\bfinally\\s*\\{[^}]*\\b$v\\.dispose').hasMatch(block);
}

typedef _Site = ({int after, String indent, String name, int line});

/// Each open that no teardown guards.
List<_Site> _unguardedSites(String text) {
  final sites = <_Site>[];
  for (final m in _open.allMatches(text)) {
    final indent = m.group(1)!;
    final name = m.group(2)!;
    final receiver = m.group(3)!;
    if (name == '_' || _skipReceivers.contains(receiver)) continue;
    if (_outsideATest.hasMatch(_blockHead(text, m.start))) continue;
    final end = _statementEnd(text, m.end - 1);
    if (_exempt(text, m.start)) continue;
    final block = text.substring(end, _blockEnd(text, end));
    // The instance the document was opened on is disposed in this block.
    if (RegExp(r'^\w+$').hasMatch(receiver) &&
        RegExp(
          '\\b${RegExp.escape(receiver)}\\.dispose\\(\\)',
        ).hasMatch(block)) {
      continue;
    }
    if (_guarded(block, name)) continue;
    sites.add((
      after: end + 1,
      indent: indent,
      name: name,
      line: '\n'.allMatches(text.substring(0, m.start)).length + 1,
    ));
  }
  return sites;
}

final _helper = RegExp(
  r'^[ \t]*Future<Pdf(?:Document|Editor|Builder)(?:Handle)?>\s+(\w+)\s*\(',
  multiLine: true,
);
final _anyOpen = RegExp(r'\.(?:open|edit|build)\(');

/// Each helper that opens a handle for its caller and does not guard it.
List<({String name, int line})> _unguardedHelpers(String text) {
  final helpers = <({String name, int line})>[];
  for (final m in _helper.allMatches(text)) {
    if (_exempt(text, m.start)) continue;
    var i = m.end;
    for (var depth = 1; i < text.length && depth > 0; i++) {
      if (text[i] == '(') depth++;
      if (text[i] == ')') depth--;
    }
    final head = RegExp(r'\s*(?:async\s*)?').matchAsPrefix(text, i)!.end;
    final body = text.startsWith('{', head)
        ? text.substring(head + 1, _blockEnd(text, head + 1))
        : text.substring(head, _statementEnd(text, head));
    if (!_anyOpen.hasMatch(body) || body.contains('addTearDown(')) continue;
    helpers.add((
      name: m.group(1)!,
      line: '\n'.allMatches(text.substring(0, m.start)).length + 1,
    ));
  }
  return helpers;
}

Iterable<File> _dartFiles(String root) {
  final files =
      Directory(root)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) {
            final path = f.path.replaceAll(r'\', '/');
            return !_skipDirs.any(path.contains);
          })
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return files;
}

void main(List<String> args) => exit(_run(args));

int _run(List<String> args) {
  if (args.length != 2 || (args[0] != 'check' && args[0] != 'fix')) {
    stderr.writeln(
      'usage: dart run tool/test_teardown.dart check|fix <test dir>',
    );
    return 2;
  }
  final fix = args[0] == 'fix';
  var total = 0;
  var changed = 0;
  var shown = 0;
  var helpers = 0;
  for (final file in _dartFiles(args[1])) {
    var text = file.readAsStringSync();
    if (!_testImport.hasMatch(text)) continue;
    for (final h in _unguardedHelpers(text)) {
      helpers++;
      stdout.writeln(
        '${file.path}:${h.line}  `${h.name}` opens a handle for its caller and '
        'does not guard it: add addTearDown(x.dispose) inside it',
      );
    }
    final sites = _unguardedSites(text);
    if (sites.isEmpty) continue;
    total += sites.length;
    if (!fix) {
      for (final s in sites) {
        if (shown++ < 25) {
          stdout.writeln(
            '${file.path}:${s.line}  `${s.name}` is opened and not disposed by addTearDown',
          );
        }
      }
      continue;
    }
    for (final s in sites.reversed) {
      text =
          '${text.substring(0, s.after)}\n${s.indent}addTearDown(${s.name}.dispose);'
          '${text.substring(s.after)}';
    }
    file.writeAsStringSync(text);
    changed++;
  }
  if (fix) {
    stdout.writeln('test teardown: $total lines added in $changed files');
    return helpers > 0 ? 1 : 0;
  }
  if (helpers > 0 && total == 0) return 1;
  if (total > 0) {
    stdout.writeln('...');
    stdout.writeln(
      'test teardown: $total documents, editors or builders are opened without '
      'addTearDown(x.dispose). A failing assertion would leave them open and '
      'slow every test after them. Run `dart run tool/test_teardown.dart fix test` '
      'to add the lines.',
    );
    return 1;
  }
  stdout.writeln(
    'test teardown: every opened document, editor and builder has its teardown',
  );
  return 0;
}
