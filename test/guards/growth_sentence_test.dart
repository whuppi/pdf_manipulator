// What an exported type promises about growing, read from the API an app sees.
//
// - A public enum, or an `abstract final` base whose subtypes an app can name,
//   may grow in a minor release and says so, with the word `default`: without
//   that sentence a new value or subtype breaks the build of an app that wrote
//   an exhaustive switch.
// - A sealed type whose subtypes an app can name never grows in a minor
//   release, since every exhaustive switch over it stops compiling: it says a
//   new subtype comes only with a major version.
// - A type whose subtypes the barrel hides cannot be switched over case by
//   case, so it says nothing about growing.
//
// io-exempt: the analyzer reads lib from disk.

@TestOn('vm')
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:test/test.dart';

import 'api_model.dart';

/// Types whose set is closed for good: a rectangle's corners, the four quarter
/// turns, the four text markups a PDF defines, in front of the page or behind
/// it, and how hard a deflate works.
const _closed = {
  'PdfCorner',
  'PdfDeflate',
  'PdfMarkupKind',
  'PdfRotation',
  'PdfWatermarkLayer',
};

const _mayAdd = 'A later release may add';
const _majorOnly = 'comes only with a major version';

/// What is wrong with the growth wording of one type, or `null`.
String? growthProblem({
  required String name,
  required String doc,
  required bool isEnum,
  required bool isSealed,
  required bool isOpenBase,
  required bool hasExportedSubtypes,
}) {
  final prose = doc.replaceAll(RegExp(r'\s*///\s*'), ' ');
  final mayAdd = prose.contains(_mayAdd);
  final saysDefault = mayAdd && prose.contains('default');
  if (isEnum) {
    if (_closed.contains(name)) {
      return mayAdd ? '$name is closed and says it may grow' : null;
    }
    return saysDefault ? null : '$name may grow and does not say so';
  }
  if (!isSealed && !isOpenBase) return null;
  if (!hasExportedSubtypes) {
    return mayAdd ? '$name: an app cannot switch over its subtypes' : null;
  }
  if (isSealed) {
    return mayAdd || !prose.contains(_majorOnly)
        ? '$name is sealed: a new subtype comes only with a major version'
        : null;
  }
  return saysDefault ? null : '$name may grow and does not say so';
}

void main() {
  late ApiModel model;
  setUpAll(() async => model = await ApiModel.load());

  test('every exported enum and union says what it may do', () {
    final problems = [
      for (final type in model.types)
        if (type is EnumElement || type is ClassElement)
          growthProblem(
            name: type.displayName,
            doc: type.documentationComment ?? '',
            isEnum: type is EnumElement,
            isSealed: type is ClassElement && type.isSealed,
            isOpenBase: type is ClassElement && type.isAbstract && type.isFinal,
            hasExportedSubtypes: model.types.any(
              (other) =>
                  other != type &&
                  other.allSupertypes.any((s) => s.element == type),
            ),
          ),
    ].nonNulls;
    expect(problems, isEmpty);
  });

  test('every closed type is exported', () {
    for (final name in _closed) {
      expect(model.all, contains(name));
    }
  });

  group('the wall sees', () {
    String? problem(
      String doc, {
      bool isEnum = false,
      bool isSealed = false,
      bool isOpenBase = false,
      bool hasExportedSubtypes = false,
    }) => growthProblem(
      name: 'PdfX',
      doc: doc,
      isEnum: isEnum,
      isSealed: isSealed,
      isOpenBase: isOpenBase,
      hasExportedSubtypes: hasExportedSubtypes,
    );

    const grows =
        '/// A later release may add a kind: give a switch over\n'
        '/// this a default.';
    const major = '/// A new subtype comes only with a major\n/// version.';

    test('an enum without the sentence', () {
      expect(problem('/// Kinds.', isEnum: true), isNotNull);
      expect(problem(grows, isEnum: true), isNull);
    });

    test('an open base without the sentence', () {
      expect(
        problem('/// Errors.', isOpenBase: true, hasExportedSubtypes: true),
        isNotNull,
      );
      expect(
        problem(grows, isOpenBase: true, hasExportedSubtypes: true),
        isNull,
      );
    });

    test('a sealed type with cases that claims it may grow', () {
      expect(
        problem(grows, isSealed: true, hasExportedSubtypes: true),
        isNotNull,
      );
      expect(problem(major, isSealed: true, hasExportedSubtypes: true), isNull);
    });

    test('a growth sentence on a type with hidden cases', () {
      expect(problem(grows, isSealed: true), isNotNull);
      expect(problem('/// A size.', isSealed: true), isNull);
    });
  });
}
