// A sealed value type the package exports has value equality: every concrete
// subtype overrides `==`, its own or one from a base below the sealed type, so
// two equal choices built at run time are equal, whether or not the subtype is
// exported.
//
// io-exempt: the analyzer reads lib from disk.

@TestOn('vm')
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:test/test.dart';

import 'api_model.dart';

bool _declaresEquals(InterfaceElement type) =>
    type.methods.any((m) => m.name == '==');

/// The concrete subtypes of the sealed [type] that inherit `==` from Object.
/// A sealed type's subtypes live in its own library.
List<String> withoutEquality(ClassElement type) => [
  for (final sub in type.library.classes)
    if (!sub.isAbstract &&
        !sub.isSealed &&
        sub.allSupertypes.any((s) => s.element == type) &&
        !_declaresEquals(sub) &&
        !sub.allSupertypes.any(
          (s) => !s.isDartCoreObject && _declaresEquals(s.element),
        ))
      sub.displayName,
];

void main() {
  late ApiModel model;
  setUpAll(() async => model = await ApiModel.load());

  Iterable<ClassElement> sealedTypes() =>
      model.types.whereType<ClassElement>().where((c) => c.isSealed);

  test('every subtype of an exported sealed type overrides ==', () {
    expect([
      for (final type in sealedTypes()) ...withoutEquality(type),
    ], isEmpty);
  });

  test('the wall sees a subtype without ==, and one that inherits it', () {
    final error = model.type('PdfError') as ClassElement;
    expect(withoutEquality(error), contains('PdfCancelled'));
    expect(withoutEquality(model.type('PdfPageSize') as ClassElement), isEmpty);
  });
}
