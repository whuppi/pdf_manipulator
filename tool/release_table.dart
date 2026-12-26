// tool/release_assets.tsv, read: what a release ships and the ask each file
// answers. The tsv's header says what the columns mean.

import 'dart:io';

/// One row of the table.
typedef ReleaseRow = ({
  String asset,
  String os,
  String arch,
  String sdk,
  List<String> links,
  String asker,
  String note,
});

/// The rows of the table at [path].
List<ReleaseRow> readReleaseTable([String path = 'tool/release_assets.tsv']) =>
    [
      for (final line in File(path).readAsLinesSync())
        if (line.isNotEmpty && !line.startsWith('#'))
          switch (line.split('\t')) {
            [
              final asset,
              final os,
              final arch,
              final sdk,
              final links,
              final asker,
              final note,
            ] =>
              (
                asset: asset,
                os: os,
                arch: arch,
                sdk: sdk,
                links: links.split(','),
                asker: asker,
                note: note,
              ),
            _ => throw FormatException('not seven columns: $line'),
          },
    ];

/// The files of the table a build can ask for: every file with an asker.
Set<String> askedFiles(List<ReleaseRow> rows) => {
  for (final row in rows)
    if (row.asset != '-' && row.asker != '-') row.asset,
};
