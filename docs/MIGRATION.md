<!--
═══════════════════════════════════════════════════════════════════════
MIGRATION GUIDE STANDARD — read before editing this file.
═══════════════════════════════════════════════════════════════════════
One guide for every version a user can be on. A user finds their version
in the table at the top and reads the sections it lists, in order. No
user is ever sent to the changelog alone to migrate.

WHEN A SECTION IS ADDED
  Every release whose entry holds a **Breaking:** bullet gets one
  section, written in the same PR as the entry:
    ## From <previous> to <X.Y.Z>
  <previous> is the newest stable release in CHANGELOG.md below X.Y.Z;
  a retracted release is skipped (3.0.0 covers the retracted 2.2.0).
  Its changelog entry, in both lanes, carries the migration-guide sentence
  that links the section (the changelog standard; check_migration.sh
  checks every breaking entry, released ones included).
  A release with no Breaking bullet gets no section: the top table says
  so ("a release that is not listed broke nothing").
  A prerelease (X.Y.Z-dev.N) migrates under the X.Y.Z heading it ships
  as; while dev is ahead of prod, the section already exists on dev.

THE PATHS
  • The chain: each section goes from the previous breaking release to
    the next, so a user on any 1.x or later reads every section from
    theirs upward. This is how Flutter, React and go_router do it.
  • The one direct jump: From 0.5.9 to 6.0.0. 0.x is the Android-only
    plugin and 1.0.0 a rewrite of it, so a 0.x user goes straight to the
    current API instead of learning five dead ones. It stays frozen at
    6.0.0; a 0.x user reads it, then the chain from 6.0.0 upward.
  • A new major that is another rewrite may get its own direct jump the
    same way. That is a decision, recorded before the section is written.

SECTION ORDER
  The top table first, then the chain newest first, then the direct
  jump(s) last. When a section is added, its row goes into the top
  table in the same edit, and every row below it gains "then each one
  above" if it lacked it.

SECTION SHAPE
  ## From A to B
  <one or two sentences: what kind of change this release is (an API
   redesign, a build-config change, web files only) and who it touches>
  <a numbered summary of the ideas that changed, when there are three
   or more, each linking its subsection>
  <the free names the snippets assume, one sentence, as the wall reads
   them: "The snippets assume a `pdf`, `source`, ...">
  ### <one subsection per idea or per old call>
  <entries>
  ### Renamed  /  ### Removed  /  ### Types   (only when the release has
   more renames or removals than entries can carry; tables, grouped by
   area, at most ~15 rows each, two columns: old | new)

ENTRY SHAPE — every Breaking bullet has at least one entry
  A bold line that starts with the old name in backticks, an em dash,
  then the explanation: what changed and what to write instead. Then:
    Before:   (its own paragraph: a blank line above it)
    a fenced block in the OLD version's code
    After:    (its own paragraph)
    a fenced block in the NEW version's code
  • The first backticked name of each Breaking bullet must appear in
    the section in backticks (`tool/check_migration.sh` checks it).
  • Before and After are complete statements a user can paste, using
    only the free names the section's intro promises.
  • Dart blocks are compiled. A pubspec, a shell command or a file list
    goes in a yaml, sh or text block: shown, never compiled.
  • A mapping of three or more fields (permissions, watermark options)
    is a two-column table under the After block, not a long sentence.
  • Page numbers, defaults that flipped, and anything that changes
    behaviour without a compile error (a default policy, a permission
    that starts true) are said in words: the compiler will not warn.

THE WALLS — both run in `make test-guards`
  • tool/check_migration.sh: the newest entry of either changelog with a
    Breaking bullet has its "From <previous> to <X.Y.Z>" section, and
    that section names every Breaking bullet's first backticked name.
    Every ## heading here is a "From X to Y" naming a version a
    changelog holds.
  • tool/check_migration_snippets.sh: every Before block compiles
    against version A from pub.dev and every After block against
    version B (this checkout when B is the version being built). A new
    version in a heading needs a row in its config() table: imports,
    free names, and whether resolving it needs Flutter.
  Fix the snippet, never the wall. A snippet that cannot compile is
  wrong documentation.

STYLE
  Present tense, second person, plain global English; no history of
  why a change was made (that is the PR), only what to change. Render
  the file as GitHub shows it
  before merging: tables must not wrap into walls, labels must sit on
  their own line.
═══════════════════════════════════════════════════════════════════════
-->

# Migrating pdf_manipulator

| You are on | Read, in this order |
|:---|:---|
| 6.x | [6.0.9 → 7.0.0](#from-609-to-700) |
| 5.x | [5.0.1 → 6.0.0](#from-501-to-600), then each one above |
| 4.x | [4.2.0 → 5.0.0](#from-420-to-500), then 5.0.1 → 6.0.0, then [6.0.9 → 7.0.0](#from-609-to-700) |
| 3.x | [3.0.0 → 4.0.0](#from-300-to-400), then each one above |
| 2.x | [2.1.4 → 3.0.0](#from-214-to-300), then each one above |
| 1.x | [1.0.6 → 2.0.0](#from-106-to-200), then each one above |
| 0.x, the old Android-only plugin | [0.5.9 → 6.0.0](#from-059-to-600) (it is a rewrite, so it goes straight to 6.0.0), then [6.0.9 → 7.0.0](#from-609-to-700) |

**Migrating with an AI assistant.** The renames are mechanical, so an assistant can do most of the work if it reads this guide instead of guessing. Give it the raw file, <https://raw.githubusercontent.com/whuppi/pdf_manipulator/dev/docs/MIGRATION.md>, and a prompt like:

```text
Migrate this project from pdf_manipulator <your version> to <the new version>.
Use only the guide at https://raw.githubusercontent.com/whuppi/pdf_manipulator/dev/docs/MIGRATION.md:
read the sections its first table names for my version, in order.
After each change run `dart analyze` and fix every error with the guide's entry for it.
Do not write a call the guide does not show.
```

The analyzer is the check, not the assistant: the work is done when `dart analyze` is clean and your tests pass.

Each section covers one release that broke something, newest first; a release that is not listed broke nothing. Every entry has a Before and an After. A wall compiles each Before block against the old version from pub.dev and each After block against the new one, so the code here is code that compiles.

## From 6.0.9 to 7.0.0

7.0.0 changes what a few calls mean, so the code still compiles in some places and answers differently. It touches every app that calls `search`.

1. [A search query](#a-search-query) is plain text; a regular expression is an option.
2. [A read of a source](#a-read-of-a-source) asks for up to 1 MiB, where it asked for 64 KiB.
3. [An image a form draws](#an-image-a-form-draws) is listed by `pageImages` and moved by `setImageBounds`, which takes its placement.
4. [The fonts of an instance](#the-fonts-of-an-instance) are `PdfConfig.fonts`, and no font is read from the machine.
5. [A render's sink factory](#a-renders-sink-factory) receives a `PdfRenderTarget`.
6. [A conversion to PDF/A that cannot finish](#a-conversion-to-pdfa-that-cannot-finish) throws, where it returned an unmarked file.
7. [A font that may not be embedded](#a-font-that-may-not-be-embedded) is refused by `flattenForms` and `convertToPdfA`.
8. [The faces of the web engine](#the-faces-of-the-web-engine) are files beside the worker.
9. [Text the builder and an office import draw](#text-the-builder-and-an-office-import-draw) uses your fallbacks, or throws.
10. [Web files of another version](#web-files-of-another-version) are refused.
11. [`flattenAnnotations`](#flattenannotations) flattens the stamps added earlier in the same session.
12. [A switch over `PdfError`](#a-switch-over-pdferror) needs a default, and there are three more cases.
13. [A signature field](#a-signature-field) stays a field through both flattens.
14. [A value no font draws](#a-value-no-font-draws) makes both flattens throw `PdfFontMissing`.
15. [What a sanitize removes](#what-a-sanitize-removes) is a set you name, and both removal reports have new names.
16. [The box of a search hit](#the-box-of-a-search-hit) is in the page's own space, on turned pages too.
17. [The names of the shipped files](#the-names-of-the-shipped-files) are `pdf_manipulator_engine`.
18. [The format of a render](#the-format-of-a-render) is a value you construct.
19. [A `PdfRenderedPage` you build yourself](#a-pdfrenderedpage-you-build-yourself) names its fonts.
20. [A flatten of a merged page](#a-flatten-of-a-merged-page) is refused, where it left the page's fields and annotations behind.
21. [A source or sink that fails](#a-source-or-sink-that-fails) ends every operation with `PdfIoFailed`, a render and an extraction too.
22. [A page builder you keep](#a-page-builder-you-keep) writes its own page only.
23. [A photo placed from a file](#a-photo-placed-from-a-file) is shown the way up the camera took it.
24. [A search hit's rectangle](#a-search-hits-rectangle) is the match, in the page's own space, where it was the run of text around it.
25. [The result of a search](#the-result-of-a-search) holds the hits, at most 10,000 of them, and says when it cut.
26. [A call from inside a source or sink](#a-call-from-inside-a-source-or-sink) on the same `Pdf` is refused.
27. [The bounds of a turned image](#the-bounds-of-a-turned-image) are the box of what is drawn.
28. [Checking signatures](#checking-signatures) answers a status, where it answered `true` or `false`.
29. [A file past a limit](#a-file-past-a-limit) throws `PdfUnsupported`.
30. [Answers that changed](#answers-that-changed) without a change to your code.

How to migrate: update the dependency, run `dart analyze`, and read each entry below.

The snippets assume a `pdf`, `source`, `output`, `doc`, `editor`, `builder`, `page`, `rect`, `bytes`, `sources`, `images` and `kind` of the types in the Pdf API.

### A search query

**`search`** — The query is the text to find, as written: `3.5`, `U.S.`, `C++`, `$100` and `(` match themselves, where they were a regular expression that matched other text or threw. Pass `regex: true` to keep the old reading. A regular expression that does not parse throws a `FormatException` that carries it, where it threw `PdfEngineFailed`. `caseSensitive: false` and `wholeWord: true` are new options.

Before:
```dart
final hits = await doc.search(r'3\.5');
```
After:
```dart
final hits = await doc.search('3.5');
final same = await doc.search(r'3\.5', regex: true);
final loose = await doc.search('invoice', caseSensitive: false, wholeWord: true);
```

### A read of a source

**`DataSource.readAt`** — The engine asks a source for a window that follows the size of the source: 64 KiB for a source of 64 KiB or less, up to 1 MiB for a large one, and 64 KiB again for each source of a job that has very many. A `readAt` answers exactly `min(count, length - offset)` bytes, none when `offset` is at or past the end: a shorter or a longer answer fails the operation with `PdfIoFailed`, where the engine asked again for the rest of a short one. A store that reads in parts reads again until it has them all. Allocate the `count` you are given, and do not write to the list you answered again, since the library may pass it on without copying it. A source that never looked at 64 KiB and already filled its answer needs no change.

The snippets below are for one read at a time; a store with one cursor that can be asked again before it has answered queues its reads, as `FileSource` does.

Before:
```dart
Future<Uint8List> read(RandomAccessFile file, int offset, int count) async {
  final buffer = Uint8List(65536);
  await file.setPosition(offset);
  final n = await file.readInto(buffer, 0, count);
  return Uint8List.sublistView(buffer, 0, n);
}
```
After:
```dart
Future<Uint8List> read(RandomAccessFile file, int offset, int count) async {
  final buffer = Uint8List(count);
  await file.setPosition(offset);
  var filled = 0;
  while (filled < count) {
    final n = await file.readInto(buffer, filled);
    if (n == 0) break;
    filled += n;
  }
  return Uint8List.sublistView(buffer, 0, filled);
}
```

### An image a form draws

**`pageImages`** — The list holds every image the page draws, the ones its forms draw too: a page that draws a form which draws a logo now lists the logo, where it listed nothing. Each `PdfImagePlacement` has a `formPath`, the names of the forms between the page and the image, empty for an image the page's content draws. `setImageBounds` takes the placement itself, where it took the name, and moves an image of a form on copies of the forms on its path, so only that page changes; an image the page draws more than once moves in each draw. An image that a page draws twice is listed twice; set its bounds once, from the first placement.

Before:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  await editor.setImageBounds(0, image.name, image.bounds);
}
```
After:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  await editor.setImageBounds(0, image, image.bounds);
}
```

### The fonts of an instance

**`registerFallbackFont`** — A fallback font is part of the instance's configuration, given when the `Pdf` is made, because the fonts belong to the instance from its first operation. `PdfFallbackFontKind` is gone: the engine tries the fallbacks in the order you list them and takes the first whose character map covers the text.

Before:
```dart
final instance = Pdf();
await instance.registerFallbackFont(PdfFallbackFontKind.cjk, source);
```
After:
```dart
final instance = Pdf(
  config: PdfConfig(fonts: PdfFonts(fallbacks: [PdfFont(source)])),
);
```

**`PdfConfig`** — Text drawn in a font the document does not embed, and a font the PDF/A conversion embeds for one without a program, take their face from `PdfConfig.fonts`: the twelve bundled standard faces (Helvetica, Times and Courier and every name of their class), the families you name, then your fallbacks. The machine's fonts are never read, so a page renders the same on every machine; one that used to show an installed Arial now shows the bundled Liberation Sans. Pass a family of your own in `PdfFonts` to draw a name with its real face, `PdfStandardFonts.custom` to replace the standard faces, or `PdfStandardFonts.none` to draw only your own.

Before:
```dart
final instance = Pdf();
```
After:
```dart
final instance = Pdf(
  config: PdfConfig(
    fonts: PdfFonts(
      families: {'Brand Sans': PdfFontFamily(regular: PdfFont(source))},
    ),
  ),
);
```

### A render's sink factory

**`render`** — The function you pass to `render` is called before a page is drawn, so it receives what is known then: the page and its size in pixels, as a `PdfRenderTarget`. What the render learns while it draws a page, the fonts it had to substitute, is on the `PdfRenderedPage` the task returns, in `substitutedFonts`. A closure whose parameter has no written type needs no change.

Before:
```dart
final pages = await doc.render((PdfRenderedPage page) => FileSink.open(File('p${page.page}.png')));
```
After:
```dart
final pages = await doc.render((PdfRenderTarget target) => FileSink.open(File('p${target.page}.png')));
for (final page in pages) {
  for (final font in page.substitutedFonts) {
    if (font.isMissing) print('${font.requested} has no face: its text is not drawn on page ${page.page}');
  }
}
```

### A conversion to PDF/A that cannot finish

**`convertToPdfA`** — A conversion that leaves a problem it cannot fix throws `PdfAConversionRefused`, with the problems in `issues`, and one that needs a face for a font the file does not embed throws `PdfFontMissing`, with the font in `query`. Before, it returned and the file stayed unmarked, so a caller learned that only by validating it. The editor stands as it was after either, so nothing partial is saved.

A conversion either claims its file or throws. What it returns, where it returned nothing, is a `PdfAConversionReport`: the `level` the file now claims and each `PdfAFix`, with its kind, a sentence and the `clauses` of ISO 19005 that the problems it cleared broke. Code that ignored the result needs no change. One case converts with a substitute rather than asking for a face: an Arial, Helvetica, Times or Courier in a weight or width the bundled faces lack (Helvetica-Narrow, Arial-Black), whose widths the file states, has the nearest face scaled to them, and `report.fontSubstitutions` names each such font and the face; read it when the letter shapes matter, or add the family to `PdfConfig.fonts`.

Before:
```dart
await editor.convertToPdfA();
```
After:
```dart
try {
  final report = await editor.convertToPdfA();
  print('${report.level.name}: ${report.fixCount} fixes');
  for (final fix in report.fixes) {
    print('${fix.kind.name} ${fix.clauses.join(', ')}: ${fix.description}');
  }
} on PdfFontMissing catch (missing) {
  print('add a family for ${missing.query.fontName} to PdfConfig.fonts');
} on PdfAConversionRefused catch (refused) {
  refused.issues.forEach(print);
}
```

### A font that may not be embedded

**`flattenForms`, `convertToPdfA`** — A font in `PdfConfig.fonts` whose licence flags (the `fsType` of its OS/2 table) forbid embedding it, or a subset of it, is no longer embedded: the operation throws `PdfFontNotEmbeddable`, naming the font and the flag, and writes nothing. A render still draws with such a font, since drawing is not embedding. An office import skips a font like that when it picks a fallback.

Before:
```dart
await editor.flattenForms();
```
After:
```dart
try {
  await editor.flattenForms();
} on PdfFontNotEmbeddable catch (refused) {
  print('${refused.fontName}: ${refused.reason}');
}
```

### The faces of the web engine

**`fonts/`** — The web engine no longer carries the twelve Liberation faces that draw a non-embedded Helvetica, Times or Courier and that `convertToPdfA` embeds for one; a thirteenth face draws ZapfDingbats. They are files in `fonts/` beside `executor_worker.js`, which the worker fetches the first time a face is needed and checks against the engine's own hash. Run `dart run pdf_manipulator:setup` again and it installs them. If you copy the worker by hand or serve it from elsewhere, serve `fonts/` beside it, or an operation that needs one of those faces fails with `PdfIoFailed` naming the file. The wasm is 1.9 MB smaller. Native builds change in nothing.

Before:
```text
web/pdf_manipulator/executor_worker.js
web/pdf_manipulator/pdf_oxide_bg.0.wasm
```
After:
```text
web/pdf_manipulator/executor_worker.js
web/pdf_manipulator/pdf_manipulator_engine_bg.0.wasm
web/pdf_manipulator/fonts/LiberationSans-Regular.face   (thirteen files)
```

### Text the builder and an office import draw

**`PdfPageBuilder`, `convertFromOffice`** — Text a standard font cannot encode (Han, kana, Hangul, emoji, Greek, Cyrillic) was written as `?`. It is now drawn from the first face of `PdfConfig.fonts` that has a glyph for it and may be embedded, and the bundled sans draws Greek, Cyrillic and Latin Extended with no fallback of yours, for every call that draws text: paragraphs, tables, headers and footers, watermarks, free text and the text of form fields. A paragraph wraps by the width of each character in the face that draws it. When no face covers a character, the call or the save throws `PdfFontMissing` naming the font and the characters, and an office import skips a font whose licence forbids embedding it and throws when no other face covers the glyph. A script that needs shaping (Arabic, Hebrew, the Indic scripts, Thai and the like) throws `PdfUnsupported` naming the script, as the builder does not shape.

A form field a user can edit embeds the whole face once, so a character typed later has a glyph: with a CJK fallback that adds about 4.5 MB to the file, however many fields use it.

Before:
```dart
await pdf.buildTo(output, (builder) async {
  final page = await builder.addPage(const PdfPageSize.a4());
  await page.paragraph('東京'); // drew '??'
});
```
After:
```dart
try {
  await pdf.buildTo(output, (builder) async {
    final page = await builder.addPage(const PdfPageSize.a4());
    await page.paragraph('東京');
  });
} on PdfFontMissing catch (missing) {
  print('add a family or a fallback for ${missing.query.fontName} to PdfConfig.fonts');
}
```

### Web files of another version

**`web/pdf_manipulator/`** — 7.0.0 does not run on web files of another version of the package, or on files with no setup record: the first operation throws `PdfUnsupported`, which names the command to run, where 6.0.x wrote a warning to the console and ran on. Run `dart run pdf_manipulator:setup` after each upgrade, and deploy `pdf_manipulator_setup.json` with the other files. If you copy the files by hand, copy that file too.

Before:
```text
flutter pub upgrade pdf_manipulator
```
After:
```text
flutter pub upgrade pdf_manipulator
dart run pdf_manipulator:setup
```

### `flattenAnnotations`

**`flattenAnnotations`** — A flatten takes every annotation the document has when the call runs, those `addStamp` and `addImageStamp` added earlier in the same session among them, where it left them as annotations. To keep a stamp an annotation, add it after the flatten.

Before:
```dart
await editor.addStamp(PdfStamp.draft, bounds: rect);
await editor.flattenAnnotations(); // the stamp stayed an annotation
```
After:
```dart
await editor.flattenAnnotations();
await editor.addStamp(PdfStamp.draft, bounds: rect); // stays an annotation
```

### A switch over `PdfError`

**`PdfError`** — It is no longer `sealed`, so a later release can add a subtype without breaking your build. A `switch` expression over it stops compiling until it has a default. A `switch` statement keeps compiling and skips a subtype it does not name, so give it a `default` that rethrows or reports. Three subtypes are new: `PdfFontMissing`, `PdfFontNotEmbeddable` and `PdfAConversionRefused`. Every subtype is `final`, so you can no longer extend or implement one; a test that needs an error makes a real one.

Before:
```dart
String label(PdfError error) => switch (error) {
  PdfIoFailed() => 'io',
  PdfCorrupted() => 'corrupted',
  PdfEngineFailed() => 'engine',
  PdfPageOutOfRange() => 'range',
  PdfNotFound() => 'not found',
  PdfUnsupported() => 'unsupported',
  PdfPasswordRequired() => 'password',
  PdfWrongPassword() => 'wrong password',
  PdfCryptoFailed() => 'crypto',
  PdfIncrementalRefused() => 'incremental refused',
  PdfCancelled() => 'cancelled',
};

void report(PdfError error) {
  switch (error) {
    case PdfPasswordRequired() || PdfWrongPassword():
      print('ask for the password');
    case PdfCancelled():
      break;
    case PdfIoFailed() || PdfCorrupted() || PdfEngineFailed() ||
          PdfPageOutOfRange() || PdfNotFound() || PdfUnsupported() ||
          PdfCryptoFailed() || PdfIncrementalRefused():
      print(error.message);
  }
}
```
After:
```dart
String label(PdfError error) => switch (error) {
  PdfIoFailed() => 'io',
  PdfCorrupted() => 'corrupted',
  PdfEngineFailed() => 'engine',
  PdfPageOutOfRange() => 'range',
  PdfNotFound() => 'not found',
  PdfUnsupported() => 'unsupported',
  PdfPasswordRequired() => 'password',
  PdfWrongPassword() => 'wrong password',
  PdfCryptoFailed() => 'crypto',
  PdfIncrementalRefused() => 'incremental refused',
  PdfCancelled() => 'cancelled',
  PdfFontMissing() => 'font missing',
  PdfFontNotEmbeddable() => 'font not embeddable',
  PdfAConversionRefused() => 'PDF/A refused',
  _ => 'other',
};

void report(PdfError error) {
  switch (error) {
    case PdfPasswordRequired() || PdfWrongPassword():
      print('ask for the password');
    case PdfCancelled():
      break;
    case PdfIoFailed() || PdfCorrupted() || PdfEngineFailed() ||
          PdfPageOutOfRange() || PdfNotFound() || PdfUnsupported() ||
          PdfCryptoFailed() || PdfIncrementalRefused() || PdfFontMissing() ||
          PdfFontNotEmbeddable() || PdfAConversionRefused():
      print(error.message);
    default:
      // A subtype a later release adds: do not drop it.
      throw error;
  }
}
```

### A signature field

**`flattenForms`, `flattenAnnotations`** — Both leave a signature field as it was, signed or empty, where they drew its look into the page and removed it. A picture of a signature cannot be verified, and an empty field must stay signable. If you need the picture, render the page.

Before:
```dart
await editor.flattenForms(); // a signature's look was drawn into the page
```
After:
```dart
await editor.flattenForms(); // signature fields stay fields
```

### A value no font draws

**`flattenForms`, `flattenAnnotations`** — Both throw `PdfFontMissing` for a field value that has to be drawn anew and holds characters no font of the instance can draw, where they wrote `?`. The editor stays as it was. Add a font that covers the text to `PdfFonts.fallbacks`.

Before:
```dart
await editor.flattenForms(); // drew '??' for '東京'
```
After:
```dart
try {
  await editor.flattenForms();
} on PdfFontMissing catch (missing) {
  print('add a fallback for ${missing.query.fontName} to PdfConfig.fonts');
}
```

### What a sanitize removes

**`sanitize`** — You name what goes, as a set of `PdfSanitizeCategory`, and get a `PdfSanitizeReport` with a count for each. It took three booleans, two of them true by default, so `sanitize(stripAttachments: true)` also removed the metadata and the scripts. A category removes what its name says and no more: an `/OpenAction` that jumps to a page, or an action on a page that is no script, now stays with `.scripts`.

| Before | After |
|---|---|
| `sanitize()` | `sanitize({.metadata, .applicationData, .scripts})` |
| `sanitize(stripAttachments: true)` | `sanitize({.metadata, .applicationData, .scripts, .attachments, .multimedia})` |
| `sanitize(stripJavaScript: false)` | `sanitize({.metadata, .applicationData})` |
| `sanitize(stripMetadata: false, stripAttachments: true)` | `sanitize({.scripts, .attachments, .multimedia})` |
| `stripMetadata` | `.metadata` and `.applicationData` |
| `stripJavaScript` | `.scripts` |
| `stripAttachments` | `.attachments` and `.multimedia` |
| everything | `sanitize(PdfSanitizeCategory.values.toSet())` |

`.webLinks` and `.externalActions` are new: links to addresses, and actions that open a file or a program or send data.

With `.scripts`, a form that is XFA alone and has a script throws `PdfUnsupported`, and nothing is removed, where the script stayed in the file. `doc.xfa` says whether a document has an XFA layer. Run `convertXfaToAcroForm` first, then sanitize its output. A form that has fields beside its XFA layer loses the layer and keeps the fields.

Before:
```dart
await editor.sanitize(stripAttachments: true);
```
After:
```dart
final removed = await editor.sanitize({.metadata, .applicationData, .scripts, .attachments, .multimedia});
print('${removed.removedCount} items removed');
```

**`PdfRedactionReport`** — The counts end in `Count` and say what happened in plain words. A new set, `unredactedParts`, lists the parts of the document that may repeat what was removed.

| Before | After |
|---|---|
| `glyphsRemoved`, `imagesRemoved` | `removedGlyphCount`, `removedImageCount` |
| `imagesModified`, `pathsPruned` | `changedImageCount`, `changedPathCount` |
| `xobjectsSpecialized` | `copiedSharedObjectCount` |

Before:
```dart
final report = await editor.applyRedactions();
print('${report.glyphsRemoved} glyphs, ${report.imagesRemoved} images');
```
After:
```dart
final report = await editor.applyRedactions();
print('${report.removedGlyphCount} glyphs, ${report.removedImageCount} images');
if (report.unredactedParts.contains(PdfUnredactedPart.bookmarks)) {
  print('check the bookmark titles');
}
```

### The box of a search hit

**`PdfSearchHit.bounds`** — The box is where the page draws the text, before `/Rotate` turns the page. On a page turned by 180 degrees it was in the turned page, and for text drawn sideways it lay flat where the text stands upright. It is now in the space that `redact`, `addStamp` and `setImageBounds` take, so you can pass it on as it is. If you turned the box yourself, stop. To draw it over a rendered page, use the formula in the documentation of `PdfRenderedPage`.

Before:
```dart
final hits = await doc.search('secret');
// On a page turned by 180 degrees the box had to be turned back first.
await editor.redact(hits.first.page, [hits.first.bounds]);
```
After:
```dart
final hit = (await doc.search('secret')).hits.first;
await editor.redact(hit.page, [hit.bounds]);
```

### The names of the shipped files

**Web files and native libraries** — every file you receive is named `pdf_manipulator_engine`, where it was named `pdf_oxide`: the native libraries, the Apple framework (`pdf_manipulator_engine.framework`), and in `web/pdf_manipulator/` the files `pdf_manipulator_engine.js`, `pdf_manipulator_engine_manifest.json`, `pdf_manipulator_engine_bg.<n>.wasm` and, with `asyncify: true`, `pdf_manipulator_engine_asyncify_bg.<n>.wasm`. Setup removes the old files. Change the names wherever you list them yourself: a service worker's cache list, a host's headers or redirects, a deploy script.

Before:
```text
web/pdf_manipulator/pdf_oxide.js
web/pdf_manipulator/pdf_oxide_manifest.json
web/pdf_manipulator/pdf_oxide_bg.0.wasm
```
After:
```text
web/pdf_manipulator/pdf_manipulator_engine.js
web/pdf_manipulator/pdf_manipulator_engine_manifest.json
web/pdf_manipulator/pdf_manipulator_engine_bg.0.wasm
```

### The format of a render

**`PdfRenderFormat`** — It is a sealed class, where it was an enum, so that a later release can add a format that carries options. Write the format you want as a `const` value; `name` and `index` are gone, and `PdfRenderFormat.all` lists every format where `values` did.

Before:
```dart
final pages = await doc.render((PdfRenderedPage page) => output, format: PdfRenderFormat.rgba);
```
After:
```dart
final pages = await doc.render((PdfRenderTarget target) => output, format: const PdfRenderFormat.rgba());
```

### A `PdfRenderedPage` you build yourself

**`PdfRenderedPage`** — Its constructor requires `substitutedFonts`, the fonts the page was drawn with. Only code that builds one itself, a test fake, changes.

Before:
```dart
const page = PdfRenderedPage(page: 0, width: 100, height: 100);
```
After:
```dart
const page = PdfRenderedPage(page: 0, width: 100, height: 100, substitutedFonts: []);
```

### A flatten of a merged page

**`flattenForms`, `flattenAnnotations`** — Both throw `PdfUnsupported` for a page merged in this session that holds something they would draw (a form field, or for `flattenAnnotations` any annotation), where they returned normally and left it on the page. Merging two filled forms and flattening the result is now two edits: save the merged file, then open it and flatten.

Before:
```dart
final both = await pdf.edit(PdfInput(source));
await both.appendPages(PdfInput(source));
await both.flattenForms(); // the appended pages kept their fields
await both.save(output);
```
After:
```dart
final both = await pdf.edit(PdfInput(source));
await both.appendPages(PdfInput(source));
final merged = MemorySink();
await both.save(merged);
await both.dispose();
final flat = await pdf.edit(PdfInput(MemorySource(merged.takeBytes())));
await flat.flattenForms(); // every page
await flat.save(output);
await flat.dispose();
```

### A source or sink that fails

**`PdfIoFailed.cause`** — What your source, sink or sink factory throws is the `cause` of a `PdfIoFailed`, in every operation. A render, `extractImages` and `extractText` threw it as it was, and other operations lost it, with `host write failed` as the whole message. A `PdfError` your code throws is still thrown as it is.

Before:
```dart
try {
  await doc.render((page) => output);
} on FileSystemException catch (e) {
  print(e);
}
```
After:
```dart
try {
  await doc.render((page) => output);
} on PdfIoFailed catch (e) {
  print(e.cause);
}
```

**`PdfFile`, `PdfInput.owning`** — An input that cannot open, such as a file that is missing, threw its error as it was in every call. It is now the `cause` of a `PdfIoFailed`, and so is what an input throws as it closes and what a source's `length` throws.

Before:
```dart
try {
  await pdf.info(PdfFile(File(path)));
} on FileSystemException catch (e) {
  print(e);
}
```
After:
```dart
try {
  await pdf.info(PdfFile(File(path)));
} on PdfIoFailed catch (e) {
  print(e.cause);
}
```

### A page builder you keep

**`PdfPageBuilder`** — A page builder writes its own page. Once the next page is added, a call on an earlier one throws `StateError`, where it wrote onto the page that was added last.

Before:
```dart
final first = await builder.addPage();
final second = await builder.addPage();
await first.text('x'); // landed on the second page
```
After:
```dart
final first = await builder.addPage();
await first.text('x'); // write a page, then add the next
final second = await builder.addPage();
```

### A photo placed from a file

**`addImagePage`, `addImageStamp`** — A JPEG or PNG whose EXIF orientation says it is turned (a photo from a phone usually is) was placed as its stored pixels, on its side. It is now shown the way up it says, and a page sized from it has the sizes swapped. A JPEG also made a page 769 points wide when no size was named, whatever its width; it now makes one as wide as the picture. An app that turned the photo itself must stop, or it is turned twice.

Before:
```dart
await editor.addImageStamp(source, bounds: rect); // a copy your app turned
```
After:
```dart
await editor.addImageStamp(source, bounds: rect); // the photo as the camera wrote it
```

### A search hit's rectangle

**`PdfSearchHit.bounds`** — It is the rectangle of the characters that matched, in the page's own user space on every `/Rotate`, the frame `redact` takes; it was the box of the whole run of text the match touched, and on a rotated page partly in the displayed frame. The new `rects` has one rectangle for each line the match touches, as tall as the ink of the line from its descent to its ascent, and `bounds` holds them all. Code that redacted or highlighted `bounds` now covers the match alone: pass `rects` so that a match across two lines does not cover the text between them.

Before:
```dart
for (final hit in await doc.search('secret')) {
  await editor.redact(hit.page, [hit.bounds]);
}
```
After:
```dart
for (final hit in (await doc.search('secret')).hits) {
  await editor.redact(hit.page, hit.rects);
}
```

### The result of a search

**`search`** — It returns a `PdfSearchResults`, the `hits` and `isTruncated`, where it returned the list of hits. It gives at most 10,000 hits, the first in page order, and `isTruncated` says that there were more; pass `limit:` for another number, or `limit: null` for all of them.

Before:
```dart
final hits = await doc.search('invoice');
print('${hits.length} hits');
```
After:
```dart
final found = await doc.search('invoice', limit: null);
print('${found.hits.length} hits');
```

### A call from inside a source or sink

**A document call made from inside** — A source, sink or factory runs while its operation waits for it. A call on a document of the same `Pdf` from there can wait for that same operation, so neither ends. The library throws `StateError` for the ones it sees. A call you did not await, such as a progress listener, used to run after the operation; now it throws too.

Before:
```dart
await doc.render((page) {
  doc.pageInfo(); // asked while the render runs
  return output;
});
```
After:
```dart
final pages = await doc.pageInfo(); // ask first
await doc.render((page) => output);
```

### The bounds of a turned image

For an image whose transform turns or flips it (a rotated or mirrored image, or a photo turned by its orientation), `PdfImagePlacement.bounds` held the corner its pixels' origin is drawn at, with the lengths of its two sides as width and height. It now holds the box of the image as drawn on the page: the lower left corner of that box, and its width and height. An upright image has the same numbers as before. Numbers you stored from 6.0.9 for a turned image do not mean what they meant: list the images again instead of applying them. If you need the old pair, `transform` still gives it: x is `transform.e`, y is `transform.f`, width is the square root of `a * a + b * b` and height that of `c * c + d * d`.

**A frame drawn over an image (`pageImages`)** — An app that worked the box out from `transform`, because `bounds` was not it, can use `bounds`.

Before:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  final t = image.transform;
  final frame = PdfRect(
    x: t.e + (t.a < 0 ? t.a : 0) + (t.c < 0 ? t.c : 0),
    y: t.f + (t.b < 0 ? t.b : 0) + (t.d < 0 ? t.d : 0),
    width: t.a.abs() + t.c.abs(),
    height: t.b.abs() + t.d.abs(),
  );
  print(frame);
}
```
After:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  print(image.bounds); // the frame
}
```

**Bounds passed back (`setImageBounds`)** — The rectangle is the box the image is to fill as drawn. A listed image's own `bounds` leave it where it is, and a rectangle built from them moves or scales what you see. An app that swapped width and height to resize a turned image must stop.

Before:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  final b = image.bounds;
  // A quarter-turned image: its width runs up the page.
  await editor.setImageBounds(0, image.name, PdfRect(x: b.x, y: b.y, width: b.width / 2, height: b.height / 2));
}
```
After:
```dart
final editor = await pdf.edit(PdfInput(source));
for (final image in await editor.pageImages(0)) {
  final b = image.bounds;
  await editor.setImageBounds(0, image, PdfRect(x: b.x, y: b.y, width: b.width / 2, height: b.height / 2));
}
```

### Checking signatures

**`verifySignatures` and `PdfSignatureInfo`**: `verifySignatures` answers what the signatures say about the file as it is now, where it answered `true` for a file that was appended to after signing. `isValid` is `status`, which can also say the check was not made; `signerName` comes from the certificate, and the file's own claim is `statedName`. A `certificate` is filled, with the SHA-256 fingerprint to pin, and `PdfCertificateInfo.isValid` is gone.

Before:
```dart
final ok = await doc.verifySignatures();
final names = [
  for (final s in await doc.signatures())
    if (s.isValid) s.signerName,
];
```
After:
```dart
final ok =
    await doc.verifySignatures() == PdfDocumentSignatureStatus.valid;
final names = [
  for (final s in await doc.signatures())
    if (s.status == PdfSignatureStatus.valid) s.signerName,
];
```

**`PdfSignatureInfo` you build yourself**, in a test or a fake: it takes `updatesAfterSigning`, and `coversWholeDocument` is read from it.

Before:
```dart
const PdfSignatureInfo(isValid: true, coversWholeDocument: true);
```
After:
```dart
const PdfSignatureInfo(
  status: PdfSignatureStatus.valid,
  updatesAfterSigning: PdfUpdatesAfterSigning.none,
);
```

### A file past a limit

**`PdfUnsupported`**: a file that asks for more than the engine takes throws it, and the message names the limit: a stream, object or image that would expand past 1 GiB, a JBIG2 page past it, objects nested past 256 levels, `q` nested past 65,536, more than 100,000 draws inside a page's forms, or an xref table section of more than 1,000,000 entries in a file the engine cannot rebuild. A JBIG2 page past its limit was `PdfEngineFailed`; an app that showed "damaged file" or "internal error" for these can now say the file is too large for this engine.

Before:
```dart
try {
  await pdf.open(PdfInput(source));
} on PdfEngineFailed {
  print('internal error');
}
```
After:
```dart
try {
  await pdf.open(PdfInput(source));
} on PdfUnsupported catch (e) {
  print('too large for this engine: ${e.message}');
} on PdfEngineFailed {
  print('internal error');
}
```

### Answers that changed

**`setup`, `signatures`, `reduceImages`, `validatePdfA`, `PdfImagePlacement.name`** — Nothing to rewrite unless your code or a script leans on the old answer.

Before:
```text
setup: an unknown flag is skipped and the install runs; an app with no web/ folder gets one made
a trimmed build without signatures: signatures() answers an empty list
a trimmed build without rendering: reduceImages() answers an empty report
convertToPdfA and validatePdfA at level a1: convert changes nothing, validate fails every file
validatePdfA at a2 and a3: many files that break the rules pass
PdfImagePlacement.name: the resource name decoded as text
```
After:
```text
setup: an unknown flag is refused, and so is an app with no web/ folder
a trimmed build without signatures: signatures() throws PdfUnsupported
a trimmed build without rendering: reduceImages() throws PdfUnsupported
convertToPdfA and validatePdfA at level a1: convert and judge
validatePdfA at a2 and a3: judges fonts, colour, annotations and bytes, so a file that passed may fail
PdfImagePlacement.name: the resource name byte for byte, one character per byte
```

## From 5.0.1 to 6.0.0

6.0.0 changes how you call the library, not what it can do. Five ideas changed shape:

1. [A document to open](#a-document-to-open) is a `PdfInput`: the source and its password together.
2. [A page selection](#a-page-selection) is a `PdfPages`, checked when you build it, with ranges that end before `end`.
3. [The doors](#the-doors): a handle you close, a function the library closes, or one call. The one-shot helpers (`pdf.watermark`, `pdf.deletePages`, ...) are gone; `pdf.editOnce` has every edit.
4. [Sinks and ownership](#sinks-and-ownership): whoever opened a source or sink closes it, and a failed job calls `abort` on its sink.
5. [Errors](#errors): a runtime failure is a `PdfError`; a mistake in your code is an `ArgumentError` or a `StateError`.

How to migrate: update the dependency, run `dart analyze`, and fix each error with the entry for its idea below. A name the analyzer cannot find is in [Renamed](#renamed) or [Removed](#removed).

The snippets assume a `pdf`, `source`, `output`, `doc`, `editor`, `builder`, `page`, `rect`, `bytes`, `sources`, `images` and `kind` of the types in the Pdf API.

### A document to open

**`open`** — Every call that opens a PDF takes a `PdfInput`: the source and, when the file is encrypted, its password. The password goes with its source, and no other call names a password. `PdfFile(file)` and `PdfInput.owning` open the source for the job and close it afterwards.

Before:
```dart
final doc2 = await pdf.open(source, password: 'secret');
final text = await doc2.extract(pages: const PdfPages.all());
await doc2.dispose();
await pdf.merge([source, source], output);
```
After:
```dart
final locked = PdfInput(source, password: 'secret');
final text = await pdf.read(locked, (doc) => doc.text());
await pdf.merge([locked, PdfInput(source)], output);
```

### A page selection

**`PdfPages`** — A page set is a `PdfPages`, and it is valid when you build it: `PdfPages.list` sorts the pages and throws `ArgumentError` for an empty list, a negative page and a page given twice. A range ends before its end: `PdfPages.range(0, 4)` is pages 0 to 3, as in `List.sublist`. When the order matters, `PdfPageOrder` keeps the order you give; `keepPages` keeps pages in document order.

Before:
```dart
await editor.deletePage(2);
await editor.selectPages([2, 0, 1]);
await editor.rotatePage(0, degrees: 90);
```
After:
```dart
await editor.removePages(PdfPages.single(2));
await editor.reorderPages(PdfPageOrder([2, 0, 1]));
await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
```

### The doors

**`edit`** — `pdf.open`, `pdf.edit` and `pdf.build` return a handle that you own, and only a handle has `dispose` and `save`. Three more kinds of call close the document for you: the scopes `read`, `rewrite` and `buildTo`, which run your function; the one-shots `readOnce`, `editOnce`, `info` and `resave`, which run one call; and the calls over several documents, such as `merge`, `split` and `compress`. A one-shot runs one call, and a second call throws `StateError`.

Before:
```dart
final copy = await pdf.edit(source);
await copy.addWatermark(-1, 'DRAFT');
await copy.deletePage(0);
await copy.save(output);
await copy.dispose();
```
After:
```dart
await pdf.rewrite(PdfInput(source), output, (e) async {
  await e.addWatermark('DRAFT');
  await e.removePages(PdfPages.single(0));
});
await pdf.editOnce(PdfInput(source), output).rotatePages(by: PdfRotation.r90);
```

### Sinks and ownership

**`DataSink`** — Whoever obtained a source or a sink closes it, so `DataSource` and `DataSink` have a `close()`. The library never closes one you pass; it closes the sink that a `sinkFor` of yours returns. `FileSource` and `FileSink` open through `await FileSource.open(file)` and `await FileSink.open(file)`. A sink of your own implements `abort(Object reason)`, which the library calls when the operation is cancelled or fails, so you no longer delete the half-written file.

Before:
```dart
final from = FileSource(File('in.pdf'));
final result = await FileSink.create(File('out.pdf'));
try {
  await pdf.compress(from, result);
} catch (_) {
  await result.close();
  await File('out.pdf').delete();
  rethrow;
}
await result.close();
```
After:
```dart
final result = await FileSink.open(File('out.pdf'));
try {
  await pdf.compress(PdfFile(File('in.pdf')), result);
} finally {
  await result.close();
}
```

### Errors

**`PdfError`** — A `PdfError` is a runtime failure and reaches you through the task; a `switch` over it is exhaustive. A mistake in your own code is not a `PdfError`: it throws `ArgumentError` or `StateError` before any I/O. `PdfInvalidArgument` is gone, and an engine refusal is `PdfEngineFailed`.

Before:
```dart
try {
  await editor.deletePage(99);
} on PdfPageRangeError catch (e) {
  print('${e.page} of ${e.pageCount}');
} on PdfEngineError catch (e) {
  print(e.message);
}
```
After:
```dart
try {
  await editor.removePages(PdfPages.single(99));
} on PdfPageOutOfRange catch (e) {
  print('${e.page} of ${e.pageCount}');
} on PdfEngineFailed catch (e) {
  print(e.message);
}
```

### Renamed

Each table holds one area. The left column is the 5.0.1 name, the right column what to write in 6.0.0.

#### Opening, sources and the instance

| 5.0.1 | 6.0.0 |
|:---|:---|
| `FileSource`, `FileSink.create` | `await FileSource.open(file)`, `await FileSink.open(file)` |
| `PdfDoc`, `PdfSugar`, `PdfStandalone` | `PdfDocument` and `PdfDocumentHandle`; the calls are members of `Pdf` |
| `PdfConfig(webLaneWorkerUrl:, maxLanes:)` | `PdfConfig(webWorkerUrl:, concurrency:)` |

#### Reading a document

| 5.0.1 | 6.0.0 |
|:---|:---|
| `title`, `author`, `subject`, `keywords`, `creator`, `producer`, `creationDate` of a document | `doc.metadata.title` and the rest; `creationDate` is a UTC `DateTime?` |
| `isEncrypted`, `requiresPassword`, `encryptionAlgorithm`, `permissions` | `doc.encryption`, which is null when the document is not encrypted |
| `extract({pages, format})` | `text({pages, format})`, or `extractText(output, {pages, format})` |
| `PdfExtractionFormat.plainText`, `.text` | `plain`, `layout` |
| `search(query:, pages:)`, `SearchResult` | `search(query, {pages})`, `PdfSearchHit` |
| `render`, `RenderedPage`, `extractImages`, `PdfImage` | `render(sinkFor)`, `PdfRenderedPage`, `extractImages(sinkFor)`, `PdfImageInfo` |
| `PdfRenderSize(maxWidth:, maxHeight:)`, `thumbnail(n)` | `PdfRenderSize.fit(maxWidth:, maxHeight:)`, `.dpi(n)` |
| `signatures`, `formFields`, `xfa`, `attachments` (getters) | the same names as methods |
| `validatePdfA`, `validatePdfUa`, `PdfValidationResult` | `PdfALevel` and `PdfUaLevel` levels, `PdfValidationReport` with `isCompliant` |
| `planSplitByBookmarks`, `PdfBookmarkSplit` | `bookmarkRanges`, `PdfBookmarkRange` with `start` and `end` |
| `classifyPage`, `PdfDocumentClassification` | `classifyPages({pages})`, `PdfDocumentKind` |
| `PdfPageInfo` with `index`, `rotation` as `int` | `page`, `mediaBox`, `cropBox`, `rotation` as `PdfRotation` |
| `PdfFormField` with `type`, `readOnly`, `required`, `PdfFormFieldType` | `kind`, `isReadOnly`, `isRequired`, `PdfFormFieldKind` |
| `PdfCheckedValue.checked` | `isChecked` |
| `size` of `PdfAttachment`, `serial`, `regions` | `sizeBytes`, `serialNumber`, `regionCount` |
| `PdfPermissions` with `print`, `modify`, `copy` and the rest | `canPrint`, `canModify`, `canCopy` and the rest |

#### Editing

| 5.0.1 | 6.0.0 |
|:---|:---|
| `PdfEditor.pageCount`, `version`, `isModified` (getters) | methods |
| `setTitle`, `setAuthor`, `setSubject`, `setKeywords`, `setProducer`, `setCreationDate` | `setMetadata(PdfMetadata)`, and `metadata()` to read |
| `rotatePage`, `rotateAllPages`, `setPageRotation` | `rotatePages(by:, pages:)`, `setRotation(rotation, pages:)` |
| `pageMediaBox`, `pageCropBox`, `setPageMediaBox`, `setPageCropBox` | `pageInfo`, `setMediaBox(box, {pages})`, `setCropBox(box, {pages})` |
| `deletePage`, `selectPages` | `removePages`, `keepPages` or `reorderPages` |
| `mergeFrom(source, {pages})` | `appendPages(PdfInput, {pages})` |
| `addWatermark(page, text)`, `addStamp(page, type:, rect:)`, `PdfStampType` | `addWatermark(text, {pages})`, `addStamp(stamp, bounds:, pages:)`, `PdfStamp` |
| `rotation` of `PdfWatermarkStyle` | `angleDegrees` |
| `embedFile`, `addRedaction` | `addAttachment`, `markRedaction(page, regions)` |
| `flattenForms({int? page})`, `flattenAnnotations` | `pages:` takes a `PdfPages` |
| `convertToPdfA` (level `int`, default 1) | `convertToPdfA` with a `PdfALevel`, default `a2` |
| `monoPpi`, `minSavings` of `PdfImagePolicy`; `bits`, `indexed`, `ppiMin`, `uses` of `PdfImageOutcome` | `bilevelPpi`, `minSavingsRatio`, `bitsPerComponent`, `isIndexed`, `minPpi`, `placementCount` |

#### Saving and encryption

| 5.0.1 | 6.0.0 |
|:---|:---|
| `PdfSaveOptions`, `PdfSaveOptions.fullRewrite(compress:)`, `PdfEncryption.config` | `PdfSave`, `PdfSave.full(deflate:)`, `PdfEncryption.password` |
| `PdfSaveOptions` with `incremental()` | `PdfSave.incremental()` appends and throws `PdfIncrementalRefused` when it cannot; `PdfSave.incrementalOrRewrite()` falls back to a full save |
| `PdfEncryptionAlgorithm.rc4_40`, `rc4_128`, `aes128`, `aes256` | `rc4Key40`, `rc4Key128`, `aesKey128`, `aesKey256` |
| `PdfEncryptionKeep`, `PdfPagesAll`, `PdfWatermarkCenter` and the other subclasses | not exported; call `PdfEncryption.keep()`, `PdfPages.all()`, the factories |

#### Building

| 5.0.1 | 6.0.0 |
|:---|:---|
| `addA4Page`, `addLetterPage`, `addPage(width:, height:)` | `addPage([PdfPageSize])` |
| `textField` (`defaultValue`), `checkbox` (`checked`), `PdfTextAlignment` | `value`, `isChecked`, `PdfAlignment` |
| `font`, `at` of a page | `setFont`, `moveTo(PdfPoint)` |

#### Conversions, values and errors

| 5.0.1 | 6.0.0 |
|:---|:---|
| `convertTo`, `convertToPdf`, `PdfDocumentFormat` | `convertToOffice`, `convertFromOffice`, `PdfOfficeFormat` |
| `PdfIoError`, `PdfEngineError`, `PdfPageRangeError`, `PdfCryptoError` | `PdfIoFailed`, `PdfEngineFailed`, `PdfPageOutOfRange`, `PdfCryptoFailed` |
| `bottom` of a `PdfRect` (`y + height`) | `top`; `bottom` is now `y` |
| `PdfColor` and every result and options type | `final` with value `==`; wrap one, do not extend it |
| `PdfSignatureInfo` | needs `coversWholeDocument` when you build one |
| `PdfCheckedValue` for a radio group, `PdfTextValue` for a combo box | `PdfChoiceValue` (`PdfMultiChoiceValue` for several options), or `PdfNoValue` |

### Removed

| Removed in 6.0.0 | Use instead |
|:---|:---|
| `pdf_oxide_bg.wasm` and `pdf_oxide_asyncify_bg.wasm` in a precache list, a hosting rule or a deploy script | the parts `pdf_oxide_bg.<n>.wasm` (and, with `asyncify: true`, `pdf_oxide_asyncify_bg.<n>.wasm`) that `pdf_oxide_manifest.json` lists. Run setup again, delete the old whole files from `web/pdf_manipulator/`, and serve `.wasm` as `application/wasm` |
| `compress(garbageCollect:)` | nothing: it always collects garbage. Its `images` default is now `PdfImagePolicy.lossless`; pass `PdfImagePolicy.ebook` for the old result |
| `imagesToPdf` on A4 pages | each page has its image's size; pass `page: PdfImagePage(size: PdfImagePageSize.fixed(PdfPageSize.a4()))` for A4 |
| `split`, `splitBySize`, `splitByBookmarks` | one `split(input, sinkFor, by: PdfSplitRule.every(n))`, or `.maxBytes(n)`, or `.bookmarks()` |
| `deletePages`, `reorderPages`, `movePage`, `rotatePages`, `rotateAllPages`, `flattenForms`, `embedFile`, `watermark`, `addStamp`, `addImageStamp`, `convertToPdfA` as one-shots | `pdf.editOnce(input, output)` and the edit |
| `applyRedactions` as a one-shot | `applyRedactions()` in a `pdf.rewrite` body |
| `eraseRegions`, `clearEraseRegions` | `redact(page, regions, overlay: const PdfRedactionOverlay.none())`, `clearRedactions()` |
| `encrypt`, `decrypt` | `pdf.resave(input, output, save: PdfSave.full(encryption: ...))` with `PdfEncryption.password` or `.remove()` |
| `extractPages` | `keepPages(PdfPages.list([0, 2]))`, or `reorderPages(PdfPageOrder([2, 0]))`, on `pdf.editOnce` |
| `registerFallbackFont` with bytes | the font is a `DataSource`: wrap bytes in `MemorySource(bytes)` |
| `PdfDoc.pages` | `await doc.pageInfo()` |
| `PdfDoc.formField(name)` | find the field in `await doc.formFields()` |
| `setFormFieldValue`, `setCheckboxFieldValue`, `removeFormField` and the other `setFormField…` | `editor.field(name).setValue(...)` and its siblings |
| `resizeImage`, `repositionImage` | `setImageBounds(page, name, bounds)` |
| `scrubMetadata`, `PdfSanitizeOptions` | `sanitize({.metadata, .applicationData})` |
| `PdfInvalidArgument` | an `ArgumentError` or a `StateError` for your own mistake, `PdfEngineFailed` for an engine refusal |
| `PdfSearchError`, `PdfExtractionFailed` | nothing threw them; delete their `catch` clauses |
| `fieldKeystroke`, `fieldFormat`, `fieldValidate`, `fieldCalculate`, `linkUrl`, `linkPage` | the `scripts:` and `link:` arguments of the call that writes the field or text |
| `done`, `newPageSameSize` | nothing: a page ends when the next is added or the document is saved |
| `toBits` of `PdfPermissions` | nothing: the library encodes the flags itself |

## From 4.2.0 to 5.0.0

5.0.0 renamed the editor's reads and changed how images are reduced. Any 4.x release migrates the same way: nothing broke between 4.0.0 and 4.2.0.

The snippets assume a `pdf`, `source`, `output`, `doc`, `editor` and `bytes` of the types in the Pdf API.

### Image reduction

**`optimizeImages`** — The quality and size knobs are a `PdfImagePolicy`. `reduceImages` returns a report; the count `optimizeImages` returned is `report.changed`.

Before:
```dart
final changed = await editor.optimizeImages(quality: 70, minSize: 128);
```

After:
```dart
final report = await editor.reduceImages(
  const PdfImagePolicy(jpegQuality: 70, minPixels: 128, convertCmykToRgb: true),
);
final changed = report.changed;
```

**`compress(imageQuality:)`** — `compress` takes a `PdfImagePolicy` too. Its default is now `PdfImagePolicy.ebook`, which also lowers images drawn above 225 ppi to 150 ppi. For the old behaviour, pass only the quality.

Before:
```dart
await pdf.compress(source, output, imageQuality: 70);
```

After:
```dart
await pdf.compress(source, output, images: const PdfImagePolicy(jpegQuality: 70));
```

### Reads are getters

**`getTitle`** — A read with no argument is a getter: `getTitle()` is `title`, and the same for `getAuthor`, `getSubject`, `getKeywords`, `getProducer`, `getCreationDate` and the document's `getSignatures`. The one read with an argument drops the `get`: `getPageMediaBox(page)` is `pageMediaBox(page)`.

Before:
```dart
final title = await editor.getTitle();
final box = await editor.getPageMediaBox(0);
final signed = await doc.getSignatures();
```

After:
```dart
final title = await editor.title;
final box = await editor.pageMediaBox(0);
final signed = await doc.signatures;
```

### Flattening

**`flattenAllAnnotations`** — It is `flattenAnnotations`, and both flattens take an optional `page`. Without it they flatten every page, as before.

Before:
```dart
await editor.flattenAllAnnotations();
await editor.flattenForms();
```

After:
```dart
await editor.flattenAnnotations();
await editor.flattenForms(page: 0); // or no page, for every page
```

### Redaction

**`applyRedactions`** — It returns a `PdfRedactionReport` instead of nothing. Awaiting it still applies the redactions, so code that ignores the result needs no change.

Before:
```dart
await editor.applyRedactions();
```

After:
```dart
final report = await editor.applyRedactions();
print('${report.glyphsRemoved} glyphs removed');
```

From 7.0.0 the counts have new names, and the report says which parts of the document may repeat what was removed: see [What a sanitize removes](#what-a-sanitize-removes).

### New optional arguments

**`mergeFrom`** — `mergeFrom` gains `pages:` and `embedFile` gains `description:`, `mimeType:` and `relationship:`. A call without them works as before.

Before:
```dart
await editor.mergeFrom(source);
await editor.embedFile('notes.txt', source);
```

After:
```dart
await editor.mergeFrom(source, pages: [0, 2]); // 0-based; no pages merges all
await editor.embedFile('notes.txt', source, mimeType: 'text/plain');
```

## From 3.0.0 to 4.0.0

4.0.0 changed only the build configuration in your app's pubspec. No Dart code changes.

### The engine configuration

**`keep`** — Three flat keys under `hooks: user_defines: pdf_manipulator:` replace the `trim` block: `keep` says which capabilities go in, `detector` how `keep: auto` finds them, and `build` what the engine is optimized for. An invalid configuration now fails the build with a message. After the change, run `dart run pdf_manipulator:setup` again for the web, without `--trim`.

Before:
```yaml
hooks:
  user_defines:
    pdf_manipulator:
      trim: auto
      trim-detector: scan
```

After:
```yaml
hooks:
  user_defines:
    pdf_manipulator:
      keep: auto
      detector: scan   # only with keep: auto; scan is the default, so this line can go
```

A list form moves the same way: `trim: {keep: [render]}` is `keep: [render]`.

## From 2.1.4 to 3.0.0

3.0.0 stopped bundling a 4.4 MB fallback font. 2.2.0 made this change first and was retracted; 3.0.0 is the release that carries it.

The snippets assume a `pdf`, `source`, `output`, `doc`, `editor` and `bytes` of the types in the Pdf API.

### CJK and emoji in form fields

**`registerFallbackFont`** — Flattening a form value that the field's font cannot draw (Chinese, Japanese, Korean, emoji) needs a font you register once. Without one the value is still saved; only its flattened look falls back to the field's font. The README's "CJK & emoji in form fields" says which font to pick.

Before:
```dart
await editor.flattenForms(); // a CJK value drew with the bundled font
```

After:
```dart
await pdf.registerFallbackFont(PdfFallbackFontKind.cjk, bytes); // .emoji for emoji
await editor.flattenForms();
```

### The detector name, only if you used 2.2.0

**`trim-detector: analyzer`** — The retracted 2.2.0 named its source-scan detector `analyzer`. It is `scan`, the default, so change the line or delete it.

Before:
```yaml
hooks:
  user_defines:
    pdf_manipulator:
      trim: auto
      trim-detector: analyzer
```

After:
```yaml
hooks:
  user_defines:
    pdf_manipulator:
      trim: auto
```

## From 1.0.6 to 2.0.0

2.0.0 replaced the web's two worker scripts with one. Only web apps change.

The snippets assume a `pdf`, `source`, `output`, `doc`, `editor` and `bytes` of the types in the Pdf API.

### The web worker

**`webLaneWorkerUrl`** — If you set the worker URLs yourself, the two settings are one.

Before:
```dart
final custom = Pdf(
  config: const PdfConfig(
    webCoordinatorUrl: 'pdf_manipulator/coordinator.js',
    webWorkerUrl: 'pdf_manipulator/worker.js',
  ),
);
```

After:
```dart
final custom = Pdf(
  config: const PdfConfig(webLaneWorkerUrl: 'pdf_manipulator/lane_worker.js'),
);
```

**`lane_worker.js`** — Setup writes `lane_worker.js` where it wrote `coordinator.js` and `worker.js`. Run `dart run pdf_manipulator:setup` again, delete the two old files from `web/pdf_manipulator/`, and change any precache list or hosting rule that names them.

Before:
```text
web/pdf_manipulator/coordinator.js
web/pdf_manipulator/worker.js
```

After:
```text
web/pdf_manipulator/lane_worker.js
```

## From 0.5.9 to 6.0.0

0.5.9 was the last release of the Android-only plugin. 6.0.0 is a different library with the same name, so every call changes. Four shifts cover most of the work:

| 0.5.9 | 6.0.0 |
|:---|:---|
| Android only | Android, iOS, macOS, Windows, Linux and the web |
| A file path in, the path of a temporary result file out | a `PdfInput` in (`PdfFile(File(path))` for a file), and the result written to a sink you choose (`await FileSink.open(File(path))`, or `MemorySink()` for bytes) |
| Page numbers start at 1 | page indexes start at 0: subtract 1 from every page number |
| `PlatformException` on failure; `cancelManipulations()` stops everything | a typed `PdfError`; every call returns a `PdfTask` you can cancel on its own |

You make one `Pdf()` for the app and `dispose()` it at the end; it replaces `PdfManipulator()`. Several changes to one file are one `pdf.rewrite`, which reads the file once and writes once.

The Before snippets assume a `plugin` (a `PdfManipulator`), a `path`, `pathA` and `pathB` (`String`) and `imagePaths` (`List<String>`). The After snippets assume a `pdf` (a `Pdf`), an `output` (a `DataSink`) and the same strings.

### Merge

**`mergePDFs`** — Pass the inputs in order; the first is the base and the others are appended whole.

Before:
```dart
final mergedPath = await plugin.mergePDFs(
  params: PDFMergerParams(pdfsPaths: [pathA, pathB]),
);
```
After:
```dart
await pdf.merge([PdfFile(File(pathA)), PdfFile(File(pathB))], output);
```

### Split

**`splitPDF`** — `pageCount` and `byteSize` are a `PdfSplitRule`. `split` asks your function for one sink per part and closes each one after its part. `pageRanges`, `pageRange` and `pageNumbers` (a new part before each listed page) become one `keepPages` per part.

Before:
```dart
final byCount = await plugin.splitPDF(
  params: PDFSplitterParams(pdfPath: path, pageCount: 2),
);
final bySize = await plugin.splitPDF(
  params: PDFSplitterParams(pdfPath: path, byteSize: 500000),
);
final byRange = await plugin.splitPDF(
  params: PDFSplitterParams(pdfPath: path, pageRanges: ['1-3', '4-6']),
);
```
After:
```dart
await pdf.split(
  PdfFile(File(path)),
  (part) => FileSink.open(File('part-${part.index}.pdf')),
  by: PdfSplitRule.every(2),
);
await pdf.split(
  PdfFile(File(path)),
  (part) => FileSink.open(File('part-${part.index}.pdf')),
  by: PdfSplitRule.maxBytes(500000),
);

// pages 1-3 in 0.5.9 are PdfPages.range(0, 3): indexes 0, 1 and 2
final first = await FileSink.open(File('pages-1-3.pdf'));
try {
  await pdf.editOnce(PdfFile(File(path)), first).keepPages(PdfPages.range(0, 3));
} finally {
  await first.close();
}
```

### Delete pages

**`pdfPageDeleter`** — Subtract 1 from each page number.

Before:
```dart
final resultPath = await plugin.pdfPageDeleter(
  params: PDFPageDeleterParams(pdfPath: path, pageNumbers: [2, 4]),
);
```
After:
```dart
await pdf.editOnce(PdfFile(File(path)), output).removePages(PdfPages.list([1, 3]));
```

### Reorder pages

**`pdfPageReorder`** — A `PdfPageOrder` keeps the order you give and drops the pages you leave out, as 0.5.9 did.

Before:
```dart
final resultPath = await plugin.pdfPageReorder(
  params: PDFPageReorderParams(pdfPath: path, pageNumbers: [3, 1, 2]),
);
```
After:
```dart
await pdf.editOnce(PdfFile(File(path)), output).reorderPages(PdfPageOrder([2, 0, 1]));
```

### Rotate pages

**`pdfPageRotator`** — `rotatePages` turns pages by an angle on top of their current rotation, as `rotationAngle` did. Pages that turn by the same angle go in one call; `setRotation` sets an absolute rotation instead.

Before:
```dart
final resultPath = await plugin.pdfPageRotator(
  params: PDFPageRotatorParams(
    pdfPath: path,
    pagesRotationInfo: [
      PageRotationInfo(pageNumber: 1, rotationAngle: 90),
      PageRotationInfo(pageNumber: 3, rotationAngle: 180),
    ],
  ),
);
```
After:
```dart
await pdf.rewrite(PdfFile(File(path)), output, (editor) async {
  await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
  await editor.rotatePages(by: PdfRotation.r180, pages: PdfPages.single(2));
});
```

### Rotate, delete and reorder in one pass

**`pdfPageRotatorDeleterReorder`** — One `rewrite` holds all three. 0.5.9 dropped the deleted pages from the order; with `reorderPages` you write the order without them, and any page you leave out is removed too.

Before:
```dart
final resultPath = await plugin.pdfPageRotatorDeleterReorder(
  params: PDFPageRotatorDeleterReorderParams(
    pdfPath: path,
    pagesRotationInfo: [PageRotationInfo(pageNumber: 1, rotationAngle: 90)],
    pageNumbersForDeleter: [2, 4],
    pageNumbersForReorder: [3, 1, 2],
  ),
);
```
After:
```dart
await pdf.rewrite(PdfFile(File(path)), output, (editor) async {
  await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
  await editor.reorderPages(PdfPageOrder([2, 0])); // pages 3 and 1; 2 and 4 are gone
});
```

### Compress

**`pdfCompressor`** — `imageScale` shrank every image by the same factor. A `PdfImagePolicy` gives a target resolution instead, in pixels per inch at the size the image is drawn, so a small logo and a full-page scan each get what they need. `imageQuality` is `jpegQuality`. `unEmbedFonts` is `unembedStandardFonts`.

Before:
```dart
final resultPath = await plugin.pdfCompressor(
  params: PDFCompressorParams(
    pdfPath: path,
    imageQuality: 70,
    imageScale: 0.5,
    unEmbedFonts: true,
  ),
);
```
After:
```dart
await pdf.rewrite(PdfFile(File(path)), output, (editor) async {
  await editor.reduceImages(
    const PdfImagePolicy(colorPpi: 150, grayPpi: 150, jpegQuality: 70),
  );
  await editor.unembedStandardFonts();
});

// without the fonts, one call that never makes the file larger
await pdf.compress(PdfFile(File(path)), output, images: PdfImagePolicy.ebook);
```

### Watermark

**`pdfWatermark`** — The text's look is a `PdfWatermarkStyle`, where it goes a `PdfWatermarkPosition`, and above or below the content a `PdfWatermarkLayer`; the table under the code maps each field.

Before:
```dart
final resultPath = await plugin.pdfWatermark(
  params: PDFWatermarkParams(
    pdfPath: path,
    text: 'DRAFT',
    fontSize: 80,
    opacity: 0.3,
    rotationAngle: 45,
    watermarkLayer: WatermarkLayer.overContent,
    positionType: PositionType.center,
  ),
);
```
After:
```dart
await pdf.editOnce(PdfFile(File(path)), output).addWatermark(
  'DRAFT',
  style: const PdfWatermarkStyle(fontSize: 80, opacity: 0.3, angleDegrees: 45),
  position: const PdfWatermarkPosition.center(),
  layer: PdfWatermarkLayer.foreground,
);
```

| 0.5.9 | 6.0.0 |
|:---|:---|
| `fontSize`, `opacity` | the same names in `PdfWatermarkStyle` |
| `rotationAngle` | `angleDegrees` |
| `watermarkColor` (a Flutter `Color`) | `color`, a `PdfColor` with red, green and blue from 0 to 1 |
| `WatermarkLayer.overContent`, `.underContent` | `PdfWatermarkLayer.foreground`, `.background` |
| `PositionType.center` | `PdfWatermarkPosition.center()` |
| `PositionType.topLeft`, `.topRight`, `.bottomLeft`, `.bottomRight` | `PdfWatermarkPosition.corner(PdfCorner.topLeft)` and its siblings |
| `PositionType.custom` with coordinate lists, and the other `PositionType` values | `PdfWatermarkPosition.exact(PdfRect(...))` |

### Encrypt

**`pdfEncryption`** — `resave` writes the file again with new encryption. The `allow…` flags become a `PdfPermissions` and the algorithm flags a `PdfEncryptionAlgorithm`; the tables under the code map each one.

Before:
```dart
final resultPath = await plugin.pdfEncryption(
  params: PDFEncryptionParams(
    pdfPath: path,
    userPassword: 'user',
    ownerPassword: 'owner',
    allowPrinting: true,
    allowCopy: true,
    encryptionAES256: true,
  ),
);
```
After:
```dart
await pdf.resave(
  PdfFile(File(path)),
  output,
  save: PdfSave.full(
    encryption: PdfEncryption.password(
      ownerPassword: 'owner',
      userPassword: 'user',
      algorithm: PdfEncryptionAlgorithm.aesKey256,
      permissions: const PdfPermissions(
        canModify: false,
        canAnnotate: false,
        canFillForms: false,
        canExtractForAccessibility: false,
        canAssemble: false,
      ),
    ),
  ),
);
```

`PdfPermissions` starts with every flag `true`, where 0.5.9 started with every `allow…` flag `false`, so set to `false` what you did not allow.

| 0.5.9 | 6.0.0 |
|:---|:---|
| `allowPrinting` | `canPrint` and `canPrintHighQuality` |
| `allowDegradedPrinting` | `canPrint` alone |
| `allowModifyContents` | `canModify` |
| `allowCopy` | `canCopy` |
| `allowModifyAnnotations` | `canAnnotate` |
| `allowFillIn` | `canFillForms` |
| `allowScreenReaders` | `canExtractForAccessibility` |
| `allowAssembly` | `canAssemble` |
| `standardEncryptionAES40`, `standardEncryptionAES128` (RC4, despite the names) | `PdfEncryptionAlgorithm.rc4Key40`, `.rc4Key128` |
| `encryptionAES128`, `encryptionAES256` | `PdfEncryptionAlgorithm.aesKey128`, `.aesKey256` |
| `encryptEmbeddedFilesOnly`, `doNotEncryptMetadata` | no equivalent: everything is encrypted |

### Decrypt

**`pdfDecryption`** — The password goes with the input, and `resave` writes the file again without encryption.

Before:
```dart
final resultPath = await plugin.pdfDecryption(
  params: PDFDecryptionParams(pdfPath: path, password: 'pw'),
);
```
After:
```dart
await pdf.resave(
  PdfFile(File(path), password: 'pw'),
  output,
  save: PdfSave.full(encryption: PdfEncryption.remove()),
);
```

### Validity and protection

**`pdfValidityAndProtection`** — `pdf.info` reads the facts of a document. A file that is not a valid PDF throws `PdfCorrupted`; a file that needs a password to open throws `PdfPasswordRequired` until you pass one. `encryption` is null when the file is not encrypted.

Before:
```dart
final result = await plugin.pdfValidityAndProtection(
  params: PDFValidityAndProtectionParams(pdfPath: path),
);
print('${result?.isPDFValid} ${result?.isOwnerPasswordProtected} '
    '${result?.isOpenPasswordProtected} ${result?.isPrintingAllowed}');
```
After:
```dart
try {
  final info = await pdf.info(PdfFile(File(path)));
  final encryption = info.encryption;
  print('protected: ${encryption != null}, '
      'printing allowed: ${encryption?.permissions.canPrint ?? true}');
} on PdfPasswordRequired {
  print('needs a password to open');
} on PdfCorrupted {
  print('not a valid PDF');
}
```

### Page sizes

**`pdfPagesSize`** — `pageInfo` lists every page with its index from 0, its boxes in points, its rotation and its label.

Before:
```dart
final sizes = await plugin.pdfPagesSize(
  params: PDFPagesSizeParams(pdfPath: path),
);
for (final size in sizes ?? <PageSizeInfo>[]) {
  print('${size.pageNumber}: ${size.widthOfPage} x ${size.heightOfPage}');
}
```
After:
```dart
for (final page in await pdf.readOnce(PdfFile(File(path))).pageInfo()) {
  print('${page.page}: ${page.mediaBox.width} x ${page.mediaBox.height}');
}
```

### Images to PDF

**`imagesToPdfs`** — Images are plain sources, one page per image at the image's size. `createSinglePdf: true` is one `imagesToPdf` call; for one PDF per image, call it once per image.

Before:
```dart
final pdfPaths = await plugin.imagesToPdfs(
  params: ImagesToPDFsParams(imagesPaths: imagePaths, createSinglePdf: true),
);
```
After:
```dart
final images = [for (final p in imagePaths) await FileSource.open(File(p))];
try {
  await pdf.imagesToPdf(images, output);
} finally {
  for (final image in images) {
    await image.close();
  }
}
```

### Cancel

**`cancelManipulations`** — Every call returns a `PdfTask`, a `Future` with `cancel()`. Awaiting a cancelled task throws `PdfCancelled`, and nothing is half-written. `pdf.dispose()` cancels everything.

Before:
```dart
await plugin.cancelManipulations();
```
After:
```dart
final task = pdf.merge([PdfFile(File(pathA)), PdfFile(File(pathB))], output);
task.cancel();
await pdf.dispose();
```

### Errors

**`PlatformException`** — A failure is a `PdfError` subtype that reaches you through the `await`; catch the cases you handle and let the rest fall to `PdfError`.

Before:
```dart
try {
  await plugin.mergePDFs(params: PDFMergerParams(pdfsPaths: [pathA, pathB]));
} on PlatformException catch (e) {
  print(e.message);
}
```
After:
```dart
try {
  await pdf.merge([PdfFile(File(pathA)), PdfFile(File(pathB))], output);
} on PdfPasswordRequired {
  print('ask for the password');
} on PdfError catch (e) {
  print(e.message);
}
```

### Types

| 0.5.9 | 6.0.0 |
|:---|:---|
| `PdfManipulator` | `Pdf` |
| `PDFMergerParams` | the arguments of `pdf.merge` |
| `PDFSplitterParams` | `PdfSplitRule`, or `keepPages` per part |
| `PDFPageDeleterParams` | `removePages` |
| `PDFPageReorderParams` | `reorderPages` with a `PdfPageOrder` |
| `PDFPageRotatorParams`, `PageRotationInfo` | `rotatePages(by:, pages:)` |
| `PDFPageRotatorDeleterReorderParams` | one `pdf.rewrite` with each edit |
| `PDFCompressorParams` | `PdfImagePolicy`, `unembedStandardFonts` |
| `PDFWatermarkParams`, `WatermarkLayer`, `PositionType` | `addWatermark` with `PdfWatermarkStyle`, `PdfWatermarkLayer`, `PdfWatermarkPosition` |
| `PDFEncryptionParams` | `PdfSave.full(encryption: PdfEncryption.password(...))` |
| `PDFDecryptionParams` | `PdfSave.full(encryption: PdfEncryption.remove())` |
| `PDFValidityAndProtectionParams`, `PdfValidityAndProtection` | `pdf.info`, `PdfDocumentInfo` |
| `PDFPagesSizeParams`, `PageSizeInfo` | `pageInfo`, `PdfPageInfo` |
| `ImagesToPDFsParams` | the arguments of `pdf.imagesToPdf` |
| `PlatformException` | `PdfError` |

Everything else 6.0.0 does is new to you: text, search, rendering, forms, signatures, redaction, PDF/A and Office conversion, and building PDFs from scratch. The [README](../README.md) shows each one.
