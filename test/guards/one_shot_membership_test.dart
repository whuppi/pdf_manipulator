// One-shot membership. Every public member of PdfEditor is declared on
// PdfEdits and every public member of PdfDocument on PdfReads, so a one-shot
// exists for it by construction, or it is listed in one_shot_exclusions.dart
// with its reason. A subclass that declares a public member of its own is
// one-shot-less by accident; this wall turns that into a failing test.
//
// The classes are read from lib as the analyzer resolves them (api_model.dart),
// as every other API wall reads them.
//
// io-exempt: the analyzer reads lib from disk.

@TestOn('vm')
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:test/test.dart';

import 'api_model.dart';
import 'one_shot_exclusions.dart';

late final ApiModel _model;

/// Public instance members the exported type [name] declares itself:
/// methods, getters, setters (under their property's name) and fields;
/// constructors and statics left out.
Set<String> declaredPublic(String name) {
  final type = _model.type(name);
  return {
    for (final e in <Element>[
      ...type.methods.where((m) => !m.isStatic),
      ...type.getters.where((g) => !g.isStatic && g.isOriginDeclaration),
      ...type.setters.where((s) => !s.isStatic && s.isOriginDeclaration),
      ...type.fields.where((f) => !f.isStatic && f.isOriginDeclaration),
    ])
      if (!e.isPrivate) e.displayName.replaceAll('=', ''),
  };
}

/// Members of [name] that are neither on its base class nor excluded.
Set<String> unaccounted(String name, Map<String, String> excluded) =>
    declaredPublic(name).difference(excluded.keys.toSet());

void main() {
  setUpAll(() async => _model = await ApiModel.load());

  for (final (name, base) in [
    ('PdfEditor', 'PdfEdits'),
    ('PdfDocument', 'PdfReads'),
    ('PdfEditorHandle', 'PdfEditor'),
    ('PdfDocumentHandle', 'PdfDocument'),
  ]) {
    group(name, () {
      final excluded = oneShotExclusions[name]!;

      test('declares no public member that is not excluded with a reason', () {
        expect(
          unaccounted(name, excluded),
          isEmpty,
          reason:
              'declare it on $base so its one-shot exists, or '
              'list it in one_shot_exclusions.dart with the reason',
        );
      });

      test('every exclusion names a member that exists and has a reason', () {
        final declared = declaredPublic(name);
        for (final MapEntry(key: member, value: reason) in excluded.entries) {
          expect(declared, contains(member), reason: 'stale exclusion');
          expect(reason.trim(), isNotEmpty);
        }
      });

      test('an excluded member is not also on the base class', () {
        final onBase = declaredPublic(base);
        expect(onBase.intersection(excluded.keys.toSet()), isEmpty);
      });
    });
  }

  test('the wall sees a member that is on neither list', () {
    expect(unaccounted('PdfEditor', const {}), isNotEmpty);
    expect(unaccounted('PdfDocument', const {}), isNotEmpty);
  });

  test('the base classes carry the first members', () {
    expect(
      declaredPublic('PdfEdits'),
      containsAll([
        'addWatermark',
        'rotatePages',
        'setRotation',
        'setMediaBox',
        'setCropBox',
        'removePages',
        'reorderPages',
        'keepPages',
        'movePage',
        'setMetadata',
        'addStamp',
        'addImageStamp',
        'flattenForms',
        'flattenAnnotations',
        'convertToPdfA',
        'redact',
        'reduceImages',
        'unembedStandardFonts',
        'addAttachment',
        'cropMargins',
        'setImageBounds',
        'sanitize',
      ]),
    );
    expect(
      declaredPublic('PdfReads'),
      containsAll(['search', 'render', 'text', 'bitmap']),
    );
  });
}
