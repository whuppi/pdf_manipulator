// The changelogs as the walls read them.
//
// io-exempt: reads the changelogs from disk.

import 'dart:io';

/// A version heading as a key that sorts: the numbers, then a release above
/// its own prereleases, then the prerelease's number.
int _order(RegExpMatch head) =>
    int.parse(head[1]!) * 1000000000 +
    int.parse(head[2]!) * 1000000 +
    int.parse(head[3]!) * 1000 +
    int.parse(head[4] ?? '999');

/// The path and text of the section of the highest version in either
/// changelog.
(String, String) newestChangelogEntry() {
  final sections = <(int, String, String)>[];
  for (final path in ['CHANGELOG.pre.md', 'CHANGELOG.md']) {
    final text = File(path).readAsStringSync();
    final heads = RegExp(
      r'^## (\d+)\.(\d+)\.(\d+)(?:-dev\.(\d+))?$',
      multiLine: true,
    ).allMatches(text).toList();
    for (final (i, head) in heads.indexed) {
      final end = i + 1 < heads.length ? heads[i + 1].start : text.length;
      sections.add((_order(head), path, text.substring(head.start, end)));
    }
  }
  sections.sort((a, b) => a.$1.compareTo(b.$1));
  return (sections.last.$2, sections.last.$3);
}
