// The probes measure what the engine ships, on a toolchain they declare:
//
//   - every crate that tool/memprobe or tool/fuelprobe/guest locks and the
//     engine's vendor/pdf_oxide/Cargo.lock also locks has the engine's
//     version, so a probe never measures a crate the engine does not build;
//   - tool/fuelprobe/host/Cargo.toml's rust-version names the major and minor
//     of FUELPROBE_HOST_RUST_VERSION in tool/versions.env.
//
// io-exempt: reads the lockfiles, a manifest and versions.env from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// name → versions locked in [path].
Map<String, Set<String>> _locked(String path) {
  final out = <String, Set<String>>{};
  String? name;
  for (final line in File(path).readAsLinesSync()) {
    final n = RegExp(r'^name = "(.+)"$').firstMatch(line);
    if (n != null) {
      name = n[1];
      continue;
    }
    final v = RegExp(r'^version = "(.+)"$').firstMatch(line);
    if (v != null && name != null) {
      out.putIfAbsent(name, () => {}).add(v[1]!);
      name = null;
    }
  }
  return out;
}

void main() {
  final engine = _locked('vendor/pdf_oxide/Cargo.lock');

  for (final probe in [
    'tool/memprobe/Cargo.lock',
    'tool/fuelprobe/guest/Cargo.lock',
  ]) {
    test('$probe locks the crates it shares with the engine at the engine\'s '
        'versions', () {
      final drift = [
        for (final MapEntry(key: crate, value: versions) in _locked(
          probe,
        ).entries)
          if (engine.containsKey(crate) &&
              !versions.every(engine[crate]!.contains))
            '$crate ${versions.join(',')} (engine ${engine[crate]!.join(',')})',
      ];
      expect(
        drift,
        isEmpty,
        reason:
            'regenerate the lock from vendor/pdf_oxide/Cargo.lock: copy it '
            'over the probe\'s and run cargo fetch with RUST_VERSION',
      );
    });
  }

  test('the fuel probe host declares the toolchain it is built on', () {
    final pin = RegExp(
      r'^FUELPROBE_HOST_RUST_VERSION="(\d+)\.(\d+)',
      multiLine: true,
    ).firstMatch(File('tool/versions.env').readAsStringSync());
    final declared = RegExp(
      r'^rust-version = "(\d+)\.(\d+)"',
      multiLine: true,
    ).firstMatch(File('tool/fuelprobe/host/Cargo.toml').readAsStringSync());
    expect(pin, isNotNull, reason: 'FUELPROBE_HOST_RUST_VERSION is missing');
    expect(
      declared,
      isNotNull,
      reason: 'the host manifest has no rust-version',
    );
    expect('${declared![1]}.${declared[2]}', '${pin![1]}.${pin[2]}');
  });
}
