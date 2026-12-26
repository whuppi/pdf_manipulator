// keep_sets.dart — the valid keep-sets, and the ones whose tests run.
//
//   dart tool/keep_sets.dart native
//   dart tool/keep_sets.dart wasm
//   dart tool/keep_sets.dart rows
//   dart tool/keep_sets.dart features {native|wasm} <id>
//
// A valid keep-set is a subset S of PdfCapability.values closed under
// requires (PdfCapability.expandRequires(S) == S) — the set of keep-lists a
// user could actually write. This is the one home of that list; the
// requires graph itself stays in capabilities.dart. tool/check_keep_sets.sh
// consumes this to compile every one against the vendored engine.
//
// `native` and `wasm` print one line per set, ordered by size then enum order:
//   <keep>\t<features>
// <keep> is the YAML keep list as a user writes it (`[]`, `[render,
// extract]`, ...); <features> is the cargo feature string
// KeepConfig.all.featuresFor produces for that set against the target's
// build.json features.
//
// `rows` prints the table of the sets the engine's tests run on, for the
// support model: `# columns: id class why`, then one line per set, fields
// separated by tabs. Its ids, in the order printed:
//   core           no capability
//   <capability>   one capability, closed under requires
//   <c>-auto       what `keep: auto` gives an app that reaches only c, where
//                  that is more than <c>
//   no-<c>         every capability that can stay once c is gone
//   all            every capability
// Sets that are equal are printed once, under the first id. A line of class
// `base` runs on every pull request and says why; a blank class is left to
// the support tool, which runs the line before a release. It exits non-zero
// when the table no longer covers what it says:
//   every pair of capabilities, in every combination of kept and dropped that
//   some valid set has, on a `base` line; every triple the same way on some
//   line.
//
// `features` prints the cargo feature string of one id of that table, as the
// build hook would make it for the set.

import 'dart:io';

import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/keep/capabilities.dart';

final Uri _pkgRoot = Directory.current.uri;

const _usage =
    'usage: dart tool/keep_sets.dart '
    '{native|wasm|rows|features {native|wasm} <id>}';

Never _refuse(String why, [int code = 64]) {
  stderr.writeln(why);
  exit(code);
}

Future<void> main(List<String> args) async {
  switch (args) {
    case ['native' || 'wasm']:
      for (final set in _validKeepSets()) {
        final keep = PdfCapability.values
            .where(set.contains)
            .map((cap) => cap.wire)
            .join(', ');
        stdout.writeln('[$keep]\t${_features(args.first, set)}');
      }
    case ['rows']:
      final rows = _testedSets();
      _checkCoverage(rows);
      stdout.writeln(
        '# The keep-sets the engine tests run on. Written by `make keep-rows`\n'
        '# from tool/keep_sets.dart; do not edit.\n'
        '# columns: id\tclass\twhy',
      );
      for (final row in rows) {
        stdout.writeln(
          '${row.id}\t${row.why == null ? '' : 'base'}\t${row.why ?? ''}',
        );
      }
    case ['features', final target && ('native' || 'wasm'), final id]:
      final row = _testedSets().where((row) => row.id == id).firstOrNull;
      if (row == null) _refuse('no keep-set has the id "$id"');
      stdout.writeln(_features(target, row.set));
    default:
      _refuse(_usage);
  }
}

String _features(String target, Set<PdfCapability> set) {
  final c = BuildConstants.load(_pkgRoot);
  return KeepConfig.all.featuresFor(
    target == 'native' ? c.nativeFeatures : c.wasmFeatures,
    set,
  );
}

/// One line of the `rows` table: `why` is null for a line that runs only
/// before a release.
typedef _Row = ({String id, Set<PdfCapability> set, String? why});

List<_Row> _testedSets() {
  const caps = PdfCapability.values;
  final rows = <_Row>[];
  void add(String id, Set<PdfCapability> set, String? why) {
    final seen = rows.any(
      (row) => row.set.length == set.length && row.set.containsAll(set),
    );
    if (!seen) rows.add((id: id, set: set, why: why));
  }

  add('core', {}, 'every capability dropped at once');
  for (final c in caps) {
    add(c.wire, PdfCapability.expandRequires({c}), 'one capability alone');
  }
  for (final c in caps) {
    add(
      '${c.wire}-auto',
      PdfCapability.expandRequires(PdfCapability.underAuto({c})),
      'what keep: auto gives an app that reaches only ${c.wire}',
    );
  }
  final all = caps.toSet();
  for (final c in caps) {
    add('no-${c.wire}', {
      for (final other in caps)
        if (!PdfCapability.expandRequires({other}).contains(c)) other,
    }, null);
  }
  add('all', all, 'every capability, with no test-only feature');
  return rows;
}

/// Refuses a table that covers less than the header of this file says.
void _checkCoverage(List<_Row> rows) {
  final valid = _validKeepSets();
  final base = [
    for (final row in rows)
      if (row.why != null) row.set,
  ];
  final every = [for (final row in rows) row.set];
  const caps = PdfCapability.values;

  String states(Set<PdfCapability> set, List<PdfCapability> of) => [
    for (final c in of) '${c.wire} ${set.contains(c) ? 'kept' : 'dropped'}',
  ].join(', ');

  void cover(
    List<PdfCapability> of,
    List<Set<PdfCapability>> by,
    String where,
  ) {
    final have = {for (final set in by) states(set, of)};
    for (final set in valid) {
      final want = states(set, of);
      if (!have.contains(want)) {
        _refuse('no $where line has $want: the table covers too little', 1);
      }
    }
  }

  for (var a = 0; a < caps.length; a++) {
    for (var b = a + 1; b < caps.length; b++) {
      cover([caps[a], caps[b]], base, 'base');
      for (var c = b + 1; c < caps.length; c++) {
        cover([caps[a], caps[b], caps[c]], every, 'table');
      }
    }
  }
}

/// Every subset of [PdfCapability.values] closed under
/// [PdfCapability.expandRequires], ordered by size then enum order.
List<Set<PdfCapability>> _validKeepSets() {
  final caps = PdfCapability.values;
  final valid = <Set<PdfCapability>>[];
  for (var mask = 0; mask < (1 << caps.length); mask++) {
    final set = <PdfCapability>{};
    for (var i = 0; i < caps.length; i++) {
      if ((mask & (1 << i)) != 0) set.add(caps[i]);
    }
    if (PdfCapability.expandRequires(set).length == set.length) {
      valid.add(set);
    }
  }
  valid.sort((a, b) {
    final bySize = a.length.compareTo(b.length);
    if (bySize != 0) return bySize;
    for (var i = 0; i < caps.length; i++) {
      final inA = a.contains(caps[i]);
      final inB = b.contains(caps[i]);
      if (inA != inB) return inA ? -1 : 1;
    }
    return 0;
  });
  return valid;
}
