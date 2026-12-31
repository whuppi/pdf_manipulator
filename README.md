<!--
  Banner stays <picture> for GitHub's dark/light. pub.dev strips <picture>
  when sanitizing the README, so the publish step flattens it to the inner
  <img> via `tool/ci/release.sh --stamp-readme` (the repo copy is untouched).
  Drop both once pub.dev renders <picture>. Tracking:
  dart-lang/pub-dev#5923, dart-lang/pub-dev#6363, google/dart-neats#383.
-->
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)"  srcset="assets/banner_dark-web-min.webp">
    <source media="(prefers-color-scheme: light)" srcset="assets/banner_light-web-min.webp">
    <img alt="pdf_manipulator — cross-platform PDF manipulation for Dart & Flutter"
         src="assets/banner_light-web-min.webp" width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://pub.dev/packages/pdf_manipulator"><img src="https://img.shields.io/pub/v/pdf_manipulator.svg" alt="pub package"></a>
  <a href="https://pub.dev/packages/pdf_manipulator/score"><img src="https://img.shields.io/pub/likes/pdf_manipulator" alt="likes"></a>
  <a href="https://pub.dev/packages/pdf_manipulator/score"><img src="https://img.shields.io/pub/points/pdf_manipulator" alt="pub points"></a>
  <a href="https://github.com/whuppi/pdf_manipulator"><img src="https://img.shields.io/github/stars/whuppi/pdf_manipulator?style=flat&logo=github" alt="GitHub stars"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="license: MIT"></a>
</p>

PDFs are stubborn. This package makes them do as they are told, in Dart and Flutter: merge, split, render, extract, search, sign, encrypt, validate, convert, or build one from scratch.

Every operation runs off the main thread, and large files are read in chunks, except by Office-to-PDF conversion and the web's OPFS mode, which read the whole file. Any of it can be cancelled while it runs.

> like it? a [⭐ star](https://github.com/whuppi/pdf_manipulator) or [👍 like](https://pub.dev/packages/pdf_manipulator) is the entire marketing budget. [Bugs & features →](https://github.com/whuppi/pdf_manipulator/issues)

> **Upgrading from an earlier version?** The [migration guide](docs/MIGRATION.md) takes you from any release, the old Android-only plugin (0.x) included. Find your version in its first table and read the sections it names, in order.
>
> Each change shows the code before and after, and both are compiled against their versions, so you can also hand the guide to an AI assistant ([how](docs/MIGRATION.md#migrating-pdf_manipulator)).

| | What it does |
|:---|:---|
| **Read** | text (plain, Markdown, HTML), search, pages as PNG, the images inside, form fields, signatures |
| | attachments, annotations, the page ranges of top-level bookmarks |
| **Edit** | merge, split, remove, keep, reorder, move, rotate and crop pages; watermarks, stamps, attachments; fill and flatten forms; redact, not hide; metadata |
| **Secure** | encrypt, decrypt, sign, verify signatures, strip metadata and scripts |
| **Standards** | check a subset of the PDF/A and PDF/UA rules, convert to PDF/A |
| **Shrink** | compress, reduce images, drop embedded copies of the standard fonts |
| **Make** | pages with text, tables, shapes, images and form fields; photos to PDF |
| **Convert** | DOCX, PPTX and XLSX to PDF and back; XFA forms to AcroForm |

---

<details>
<summary><b>👀 Peek inside</b></summary>

- [Install](#install)
  - [Add the dependency](#add-the-dependency)
  - [Native](#native)
  - [Web](#web)
- [Quick start](#quick-start)
  - [Merge two PDFs](#merge-two-pdfs)
  - [One read, one edit](#one-read-one-edit)
  - [Stop a job](#stop-a-job)
- [Where the bytes come from, and where they go](#where-the-bytes-come-from-and-where-they-go)
- [Read, edit, make](#read-edit-make)
  - [Read a document](#read-a-document)
  - [Edit a document](#edit-a-document)
  - [Build from scratch](#build-from-scratch)
  - [One call for a whole file](#one-call-for-a-whole-file)
  - [I want to... (every call)](#i-want-to-every-call)
  - [Make a file PDF/A, or check one](#make-a-file-pdfa-or-check-one)
  - [CJK & emoji in form fields](#cjk--emoji-in-form-fields)
- [When something goes wrong](#when-something-goes-wrong)
- [The engine, and how to ship less of it](#the-engine-and-how-to-ship-less-of-it)
- [Where it runs](#where-it-runs)
  - [Browser support](#browser-support)
  - [How the web reads your file: the I/O modes](#how-the-web-reads-your-file-the-io-modes)
- [Not in the box](#not-in-the-box)
- [Docs](#docs)

</details>

---

## Install

One line in your pubspec. A phone or a desktop needs nothing more; the web needs one command.

### Add the dependency

```yaml
dependencies:
  pdf_manipulator:
```

### Native

Nothing to do. On iOS, Android, macOS, Windows, and Linux, the build hook downloads the right binary on first build.

### Web

One command, once:

```sh
dart run pdf_manipulator:setup
```

It fetches the prebuilt WASM engine, because the web can't download native assets by itself. **After any `pub upgrade`, run it again:** the asset is tied to the package version.

**Keep `pdf_manipulator_setup.json` with the other files.** Setup writes it too. When it names another version than your app runs, or is missing, the page refuses to run the engine, and the first operation throws `PdfUnsupported` naming the command.

An app with no `web/` folder is refused (`flutter create --platforms web .` makes one).

The rest is good to know:

- Run it from any folder of your app. The files land in `web/pdf_manipulator/`, replaced together, so a run that fails leaves the working set as it was.
- A run that was stopped while it swapped the files in? Run it again.
- With the default engine, setup needs no Rust: `dart run` first fetches the engine of your own machine, then setup fetches the web files.
- With `keep`, `build` or a failed download it compiles, and that needs Rust ([When a build needs Rust](#when-a-build-needs-rust)).
- In CI, `--check` fails when the installed files are not what this version and your pubspec would install. It writes nothing.

If that first fetch fails (a proxy or a filter in the way), run `flutter pub run pdf_manipulator:setup` instead: it runs no build hook and fetches the web files alone.

Pin the version too. Then no `pub upgrade` can raise it without you noticing and leave that fetched asset stale:

```yaml
# exact version
pdf_manipulator: X.Y.Z
```

<details>
<summary><b>🧰 all the setup commands</b></summary>

```sh
# web (default)
dart run pdf_manipulator:setup
# re-resolve (debugging)
dart run pdf_manipulator:setup --force web
# web files current? writes nothing
dart run pdf_manipulator:setup --check
# android|ios|macos|linux|windows: runs a flutter build
flutter pub run pdf_manipulator:setup <target>
```

An unknown flag is refused and nothing is written.

The command never carries config flags. `keep` and `build` live in your
pubspec (see The engine, and how to ship less of it) — web reads the same block native does.

Setup writes into `web/pdf_manipulator/`:

- `executor_worker.js`, `pdf_manipulator_engine.js` and `pdf_manipulator_engine_manifest.json`
- the wasm in parts of 16 MiB: `pdf_manipulator_engine_bg.0.wasm`, `pdf_manipulator_engine_bg.1.wasm`, and with `asyncify: true` the `pdf_manipulator_engine_asyncify_bg.<n>.wasm` ones
- thirteen faces in `fonts/` (twelve for the standard fonts, one for ZapfDingbats), with their licences in `fonts/OFL.txt`
- `pdf_manipulator_setup.json`, the record of the version, the pubspec settings and each file's hash that `--check` and the page read

Files that an earlier setup wrote and this version no longer uses are removed from that folder. A file of your own there is left alone and named in the output, and a file of setup's that you edited is replaced, with a line that says so.

</details>

<details>
<summary><b>🧩 wait — why does web need a setup step?</b></summary>

<br>

Flutter's build system automatically downloads native binaries for
iOS, Android, etc., but it doesn't support web assets (WASM, JS)
yet. The setup command fills that gap: it downloads the pre-built
WASM engine, or compiles it from the vendored Rust source if the
download isn't available.

This will go away when Dart/Flutter adds WASM/JS asset support to
build hooks. Tracking: [dart-lang/native#988](https://github.com/dart-lang/native/issues/988)

</details>

That's it — every platform now runs the full engine. **Before you ship: it can be up to 70% smaller.** One pubspec entry keeps only the features your app uses — [The engine](#the-engine-and-how-to-ship-less-of-it).

---

## Quick start

Start with the job that everybody has: two PDFs that should be one.

### Merge two PDFs

The ID scan and the proof of address, as one file for the portal. From bytes in memory (works on web too):

```dart
import 'package:pdf_manipulator/pdf_manipulator.dart';

// one Pdf instance, reused everywhere
final pdf = Pdf();

// the ID scan and the proof of address, as inputs
final idScan = PdfInput(MemorySource(idScanBytes));
final addressProof = PdfInput(MemorySource(addressProofBytes));

// where the merged PDF lands
final output = MemorySink();

// combine the two into the output
await pdf.merge([idScan, addressProof], output);

// take the pack's bytes, then dispose it
final pack = output.takeBytes();
await pdf.dispose();
```

A `MemorySource` is the bytes; `PdfInput` says "open these bytes as a PDF" (and carries the password, when there is one).

When is the engine ready?

| Your app runs | The engine |
|:---|:---|
| on the web | arrives at the first operation: `Pdf()` downloads nothing. To have it ready before that, call `await pdf.ensureInitialized()` at start-up |
| on mobile and desktop | is in your app, and `Pdf()` starts its thread at once |

`merge` opens every input and holds all of them until the merged file is written: with files, that is one open file for each, and up to 1 MiB of read buffer for each. macOS and iOS allow 256 open files by default, so merge hundreds of files in batches.

On mobile or desktop, point the same program at files; only the inputs, sink, and import change:

```dart
import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';
// adds PdfFile / FileSource / FileSink
import 'package:pdf_manipulator/io.dart';

final pdf = Pdf();

// read the two PDFs straight from disk; PdfFile opens and closes each file
final idScan = PdfFile(File('passport.pdf'));
final addressProof = PdfFile(File('utility-bill.pdf'));

// write the result straight to a file
final output = await FileSink.open(File('application-pack.pdf'));

// the merge call is the same
await pdf.merge([idScan, addressProof], output);

// flush the file, then dispose it
await output.close();
await pdf.dispose();
```

That's the shape of every **edit**: input in, sink out. Reading is the other shape: open a document and ask it questions, no sink needed.

### One read, one edit

Most jobs are one thing on one file. `readOnce` asks one question; `editOnce` makes one change and saves it:

```dart
print(await pdf.readOnce(PdfFile(File('bank-statement.pdf'))).text());

final output = await FileSink.open(File('statement-copy.pdf'));
// mark the statement as a copy before it goes out
await pdf
    .editOnce(PdfFile(File('bank-statement.pdf')), output)
    .addWatermark('COPY');
await output.close();
```

Each one opens the file, runs the call, saves when it is an edit, and closes the file.

Every read and every edit in this README works this way, apart from the facts read when a document opens (`pageCount`, `metadata` and the like) and the calls only an open editor has (marked ¹ under [Edit a document](#edit-a-document)). For several calls on one document, see [Read, edit, make](#read-edit-make).

### Stop a job

A long job that the user no longer needs? Stop it. Every operation is a **`PdfTask`**: an ordinary `Future` you `await`, plus a `cancel()` button.

Keep the task in a variable: `await` it as usual, and `cancel()` it to stop early, from a Cancel button or your widget's `dispose()`.

```dart
// run it and await it — your normal code
// starts running
final task = pdf.merge([idScan, addressProof], output);
try {
  await task;
  // success
  print(output.takeBytes().length);
} on PdfCancelled {
  // cancelled — the Pdf and everything else keep working
}
```

```dart
// stop it — from a Cancel button, or your widget's dispose()
// the await above now throws PdfCancelled
task.cancel();
```

Three rules and you're safe:

- **The `cancel()` call never throws** — it sends a stop request and returns. No `try/catch` needed; it's safe to call twice, and it does nothing after the task is done.
- **`PdfCancelled` only appears when you `await` the task** — never a half-finished result. That's the spot to wrap in `try/catch`.
- **Never await the task? Nothing to handle** — cancel it and move on, no error, no crash.

A cancelled edit leaves its document as it was, and a sink it wrote to gets `abort()`, so no half-written output stays behind.

To stop *everything*, **`pdf.dispose()`** cancels every operation and returns at once; it never waits for work in progress to end.

<details>
<summary><b>🧩 one <code>Pdf</code>, or one for each screen?</b></summary>

<br>

**Most apps need just one `Pdf` instance**: create it once, reuse it everywhere.

You'd want a second one when **two parts of your app should stop independently.** Say each screen runs its own PDF work: give each screen its own `Pdf`, then `dispose()` it when the user leaves, which cancels only *that* screen's jobs and leaves the rest running.

(With one shared `Pdf`, `dispose()` would stop everything, everywhere.)

Each `Pdf` instance runs its operations in parallel, on background workers it borrows from a shared pool. Want more or fewer at a time?

```dart
// default: max(2, cores ÷ 2)
final pdf = Pdf(config: PdfConfig(concurrency: 8));
```

</details>

---

## Where the bytes come from, and where they go

A PDF has to come from somewhere, and the result has to land somewhere. Every operation reads from a **source** and writes to a **sink**. The built-ins cover the usual places:

| Where | Read a PDF from it | Write the result to it |
|:---|:---|:---|
| Memory | `PdfInput(MemorySource(bytes))` | `MemorySink()`, then `takeBytes()` |
| A file (`io.dart`) | `PdfFile(file)` | `await FileSink.open(file)` |
| A picked browser file (`web.dart`) | `PdfInput(BlobSource(file))` | `MemorySink()` |
| A server, a database | your own `DataSource` | your own `DataSink` |

A `DataSource` (`MemorySource`, `FileSource`, `BlobSource`, or your own) is where the bytes are. What a call takes depends on what the bytes are:

| The bytes are | The call takes |
|:---|:---|
| a PDF to open | a `PdfInput`: a source plus its password |
| anything else: an image, a font, a Word file, a signing certificate | a plain `DataSource` |

**Passwords** go with the input: `PdfInput(source, password: 'secret')` or `PdfFile(file, password: 'secret')`. A PDF can have a user password and an owner password; either one opens it, so the input takes one.

The permission flags of a PDF (print, copy, change) are requests to viewer apps, not locks: this library reads and changes any PDF it can open.

**Closing:** whoever opened it closes it.

| Opened by | Closed by |
|:---|:---|
| you, like a `FileSink` or a `FileSource` | you |
| the library: the file of a `PdfFile`, and each sink your function returns to `split`, `render` or `extractImages` | the library, also after an error or a cancel |
| memory sources and sinks | nobody: they need no close |

<details>
<summary><b>🧩 what are sources & sinks, really? (+ rolling your own)</b></summary>

<br>

A **source** is how `pdf_manipulator` reads your PDF, mostly in small pieces (on the web, a source of up to 16 MiB is copied into the worker once, and OPFS mode copies the whole file):

```dart
abstract interface class DataSource {
  // how big are you?
  int get length;
  // count bytes from offset
  FutureOr<Uint8List> readAt(int offset, int count);
  // let go of what you hold
  FutureOr<void> close();
}
```

It only asks for pieces of at most 1 MiB — *"give me 64KB starting here"* for a small file, up to a megabyte for a large one — then the next bit, then the next. So you hand it a **reader**, not your whole file in one huge `Uint8List`.

(It jumps to any spot in the file, so a one-way stream like a live socket can't be a source; keep those in memory or a file first.)

A **sink** is the mirror:

```dart
abstract interface class DataSink {
  // here's a chunk of output
  FutureOr<void> write(Uint8List chunk);
  // the job failed or was cancelled: throw it all away
  FutureOr<void> abort(Object reason);
  // let go of what you hold
  FutureOr<void> close();
}
```

**Build your own** for any backing store. Here's a PDF on a server, streamed over HTTP, pulling only the byte ranges asked for, never the whole download:

```dart
import 'package:http/http.dart' as http;

class UrlSource implements DataSource {
  // length from a HEAD request
  UrlSource(this.uri, this.length);
  final Uri uri;
  @override
  final int length;

  @override
  Future<Uint8List> readAt(int offset, int count) async {
    final res = await http.get(
      uri,
      headers: {'range': 'bytes=$offset-${offset + count - 1}'},
    );
    return res.bodyBytes;
  }

  @override
  // nothing to let go of
  void close() {}
}

// then use it exactly like any other source
final doc = await pdf.open(PdfInput(UrlSource(uri, contentLength)));
```

A browser `Blob` from a file picker or a drag-and-drop needs no code of its own: `BlobSource` ships in `package:pdf_manipulator/web.dart`, and the engine reads it in place, with no copy (in OPFS mode the worker first copies it to its private storage):

```dart
import 'package:pdf_manipulator/web.dart';

// file is a web.File
final doc = await pdf.open(PdfInput(BlobSource(file)));
```

Same idea for a custom `DataSink`: implement `write(chunk)` for an upload stream, a database column, wherever the bytes should go, and `abort(reason)` to take them back (cancel the upload, delete the row), so a stopped job leaves nothing half-written.

</details>

Reading in pieces is also why memory stays small. Most operations hold at most 16 MiB over what the process held before them, whatever the file size. Reading the text of one page adds a fixed, tested number of bytes per piece of text on that page.

Some things cost more:

- an image drawn at full size holds its pixels while it is decoded
- a large JBIG2 or progressive JPEG image and a page with very many image placements need more
- a search with `limit: null` holds every hit
- a `merge` holds up to 1 MiB of read buffer for each input
- `convertToPdfA` holds the one metadata packet it patches
- converting an Office file to PDF reads the whole Office file into memory

A page's text extraction holds up to 8 MiB of fonts of 128 KiB or more, and a document keeps the two fonts it used last, whatever their size.

A file past the engine's limits is refused with `PdfUnsupported` ([When something goes wrong](#when-something-goes-wrong)), and `extractImages` leaves out an image it cannot decode.

**Don't change a file while a job reads it.** A browser file (`BlobSource`) that changes on disk while a job reads it fails that job with an I/O error. A native file is not watched: a file that got shorter fails the job, but bytes rewritten in place are read as they are.

**From inside a source, a sink or a sink factory, don't call a document of the same `Pdf`.** Such a call can wait for the operation that is waiting for it, so the library throws a `StateError` where it sees one.

What a source, a sink or a sink factory throws itself reaches you as a `PdfIoFailed` with it as the `cause`.

---

## Read, edit, make

There are three ways to call the library. They differ in one thing: who closes the document.

| | Read | Edit | Make | Closed by |
|:---|:---|:---|:---|:---|
| **One call** | `readOnce` | `editOnce` | `imagesToPdf` | the library |
| **A function** | `read` | `rewrite` | `buildTo` | the library |
| **A handle** | `open` | `edit` | `build` | you |

```dart
// one call: closed after the call
final text = await pdf.readOnce(input).text();
await pdf.editOnce(input, output).addWatermark('DRAFT');

// a function: one open for several calls, closed when the function returns
await pdf.rewrite(input, output, (editor) async {
  await editor.removePages(PdfPages.single(0));
  await editor.addWatermark('DRAFT');
});

// a handle: open as long as you need, closed by you
final doc = await pdf.open(input);
final cover = await doc.bitmap(0);
await doc.dispose();
```

Pick the smallest one that fits.

- One call is the shortest; a second call on the same `readOnce` or `editOnce` object throws `StateError`.
- A function opens the file once for many calls, and the library still closes it, also after an error or a cancel.
- A handle stays open as long as you need it, for example in a viewer.

Jobs on whole files are one call each, with inputs and sinks like everything else: `merge`, `split`, `compress`, `resave`, `info`, `sign`, `convertToOffice`, `convertFromOffice`, `convertXfaToAcroForm` ([One call for a whole file](#one-call-for-a-whole-file)).

Highlights below; every method and full signature lives in the [API reference](https://pub.dev/documentation/pdf_manipulator/latest/).

### Read a document

`pdf.read` opens the document, hands it to your function, and closes it afterwards, also after an error or a cancel. Here it prints the text and the form fields, makes a small PNG of every page, then looks for the rent:

```dart
final hits = await pdf.read(input, (doc) async {
  print('${doc.pageCount} pages · encrypted: ${doc.encryption != null}');

  print(await doc.text());
  for (final field in await doc.formFields()) {
    print('${field.name}: ${field.kind.name} = ${field.value}');
  }

  // every page as a PNG, each to the sink you return for it
  await doc.render(
    (page) => FileSink.open(File('page-${page.page}.png')),
    size: PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
  );

  return doc.search('rent');
});
```

Need it open longer, say for a viewer? `pdf.open(input)` gives you the document itself; `dispose()` it when you're done.

What you can read:

| Kind | Calls |
|:---|:---|
| Text | `text` (a string), `extractText` (to a sink, page by page, for long documents); plain text, Markdown or HTML |
| | `search` (page, text and bounds of each hit; plain text by default, with `regex`, `caseSensitive` and `wholeWord`) |
| Pictures | `bitmap` (one page, in memory), `render` (every page, each to its own sink; `PdfRenderSize.dpi(150)` by default), `extractImages` |
| Pages | `pageInfo` (size, crop box, rotation, label), `classifyPages`, `classifyDocument`, `bookmarkRanges`, `annotations` |
| Forms | `formFields`, `exportFormData` (FDF or XFDF), `xfa` |
| Signatures | `signatures`, `verifySignatures` (whether the signed bytes are intact and whether the file changed after signing; see [what is not checked](#checking-signatures)) |
| Standards | `validatePdfA`, `validatePdfUa` |
| Attachments | `attachments`, `extractAttachment` |
| Facts | `pageCount`, `version`, `isTagged`, `metadata`, `encryption`: read when the document opens, so no `await` |

`search` returns a `PdfSearchResults`: its `hits` and `isTruncated`.

- It gives at most 10,000 hits, the first of them in page order, unless `limit` says another number or `null`.
- With `regex: true`, the query is in the syntax of Rust's `regex` crate (no look-around, no back-reference), and an expression that does not parse throws a `FormatException`.
- Each hit's `bounds` and `rects` (one rectangle for each line of the match) are in the page's own space, before `/Rotate` turns it, so you can pass `rects` to `redact`.

**A render can succeed with text left out.** Text in a font that has no face (`isMissing`) is not painted, and the render still succeeds, so check it.

`render` writes PNG files by default, or raw RGBA rows with `format: const PdfRenderFormat.rgba()`. The function you pass gets a `PdfRenderTarget` (page and size), and `render` returns each page with its `substitutedFonts`.

**Treat the Markdown of a file you don't trust as untrusted.** In Markdown and HTML, what a page prints comes out as text, not as markup, with one exception: Markdown footnote definitions are not escaped.

A file that marks an object free reads it as null, even if its bytes are still there. The one exception: in a table of 21-byte entries in a file with no updates, a free mark that gives the object's exact position and generation is not believed.

Which pages? A `PdfPages` says so: `.all()`, `.single(3)`, `.range(0, 10)` (pages 0 to 9, like `List.sublist`), `.from(5)`, `.list([1, 4, 7])`. A list that is empty, negative or names a page twice throws `ArgumentError` when you build it.

### Edit a document

`pdf.rewrite` is for *many* changes to one PDF. It parses once, applies everything in memory, and writes once when your function returns. If your function throws, nothing is written:

```dart
await pdf.rewrite(input, output, (editor) async {
  await editor.setMetadata(const PdfMetadata(title: 'Rental application'));
  await editor.appendPages(PdfInput(appendix));
  await editor.removePages(PdfPages.single(4));
  await editor.addWatermark(
    'FINAL',
    pages: PdfPages.single(0),
    style: PdfWatermarkStyle(opacity: 0.15),
  );
  // 150 ppi, JPEG q75
  final report = await editor.reduceImages(PdfImagePolicy.ebook);
  print(
    '${report.changed} images, '
    '${report.bytesBefore} → ${report.bytesAfter} bytes',
  );
});
```

Need the editor open longer? `pdf.edit(input)` gives it to you; `save(output)` and `dispose()` it yourself.

What you can edit:

| Kind | Calls |
|:---|:---|
| Pages | `removePages`, `keepPages` (in document order), `reorderPages` (a `PdfPageOrder`, in your order), `movePage`, `appendPages` ¹ |
| | `rotatePages` (relative), `setRotation` (absolute) |
| Page boxes | `setMediaBox`, `setCropBox` (`null` removes the crop), `cropMargins` |
| Marks | `addWatermark`, `addStamp`, `addImageStamp`, `addAttachment` (with description, mime type and relationship) |
| Forms | `editor.field(name)` ¹, `flattenForms`, `flattenAnnotations` (each takes `pages:`) |
| Images and fonts | `pageImages` ¹ with `setImageBounds`, `reduceImages`, `unembedStandardFonts` |
| Removal | `redact`, `markRedaction` / `applyRedactions` / `clearRedactions` ¹ |
| | `sanitize` (metadata, application data, scripts, attachments, multimedia, web links, external actions) |
| Document | `setMetadata`, `convertToPdfA` |
| Read back ¹ | `pageCount`, `version`, `isModified`, `metadata`, `pageInfo` |

¹ On the editor of `rewrite` and `edit` only. Every other edit also works as one call. Two that the application pack needs:

- the scan that came out sideways gets a quarter turn: `pdf.editOnce(input, output).rotatePages(by: .r90)`
- the long bank statement is cut down to the one page the portal asked for: `pdf.editOnce(input, output).keepPages(PdfPages.single(3))`

An edit that takes pages checks all of them before it changes one: a page the document does not have fails with `PdfPageOutOfRange`, and the document stays as it was. A page that the other document of `appendPages` does not have fails with `PdfEngineFailed`.

`sanitize` takes a set of `PdfSanitizeCategory`, with no default: `metadata`, `applicationData`, `scripts`, `attachments`, `multimedia`, `webLinks` and `externalActions`.

- `PdfSanitizeCategory.values.toSet()` is everything this version can remove.
- It returns a `PdfSanitizeReport` with the count removed of each (`removedCounts`).
- `externalActions` leaves two rare actions: a `Thread` that names another file, and a `Named` action that runs a command of the viewer.
- No category removes actions that stay inside the document, bookmarks, form field values, layers, comments, thumbnails, page labels or pages outside the page tree.
- A form that has only an XFA layer cannot lose its scripts: the call throws `PdfUnsupported`, so run `pdf.convertXfaToAcroForm` first.

`flattenAnnotations` takes the stamps added earlier in the same session too.

- It leaves links, file attachments and media, hidden annotations, signature fields and `/Redact` marks as they are, and `flattenForms` also leaves a signature field a field.
- A page appended in this session can't be stamped or flattened yet: `addStamp` refuses it, and a flatten of one with something to draw throws `PdfUnsupported`; save, reopen and flatten there.

`pageImages` lists the images a form draws too, each with its `formPath`, and `setImageBounds` takes the placement you listed, with `bounds` the box of the image as drawn. `addImagePage` and `addImageStamp` show a photo the way up its EXIF orientation says.

#### Form fields

A form gets filled one field at a time. Each field is edited through `editor.field(name)`:

```dart
await editor.field('name').setValue(const PdfFormFieldValue.text('Ada'));
await editor.field('agree').setValue(const PdfFormFieldValue.checked(true));
await editor.field('country').setValue(const PdfFormFieldValue.choice('DE'));
// a multi-select list
await editor
    .field('tags')
    .setValue(const PdfFormFieldValue.choices(['a', 'c']));
// clear it
await editor.field('name').setValue(const PdfFormFieldValue.none());
```

A field also has `setReadOnly` / `setRequired` / `setFlags`, `setTooltip`, `setBounds`, `setMaxLength`, `setAlignment`, `setBackgroundColor` / `setBorderColor` / `setBorderWidth` / `setAppearance`, and `remove`.

A choice that is not an option of the field throws `PdfEngineFailed` and changes nothing. `flattenForms` draws a push button that holds no appearance in the file as an empty box, without its caption.

#### Save options

How the result is written is a choice too: write the file again, or append to it. Passed as `save:` to `rewrite`, `editOnce`, `resave`, `merge` or `editor.save`:

- `PdfSave.full()` — default; writes the file again, deflates the streams at the best level and drops unused objects. Its other settings:
  - `deflate` (`PdfDeflate.none`, `.fast`, `.balanced`, `.best`), `garbageCollect`, `useObjectStreams`
  - `mergeDuplicates` (one copy of identical images, ICC profiles and fonts)
  - `pruneResources` (drop page resources nothing draws)
- `PdfSave.full(encryption: ...)` — encrypt on save (or `PdfEncryption.remove()` to strip it; `PdfEncryption.keep()` is the default).
- `PdfSave.incremental()` — appends the changes to the original bytes, so an existing signature stays valid.
  - An edit an append cannot carry (a removed page, a redaction) throws `PdfIncrementalRefused` and writes nothing.
- `PdfSave.incrementalOrRewrite()` — appends when it can, writes the file again when it can't. The rewrite breaks a signature, as any full save does.

#### Redaction

Redaction removes the content; it does not only hide it. `redact` does it in one step; `markRedaction` queues marks and `applyRedactions` removes them all at once:

```dart
// the account number: removed, not only hidden
await editor.redact(0, [PdfRect(x: 72, y: 700, width: 200, height: 20)]);

await editor.markRedaction(0, [
  PdfRect(x: 72, y: 650, width: 200, height: 20),
]);
// pending marks on this page
print(await editor.redactionCount(0));
final report = await editor.applyRedactions();
print(
  '${report.removedGlyphCount} glyphs and '
  '${report.removedImageCount} images removed',
);
```

A redaction removes what the page holds under the region: text, images, drawings, annotations, viewports, and form fields with their values. A page the engine can't read well enough to tell what is there throws `PdfUnsupported`, and nothing is redacted.

**A redaction works on the page, under the region. The rest of the file can still repeat what you removed.** What stays:

- Bookmark titles, the document's metadata and its attached files are not on the page, so they stay even when they repeat a removed word.
- `sanitize({.metadata, .attachments})` removes the metadata and attached files, and no call removes bookmarks.
- An embedded font program stays as it is, so it still holds the outlines of the removed letters.

`report.unredactedParts`, a set of `PdfUnredactedPart`, lists the parts of this document that may repeat what you removed: `bookmarks`, `metadata`, `attachments`, `formValues` of the fields that are left and `hiddenPages` outside the page tree. It is empty when there are none.

Not read:

- the notes and authors of annotations outside the regions (on this page too)
- link addresses and the names of link targets
- layer names, page labels, the titles of article threads
- the metadata of document parts, the colour names of preseparated pages
- the same word on another page

And the box itself? A black one is drawn over each region by default: `overlay: PdfRedactionOverlay.fill(PdfColor.red)` for another colour, `PdfRedactionOverlay.none()` for no box.

The pixels of an image under a region are filled with the overlay's colour, or black with `.none()`, and an image wholly under a region is removed.

### Build from scratch

`pdf.buildTo` hands your function an empty PDF; add pages, then content. The library saves it when your function returns. Here it writes a cover sheet for the receipts:

```dart
await pdf.buildTo(output, (builder) async {
  await builder.setMetadata(
    const PdfMetadata(title: 'Receipts for the deposit'),
  );

  // A4
  final page = await builder.addPage();
  await page.heading(1, 'Receipts');
  await page.paragraph('Paid in March.');
  await page.table(
    const [
      PdfTableColumn('Item', width: 300),
      PdfTableColumn('Amount', width: 100, align: PdfAlignment.right),
    ],
    const [
      [PdfTableCell('Deposit'), PdfTableCell('1200')],
    ],
  );
  await page.textField(
    'notes',
    PdfRect(x: 50, y: 400, width: 300, height: 100),
  );
  await page.text(
    'example.com',
    link: const PdfLink.url('https://example.com'),
  );
});
```

Need the builder open longer? `pdf.build()` gives it to you; `save(output)` and `dispose()` it yourself.

What the builder gives you:

- **Pages:** `addPage()` (A4), `addPage(PdfPageSize.letter())`, `addPage(PdfPageSize.points(400, 300))`, and `addImagePage` for a page that is one picture, at the picture's size unless you name one.
  - Photos to a PDF in one call, such as phone photos of receipts: `pdf.imagesToPdf([a, b], output)`.
- **Text:** `text` / `appendText` (with a `PdfTextStyle`, a `PdfLink` or a `PdfMarkup`), `heading`, `paragraph`, `textIn`, `columns`, `footnote`.
  - Also `space`, `newline`, `setFont`, `moveTo` (a `PdfPoint`).
- **Drawing:** `image`, `rect` (filled, stroked or both), `line`, `table`, `horizontalRule`, `stickyNote`, `freeText`, `stamp`, `watermark`.
- **Form fields:** `textField`, `checkbox`, `radioGroup` and `comboBox`, each with Acrobat JavaScript actions (`PdfFieldScripts`), `pushButton` and `signatureField`.
  - All but `signatureField` take `isReadOnly`, so the person who opens the file cannot change or click them.
- **Page actions:** `onOpen`, `onClose`.

A page ends when the next one is added or the document is saved.

### One call for a whole file

A whole file in, a result out, one call each. The first is for the portal that refuses anything over 2 MB:

```dart
// smaller: streams deflated, unused objects dropped, no image pixel changed
await pdf.compress(input, output);
// images to 150 ppi
await pdf.compress(input, output, images: PdfImagePolicy.ebook);

// encrypt, or decrypt, with no other change
await pdf.resave(
  input,
  output,
  save: PdfSave.full(
    encryption: PdfEncryption.password(
      ownerPassword: 'secret',
      algorithm: PdfEncryptionAlgorithm.aesKey256,
    ),
  ),
);
await pdf.resave(
  PdfInput(source, password: 'secret'),
  output,
  save: PdfSave.full(encryption: PdfEncryption.remove()),
);

// one file per 5 pages; or .maxBytes(5000000), or .bookmarks()
final parts = await pdf.split(
  input,
  (part) => FileSink.open(File('part-${part.index}.pdf')),
  by: PdfSplitRule.every(5),
);

// the application form still needs a signature
await pdf.sign(
  input,
  output,
  credentials: PdfSigningCredentials.pkcs12(certificate, 'p12-password'),
);

// or .pptx, .xlsx
await pdf.convertToOffice(input, output, format: .docx);
await pdf.convertFromOffice(docx, output, format: .docx);

// page count, version, metadata, encryption
final info = await pdf.info(input);
```

The promises and the refusals:

- `compress` never makes a file larger: if the result is not smaller, the output gets the input's bytes as they are.
  - The image presets are `PdfImagePolicy.screen`, `.ebook`, `.print` and `.lossless` (the default).
- `resave` is an edit with no change: it saves the file again with the `PdfSave` you give it.
- `split` asks your function for a sink before each part and closes it after the part. It returns each part's `index`, `start` and `end` page and, for `.bookmarks()`, its `title`.
- `merge` appends the whole of each input to the first one. For only some pages, use `appendPages` in `rewrite`.
- `sign` keeps the earlier signatures and appends one update section. An encrypted input is refused with `PdfUnsupported`.
- `convertToOffice` throws `PdfUnsupported`, naming the limit, for an image over a size or scan limit.

#### Checking signatures

`doc.verifySignatures()` answers `null` for an unsigned file, else a `PdfDocumentSignatureStatus`: `valid`, `changedAfterSigning`, `invalid` or `notChecked`.

`changedAfterSigning` means that every signature holds, but after one of them the file holds more than later signatures and validation data, or more than that signature permits.

`doc.signatures()` lists each one with its `status`, the `digest` it used, the certificate and its SHA-256 fingerprint, what was appended after it (`updatesAfterSigning`) and how many bytes it covers (`signedSizeBytes`).

- The judgment of what was appended is this package's list of allowed updates, not a proof: anything it does not know reads as `other`.
- 7.0.0 reports form filling and annotations as `other` too; the values `formFilling` and `annotations` come from a later release.
- A signature also has `permittedUpdates`, the most the signer permits after it (its DocMDP level), or null when it sets no limit.
- A signature in a file whose cross-reference table had to be rebuilt reads `notChecked`.

A `valid` answer does not say:

- what the signer saw before signing: a document prepared to show one thing and reveal another is signed honestly, and only the later update can be reported
- that a later signature leaves the page looking the same: a drawn one can cover what was there
- form filling and annotations after signing: both read as a change, whatever a certifying `/DocMDP` signature permits
- that the certificate is trusted or unrevoked: compare `certificate.sha256Fingerprint` with the signers you trust
- when it was signed: no timestamp is verified, and `signingTime` is the file's own claim
- that the hash is strong: SHA-1 is broken for collisions, so check `digest`

### I want to... (every call)

Every call, one line each, grouped like the sections above. In the table:

- `input` is a `PdfInput` and `output` a `DataSink`
- `doc` is the document of `pdf.read` or `pdf.open`
- `e` is the editor of `pdf.rewrite(input, output, (e) async { ... })`
  - for one edit, `pdf.editOnce(input, output)` works the same, except for the calls only the editor has: `appendPages`, `field`, `pageImages`, the redaction marks and the read-backs
- `b` is the builder of `pdf.buildTo`

<details>
<summary><b>🧰 every call, one line each</b></summary>

| I want to | Do this |
|:---|:---|
| **Open, use, close** | |
| run one read | `await pdf.readOnce(input).search('rent')` |
| read a document and let the library close it | `await pdf.read(input, (doc) => doc.text())` |
| keep a document open for many reads | `final doc = await pdf.open(input)`, then `await doc.dispose()` |
| get the page count, version, metadata and encryption | `await pdf.info(input)` |
| make one edit | `await pdf.editOnce(input, output).addWatermark('DRAFT')` |
| make several edits and save once | `await pdf.rewrite(input, output, (e) async { ... })` |
| keep an editor open | `final editor = await pdf.edit(input)`, then `await editor.dispose()` |
| encrypt, decrypt or recompress with no edit | `await pdf.resave(input, output, save: PdfSave.full(encryption: PdfEncryption.remove()))` |
| build a document and let the library save it | `await pdf.buildTo(output, (b) async { ... })` |
| keep a builder open | `final builder = await pdf.build()`, then `await builder.dispose()` |
| **Whole files** | |
| merge PDFs | `await pdf.merge([PdfInput(a), PdfInput(b)], output)` |
| split a PDF | `await pdf.split(input, (part) => sink, by: PdfSplitRule.every(5))` |
| make a PDF smaller | `await pdf.compress(input, output)` |
| make a PDF from images | `await pdf.imagesToPdf([a, b], output)` |
| sign a PDF | `await pdf.sign(input, output, credentials: credentials)` |
| convert a PDF to DOCX, PPTX or XLSX | `await pdf.convertToOffice(input, output, format: .docx)` |
| convert a DOCX, PPTX or XLSX to PDF | `await pdf.convertFromOffice(docx, output, format: .docx)` |
| convert an XFA form to an AcroForm | `await pdf.convertXfaToAcroForm(input, output)` |
| **Text and pictures** | |
| get the text as a string | `await doc.text()` |
| write the text to a sink | `await doc.extractText(sink)` |
| search the text | `await doc.search('rent')` |
| render one page to bytes | `await doc.bitmap(0)` |
| render pages to files | `await doc.render((page) => sinkFor(page))` |
| extract the images | `await doc.extractImages((image) => sinkFor(image))` |
| **Pages** | |
| read the size, rotation and label of the pages | `await doc.pageInfo()` |
| read the page range of each bookmark | `await doc.bookmarkRanges()` |
| classify the pages | `await doc.classifyPages()` |
| classify the whole document | `await doc.classifyDocument()` |
| append pages of another PDF | `await e.appendPages(PdfInput(other), pages: PdfPages.range(0, 2))` |
| remove pages | `await e.removePages(PdfPages.list([1, 3]))` |
| keep some pages, in document order | `await e.keepPages(PdfPages.from(2))` |
| put the pages in a new order | `await e.reorderPages(PdfPageOrder([2, 0, 1]))` |
| move a page | `await e.movePage(from: 3, to: 0)` |
| rotate pages | `await e.rotatePages(by: .r90, pages: PdfPages.single(0))` |
| set the rotation of pages | `await e.setRotation(.r0)` |
| resize the pages | `await e.setMediaBox(PdfRect(x: 0, y: 0, width: 595, height: 842))` |
| crop the pages, or remove the crop | `await e.setCropBox(null)` |
| trim the margins off every page | `await e.cropMargins(top: 36, bottom: 36)` |
| **Marks and annotations** | |
| watermark the pages | `await e.addWatermark('DRAFT', pages: PdfPages.range(0, 3))` |
| stamp the pages | `await e.addStamp(.draft, bounds: PdfRect(x: 50, y: 700, width: 120, height: 40))` |
| stamp a page with an image | `await e.addImageStamp(logo, bounds: PdfRect(x: 50, y: 700, width: 80, height: 40), pages: PdfPages.single(0))` |
| list the annotations of a page | `await doc.annotations(0)` |
| flatten the annotations | `await e.flattenAnnotations(pages: PdfPages.single(0))` |
| **Forms** | |
| read the form fields | `await doc.formFields()` |
| fill a form field | `await e.field('name').setValue(const PdfFormFieldValue.text('Ada'))` |
| flatten the form | `await e.flattenForms()` |
| export the form values | `await doc.exportFormData(sink)` |
| read the XFA packet | `await doc.xfa()` |
| **Attachments** | |
| list the attached files | `await doc.attachments()` |
| write an attached file to a sink | `await doc.extractAttachment('notes.txt', sink)` |
| attach a file | `await e.addAttachment('notes.txt', notes)` |
| **Removal** | |
| redact a region permanently | `await e.redact(0, [region])` |
| erase a region and draw no box | `await e.redact(0, [region], overlay: .none())` |
| remove metadata, scripts, attached files, web links | `await e.sanitize({.metadata, .scripts, .attachments, .webLinks})` |
| **Signatures and standards** | |
| list the signatures | `await doc.signatures()` |
| verify the signatures | `await doc.verifySignatures()` |
| validate PDF/A | `await doc.validatePdfA()` |
| validate PDF/UA | `await doc.validatePdfUa()` |
| convert to PDF/A | `await e.convertToPdfA()` |
| **Images, fonts and metadata** | |
| shrink the images | `await e.reduceImages(PdfImagePolicy.ebook)` |
| move or resize an image on a page | `await e.setImageBounds(0, (await e.pageImages(0)).first, PdfRect(x: 0, y: 0, width: 200, height: 100))` |
| remove embedded copies of the standard fonts | `await e.unembedStandardFonts()` |
| set the title and other metadata | `await e.setMetadata(const PdfMetadata(title: 'Rental application'))` |
| **Build** | |
| add a page and write on it | `final page = await b.addPage()`, then `await page.paragraph('Thank you.')` |

</details>

### Make a file PDF/A, or check one

PDF/A is for the copy that must be kept for years. Two jobs here: `convertToPdfA` makes a file PDF/A, and `validatePdfA` checks one.

**`convertToPdfA` either claims its file or changes nothing.** When it changes nothing, it throws `PdfAConversionRefused`, which lists what it could not fix. It fixes only what keeps the content as it is.

What it does to the file:

- It adds the metadata, the output intent and the file identifier, and removes what PDF/A forbids.
- It returns a `PdfAConversionReport`: the level the file now claims and each fix, with the clauses of ISO 19005 it cleared.

Save with `PdfSave.full()`, the default.

Fonts take the most words. `convertToPdfA` embeds a substitute for Helvetica, Times and Courier (and for Arial, Times New Roman and Courier New) when the PDF names them without embedding them. The substitute is the face you give in `PdfConfig.fonts`, else the bundled one, which `render` brings.

Some weights and widths of those families are not among the bundled faces (Helvetica-Narrow, Arial-Black).

For one whose widths the file states, and whose descriptor does not mark it symbolic or script, it embeds the nearest face with each glyph scaled sideways to those widths, so no line moves. It names that face in the report's `fontSubstitutions`.

A font of any other family, ZapfDingbats aside, throws `PdfFontMissing`.

These make it throw:

- a font it cannot embed:
  - Symbol, always
  - a font the PDF names without embedding that has no such substitute and no face in `PdfConfig.fonts`, which throws `PdfFontMissing` naming it
  - a face whose licence forbids embedding, which throws `PdfFontNotEmbeddable`
- text drawn with a character code the font's encoding does not name, or a glyph the embedded font lacks
- CMYK colour with no CMYK output intent
- a hidden annotation, a forbidden annotation type or an XFA form
- a value past PDF/A's limits
- an annotation or form field whose appearance it cannot draw

A form field with no appearance is drawn with a face of `PdfConfig.fonts`, the standard faces included, and throws `PdfFontMissing` when they hold no face for its font. With `pdfa` kept but not `render`, an annotation that needs its appearance drawn is refused with a message that names `render`.

Levels `a1`, `a2` and `a3` are covered. A file converted at `a1` is saved as PDF 1.4 with a classic cross-reference table and no object streams, and its metadata stream has no filter.

A file whose content PDF/A-1 does not allow and the conversion cannot change without changing what it shows, such as transparency or a JPEG 2000 image, is refused: the call throws `PdfAConversionRefused` and changes nothing.

`validatePdfA` checks a subset of the rules of PDF/A-1, PDF/A-2 and PDF/A-3 at level b: the file's structure and bytes, the XMP metadata, fonts and glyphs, colour and graphics, annotations, actions, forms, and embedded files.

`validatePdfUa` checks tagging, the language, the title, the structure tree, figures, tables, form fields and annotations. It has no font rule, so a pass is not a claim of PDF/UA conformance.

### CJK & emoji in form fields

Filling a form with text the field's own font cannot draw (Japanese, Korean, Chinese, emoji) needs a fallback font. The binary doesn't bundle one (that's multiple MB most apps never use) — you give one in `PdfConfig.fonts`, and every fill of that `Pdf` uses it.

**1. Download a font.** Any complete `.ttf` or `.otf` file that names its face works, if its licence allows embedding:

- For Chinese, Japanese, or Korean: pick the Noto Sans font for your language:
  - [Noto Sans SC](https://fonts.google.com/noto/specimen/Noto+Sans+SC) (Simplified Chinese)
  - [Noto Sans TC](https://fonts.google.com/noto/specimen/Noto+Sans+TC) (Traditional Chinese)
  - [Noto Sans JP](https://fonts.google.com/noto/specimen/Noto+Sans+JP) (Japanese)
  - [Noto Sans KR](https://fonts.google.com/noto/specimen/Noto+Sans+KR) (Korean)
  - If your forms mix several of these languages, [notofonts/noto-cjk](https://github.com/notofonts/noto-cjk) has combined files that cover all of them at once — a bigger file, but one registration.
- For emoji: [Noto Emoji](https://fonts.google.com/noto/specimen/Noto+Emoji). Use this black-and-white font: baked emoji come out as black-and-white shapes, like printed text.
  - Color is not possible here — PDF text is drawn from character shapes in one color, and no PDF tool can bake a color emoji font into text.
  - The stored value keeps the real emoji character either way.

**2. Put the file in your app's assets** and declare it in `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/fonts/NotoSansSC-Regular.ttf
```

**3. Give the instance the font when you create it**, in `PdfConfig.fonts`:

```dart
final fontBytes = await rootBundle.load(
  'assets/fonts/NotoSansSC-Regular.ttf',
);
final pdf = Pdf(
  config: PdfConfig(
    fonts: PdfFonts(
      fallbacks: [PdfFont(MemorySource(fontBytes.buffer.asUint8List()))],
    ),
  ),
);
```

List an emoji font next to it the same way. The rest is what to expect from it.

**No fallback that covers the text?** `setValue` still succeeds: the value is stored correctly and readers with their own fonts display it. A flatten has to draw it, so `flattenForms` and `flattenAnnotations` throw `PdfFontMissing`.

**Order.** The fallbacks are tried in the order listed: the first whose character map covers the text draws it, so one file for each language and one for emoji work as well as a combined file.

**Reach.** The fonts belong to the instance and reach every platform alike. The machine's own fonts are never read.

**Memory.** The fonts stay in memory from the first call until `dispose()`, which keeps one background worker for the instance — that is what makes every later fill fast. A worker that needed a lot of memory for one call is ended after it, and the next call sends the fonts to another.

Each background worker holds its own copy, so when one language is enough, prefer the single-language file over the combined one.

**File size.** A form field a user can edit embeds the whole fallback once, so a character typed later has a glyph. With a CJK fallback that adds about 4.5 MB to the file, however many fields use it.

**Not only forms.** The same fallbacks draw the text a builder or an office import writes: paragraphs, tables, headers and footers, watermarks, free text and the text of form fields. A paragraph wraps by the width of each character in the face that draws it.

With the default engine and standard fonts, Greek, Cyrillic and Latin Extended need no fallback, since the bundled sans covers them; a build without `render`, or `PdfStandardFonts.none()`, has no bundled sans.

The bundled faces draw every common mark of ZapfDingbats, and of Symbol the Greek letters, the bullet and signs such as ≤ ≥ ≠ ± ∞. Other Symbol marks (∀ ∃ ∈ ∪ ⊂ ∇ ∴ ⇒) stay blank when the file does not embed the font. Add a font that has them to `PdfFonts.fallbacks`; it needs a Unicode character map, which the Symbol font of Windows may not have.

**What throws.** A character no face covers makes the call or the save throw `PdfFontMissing`, naming the font and the characters.

A script that needs shaping (Arabic, Hebrew, the Indic scripts, Thai) throws `PdfUnsupported`, as the builder does not shape, and so does an emoji joined with U+200D, such as a family.

A font that forbids embedding makes `flattenForms`, `flattenAnnotations` and `convertToPdfA` throw `PdfFontNotEmbeddable`.

**Two more settings.** `PdfFonts.families` gives a face to a font by the name a document calls it, for a font the document names without embedding it: `PdfFonts(families: {'Arial': PdfFontFamily(regular: PdfFont(source))})`.

`PdfFonts.standard` is where Helvetica, Times and Courier come from: `PdfStandardFonts.bundled()` (the default), `.none()` or `.custom(sans: ..., serif: ..., mono: ...)`.

---

## When something goes wrong

Files from the outside world arrive locked, broken or too large. Each failure has a type of its own.

Every failure is a typed subclass of `PdfError` (except a search expression that does not parse, a `FormatException`), and it reaches you through the `await`: no string matching, no `PlatformException`.

Catch the cases you handle specially; let the rest fall to a catch-all. Each error carries a human-readable `message`.

```dart
try {
  await pdf.read(input, (doc) async {
    // ... use the document
  });
} on PdfPasswordRequired {
  // encrypted — retry with PdfInput(source, password: '...')
} on PdfWrongPassword {
  // wrong password — ask the user again
} on PdfCorrupted catch (e) {
  print('Not a valid PDF: ${e.message}');
} on PdfError catch (e) {
  // anything else — I/O failure, unsupported feature, page out of range...
  print(e.message);
}
```

A file that asks for more than the engine takes throws `PdfUnsupported` with a message that names the limit:

- a stream, object or decoded image past 1024 MiB, a JBIG2 page past it
- objects nested past 256 levels, `q` nested past 65,536
- more than 100,000 draws inside a page's forms
- an xref table section of more than 1,000,000 entries in a file the engine cannot rebuild
- more than 100,000 images on a page for `pageImages`, `setImageBounds`, `reduceImages` and `extractImages`

You can also `catch (e)` once and `switch` over the `PdfError`. A later release may add a subtype, and then:

| Your `switch` is | What happens |
|:---|:---|
| an expression | it stops compiling until it has a default |
| a statement | it keeps compiling and skips a subtype it does not name, so give it a `default` that rethrows or reports |

`PdfCancelled` is part of the same hierarchy (the one [Stop a job](#stop-a-job) throws).

A mistake in your own code is not a `PdfError`: an empty page list, an empty `merge` list or a second call on a one-shot throws an `ArgumentError` or a `StateError` right at the call, before any work starts. Fix the code; don't catch it.

---


## The engine, and how to ship less of it

One compiled engine does the work under every call. pdf_manipulator's engine is its own Rust core ([source](https://github.com/whuppi/pdf_oxide)). It builds on PDFOxide and other open-source projects, compiled for each platform and run off the main thread.

The default binary carries every capability. If your app only uses some of them, tell the build which capabilities to `keep` and it deletes the rest at compile time.

With `keep: auto`, the build never drops a capability that a call in your app names or may need for some file, when your app imports this package itself: the worst case is a bigger binary. What it cannot know is the text you draw, which is data and not a call ([below](#the-engine-and-how-to-ship-less-of-it)).

Two settings decide the size — **`keep`** (which capabilities go in) and **`build`** (`speed`, the default, or `size` for denser code, no features lost). Each row is one engine you can build; the columns are the two platforms:

| Engine | Native | Web — raw (gzipped) |
|---|---|---|
| Full · `speed` (default) | 24.0 MB | 21.0 MB (7.2 MB) |
| Full · `size` | 15.7 MB | 12.4 MB (4.9 MB) |
| Core only · `speed` | 9.6 MB | 8.9 MB (3.1 MB) |
| Core only · `size` | 6.5 MB | 5.7 MB (2.3 MB) |

The top row is the default; the bottom row is the smallest — core + `size`, about three quarters off. `keep` does most of the work (full → core is about 60% of the native library gone); `build: size` takes off about 30% more.

`size` pays for its bytes with a little runtime speed: rendering and image work carry the cost, and for parse, edit, and metadata it is negligible.

### When a build needs Rust

A default build of a release needs no Rust: it downloads its engine, checked against its pinned hash. Every build from source needs Rust 1.93 or newer, and a git dependency on a ref with no pinned hash builds from source. Find your build:

| Your build | Needs Rust |
|---|---|
| Default settings on Android (arm, arm64, x64), iOS devices and simulators, macOS (arm64, x64), Linux (x64, arm64), Windows (x64, arm64) | No |
| Web, default or `asyncify: true`, installed by `setup` | No |
| `keep`, `build: size` or `build: debug` | Yes: the engine is compiled on your machine |
| `detector: record-use` with `keep: auto` | Yes, in a release build |
| An SDK that asks for a static library only (no supported SDK does) | Yes |
| The download fails (no network to GitHub Releases, or a proxy in the way) | Yes: the engine is compiled instead |
| Linux riscv64 | Not supported |

A custom engine — only the capabilities you keep — compiles on your machine. There is nothing to set up in advance: if a piece is missing, the build stops with the exact instruction. What it will ask for:

- **Native** (iOS, Android, macOS, Windows, Linux): [Rust](https://rustup.rs) — the same one-line installer on every OS.
- **Web**: [Rust](https://rustup.rs) too — nothing more. The web build makes its own helper tools the first time, which adds a few minutes once; every run after that reuses them.

```yaml
# pubspec.yaml of YOUR app
hooks:
  user_defines:
    pdf_manipulator:
      # a source scan decides what to keep
      keep: auto
```

How the scan works: once any `.dart` file of your app's `lib/` or `bin/` (or of a `scan-dirs` folder) imports this package, it reads every `.dart` file in them, and keeps what a call may need for some files.

It matches a method's name as a word, so a common name such as `text` keeps `extract` when any file of an app that imports this package uses that word. Matching by word costs size only: it never drops a feature.

Keeping source somewhere else? Point the scan there — paths are relative to your app, and they add to `lib/` and `bin/` rather than replacing them:

```yaml
      keep: auto
      scan-dirs: [tools, packages/shared/lib]
```

Where the scan cannot see:

**A pub workspace.** In a [pub workspace](https://dart.dev/tools/pub/workspaces) the scan cannot tell which member is being built, so `keep: auto` keeps the full engine unless `scan-dirs` names your code.

Name every member that calls this package, as paths relative to the workspace `pubspec.yaml`: what only a member you leave out calls is trimmed away.

**A call inside a dependency.** No scan can see a call made *inside* a package you depend on. If that's your case, name those capabilities yourself with the manual form below — `keep:` takes one value, so it is `auto` or an explicit set, not both.

**A re-export.** The same goes for an app that imports this package only through another package that re-exports it: the scan sees no import and keeps nothing.

**The text you draw.** It is data, not a call, so no scan can know it. Without `render` the engine has no bundled faces, so Greek, Cyrillic and the other characters the bundled sans covers throw `PdfFontMissing` in a page you build, a watermark or a flattened form value.

Keep `render`, or give a face that has them in `PdfConfig.fonts`, as one of its `fallbacks`.

Prefer to say it yourself? The manual form keeps exactly these capabilities (plus the always-included core — parse, write, edit, forms, build):

```yaml
      keep: [render, signatures]
```

<details>
<summary><b>🧩 a smaller engine, or one you can debug: the <code>build:</code> setting</b></summary>

<br>

Alongside `keep` (which picks _which_ capabilities go in) there's `build` (what the engine is _optimized for_ — speed, size, or debugging). It lives in the same pubspec block and works the same on web and native:

```yaml
hooks:
  user_defines:
    pdf_manipulator:
      # speed (default) | size | debug
      build: speed
```

- **`speed`** — the shipped default. The prebuilt binaries are this; nothing compiles.
- **`size`** — optimizes for size over speed (a smaller engine, somewhat slower). Compiles from source, like any `keep` subset.
- **`debug`** — keeps debug symbols so a native engine crash points to a file and line. For diagnosing an engine problem, not for shipping. Compiles from source.

Only `speed` has prebuilt binaries — `size` and `debug` always compile on your machine (so they need [Rust](https://rustup.rs), exactly like a `keep` subset). `build` and `keep` stack: `size` + a tight `keep:` is the smallest possible engine.

</details>


How do you know what to keep? Each capability covers a small set of methods. Core is always included:

| Capability | Keep it if you call | Also brings | Adds (native) |
|---|---|---|---|
| `core` | everything else — merge, split, forms, watermark, encrypt, build… | — | always included (~9.6 MB) |
| `render` | `doc.render()`, `doc.bitmap()`, `doc.extractImages()`, `editor.reduceImages()`, `pdf.compress()`, `editor.redact()`, `editor.markRedaction()`, `editor.applyRedactions()` | — | +5.2 MB |
| `signatures` | `pdf.sign()`, `doc.signatures()`, `doc.verifySignatures()` | — | +1.4 MB |
| `pdfa` | `doc.validatePdfA()`, `doc.validatePdfUa()`, `editor.convertToPdfA()` | — | +0.8 MB |
| `extract` | `doc.extractText()`, `doc.text()`, `doc.search()`, `doc.classifyPages()`, `doc.classifyDocument()` | — | +3.6 MB |
| `office` | `pdf.convertToOffice()`, `pdf.convertFromOffice()` (DOCX / PPTX / XLSX) | `extract`, automatically | +4.5 MB on top of `extract` |

Dependencies are handled for you: `keep: [office]` switches on `extract` as well. Costs are measured one capability at a time, and capabilities share some code — so a combination can total a little less than the sum of its rows.

One more thing comes with `render`: the bundled faces (twelve Liberation faces and one for ZapfDingbats, whose marks fill check boxes).

| You keep | What happens to a font the PDF names without embedding |
|---|---|
| `render` | it is drawn with the bundled faces, unless `PdfConfig.fonts` names a face for it |
| `render` and `pdfa` | `convertToPdfA` embeds the bundled faces too |
| `pdfa` alone | `convertToPdfA` embeds the faces you give in `PdfConfig.fonts` |

On the web they are files in `fonts/` beside the worker, fetched when a render first needs one. A face that has not arrived within 30 seconds fails that operation with `PdfIoFailed` while the download goes on, so a retry finds it; a service worker that precaches `fonts/` avoids the wait.

A font the PDF embeds as a Type 1 program (`/FontFile`, common in LaTeX files) is drawn with a bundled face at the file's widths: letters read, and the glyphs of its math extension fonts (large operators and stretchy delimiters) are missing.

Not sure? Use `keep: auto` — the scan answers this for you. And if you ever guess wrong, a call into a capability you left out names it in the error message; without `render`, text that only the bundled faces can draw throws `PdfFontMissing` instead.

Want to see it live? [`example_trimmed/`](example_trimmed/) runs the full example app under a `keep: [render]` engine — its smoke test asserts that kept capabilities work and excluded ones answer the typed error.

On web, just re-run the setup after configuring pubspec — it reads the same
`keep:` block:

```bash
dart run pdf_manipulator:setup
```

<details>
<summary><b>🧩 how does <code>keep</code> behave?</b></summary>

- `auto` reads your app's code and never drops a capability that a call in it names or may need for some file, when the app imports this package itself; the worst case is a bigger binary.
  - It cannot know what your text holds (above).
  - If any file can't be read, you get the full binary and a warning.
- The custom engine compiles once and is cached — later builds reuse it.
- Call something you left out and you get a clear error saying what to add to `keep:`. No crashes, no silent misbehavior.
  - Text that only a left-out bundled face draws is the exception: it throws `PdfFontMissing`, which names no capability.
- A typo in `keep:` fails the build and prints the valid options.

</details>

<details>
<summary><b>🧩 where the binary comes from (the build-time steps)</b></summary>

<br>

You never call this; it runs at build time. If you are curious (or when a build fails), here's the order it tries to get the binary, native and web alike:

| Priority | Method | When | Requires |
|:---:|---|---|---|
| 1 | **Cached** | File exists + SHA-256 hash matches | Nothing |
| 2 | **Download** | Fetch pre-built from GitHub Releases | Internet |
| 3 | **Source compile** | Binary unavailable, vendor source on disk | [Rust](https://rustup.rs) |
| 4 | **Submodule init** | Git dep `ref: dev` (no vendor dir) | [Rust](https://rustup.rs) + git |
| 5 | **Error** | Nothing worked | A clear message listing your options |

The build writes `pdf_manipulator_receipt.json` to its output folder (for web, to your app's `.dart_tool/pdf_manipulator/`): it says which file was asked for, and whether it was downloaded, taken from a cache or compiled.

The vendored Rust source ships in both the pub.dev tarball and git tags. If the repo disappears, published versions still compile from source.

</details>

---

## Where it runs

Every platform Flutter runs on, one API. Native platforms run a Rust core; web runs that same core compiled to WASM.

| Target | Architectures | Minimum version | Engine |
|---|---|---|---|
| Android | arm64, arm, x64 | API 21 (Android 5.0) | Native (Rust) |
| iOS | arm64 device, arm64 + x64 simulator | 13.0 | Native (Rust) |
| macOS | arm64, x64 | 10.15 (Catalina) | Native (Rust) |
| Linux | x64, arm64 | glibc 2.28+ (x64), 2.34 (arm64); see the note below | Native (Rust) |
| Windows | x64, arm64 | Windows 10 | Native (Rust) |
| Web | All modern browsers | See [browser support](#browser-support) | WASM |

**What our tests run.** The test suite runs on every macOS, Linux and Windows row of this table, on both architectures. Android runs on an x64 emulator, and iOS on an arm64 simulator. The libraries for Android arm64 and arm, iOS devices and the x64 iOS simulator are built on every change, but our tests do not run them.

**Linux.** The glibc floor differs by architecture, and each number has its owner. No musl (Alpine).

- **x64:** glibc 2.28, what this package's engine library asks of the system, read from its symbols.
- **arm64:** glibc 2.34, what the Dart SDK needs itself (Dart 3.14.0, read from its binaries). The engine library asks for 2.28.

The makers support these systems:

- **Dart** [lists](https://dart.dev/get-dart#system-requirements): "Debian stable, Ubuntu LTS under standard support".
- **Flutter** [lists](https://docs.flutter.dev/reference/supported-platforms), for Flutter 3.50 on x64 and Arm64: Debian "10 to 13" and Ubuntu "20.04 LTS to 24.04 LTS".

We did not run a Flutter app on arm64 below glibc 2.34.

**Use Flutter 3.38.1 or newer.** Minimum Flutter and Dart: **Flutter 3.38, Dart 3.10**. The package's build hooks need Dart 3.10, so no older release can build it, and Flutter 3.38.0 ships a beta of Dart 3.10, which the package does not accept.

CI analyzes the package's shipped code on that release with every dependency at the lowest version `pubspec.yaml` allows, and runs the build-hook tests there with the runtime dependencies at theirs.

### Browser support

The engine compiles to WASM and runs in Web Workers, so PDF work never runs on your UI thread. The versions below are computed from the browser calls and WebAssembly features the package uses, per browser and per [web I/O mode](#how-the-web-reads-your-file-the-io-modes). A mode that needs headers is the Atomics row.

<!-- support:begin readme -->
| Target | Architectures | Oldest | Newest |
|---|---|---|---|
| Chrome | WebAssembly | 92 (2021) | newest |
| Chrome on Android | WebAssembly | 92 (2021) | newest |
| Firefox | WebAssembly | 114 (2023) | newest |
| Safari | WebAssembly | 15.5 (2022) | newest |
| Safari on iPhone and iPad | WebAssembly | 15.5 (2022) | newest |
| Edge | WebAssembly | 92 (2021) | newest |
| Samsung Internet | WebAssembly | 16.0 (2021) | newest |
| Chrome, OPFS mode | WebAssembly | 102 (2022) | newest |
| Chrome, JSPI mode | WebAssembly | 137 (2025) | newest |
| Chrome, Atomics mode | WebAssembly | 92 (2021) | newest |
| Firefox, OPFS mode | WebAssembly | 114 (2023) | newest |
| Firefox, JSPI mode | WebAssembly | 153 (2026) | newest |
| Firefox, Atomics mode | WebAssembly | 114 (2023) | newest |
| Safari, OPFS mode | WebAssembly | 15.5 (2022) | newest |
| Safari, JSPI mode | WebAssembly | 27 (2026) | newest |
| Safari, Atomics mode | WebAssembly | 15.5 (2022) | newest |
| Safari on iPhone and iPad, OPFS mode | WebAssembly | 15.5 (2022) | newest |
| Safari on iPhone and iPad, JSPI mode | WebAssembly | 27 (2026) | newest |
| Safari on iPhone and iPad, Atomics mode | WebAssembly | 15.5 (2022) | newest |
| Chrome on Android, OPFS mode | WebAssembly | 109 (2023) | newest |
| Chrome on Android, JSPI mode | WebAssembly | 137 (2025) | newest |
| Chrome on Android, Atomics mode | WebAssembly | 92 (2021) | newest |
| Edge, OPFS mode | WebAssembly | 102 (2022) | newest |
| Edge, JSPI mode | WebAssembly | 137 (2025) | newest |
| Edge, Atomics mode | WebAssembly | 92 (2021) | newest |
| Samsung Internet, OPFS mode | WebAssembly | 21.0 (2023) | newest |
| Samsung Internet, JSPI mode | WebAssembly | 30.0 (2026) | newest |
| Samsung Internet, Atomics mode | WebAssembly | 16.0 (2021) | newest |

Every cell, its verdict and its command: [docs/SUPPORT.md](https://github.com/whuppi/pdf_manipulator/blob/v0.0.0/docs/SUPPORT.md)
<!-- support:end readme -->

iOS 15.4 has a fault in its WebAssembly compiler that can stop the engine; every device that has it can update.

Asyncify is tested on Safari 27.2, on iPhone and on Mac. Older versions are not covered by our tests, and on iPhone Safari 15.5 it fails: an app there needs OPFS or Atomics mode.

A browser older than its OPFS row (Chrome 92 to 101, for one) runs the engine only when the page has the COOP and COEP headers or ships the Asyncify engine.

iPhone Safari is tested on 15.5, 26.2 and 27.2.

**Below Safari 27 and without the COOP and COEP headers, a worker that runs jobs without a break grows by about 9 MB an hour.**

The cause is how a cancel travels. On a page without those headers, `cancel()` reaches the worker through a blob URL the page revokes, and the worker asks for it with a new `#fragment` each time, since Safari answers a repeated URL after the revoke.

Measured on Safari 27.3; the 15.5 floor has not been run, and relies on the File API rule that a blob URL is looked up without its fragment.

Safari keeps about 240 bytes for each such URL, and that is where the 9 MB an hour comes from.

#### Content security policy

Which policy counts depends on where the worker comes from. The default worker is a file of your own origin, and it follows the `Content-Security-Policy` header of its own response, not the page's: a policy set in a `<meta>` tag does not reach it.

A `webWorkerUrl` on another origin starts from a blob URL, so that worker follows the page's policy.

The page needs:

- `script-src 'wasm-unsafe-eval'`, to run the engine's WebAssembly.

The policy the worker follows (the header on `executor_worker.js`, if your server sends one there, or the page's policy for a worker on another origin) needs:

- `script-src 'wasm-unsafe-eval'`, the same way.
- `connect-src 'self' blob:`: the worker fetches its faces from your origin, and without the COOP and COEP headers a running job reads a cancel from a blob URL.
  - Where the policy refuses the blob URL, the first operation throws `PdfUnsupported`.

With `webWorkerUrl` on another origin, the page's policy also needs:

- `worker-src blob:`, to start the worker.
- `script-src <that origin>`, for the worker to load its script.
- `connect-src <that origin>`, for the wasm parts the page fetches and the faces the worker fetches.

**With the COOP and COEP headers on the page, that origin must send `Cross-Origin-Resource-Policy: cross-origin` with the web files.** Firefox before 120 refuses the worker's scripts without it, even where CORS allows the request.

A page with `require-trusted-types-for 'script'` is not supported: the browser refuses to start the worker from a plain URL, and the first operation throws `PdfEngineFailed` naming `TrustedScriptURL`.

### How the web reads your file: the I/O modes

On web you don't configure anything; the package auto-detects the best mode the browser supports and uses it. Everything works regardless of mode; the only thing that varies is how fast it reads large files.

Internally the modes differ in *how* the WASM engine gets your bytes: JSPI, Atomics and Asyncify stream them on demand, while OPFS copies the whole file into private browser storage first (works everywhere, just a slower first byte).

| Mode | What it means for you | Streams large files | Picked when |
|---|---|:---:|---|
| **JSPI** | Best: streams, no setup | ✅ | Chrome 137+ · Firefox 153+ · Safari 27+, without COOP/COEP headers |
| **Atomics** | Streams, but needs two server headers | ✅ | COOP/COEP headers are set |
| **OPFS** | Copies the file to disk first, then reads | ❌ | the browser opens its private file system, with sync access handles in workers |
| **Asyncify** | Streams without headers on older browsers, with a second, larger WASM | ✅ | OPFS is refused and you turned on `asyncify: true` ([below](#asyncify-the-second-wasm)) |

<details>
<summary><b>🧩 ok but what do JSPI, Atomics, Asyncify and OPFS actually mean?</b></summary>

<br>

All four solve the same puzzle (synchronous WASM code needs bytes that arrive asynchronously from Dart), just in different ways:

- **JSPI** (JavaScript Promise Integration) — the browser lets the WASM call pause and resume while it waits for the next chunk.
  - Cleanest path, no setup; needs a recent browser. Used automatically where available.
- **Atomics** — the WASM side blocks on a `SharedArrayBuffer` while the main thread fills it.
  - Works on older browsers, but `SharedArrayBuffer` only switches on when your site sends two security headers (see below).
- **Asyncify** — a second build of the engine that can stop in the middle of a call and continue later (binaryen's `--asyncify`).
  - So it waits for the next chunk the way JSPI does without needing the browser's help or any header. You opt in; see below.
- **OPFS** (Origin Private File System) — when none of the above is available, the package copies your file into the browser's private on-disk storage and reads from there.
  - Works everywhere; the copy means a slower first byte and a little disk use.

You never choose; the package tries Atomics, then JSPI, then OPFS (it must open the browser's private file system, which some private-browsing modes refuse, and its workers need sync access handles, which Chrome has from 102), then Asyncify (only if your app ships it), and uses the first that works.

OPFS comes before Asyncify because it measured about 2.2 times faster, the copy included. With none of them, `ensureInitialized` throws `PdfUnsupported`.

</details>

<details>
<summary><b>🧰 force a mode, or stream on older browsers</b></summary>

<br>

Pin a mode, or just check which one was chosen (native ignores this):

```dart
// pin a mode
final pdf = Pdf(config: PdfConfig(webIoMode: PdfIoMode.atomics));
// or just check
final mode = await pdf.ensureInitialized();
```

Forcing a mode the browser cannot run, or Asyncify when your app did not ship its WASM (no entry in `pdf_manipulator_engine_manifest.json`), throws `PdfUnsupported` when the `Pdf` initializes (`ensureInitialized`, or its first operation); it never falls back silently.

A missing or unreadable `pdf_manipulator_engine_manifest.json` is the same error, naming the file and the setup command.

**Self-hosting the assets.** Serve `.wasm` files as `application/wasm` with compression on: a static host picks the compression from the extension, and the parts total 7.2 MB gzipped (9.9 MB with Asyncify).

- Keep every file beside `executor_worker.js`.
- A service worker that precaches assets reads `pdf_manipulator_engine_manifest.json` and caches the parts it lists.
- The page checks each part's size and SHA-256 against the manifest.
- If you deploy while a tab is open and a new worker then fails to start, the error says that the app was updated and the page must be reloaded.

**Enable streaming on older browsers.** Chrome 137+ / Firefox 153+ / Safari 27+ already stream via JSPI with no setup. For older browsers that have `SharedArrayBuffer`, two server headers switch the fallback from disk-copy (OPFS) to streaming (Atomics):

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

**⚠️ These headers have side effects.** `require-corp` blocks *any* cross-origin resource (images, fonts, scripts, iframes) that doesn't opt in via `Cross-Origin-Resource-Policy` or CORS. For this package's web files on another origin, send `Cross-Origin-Resource-Policy: cross-origin`: CORS alone is not enough on Firefox before 120.

Google Fonts, CDN images, analytics, OAuth popups, embedded video all break unless their servers send the right headers. Add them only if your app controls its resource origins, or you've tested thoroughly.

With the headers set, streaming reaches further back: see the Atomics rows of [browser support](#browser-support).

For local dev, Flutter adds the headers for you:

```sh
flutter run -d chrome --cross-origin-isolation
```

#### Asyncify, the second WASM

If you cannot send those headers and still want streaming on browsers without JSPI, switch on the Asyncify engine in your pubspec and run setup again (web only; native ignores the key). It does not work on iPhone Safari 15.5:

```yaml
hooks:
  user_defines:
    pdf_manipulator:
      # false (default) ships nothing new
      asyncify: true
```

Setup then also provides the Asyncify wasm's parts, `pdf_manipulator_engine_asyncify_bg.0.wasm` and onward, next to the normal one and listed in `pdf_manipulator_engine_manifest.json`: downloaded for the full engine, built from source for a `keep:` subset.

A browser fetches only the parts of the module its mode runs, so JSPI, Atomics and OPFS visitors never download the larger one; auto-detection picks Asyncify only where OPFS cannot run.

The trade-off, plainly: the Asyncify module is about two fifths larger than the normal one (the full engine: 30.2 MB against 21.0 MB, 9.9 MB against 7.2 MB gzipped), because most of the engine can be in the middle of a read when it stops.

Every module ships as parts of 16 MiB, so neither reaches the 25 MiB per-file limit of Cloudflare Pages and Workers static assets.

The instrumented engine also runs slower, and every read is a round trip to the page: on a 300 MB text PDF, opening and extracting 50 pages took 93 s with Asyncify against 41 s with OPFS (the copy included), and merging two such files 16–19 s against 9–10 s.

Turn it on when streaming matters more than those costs, and measure your own files.

</details>

---

## Not in the box

A short wish list: what the shipped package doesn't do *yet*, and what to use until it does. For the full engine-vs-shipped picture, see the [capability roadmap](docs/CAPABILITY_ROADMAP.md).

- **A viewer to display PDFs.** This is a manipulation library, not a UI widget.
  - To put a PDF on screen, use [`pdfx`](https://pub.dev/packages/pdfx) or [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview). The two work well together: pre-process here (merge, decrypt, watermark), display there.
  - It does render pages to image bytes with `doc.bitmap(...)` or `doc.render(...)`, if you would rather draw your own surface.
- **OCR and table extraction.** `extract` and `search` read the text already in a PDF, so a scanned page (just an image) comes back empty, and clean rows-and-columns is a separate problem.
  - The engine *has* both (a PaddleOCR pipeline and ML table detection); the default build leaves them out so it doesn't pull the ONNX runtime and ~12 MB of models into every install.
  - An opt-in build is on the [roadmap](docs/CAPABILITY_ROADMAP.md); until then, run them externally ([Tesseract](https://github.com/tesseract-ocr/tesseract), [Camelot](https://github.com/camelot-dev/camelot), or a cloud API) and feed the result back.
  - Want them first-party? [Open an issue](https://github.com/whuppi/pdf_manipulator/issues); that is how we learn what people want.

---

## Docs

The README covers the everyday tasks. These pages have the detail:

| Doc | What's inside |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | How it's built: layers, streaming I/O, four web modes |
| [Capabilities](docs/CAPABILITY_ROADMAP.md) | What's shipped, what's planned |
| [Updating](docs/UPDATING.md) | Maintaining the vendored Rust engine |
| [Migration](docs/MIGRATION.md) | Upgrading from any earlier version, the old Android-only plugin (0.x) included |
| [Contributing](CONTRIBUTING.md) | Setup, PR workflow, adding operations |

---

## License

MIT licensed: free for any use, personal or commercial. See [NOTICES](NOTICES).
