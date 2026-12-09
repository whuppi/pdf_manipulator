// The wire form of an instance's fonts: one `configureFonts` request and the
// bytes of every font one after the other, which each lane of the instance
// replays when it starts.

import 'dart:typed_data';

import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart' as bin;
import 'package:pdf_manipulator/src/types/data_source.dart';
import 'package:pdf_manipulator/src/types/pdf_fonts.dart';

// The roles a font plays; the engine reads the same numbers.
const _standardSans = 0;
const _standardSerif = 1;
const _standardMono = 2;
const _family = 3;
const _fallback = 4;

/// The request and the font bytes that make an engine's font env equal to
/// [fonts]. The fonts are read whole, in the reads of at most 1 MiB a
/// `DataSource` is asked for.
Future<({Uint8List request, Uint8List bytes})> encodeFonts(
  PdfFonts fonts,
) async {
  final lengths = <int>[];
  final roles = <int>[];
  final slots = <int>[];
  final owners = <int>[];
  final names = <String>[];
  final parts = <Uint8List>[];

  Future<void> add(PdfFont? font, int role, int slot, int owner) async {
    if (font == null) return;
    final bytes = await readAllBytes(font.source);
    lengths.add(bytes.length);
    roles.add(role);
    slots.add(slot);
    owners.add(owner);
    parts.add(bytes);
  }

  Future<void> addFamily(PdfFontFamily family, int role, int owner) async {
    await add(family.regular, role, 0, owner);
    await add(family.bold, role, 1, owner);
    await add(family.italic, role, 2, owner);
    await add(family.boldItalic, role, 3, owner);
  }

  final standard = fonts.standard;
  final String mode;
  switch (standard) {
    case PdfBundledStandardFonts():
      mode = 'bundled';
    case PdfNoStandardFonts():
      mode = 'none';
    case PdfCustomStandardFonts():
      mode = 'custom';
      await addFamily(standard.sans, _standardSans, -1);
      await addFamily(standard.serif, _standardSerif, -1);
      await addFamily(standard.mono, _standardMono, -1);
  }
  for (final entry in fonts.families.entries) {
    names.add(entry.key);
    await addFamily(entry.value, _family, names.length - 1);
  }
  for (final font in fonts.fallbacks) {
    await add(font, _fallback, 0, -1);
  }

  final all = BytesBuilder(copy: false);
  parts.forEach(all.add);
  final request = bin.encodeRequest('configureFonts', {
    'standard': mode,
    'lengths': lengths,
    'roles': roles,
    'slots': slots,
    'owners': owners,
    'names': names,
    'sourceLength': all.length,
  });
  return (request: request, bytes: all.takeBytes());
}
