# Prerelease Changelog

The standard for this file: https://github.com/whuppi/ci/blob/v14.0.0/docs/CHANGELOG_STANDARD.md

<!-- Add new versions below, newest first. -->

## 7.0.0-dev.0

7.0.0 changes what a few calls mean: a search reads plain text, fonts come from the `Pdf` instance's configuration, and a form's images can be moved. Migrating from 6.0.9: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-609-to-700) has the before and after code for every breaking change below.

- **Action:** engine updated — web: re-run `dart run pdf_manipulator:setup` (native updates itself)
- **Breaking:** `PdfRenderFormat` is a sealed class, where it was an enum, so a later release can add formats with options → write `const PdfRenderFormat.png()` or `.rgba()`, and use `PdfRenderFormat.all` where you used `values`
- **Breaking:** a file that asks for more than the engine takes (a stream, object or image past 1 GiB, a JBIG2 page past it, objects nested past 256 levels, `q` nested past 65,536, more than 100,000 draws inside a page's forms, an unrebuildable xref table section of more than 1,000,000 entries) ends in `PdfUnsupported` naming the limit, where a JBIG2 page was `PdfEngineFailed` and the others could close the app → catch `PdfUnsupported` for "too large for this engine"
- **Breaking:** `verifySignatures` answers a `PdfDocumentSignatureStatus`, or null for an unsigned file, where it answered `bool` and called a file appended to after signing valid; `PdfSignatureInfo.isValid` is `status`, `signerName` comes from the certificate with the file's claim in `statedName`, `digest` names the hash, and `certificate` is filled → compare with `PdfDocumentSignatureStatus.valid`
- **Breaking:** `search` reads its query as plain text, where it read a regular expression, and an invalid expression throws a `FormatException` that carries it, where it threw `PdfEngineFailed` → pass `regex: true` to keep the old reading; `caseSensitive: false` and `wholeWord: true` are new
- **Breaking:** a search hit's `bounds` is the characters that matched, in the page's own space on every `/Rotate`, where it was the box of the text run around them, partly in the displayed frame on rotated pages → pass the new `rects`, one rectangle for each line of the match, to `redact`
- **Breaking:** `search` returns a `PdfSearchResults`, where it returned a list, and gives at most 10,000 hits unless `limit` says another number or `null` → read `hits`, and `isTruncated` for whether there were more
- **Breaking:** `DataSource.readAt` is asked for up to 1 MiB a call, where it was asked for 64 KiB at most; a source of 64 KiB or less, or one of many in a job, is still asked for 64 KiB → do not size a buffer or an assertion at 64 KiB: allocate the `count` you are given
- **Breaking:** `pageImages` lists the images a form draws too, each with a `formPath`, and `setImageBounds` takes the `PdfImagePlacement` where it took its name, moving a form's image on copies of those forms for that page alone → pass the placement you listed
- **Breaking:** `pageImages` and `setImageBounds` give and take the box of the image as drawn on the page, where a turned or rotated image gave the corner of its pixels and the lengths of its sides → list the images again rather than apply numbers stored from 6.0.9, and read `transform` for the old pair
- **Breaking:** `registerFallbackFont` and `PdfFallbackFontKind` are gone, and fonts are `PdfConfig.fonts` → pass `PdfConfig(fonts: PdfFonts(fallbacks: [PdfFont(source)]))` to `Pdf`; the engine picks the fallback by the glyphs it covers, so no kind is named
- **Breaking:** text drawn in a font the document does not embed uses the bundled standard faces and the families you pass in `PdfFonts`, never the machine's fonts, so a render on a machine with Arial installed no longer differs from one without it → pass `PdfFonts(families: {'Arial': PdfFontFamily(regular: PdfFont(source))})` for a face of your own
- **Breaking:** the sink factory of `render` receives a `PdfRenderTarget` (page and size), where it received a `PdfRenderedPage`, which `render` now returns with `substitutedFonts`, the fonts it drew with a face of `PdfConfig.fonts` and the ones it has no face for (`isMissing`), whose text it does not paint → type the parameter `PdfRenderTarget`; an untyped `(page) => sink` needs no change
- **Breaking:** `convertToPdfA` throws `PdfAConversionRefused`, listing what it could not fix, or `PdfFontMissing` for a font with no face in `PdfConfig.fonts`, where it returned an unmarked file; the editor stays as it was → catch both, and add a `PdfFonts` family for the font
- **Breaking:** `flattenForms` and `convertToPdfA` throw `PdfFontNotEmbeddable` when a font of `PdfConfig.fonts` has a licence flag (`fsType`) that forbids embedding it or a subset of it, where they embedded it; a render still draws with it → give `PdfFonts` a font whose licence allows embedding
- **Breaking:** the web engine fetches the twelve faces that draw an unembedded standard font from `fonts/` beside its worker, where its wasm carried them, and a face it cannot load fails the operation with `PdfIoFailed` → run `dart run pdf_manipulator:setup` again, and when you host the worker yourself, host `fonts/` beside it; the wasm is 1.9 MB smaller
- **Breaking:** the web engine refuses to run on web files of another version than your app, or with no setup record, where 6.0.x only warned; the first operation throws `PdfUnsupported` naming the command → run `dart run pdf_manipulator:setup` after every upgrade and deploy `pdf_manipulator_setup.json` with the other files
- **Breaking:** `convertToPdfA` returns a `PdfAConversionReport`, the level it claims and each fix with its kind and the clauses of the standard it cleared, where it returned nothing, and it never returns a file it has not claimed → read the result instead of validating the file, when the conversion is the last edit before the save and the save does not encrypt
- **Breaking:** `PdfError` is no longer `sealed`, so a later release can add errors, has three new subtypes (`PdfFontMissing`, `PdfFontNotEmbeddable`, `PdfAConversionRefused`), and every subtype is `final` → give a `switch` expression over it a default and a `switch` statement a `default` that rethrows, since a statement still compiles without one, and do not extend or implement a subtype
- **Breaking:** builder and office-import text a standard font cannot encode is drawn from `PdfConfig.fonts` in every path (paragraphs, tables, headers, watermarks, free text, form fields), where it was written as `?`, and a character no face covers throws `PdfFontMissing`, and a script that needs shaping throws `PdfUnsupported` → add a fallback that covers the text
- **Breaking:** `flattenAnnotations` flattens the stamps `addStamp` and `addImageStamp` added earlier in the same session too, and draws a field value set in it, where it left the stamps as annotations and drew the old value; an annotation added after it stays one → to keep a stamp live, add it after the flatten
- **Breaking:** `flattenForms` and `flattenAnnotations` no longer draw a signature field, which stays a field, signed or empty, where they drew its look and removed it → render the page if you need its picture
- **Breaking:** `flattenForms` and `flattenAnnotations` throw `PdfFontMissing` for a value no font of the instance can draw, where they wrote `?` in its place → add a covering font to `PdfFonts.fallbacks`
- **Breaking:** a call on a document from inside a source, sink or factory of the same `Pdf` throws `StateError` when it would wait for the operation that is waiting for it, where it hung if awaited and ran afterwards if not, such as a progress listener asking `pageInfo` from `write` → make the call before or after the operation, or on another `Pdf`
- **Breaking:** a page builder throws `StateError` once the next page is added, where it wrote onto that next page → finish a page before you add another
- **Breaking:** what a source, sink or sink factory throws is the `cause` of a `PdfIoFailed` in a render, `extractImages` and `extractText` too, where they threw it as it was → catch `PdfIoFailed` and read `cause`
- **Breaking:** the web files are `pdf_manipulator_engine.js`, `pdf_manipulator_engine_manifest.json` and `pdf_manipulator_engine_bg.<n>.wasm` (`..._asyncify_bg.<n>.wasm`), where they were named `pdf_oxide`, and the native libraries carry the same name → run `dart run pdf_manipulator:setup`, which removes the old files, and rename them in a service worker or host config
- **Breaking:** `PdfSearchHit.bounds` is where the page draws the text, before `/Rotate` turns it, on a page turned by 180 degrees and for text drawn sideways, where it was in the turned page or lay flat over upright text → remove your own correction for the turn
- **Breaking:** `sanitize` takes a set of `PdfSanitizeCategory`, with no default, and returns a `PdfSanitizeReport`, where it took `stripMetadata`, `stripJavaScript` and `stripAttachments` → call `sanitize({.metadata, .applicationData, .scripts})` for `sanitize()`; the migration guide has the table
- **Breaking:** the counts of `PdfRedactionReport` are `removedGlyphCount`, `removedImageCount`, `changedImageCount`, `changedPathCount` and `copiedSharedObjectCount`, where they were `glyphsRemoved`, `imagesRemoved`, `imagesModified`, `pathsPruned` and `xobjectsSpecialized` → use the new names
- **Breaking:** `PdfSignatureInfo` is built with `updatesAfterSigning`, where it took `coversWholeDocument`, which is now read from it → pass `updatesAfterSigning: PdfUpdatesAfterSigning.none` where you passed `true`
- Added `PdfSignatureInfo.updatesAfterSigning` (what was appended after the revision a signature covers), `permittedUpdates` (its DocMDP limit) and `signedSizeBytes` (where that revision ends); 7.0.0 reports form filling and annotations as `other`, and returns their two values from a later release
- Changed the operations that skip what they cannot read (`render`, `bitmap`, `extractImages`, text and search, open, compress and image reduction, save, resave and merge) to fail the whole job when what they would skip is past one of these limits; anything else they cannot read is skipped as before
- Changed a file that points at itself to end in a typed error, where it could close the app
- Added `isReadOnly` to `textField`, `checkbox`, `comboBox`, `radioGroup` and `pushButton` of the page builder: the person who opens the file cannot change a read-only field or click a read-only button
- Changed `PdfRenderFormat.png()`, `.rgba()` and the `PdfStandardFonts` choices to compare by value, so ones built without `const` are equal, and a format prints its name
- Added `fonts/OFL.txt`, the licences of the shipped faces, to what `dart run pdf_manipulator:setup` writes: add it to a precache list or file list of your own
- Changed the web engine to download at `ensureInitialized()` or the first operation, where constructing a `Pdf` downloaded it
- Changed the package download to 13 MB, from 24 MB: the vendored engines ship without their tests, docs and language bindings
- Changed `convertToOffice` to throw `PdfUnsupported`, naming the limit, for an image over a size or scan limit, where it wrote the file without the image
- Changed the message for a capability you left out to name it as `keep:` writes it, where it named a build flag of the engine
- Fixed `convertToPdfA` under `keep: [pdfa]` refusing a font you gave in `PdfConfig.fonts`; it embeds it now
- Fixed `render` without `extract` drawing the wrong characters for a Chinese, Japanese or Korean font the file does not embed; `render` grows by 0.9 MB
- Changed `convertToPdfA` to draw a form field that has no appearance with your `PdfConfig.fonts`, and to throw `PdfFontMissing` when they hold no face for its font, where it took the bundled face
- Fixed `flattenForms` throwing `PdfFontMissing` for a Greek or Cyrillic value, which the bundled sans draws
- Fixed `keep: auto` dropping what an app calls, as 6.x releases also do: `bitmap`, `extractImages` and `text`, calls in a file that did not import the package, and `render` for `convertToOffice` and `convertToPdfA` on some files; it now scans every file of an app that imports the package
- Changed the oldest browsers the web engine supports, now computed from what it calls: Chrome 92, Firefox 114 and Safari 15.4, with OPFS mode from Chrome 102, so a page on Chrome 92 to 101 needs the COOP and COEP headers or the Asyncify engine
- Changed the Linux libraries, x64 and arm64, to need glibc 2.28, where 6.x releases needed 2.35; the systems are those Dart supports, and on arm64 the Dart SDK itself needs 2.34, as measured on Dart 3.14.0
- Changed the release to hold no Android x86 library: no Flutter this package supports can ask for it (its Android builds are arm, arm64 and x64), so nothing downloaded it
- Added a receipt, `pdf_manipulator_receipt.json`, to the build hook's output folder and, for web, to your app's `.dart_tool/pdf_manipulator/`: it says which file a build asked for and whether it was downloaded, taken from a cache or compiled
- Changed `keep: auto` in a pub workspace to keep the full engine unless `scan-dirs` names your code, so an app trimmed until now grows: name every member that calls the package in `scan-dirs`, relative to the workspace `pubspec.yaml`
- Changed a native build that asks for `LinkModePreference.preferStatic` to use the prebuilt dynamic library, where it compiled the engine from source
- Changed a source build of the engine (a `keep` subset or `build:`) to run `cargo --locked`, so it builds the crate versions the package ships
- Changed a web render to fail with `PdfIoFailed` when a face in `fonts/` is not served within 30 seconds, where it held the worker for good
- Changed the first operation of a `Pdf` on a page whose Content-Security-Policy blocks `blob:` to throw `PdfUnsupported`, where every job ended as cancelled: add `connect-src blob:`, or send the COOP and COEP headers
- Changed the first text value set on each form field of a session to stop reading every field of the form, so filling thousands of text fields takes time in proportion to what you fill
- Fixed a small file stopping `open`, `extractText`, `render`, `search`, `save` or `merge` forever on native, and failing them on the web, as 6.x releases also do
- Fixed a file whose table marks its compressed catalog and pages free failing to open as corrupted
- Fixed `verifySignatures` accepting a forged copy of a signed file: content put beside a signature's `/Contents`, where no digest covers it, could change what the pages show, so a signature whose `/ByteRange` gap holds anything else is now invalid
- Changed `verifySignatures` to answer `valid` when only later signatures and validation data follow a signature, and `changedAfterSigning` when anything else follows, even under a newer signature that covers it
- Fixed a signature reading `valid` beside a reason, name or time written after it was signed; its dictionary must now stand inside the bytes it signs, or it is invalid
- Fixed signatures in a file whose cross-reference table had to be rebuilt being judged valid; they are now `notChecked`
- Fixed `signatures` missing a field that inherits its type or that the form does not list, and listing one signature twice when two fields share it
- Fixed an encrypted save leaving the `/Contents` of any dictionary that had the two keys of a signature unencrypted, such as an annotation's note
- Fixed two faults with encrypted files from other tools: a good signature in one read as invalid, and one whose update trailer writes its `/ID` as raw bytes failed to open with `PdfPasswordRequired`
- Fixed a file whose table had to be rebuilt answering with a different copy of an object after a large read, or with a stale copy from an object stream in place of the live one
- Fixed a file whose page tree root counts fewer pages than it lists showing only the counted ones, and losing the rest on a save, as 6.x releases also do
- Fixed content that an update to a file had deleted being read and drawn, and being written back by a full save, `merge` or `redact`, as 6.x releases also do
- Changed how a file that marks an object free is read: the object is null even when its bytes are still in the file, so a table that wrongly marks a live object free shows it blank, except in a table whose entries are 21 bytes long, which is read as other readers read it
- Fixed `merge`, `resave`, `render` and `formFields` failing on a file that lists a missing object at offset 0; it now reads as null
- Fixed text extraction ending in an engine failure, and on the web stopping the engine, on a ToUnicode map that holds a byte that is not hex
- Fixed an object whose header holds a comment failing to load
- Fixed an XFA form or XMP metadata that follows a stray closing tag not being read
- Fixed reading and saving a document with thousands of pages under one node of its page tree taking time with the square of the page count
- Changed the download of a release file to stop past 512 MiB or 15 minutes an attempt, and to refuse a redirect off https; the error that ends the build repeats why a download was refused
- Changed a git ref with no pinned hash for its version to build from source, so it needs Rust, where it used the download with a warning
- Fixed an object being cut short, and lost, when a string or a comment inside it holds `endobj`
- Changed flattening a form of thousands of fields to take time in proportion to its fields, where it grew with their square
- Changed `render` to clip an annotation's appearance to its `/BBox`, as the standard and other readers do, so ink an annotation draws outside its box no longer shows; a stamp's border and label now stay inside its bounds, where half the border was lost on flatten
- Changed `convertToPdfA` to convert an unembedded Arial, Helvetica, Times or Courier in a weight or width the bundled faces lack (Helvetica-Narrow, Arial-Black), when the file states its widths: the nearest face is scaled to them, and `PdfAConversionReport.fontSubstitutions` names it; a font of any other family still throws `PdfFontMissing`
- Changed `convertToPdfA` to read a document's fonts once, where it walked every page again for each font it embedded, so a document with many fonts converts faster
- Fixed a justified line, and a name with an accent drawn over its letter, being read out of order: their letters were placed points short of where they are drawn, or a whole word to the right; an accent TeX draws over its letter now reads as one accented letter
- Fixed the text of pages with a `/Rotate`: on a half-turned page upright lines were joined and read out of order, and turned lines ran into one another
- Fixed large fonts, such as CJK fonts in your document or in `PdfFonts`, and the images of a logo a page repeats, being read again at each use, which could make a few pages take half a minute
- Fixed a search of some pages reading the whole document once for each page asked, a word drawn in two fonts that a search did not find, a whole-word search that missed `m²` or matched inside a Hindi word, and searches slow on pages of very many lines
- Fixed a `sign`, `convertToOffice` or `convertXfaToAcroForm` that fails or is cancelled aborting its output twice
- Fixed `removeFormField` not holding when the same save flattened: a later `flattenForms` drew the removed field's value into the page, and a flatten of another page kept the field, so removed data came back
- Fixed `extractText`, `search` and `convertToOffice` dropping curly quotes and dashes, or giving control characters in their place, for a font that copies the codes of WinAnsiEncoding into Unicode or maps them to nothing, as many files made from Word do
- Fixed Arial, Times New Roman and Courier New without `/Widths` being measured with one width for every character, which joined words in extracted text and misplaced glyphs in a render; `convertToPdfA` no longer gives a name such as `Arial-Black` or `ArialNarrow` a stand-in of other widths, and asks for its family
- Fixed accented letters and symbols of Helvetica, Times and Arial without `/Widths` being measured with one default width, which joined or split words
- Fixed `extractText` as Markdown passing a page's own text on as markup, such as `<script>`, an image or a `javascript:` link, which a web view showing the result would run or load
- Fixed the font subsets the engine embeds for Helvetica, Times and Courier being named `+Unknown`: each now keeps the name of its face after the tag, such as `+LiberationSans`
- Fixed `convertToPdfA` skipping a font written inline in a page's resources: it refused the file as if the font were missing, or, beside an indirect font of the same name, returned a file marked PDF/A with the inline one not embedded
- Fixed `flattenAnnotations` and `flattenForms` of one page drawing each form field that has an appearance twice, one copy over the other, as released versions did
- Changed `flattenForms` and `flattenAnnotations` to throw `PdfUnsupported` for a merged page that holds something to draw, where they returned and left it; [migration](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#a-flatten-of-a-merged-page)
- Fixed a render with a large fallback font, such as a CJK face, copying and reading the whole font again for every glyph it drew
- Fixed an unembedded ZapfDingbats, which drew only its disc and read several shapes as the wrong character, so a ticked box or radio button looked empty: every code, by number or glyph name, now draws its own shape with a thirteenth bundled face, about 23 KB, and reads as its own character
- Fixed `pageImages` giving the old bounds of an image that `setImageBounds` moved earlier in the same session: it now lists the new ones
- Fixed `flattenForms` and `flattenAnnotations` making a page that takes its fonts and images from the page tree lose them, so its text was drawn in another font or not at all
- Fixed `flattenAnnotations` removing the links of a page where it drew another annotation; a flatten now removes only what it drew, so links, file attachments and other annotations that act or carry data stay
- Fixed `flattenAnnotations` removing a `/Redact` annotation the document had, which redacted nothing; it stays pending, so call `applyRedactions` before flattening to remove what it covers
- Fixed flattens drawing annotations and fields that are flagged Hidden or NoView, which showed what the author hid; they stay, still hidden
- Fixed `addImageStamp` with an `opacity` below 1 drawing an opaque image
- Changed `addImagePage` and `addImageStamp` to show a photo the way up its EXIF orientation says, so remove any turn your app made itself
- Fixed `addImagePage` making a wrongly sized page from a JPEG when no page size was named, as released versions did: 769 points wide, and as tall as the picture is wide
- Changed a page that draws more than 100,000 images to be refused by `pageImages`, `setImageBounds`, `reduceImages` and `extractImages`, where a file of a few kilobytes could take all memory
- Fixed builder text failing with `PdfFontMissing` on a character that draws nothing, and decomposed text (as macOS gives it) drawn with loose marks
- Fixed `reduceImages` mismeasuring the drawn size of an image inside a form whose `/Matrix` scales or turns it, so that it could downsample too much or too little
- Fixed a JPEG painted much wider than it is tall, or the reverse, being decoded too small and stretched on its long side
- Changed builder text with an emoji joined by U+200D, such as a family, to throw `PdfUnsupported`, since it needs shaping, where each part was drawn as a picture of its own
- Fixed damaged JPEG files crashing, hanging or drawing noise, RGB JPEGs drawn green and magenta, Adobe CMYK JPEGs placed as their negative, `setImageBounds` moving what is drawn after an image or losing a watermark under it, and a lossless `reduceImages` cutting 16-bit images to 8
- Fixed `redact` and `applyRedactions` leaving words under the box in the file: text placed by a restored state, a Type 3 font matrix or a graphics-state font, and copies in glyph names, alternate text, thumbnails, XFA and annotations written into the page → redact affected files again from their originals
- Fixed `redact` and `applyRedactions` moving the lines after a removed word, taking letters of the line below a tight box, leaving an italic letter whose tip was under it, and failing the save when pages share a content stream
- Fixed `extractText` and `search` placing the text after an accented letter, a quote or a symbol off its place, in a standard font the document neither embeds nor gives widths for: the boxes now match what is drawn, so a redaction of a search hit covers the word
- Fixed `extractText` and `search` reading many characters of the standard Symbol font wrongly, such as `×` as `÷` and `∝` as `∞`, and arrows and set signs as accented letters; every code now reads as Adobe's encoding says, at Adobe's widths
- Fixed `redact` and `applyRedactions` leaving a letter of an embedded Type 1 font, as in most TeX papers, when only its tip was under the box; the outlines are now read, and a page whose embedded font cannot be read throws `PdfUnsupported`, where it was redacted by a guess
- Fixed `redact` and `applyRedactions` on a page edited earlier in the same session: a background watermark was lost, or stayed in the file when it was under the box, and an added stamp under the box stayed; the redaction now takes the page as the edits left it
- Fixed `redact` and `applyRedactions` leaving a copy of the removed content in places other pages share: the value of a field whose widget is written into the page, text of a tagged element inside its parent, and images and text another page lists but never shows → redact affected files again from their originals
- Fixed `redact` and `applyRedactions` leaving the name and measures of a viewport under the box
- Fixed `redact` and `applyRedactions` refusing a page that shows a blank glyph of a Type 3 font that states no box
- Fixed `redact` with the box of a search hit missing the word on a page turned by 180 degrees, or whose text is drawn sideways, so the word stayed in the file → redact affected files again from their originals
- Fixed `redact` and `applyRedactions` keeping text or a picture they judged at the wrong place: after codes a font states no width for, in a form that borrows its resources, in a stroked letter or a Type 3 glyph without a box, and in patterns, soft masks and shadings, which now throw `PdfUnsupported`
- Fixed `redact` and `applyRedactions` leaving a field's value named by the form's calculation order, a form the page only inherits, and the tagged text of a form or image that went
- Fixed `applyRedactions` ignoring a `/Redact` annotation written inside the page, and applying one the session had removed
- Fixed `pageImages` listing an image that a redaction of the session removed
- Changed the `PdfUnsupported` of a redaction to name the page it refused
- Added `PdfRedactionReport.unredactedParts`, the parts of the document that may repeat what a redaction removed: bookmarks, metadata, attachments, form values and hidden pages
- Fixed `convertToPdfA` claiming, and `validatePdfA` passing, a file whose annotation appearances, forms or patterns draw with a font that is not embedded, such as a ticked box in ZapfDingbats or Helvetica: the conversion now embeds it, ZapfDingbats from the bundled face, or refuses, and the validator reports it
- Fixed `cancel()` in Safari not stopping a running operation on a page without the COOP and COEP headers, where the task completed normally: `cancel()` now stops a running operation in Safari too, usually within a quarter of a second
- Fixed OPFS mode failing on Chrome 102 to 107 and Safari 15.4 to 16.3, whose file handle methods return promises
- Fixed a failed engine download being reported only as "no prebuilt": the build now names the URL and why
- Fixed a source build writing into the package: it now compiles under your app's `.dart_tool`
- Fixed a `Pdf` losing its fonts after a worker failed to start: the next operation installs them again
- Fixed `dispose()` of a handle throwing `PdfCancelled` when its `Pdf` goes first, `compress` aborting its output twice, and a failed source or sink losing its exception (now `PdfIoFailed.cause`)
- Fixed the web engine on a plain-http page (`TypeError` from the first `Pdf()`), OPFS saves kept in page memory until the handle closed, and a failed worker leaving its operation pending for ever
- Fixed `PdfPages.from` naming other pages when its edit ran beside one that moved or removed pages, and the fonts of `PdfConfig.fonts` being sent again at every call that holds no handle
- Fixed a native app aborting as it exited while the engine was still working, when the engine answered or asked for bytes after the Dart VM had shut down; 6.0.9 had the same fault
- Fixed `addWatermark` with `layer: background` drawing non-ASCII text as other characters, turning darker as `opacity` fell and dropping the fonts of a page that inherits its resources: both layers now draw the same text at the asked opacity, and throw `PdfFontMissing` for a character no font has
- Fixed `addStamp` with an `opacity` below 1 drawing a solid stamp, and `opacity: 0` drawing it too
- Fixed `convertFromOffice` drawing a character the document's font lacks as a blank box, or a curly quote as a straight one: another font that has it draws it now, and when none does the import throws `PdfFontMissing`
- Fixed a flatten of stamps or form fields on a page with a background watermark removing the watermark from that page
- Fixed `flattenAnnotations` and `flattenForms` on a page that inherits its resources leaving the page's text with no font, so viewers drew it in another one or not at all, and a flatten of a page already flattened drawing over what the first one drew
- Fixed `convertToPdfA` at `a1` claiming a file whose watermark, stamp or image added in the same session is translucent, which PDF/A-1 does not allow; it throws `PdfAConversionRefused` now
- Fixed a render drawing a transparency group solid, so a translucent overlay or veil hid the page under it, when the opacity or blend mode was set before the group was drawn
- Fixed a render placing a soft mask at the page origin instead of where the matrix put it, so masked content vanished or appeared cut wrongly, and drawing the mask again for every shape under it
- Fixed a render drawing a dash pattern of an odd number of lengths, such as `[3]`, as a solid line
- Fixed a render ignoring `Tz` in the letter shapes and in `TJ` spacing, so condensed or stretched text overlapped or drifted
- Fixed a render spacing Type 3 text by the wrong widths when the font sets its own matrix, and drawing its glyphs black, solid and past the clip
- Fixed a save with `pruneResources` emptying accented letters of a TrueType font that names its glyphs by the Mac encoding, which left them blank in every viewer

## 6.0.17-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Changed the engine to leave out its TIFF decoder, which no operation can reach as the API accepts PNG and JPEG images only; a native render engine is 0.3 MB smaller
- Changed the engine to compile in the twelve fonts `convertToPdfA` embeds for Helvetica, Times and Courier compressed, so a native or web engine that carries them is 2.4 MB smaller; the embedded fonts are the same bytes
- Changed an engine that keeps `render` without `pdfa` to carry those twelve faces, so it is 1.9 MB larger; an engine with both is the same size
- Fixed a native merge or watermark of 1000-page PDFs asking its sources for the same 64 KiB thousands of times: the engine keeps the last blocks it read of each source, so it asks a few dozen times
- Changed the web engine to read a Blob, a copy or a file of a document in windows of up to 1 MiB, from 64 KiB, so a merge of two 150 MB Blobs on JSPI takes 1017 ms, from 2483 ms; a job with many sources shares 4 MiB of windows between them
- Changed the engine to read a JBIG2 image's rows off the decoder's page bitmap and to take `hayro-jbig2` 0.5: rendering a 20000 x 20000 JBIG2 page peaks at 57 MB, from 102 MB, and a page past 256 MiB fails with a resource-limit error
- Changed the engine to decode a gray or RGB JPEG by MCU rows, with chroma widened as before: rendering a 4096 x 3072 progressive JPEG peaks at 20 MB over the baseline, from 52 MB, and reducing it at 18 MB, from 50 MB
- Changed the engine's check for a two-column page to copy no text run: reading the runs of a 20,000-run page peaks at 528 B a run over its start, from 644
- Changed the engine to join and sort the text runs of a page without holding a second copy of them, so the read pass of a 20,000-run page peaks at 458 B a run, from 619
- Changed the engine to sort and reorder the characters, spans and blocks of a page in place, so sorting 20,000 spans takes 0.16 MB, from 3.8 MB
- Changed the engine to hold the structure of a tagged page with no spare room, to build its table of bare marked-content ids only for a page that needs it, and to keep the ids it has emitted as bits: extracting the text of a 600,000-run tagged page peaks at 327 MB, from 409 MB
- Fixed `render` and `bitmap` drawing a solid block for each letter of an unembedded Helvetica, Times or Courier font on the web and Android, and bold or italic Helvetica and Courier in a Times face on macOS ([#356](https://github.com/whuppi/pdf_manipulator/issues/356) reported by [@SerenGTI](https://github.com/SerenGTI), who also sent the fix)

## 6.0.16-dev.1

- **Action:** web: re-run `flutter pub run pdf_manipulator:setup --force web` — the fix for calls using the wrong file only takes effect with the new web files
- Fixed web files left from an older version still using an earlier call's file, with no error: a second attachment, image stamp, appended or builder image, and `merge` of three or more files, now fail with `PdfUnsupported` naming `setup`, as does a save or conversion that writes nothing

## 6.0.16-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- The package now resolves with older `hooks` (2.0.0), `code_assets` (1.1.0), `ffi` (2.0.1), `package_config` (2.0.0) and `web` (1.0.0), and states Flutter 3.38 with Dart 3.10 as its oldest release; CI analyzes and tests that release with every dependency at its floor
- Added a console warning when the web files were set up by another version than your app runs, or have no record of it — it names `setup`, and a failed start or first operation says the same
- Added a reload message to a web start that fails because you deployed an update while the page was open
- Changed `setup` to refuse an unknown flag, naming it, where it used to skip it and install
- Added `setup --check`, which writes nothing and fails when the installed web files are not what this version and your pubspec would install, for CI
- Changed `setup` to refuse an app with no `web/` folder, where it used to create one
- Fixed web using an earlier file instead of yours: a second attachment, image stamp, appended file or builder image on one open document could get an earlier one's bytes, with no error, and `merge` of three or more files repeated the second in place of later ones — native was unaffected
- Fixed `setup` run from a subfolder writing the web files there and leaving the app's own stale — they now always land in the app's `web/pdf_manipulator/`
- Fixed a failed or interrupted `setup` leaving mixed versions or no files — files are downloaded beside the old ones and switched in together
- Fixed files of an earlier `setup` staying in `web/pdf_manipulator/` and being deployed — they are removed, and your own files there are left alone
- Fixed `setup` with `keep:` or `build:` compiling again on every run of a released version
- Fixed `setup` for a native target not starting `flutter` on Windows, and building in the folder you stood in
- Fixed a host that caches files for long serving old engine parts after an upgrade — the page now checks each with the host before using it
- Fixed iOS apps needing Rust to build: the release now holds the engine as the dylibs Flutter asks for, and a build that does compile from source finds Rust from Xcode and says what it needs before it starts
- Fixed a valid PDF being refused as invalid or read with wrong bytes, in rare cases on ARM devices — the engine could see an answer before its bytes
- Fixed a merge or an image stamp whose source failed partway leaving a partly made edit, which could crash a later save — a failed or cancelled operation now leaves the editor as it was
- Fixed `rotatePages` and `pageInfo` taking another page's rotation, with no error, after pages were deleted or moved
- Fixed a background watermark marking another page than the one given, with no error, after pages were deleted, moved or merged
- Fixed stamps taking longer on each later page of a long document — a page is now found through the document's page index, not by reading every page before it

## 6.0.15-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- `validatePdfA` now checks the PDF/A-1b rules at level `a1` and agrees with veraPDF on every file of its PDF/A-1b test corpus; before, it reported every file as not compliant
- `convertToPdfA` now works at level `a1`: it saves PDF 1.4 with a classic cross-reference table, writes LZW streams as Flate, copies the document information into the XMP packet and leaves a file with transparency or a JPEG 2000 image unmarked; before, it changed nothing
- Fixed `validatePdfA` reading an XMP packet written in UTF-16 or UTF-32 as missing: it now reads the packet
- Fixed `validatePdfA` reporting a hex string as invalid when a NUL byte, which PDF counts as white space, sits between its digits
- Fixed `validatePdfA` passing a cross-reference table whose subsection header has more than one space between its two numbers

## 6.0.14-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- The package now ships the licence notices of the code it is built from in `NOTICES`, which an app's licence page also shows; each release attaches the same file as `NOTICES.txt`
- `convertToPdfA` now embeds a colour profile under a permissive licence, in place of a profile whose licence did not allow this use; the converted files stay valid PDF/A
- Fixed `validatePdfA` passing a file whose CID-keyed CFF font gives a glyph width that disagrees with the embedded program: it now checks the glyph widths of such fonts as it does for the other font programs
- Fixed `convertToPdfA` leaving a file unmarked when it held a form widget written directly in a page's annotation list: the widget now gets an empty appearance, as it has no field to draw
## 6.0.13-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed a name with a non-ASCII byte, such as a font named with é, changing in every full save, merge and conversion: it is now kept byte for byte, so the page no longer loses its font; a name whose bytes are no UTF-8 no longer reads as an empty name, and two such names no longer merge into one
- Fixed a redaction that rewrote the page's content with a space or a delimiter in a font, image or colour space name left unescaped, which made the page lose that resource
- Changed `PdfImagePlacement.name` to hold the PDF's resource name byte for byte, one character per byte, so a name with a non-ASCII byte may read differently than before; passing it back to `setImageBounds` still finds the image
- Fixed `keep: auto` dropping office conversion for an app that calls `convertToOffice` or `convertFromOffice`: the detector looked for the old names, so the trimmed engine had no office support and the call failed at runtime; it now keeps `office` and `extract`
- Fixed a trimmed build without signatures answering `signatures()` with an empty list, which reads as "no signatures" for a signed file; it now throws the not-enabled error, as `verifySignatures` does. A trimmed build without rendering answered `reduceImages` with an empty report the same way, and now throws it too

## 6.0.12-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `validatePdfA` rejecting a PDF/A file that writes its PDF/A identification as XMP attributes, which is how most producers write it; any XMP property written as an attribute, and a namespace that an extension schema names through a value type, now count as they do when written as elements
- Fixed `validatePdfA` passing a file whose XMP properties break their schemas: a property its schema does not define, a value of the wrong type, a misshapen extension schema, a wrong identification or a packet header with `bytes` or `encoding`; `convertToPdfA` reports such a file and leaves it unmarked, with its metadata untouched
- Fixed `validatePdfA` passing a file with a forbidden annotation type, an annotation without the Print flag, hidden or with appearances besides its normal one, a forbidden action (also additional actions of the catalog, pages, fields and widgets), `NeedAppearances` true, or an XFA form
- Fixed `convertToPdfA` leaving annotation flags, extra appearances, forbidden actions and `NeedAppearances` as they were, and refusing a file of another PDF/A part: they are now fixed, and the identification is rewritten to the level; a forbidden annotation, a hidden one and XFA leave the file unmarked
- Fixed `validatePdfA` rejecting a device colour (`rg`, `k`, `g`) that a Default colour space covers; a page whose resources define `DefaultRGB`, `DefaultCMYK` or `DefaultGray` needs no output intent for the matching colour
- Fixed `validatePdfA` passing a file that breaks the graphics rules: device colours without a matching output intent (in forms, patterns, glyphs, annotations, images and shadings), undefined operators, resources a form or glyph takes from its page, forbidden graphics states, halftones, images, transparency and ICC profiles, and bad JPEG 2000 data
- Fixed `convertToPdfA` leaving forbidden graphics keys as they were: they are removed or reset, and a page that takes its resources from its page tree gets them written into itself. An annotation written inside the page is fixed too. The added sRGB output intent covers RGB colours only, so a file with CMYK colours and no CMYK intent stays unmarked
- Fixed `validatePdfA` passing a file whose fonts break the rules: a glyph the embedded program lacks, a width that disagrees with it, a `.notdef` glyph, a CIDToGIDMap, CMap or CIDSystemInfo that is wrong, a TrueType encoding, or a CharSet or CIDSet that falls short; a file with a CID-keyed CFF font still passes on width
- Fixed `validatePdfA` at PDF/A-3 passing an embedded file that has no MIME type, no `UF` key, no `AFRelationship`, or no `AF` entry in the catalog or a part of the document
- Fixed `convertToPdfA` leaving font and embedded-file defects as they were: a missing CIDToGIDMap becomes `Identity`, a short CharSet or CIDSet is removed, and an embedded file gets the missing MIME type, `UF`, `AFRelationship` of `Unspecified` and catalog `AF` entry; a missing glyph or wrong width leaves the file unmarked
- Fixed `validatePdfA` passing a file whose bytes or limits break PDF/A: the header and its binary comment, the `xref` layout, object and stream spacing and line ends, a stream `/Length`, hex strings, integers, strings, names and page boxes beyond their limits, an LZW inline image, an invalid colorant name, extra permissions and stream `F` keys
- Fixed `convertToPdfA` leaving those bytes as they were: a full save now writes them clean, and an incremental save is refused for such a file; a limit, an LZW inline image, a hex string in a content stream, a colorant name that is no UTF-8, a PDF 2 header and a stream `F` key leave the file unmarked

## 6.0.11-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `validatePdfUa` reporting a missing title for a file whose title is only in its XMP metadata, which is where PDF/UA-1 asks for it; a title in the XMP metadata or in the document info now counts
- Fixed `convertToPdfA` keeping a PDF/UA identification in the XMP metadata without describing it, which PDF/A-2 and PDF/A-3 checkers reject, and `validatePdfA` passing such a file; the conversion now writes the description and the validation counts an undescribed property as an error

## 6.0.10-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `render` smoothing a stencil mask (an image with `/ImageMask true`, such as a scanned page of black text) whenever it was enlarged, even when it did not ask for it with `/Interpolate true`; a stencil enlarged four times or more now keeps its own pixels, like any other image, so its edges are as sharp as in other readers

## 6.0.9-dev.0

- Fixed `merge` and `appendPages` closing a source that a `PdfInput.owning` input opened as soon as its pages were appended, while the save still had to read it, so a merge of large files could fail with "host read failed"; the source of an appended input is now closed when the editor is disposed, after the save ([#333](https://github.com/whuppi/pdf_manipulator/issues/333) reported by [@PaperAct](https://github.com/PaperAct))

## 6.0.8-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `convertToPdfA` at level 2 and 3 leaving a file unmarked whenever a form field or annotation had no appearance; a field now gets the appearance its value gives, with its font embedded, a checkbox or radio button gets one for its current state, and any other annotation gets an empty one that draws nothing, so veraPDF passes the result
- Fixed `render` drawing an image that is shrunk to a size that is not a whole number of pixels one pixel short, so a line of page showed along its right and bottom edges; the image now covers every pixel its edges touch, as other readers draw it
- Fixed `render` shrinking an image with a filter that blurs more than the average of the area each pixel covers; a 64 by 64 pixel image on a 4 by 4 pixel page now matches the pixels other readers give, and an image enlarged four times or more with no `/Interpolate true` keeps its own pixels instead of being smoothed

## 6.0.7-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `render` drawing a CMYK JPEG that carries a `/Decode [1 0 1 0 1 0 1 0]` array, as Adobe tools write them, nearly black; the array is now applied to the decoded samples, so the image shows the light colours other readers show
- Fixed a full save (and `compress`) passing on a page with no `/Resources`, which the PDF standard requires, so qpdf warned and repaired it; the save now writes an empty `/Resources` on such a page, and a page that inherits its resources from the page tree keeps inheriting them

## 6.0.6-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `text` reading two boxes of text that stand side by side, such as the options of two list boxes, line by line across both, so their words mixed; it now reads the left box to its end, then the box under it, then the box to the right, as other readers do
- Fixed `extractImages` and `render` showing a DeviceN image (one with no palette) as if its samples were CMYK, or leaving it out when it has two inks; each pixel now takes the colour the tint transform gives its inks, with a colour-key mask still clearing its pixels
- Fixed `render` drawing a JPEG or JPEG 2000 image in a Separation colour space as its raw gray samples, so a tint that runs from white to ink came out inverted; it now draws the colour the tint transform gives, as for other Separation images

## 6.0.5-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed an added attachment's name being stored in a form that older readers, such as poppler 24.02's `pdfdetach -savefile`, could not match; a name that fits the PDF text encoding is now stored as plain text, and other names stay UTF-16
- Fixed PDF text with the accent codes 0x18–0x1F or the Euro sign (code 0xA0) reading as control characters or a no-break space, and the Euro sign being written as UTF-16 instead of one byte; every title, field name, label and description now reads and writes through one table that follows the PDF specification
- Fixed a built page listing all twelve standard text fonts in its resources although its content uses one or none, so readers walked fonts nothing drew; each page now lists only the fonts it draws, and a one-line page is 234 bytes smaller
- Fixed form fields in `text`, `search`, Markdown, HTML and Office output showing text the page never draws (`[x]` for a checked box, `********` for a password, commas between selected values, a value cut short); they now give what the field's appearance draws, and a checked box adds no `[x]`, so use `formFields` for its state
- Fixed the engine's object cache charging a dictionary with few entries less memory than it holds, so a document whose pages carry small dictionaries could take an operation past its memory bound; the cache now counts every slot of the table

## 6.0.4-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `formFields` reading a checkbox with no value as having no value; it now reads as unchecked
- Fixed a field name or other PDF text with a byte the text encoding leaves undefined losing that byte, so two different names could read the same; the byte now reads as the replacement character, as other readers show it
- Fixed `remove` on a radio group leaving its buttons on the page; the group and every button of it are gone from the form and from the pages
- Fixed an FDF export writing a field name or value with accents or other non-ASCII letters as raw bytes that readers misread; it is now written the way a PDF stores such text
- Fixed a radio group made with the builder being written as unconnected parts; the buttons now belong to one named field, so readers and `formFields` see one group
- Fixed `search` finding nothing in form fields although `text` returned their values; it now reads the same text, and `text` shows the options of a list box like other readers do
- Fixed `search` returning a hit at every position for an empty query; it now has no hits
- Fixed `search` blaming the PDF ("Invalid PDF") when its query is not a valid regular expression; the error now names the pattern
- Fixed a StandardEncoding left quote (code 0x60) reading as a grave accent, and a `ﬁ` ligature reading as one character in `text` and `search`; both now give `‘` and `fi`
- Fixed `text` reading a ToUnicode CMap's `notdefrange` as Unicode text, so codes it covers gave letters such as `AB`; only `bfchar` and `bfrange` map there, as in other readers
- Fixed `extractImages` writing a Separation image as its raw gray samples, so a tint that runs from white to ink came out inverted — each pixel now takes the colour the tint transform gives it, and an Indexed image over a Separation or DeviceN colour space takes the colour of each palette entry's tint; a `/None` colorant is written clear
- Fixed `extractImages` failing the whole call with "unexpected end of input" when one image, such as a truncated JBIG2 image, cannot be decoded — the call now leaves out an image whose data yields no row, whatever its codec, and extracts the rest
- Fixed `render` drawing a Separation image inverted when its tint runs from white to ink; it now draws the colour the tint transform gives, as other renderers do
- Fixed a redaction writing the codes a font's ToUnicode `notdefrange` covers back into the font as real letters, so other readers showed text such as `AB` that the original never displayed

## 6.0.3-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Added `sanitize(stripActions: true)`: removes the actions that are no script and reach outside the document or run something, such as opening an address or another file, starting a program or submitting a form; off by default, and links left with nothing to do go
- Changed `sanitize(stripMetadata: true)` to also remove the private data of applications (`/PieceInfo`) and the metadata inside JPEG and JPEG 2000 images, such as EXIF, without encoding the pictures again
- Changed `sanitize(stripJavaScript: true)` to also remove links to `javascript:` addresses, the scripts of 3D models and a form's XFA layer that has a script
- Changed `sanitize` with `stripJavaScript` to throw `PdfUnsupported` for a form that is XFA alone and has a script, where it left the script in the file → run `convertXfaToAcroForm` first
- Changed `sanitize(stripAttachments: true)` to also remove sound, movie, screen, 3D and rich media annotations, with what they play
- Fixed `sanitize` leaving the scripts, metadata and files of appended pages, and failing the save beside a field value set in the same session; it now gives the same file wherever it stands among the edits
- Fixed `sanitize` leaving JavaScript, attachments and metadata in every place but the document catalog — the `/AA` actions and JavaScript of pages, fields and links, file attachment annotations with their embedded files, and the XMP of images are removed too
- Fixed a save after `redact` or `applyRedactions` writing a partly covered image without its stream length, which readers had to repair

## 6.0.2-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `convertToPdfA` writing a file that PDF/A validators reject when its text uses Helvetica, Times or Courier — the substitute font is embedded as a TrueType font with its widths, cut down to the glyphs its encoding names
- Fixed `convertToPdfA` and every full save writing a file with no identifier (`/ID`) in its trailer, which PDF/A requires — a file that has none gets one
- Fixed `convertToPdfA` marking a file as PDF/A when it could not fix every problem — the mark is written only when the conversion is complete
- Fixed `validatePdfA` passing a file with no `/ID`, with a font whose embedded program is of another kind than the font, or with an annotation that has no appearance
- Fixed level `a1`, where `convertToPdfA` marked and `validatePdfA` passed files that break PDF/A-1's own rules — until this package covers those rules, `convertToPdfA` changes nothing at `a1` and `validatePdfA` reports the file as not compliant, so use `a2` or `a3`

## 6.0.1-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed extracted text losing the spaces between words in some PDFs, such as those the `pdf` package writes — each character is now measured at its own width ([#288](https://github.com/whuppi/pdf_manipulator/issues/288) reported by [@Maixpa](https://github.com/Maixpa))
- Fixed the web OPFS mode leaving a copy of a document in the browser's storage when the browser never answered the request for its file handle — the worker holds the handle until the browser answers, and retires itself if it never does

## 6.0.0-dev.0

6.0.0 runs every operation in bounded engine memory: a 10,000-page file opens, saves, merges and extracts its text in under 16 MB, where it took up to 163 MB. Redaction removes everything under the box, not only the text; `compress` and every full save write smaller files; and the API is rebuilt around one input type, one page-set type, one error family and three ways to call it. Migrating from 5.0.1: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-501-to-600) has the before and after code for every breaking change below.

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- **Breaking:** `DataSource` has a new `close()`, and `DataSink` has new `abort(Object reason)` and `close()`, where the library calls `abort` on the sink of an operation that ends cancelled or failed → implement all three in your own sources and sinks (clear a buffer, truncate a file, cancel an upload); the built-in ones do
- **Breaking:** `FileSource` and `FileSink.create` are `await FileSource.open(file)` and `await FileSink.open(file)`, and whoever opens a source or sink closes it → await the factory and call `close()` when the job is over
- **Breaking:** `open`, `edit`, `merge`, `split`, `compress`, `sign` and every other call that opens a PDF take a `PdfInput` where they took a `DataSource` and a `password:` → write `PdfInput(source, password: 'x')`; `PdfFile(file)` and `PdfInput.owning` open and close the source for the job
- **Breaking:** `PdfDoc` is `PdfDocument`, and `pdf.open`, `pdf.edit` and `pdf.build` return the owning `PdfDocumentHandle`, `PdfEditorHandle` and `PdfBuilderHandle`, the only types with `dispose` and `save` → rename the type; `pdf.read`, `pdf.rewrite` and `pdf.buildTo` dispose for you
- **Breaking:** the one-shots `deletePages`, `reorderPages`, `movePage`, `rotatePages`, `rotateAllPages`, `flattenForms`, `embedFile`, `watermark`, `addStamp`, `addImageStamp` and `convertToPdfA` are removed → call the edit on `pdf.editOnce(input, output)`, for example `.removePages(PdfPages.single(0))`, or put several edits in one `pdf.rewrite`
- **Breaking:** the `applyRedactions` one-shot is removed → call `applyRedactions()` in a `pdf.rewrite` body
- **Breaking:** `eraseRegions` and `clearEraseRegions`, on the editor and as a one-shot, are removed → call `redact(page, regions, overlay: const PdfRedactionOverlay.none())`, or `clearRedactions()` to drop queued marks
- **Breaking:** the `encrypt` and `decrypt` one-shots are removed → call `pdf.resave(input, output, save: PdfSave.full(encryption: PdfEncryption.password(ownerPassword: 'x')))`, or `PdfEncryption.remove()` with `PdfInput(source, password: 'x')` to decrypt
- **Breaking:** `extractPages` is removed → call `pdf.editOnce(input, output).keepPages(PdfPages.list([0, 2]))` to keep pages in document order, or `reorderPages(PdfPageOrder([2, 0]))` for another order
- **Breaking:** `split`, `splitBySize` and `splitByBookmarks` are one `split(input, sinkFor, by: ...)` with `PdfSplitRule.every(n)`, `.maxBytes(n)` or `.bookmarks()`, and `sinkFor` takes the `PdfSplitPart` it is for → rename the call; it returns the parts (index, first page, end page, bookmark title) and no byte sizes
- **Breaking:** `compress` has no `garbageCollect` parameter, since it always collects garbage, and its `images` default is `PdfImagePolicy.lossless` where it was `ebook` → drop the argument, and pass `images: PdfImagePolicy.ebook` for the old result
- **Breaking:** `imagesToPdf` gives every page the image's own size, one point per pixel, where it drew each image on an A4 page → pass `page: const PdfImagePage(size: PdfImagePageSize.fixed(PdfPageSize.a4()))` to keep A4 pages
- **Breaking:** `convertTo` and `convertToPdf` are `convertToOffice(input, output, format:)` and `convertFromOffice(document, output, format:)`, and `PdfDocumentFormat` is `PdfOfficeFormat` → rename the calls and the type
- **Breaking:** `registerFallbackFont` takes the font as a `DataSource`, which it reads whole, where it took `Uint8List` bytes → wrap the bytes: `MemorySource(bytes)`
- **Breaking:** the `title`, `author`, `subject`, `keywords`, `creator`, `producer` and `creationDate` of `PdfDoc` are fields of `doc.metadata` (`PdfMetadata`), and `creationDate` is a UTC `DateTime?` where it was a raw PDF date string → read `doc.metadata.title`
- **Breaking:** the `isEncrypted`, `requiresPassword`, `encryptionAlgorithm` and `permissions` of `PdfDoc` are fields of `doc.encryption` (`PdfEncryptionInfo`), which is null when the document is not encrypted → read `doc.encryption?.permissions`
- **Breaking:** `PdfDoc.pages` is gone, and opening a document no longer reads the pages → call `await doc.pageInfo()`, or `doc.pageInfo(pages: PdfPages.single(0))` for one page
- **Breaking:** `PdfPageInfo` has `page`, `mediaBox`, `cropBox` and a `PdfRotation` `rotation`, where it had `index`, an `int` `rotation` and `width` and `height` as fields (they stay as getters) → read `info.page`, and compare `info.rotation` with `PdfRotation.r90`
- **Breaking:** `extract({pages, format})` is `text({pages, format})`, which returns the string, and `extractText(output, {pages, format})`, which writes it to a sink as the engine produces it → call `await doc.text()`; `pages` is optional
- **Breaking:** `search(query:, pages:)` is `search(query, {pages})`, and `SearchResult` is `PdfSearchHit` with the same fields → drop the label and rename the type
- **Breaking:** `render` returns a `Future` of the `PdfRenderedPage` descriptors and writes each page to the sink that `sinkFor` returns, where it returned a `Stream` of `RenderedPage` with the bytes; `pages` is optional → pass `(page) => MemorySink()`, or call `doc.bitmap(0)` for one page's bytes
- **Breaking:** `extractImages` returns a `Future` of `PdfImageInfo` and writes each image to the sink that `sinkFor` returns, where it returned a `Stream` of `PdfImage` with the bytes; `pages` is optional → pass `(image) => sink`
- **Breaking:** `PdfRenderSize(maxWidth:, maxHeight:)` and `PdfRenderSize.thumbnail(n)` are `PdfRenderSize.fit(maxWidth:, maxHeight:)`, and `PdfRenderSize.dpi(n)` is new → rename the constructor; `thumbnail(n)` is `fit(maxWidth: n, maxHeight: n)`
- **Breaking:** the document's `signatures`, `formFields`, `xfa` and `attachments` and the editor's `pageCount`, `version` and `isModified` are methods, where they were getters → add the parentheses: `await editor.pageCount()`
- **Breaking:** `PdfDoc.formField(name)` is gone → find the field in `await doc.formFields()`
- **Breaking:** `validatePdfA` and `validatePdfUa` answer a `PdfValidationReport` (`isCompliant`, `errorCount`, `warningCount`) and take a `PdfALevel` or `PdfUaLevel`, where `PdfValidationResult` had `compliant`, `errors` and `warnings`, `validatePdfUa` answered a bool and `level` was an `int` → read `report.isCompliant`
- **Breaking:** `convertToPdfA` takes a `PdfALevel` (`a1`, `a2`, `a3`) and defaults to `a2`, where it took an `int` and defaulted to level 1 → pass `level: PdfALevel.a1` for the old default
- **Breaking:** `planSplitByBookmarks` is `bookmarkRanges()`, and `PdfBookmarkSplit` with `startPage` and `endPage` is `PdfBookmarkRange` with `start` and `end` → rename the call and the fields
- **Breaking:** `classifyPage` is `classifyPages({pages})`, a page's `type` string and `confidence` are a `kind` (`PdfPageKind`), and `classifyDocument` answers a `PdfDocumentKind` where it answered a `PdfDocumentClassification` → read `result.first.kind`
- **Breaking:** `PdfFormField` has `kind` (`PdfFormFieldKind`, with `textField`, `pushButton` and `signatureField`), `isReadOnly` and `isRequired`, where it had `type` (`PdfFormFieldType`), `readOnly` and `required`; `PdfCheckedValue.checked` is `isChecked` → rename the fields and the type
- **Breaking:** the value of a radio group, combo box or list box reads as `PdfChoiceValue` with the selected option (`PdfMultiChoiceValue` for several, `PdfNoValue` for none), where a radio group read as `PdfCheckedValue` and the others as `PdfTextValue` → match on `PdfChoiceValue`
- **Breaking:** `size` of `PdfAttachment` is `sizeBytes`, `serial` of `PdfCertificateInfo` is `serialNumber`, and `regions` of `PdfRedactionReport` is `regionCount` → rename the fields
- **Breaking:** `PdfSignatureInfo` has a required `coversWholeDocument` parameter → pass it where you construct one, in test fakes for example
- **Breaking:** the fields of `PdfPermissions` are `canPrint`, `canPrintHighQuality`, `canModify`, `canCopy`, `canAnnotate`, `canFillForms`, `canExtractForAccessibility` and `canAssemble`, where they were `print`, `printHq`, `modify`, `copy`, `annotate`, `fillForms`, `accessibility` and `assemble`, and `toBits` is gone → rename the arguments and the fields
- **Breaking:** `monoPpi` and `minSavings` of `PdfImagePolicy` are `bilevelPpi` and `minSavingsRatio`, and `PdfImageOutcome` has `bitsPerComponent`, `isIndexed`, `minPpi` and `placementCount` where it had `bits`, `indexed`, `ppiMin` and `uses` → rename the fields
- **Breaking:** `rotation` of `PdfWatermarkStyle` is `angleDegrees` → rename the argument
- **Breaking:** `PdfExtractionFormat.plainText` is `plain` and `.text` is `layout`, and `PdfEncryptionAlgorithm` has `rc4Key40`, `rc4Key128`, `aesKey128` and `aesKey256` where it had `rc4_40`, `rc4_128`, `aes128` and `aes256` → rename the values
- **Breaking:** `PdfConfig(webLaneWorkerUrl:, maxLanes:)` is `PdfConfig(webWorkerUrl:, concurrency:)` → rename the arguments; `concurrency` defaults to `max(2, cores / 2)` operations at once
- **Breaking:** the `setTitle`, `setAuthor`, `setSubject`, `setKeywords`, `setProducer` and `setCreationDate` of the editor and the builder are one `setMetadata(PdfMetadata)`, which replaces the standard fields, and the editor reads them with `metadata()` → change one with `setMetadata((await editor.metadata()).copyWith(title: 'X'))`
- **Breaking:** `rotatePage`, `rotateAllPages` and `setPageRotation` are `rotatePages(by:, pages:)` and `setRotation(rotation, pages:)`, which take a `PdfRotation` (`r0`, `r90`, `r180`, `r270`) where they took `degrees:` → call `rotatePages(by: PdfRotation.r90)`
- **Breaking:** `pageMediaBox`, `pageCropBox`, `setPageMediaBox` and `setPageCropBox` are `pageInfo({pages})` with `mediaBox` and `cropBox`, `setMediaBox(box, {pages})` and `setCropBox(box, {pages})` → a null crop box removes the crop box
- **Breaking:** `deletePage` is `removePages(PdfPages)`, which throws `PdfEngineFailed` for a page the document does not have, or for every page → call `removePages(PdfPages.list([1, 3]))`
- **Breaking:** `selectPages` is `keepPages(PdfPages)`, which keeps the pages in document order, and `reorderPages(PdfPageOrder)`, which keeps them in the order given → call `reorderPages(PdfPageOrder([2, 0, 1]))` to keep the old order
- **Breaking:** `mergeFrom(source, {pages})` is `appendPages(PdfInput, {pages})`, and `pages` is a `PdfPages` where it was a list of indexes → pass `PdfInput(source, password: 'x')` for an encrypted source
- **Breaking:** `addWatermark(page, text)` is `addWatermark(text, {pages})` with every page as the default, and a page of `-1` no longer means every page → pass `pages: const PdfPages.all()`
- **Breaking:** `addStamp(page, type:, rect:)` and `addImageStamp(page, image, rect:)` are `addStamp(stamp, bounds:, pages:)` and `addImageStamp(image, bounds:, pages:)`, and `PdfStampType` is `PdfStamp` → write `addStamp(PdfStamp.draft, bounds: r)`
- **Breaking:** `embedFile` is `addAttachment` → rename the call
- **Breaking:** `flattenForms({int? page})` and `flattenAnnotations({int? page})` take `pages` (a `PdfPages`, every page by default) → write `flattenForms(pages: PdfPages.single(0))`
- **Breaking:** `addRedaction` is `markRedaction(page, regions, {overlay})`, since the engine never drew the overlay text → pass `PdfRedactionOverlay.fill(color)` for a box of that colour, or `PdfRedactionOverlay.none()`
- **Breaking:** the editor's `setFormFieldValue`, `setCheckboxFieldValue`, `removeFormField` and the other `setFormField…` methods are on `editor.field(name)` as `setValue`, `setReadOnly`, `setRequired`, `setTooltip`, `setBounds`, `setMaxLength`, `setAlignment`, `setBackgroundColor`, `setBorderColor`, `setBorderWidth`, `setAppearance`, `setFlags` and `remove` → write `editor.field('name').setValue(const PdfFormFieldValue.text('Ada'))`
- **Breaking:** `resizeImage` and `repositionImage` are removed, and `pageImages` returns `PdfImagePlacement` where it returned `PdfPageImage` → call `setImageBounds(page, name, bounds)` with the size and position you want
- **Breaking:** `scrubMetadata` and `sanitize(PdfSanitizeOptions)` are `sanitize({stripMetadata, stripJavaScript, stripAttachments})`, where `PdfSanitizeOptions` had `metadata`, `javascript` and `embeddedFiles` → call `sanitize(stripJavaScript: false)` for `scrubMetadata()`
- **Breaking:** `PdfSaveOptions` is `PdfSave`, and `PdfSaveOptions.fullRewrite(compress:, garbageCollect:, encryption:)` is `PdfSave.full(deflate:, garbageCollect:, encryption:)` with a `PdfDeflate` level; `save(output, options:)` is `save(output, save:)` and exists only on the handles → rename the class and the arguments
- **Breaking:** `PdfSaveOptions` with `incremental()` now appends the edits to the original bytes, so a signature over them stays valid, and throws `PdfIncrementalRefused` when an append cannot carry them (pages removed or reordered, redaction, content edits, an encrypted or repaired source) → catch it and save with `PdfSave.full()`
- **Breaking:** `PdfEncryption.config` is `PdfEncryption.password(ownerPassword:, userPassword:, algorithm:, permissions:)`, whose `userPassword` is null for a document that opens without one and whose `algorithm` defaults to `aesKey256` → rename the call
- **Breaking:** the subclasses `PdfPagesAll`, `PdfPagesSingle`, `PdfPagesList`, `PdfPagesRange`, `PdfEncryptionKeep`, `PdfEncryptionRemove`, `PdfEncryptionConfig`, `PdfSaveFullRewrite`, `PdfSaveIncremental`, `PdfWatermarkCenter`, `PdfWatermarkCorner`, `PdfWatermarkTiled`, `PdfWatermarkExact`, `PdfPkcs12Credentials` and `PdfPemCredentials` are not exported → call the factory, for example `PdfPages.single(0)` or `PdfEncryption.keep()`
- **Breaking:** `PdfColor` and every result and options type (`PdfPageInfo`, `PdfImagePolicy`, `PdfRect` and the rest) are `final` with value `==` and `hashCode` → replace an `extends` or `implements` of one with a wrapper
- **Breaking:** `PdfPages.list` is not `const`, sorts the indexes, and throws `ArgumentError` for an empty list, a negative index or an index given twice, where it kept the list as given; `PdfPages.from(start)` is new → write `PdfPages.list([3, 1])`
- **Breaking:** the `bottom` of a `PdfRect` is its lower edge, `y`, where it was `y + height` → read `top` for the upper edge; `PdfRect.fromEdges` builds a rectangle from `left`, `bottom`, `right` and `top`
- **Breaking:** `PdfInvalidArgument` is removed: a programmer mistake (an empty list, a negative page, a second call on a one-shot) throws `ArgumentError` or `StateError` before any I/O, and an engine refusal throws `PdfEngineFailed` → catch `PdfError` for runtime failures only
- **Breaking:** `PdfIoError`, `PdfEngineError`, `PdfPageRangeError` and `PdfCryptoError` are `PdfIoFailed`, `PdfEngineFailed`, `PdfPageOutOfRange` and `PdfCryptoFailed` → rename the type in each `catch` and `switch`
- **Breaking:** `PdfSearchError` and `PdfExtractionFailed` are removed, since nothing threw them → delete their `catch` clauses and `switch` cases; engine failures arrive as the other `PdfError` subtypes
- **Breaking:** `PdfError` has two new subtypes, `PdfNotFound` (a missing attachment or image) and `PdfIncrementalRefused` → add a case to every exhaustive `switch` over `PdfError`
- **Breaking:** `addA4Page`, `addLetterPage` and `addPage(width:, height:)` are `addPage([PdfPageSize])` → call `addPage()`, `addPage(PdfPageSize.letter())` or `addPage(PdfPageSize.points(400, 300))`
- **Breaking:** the page builder's `font` and `at` are `setFont(name, size)` and `moveTo(PdfPoint(x, y))`, and `done()` and `newPageSameSize()` are removed → a page ends when the next is added or the document is saved
- **Breaking:** the page builder's `fieldKeystroke`, `fieldFormat`, `fieldValidate` and `fieldCalculate`, and its `linkUrl` and `linkPage`, are arguments of the call that writes the field or text → pass `scripts: const PdfFieldScripts(format: 'x')` or `link: const PdfLink.url('https://example.com')`
- **Breaking:** the page builder's `textField` takes `value` where it took `defaultValue`, `checkbox` takes `isChecked` where it took `checked`, and `radioGroup` takes `PdfRadioOption(value, bounds)` where options were records → rename the arguments
- **Breaking:** `PdfTextAlignment` is `PdfAlignment`, and the page builder's `image(data, rect, {altText})` is `image(data, bounds, {altText})` where a null `altText` places an artifact → rename the type; pass `altText: 'x'` for a described image
- Added `redact(page, regions, {overlay})`, which marks and applies its own regions in one step and returns the report — marks queued before stay queued, and an error leaves nothing marked or applied
- Added `PdfRedactionOverlay`, `fill(color)` or `none()`: a redaction with no overlay removes the content and draws no box
- Added `PdfEditor.clearRedactions()`, and `field(name).setTooltip`, `setMaxLength`, `setBackgroundColor` and `setBorderColor` take null to remove the tooltip, the limit or the colour
- Added `PdfFormFieldValue.choice`, `.choices` and `.none`: `field(name).setValue` selects an option of a combo box or list box, the options of a multi-select list box, or clears the value, and refuses an option the field does not list
- Added `PdfDocument.annotations(page)`, which lists a page's annotations (subtype, rectangle, contents, author, form field name) as `PdfAnnotationInfo`
- Added the page builder calls the engine already had: `appendText`, `textIn`, `rect`, `line`, `stickyNote(..., at:)`, `stamp(PdfStamp...)`, `freeText`, `onOpen`, `onClose` and `table(columns, rows, {options})` with `PdfTableCell` and `PdfTableOptions`, and a `PdfTextStyle`, `PdfMarkup` or `PdfLink` argument on `text`
- Added `PdfBuilder.addImagePage`, a page that holds one picture and takes the picture's own size unless you name one
- Changed `PdfBuilder.save` to Flate-compress page content and font streams; `save(output, deflate: false)` keeps them plain for debugging
- Added `BlobSource` (`package:pdf_manipulator/web.dart`), which the worker reads in place with `FileReaderSync` in JSPI, Atomics and Asyncify, and copies to OPFS itself in OPFS mode: a `File` from a picker opens with no main-thread read and O(1) memory at any size
- Added the web Asyncify mode, `asyncify: true` under `hooks: user_defines: pdf_manipulator:`, which ships the Asyncify wasm so a browser with neither JSPI nor `SharedArrayBuffer` streams instead of copying to storage first — it is 28 MB for the full engine and is fetched only where OPFS cannot run
- Changed web sources of any other kind that fit in 16 MiB per lane to be copied into the worker once as a snapshot at job start instead of pre-copied to disk or read through the page, and a source past that budget takes the I/O mode's own path
- Changed the web wasm to ship as parts of 16 MiB listed in `pdf_oxide_manifest.json`, which the browser joins into one stream as it compiles, so no file reaches the 25 MiB limit of static hosts; apps that list `pdf_oxide_bg.wasm` re-run setup and list the parts
- Changed the web mode the package picks by itself to Atomics first where the page has `SharedArrayBuffer`, then JSPI, OPFS and Asyncify, since Atomics measured faster than JSPI on every source
- Changed `open`, `edit`, `split`, a full-rewrite save and `compress` to hold a bounded window of the document instead of all of it: a 38 MB, 10,000-page file now opens and saves in under 16 MB of engine memory, where it took up to 85 MB
- Changed `edit` to open the source once; an editor used to hold the document twice
- Changed opening a damaged file (no cross-reference table, or a wrong one) and reading objects packed in object streams to scan the file in fixed windows: a 64 MB damaged file opens in under 16 MB of engine memory, and the 1 MB and 32 MB caps are gone
- Changed `appendPages` to keep the merged file open until the editor is disposed and copy its objects one at a time at save: merging a 10,000-page file takes under 16 MB of engine memory and about 2 seconds, where it took 163 MB and minutes
- Changed page edits on a document with merged pages: `removePages`, `movePage`, `keepPages`, rotation, media box and crop box apply to a merged page, where they refused, hit the wrong page or crashed the engine; stamps, watermarks and redactions on a merged page throw `PdfUnsupported`
- Changed reading a source to fetch it in 64 KB pieces instead of one round trip per read: compressing a 70-page scan takes 18 ms on native, where it took 29 ms, and a third less time on the web
- Changed text extraction of every page to stream one page at a time from the engine, so a 10,000-page file extracts in under 16 MB of engine memory
- Changed `render` and `extractImages` to deliver each page or image to its sink as the engine produces it, where they held every page until the last; cancelling the task stops the engine
- Changed `addAttachment`, `extractAttachment`, `addImageStamp`, `convertToPdfA`, a page's image list, a large rewritten stream and the text of form fields to be read and written in pieces, never whole: a 64 MiB attachment or image goes in or out in under 16 MB of engine memory
- Changed image decoding for `render`, `reduceImages`, `extractImages` and `imagesToPdf` (JPEG, fax, interlaced PNG, palettes, raw samples, `CIDToGIDMap` fonts) to read only what the file declares, from the stream, so a 64 MiB image stays under 16 MB of engine memory; a fax image the engine cannot read is declined at its open
- Changed a full-rewrite save to copy each unchanged stream from the source in 64 KB pieces, so a page holding a 60 MB image saves in under 1 MB of engine memory
- Changed `applyRedactions` to rewrite each page one operator at a time while the document saves: redacting a page with 9 million operators takes under 1 MB of engine memory
- Changed a full-rewrite save to pack objects into object streams with a cross-reference stream (PDF 1.5), where it unpacked them and could write a file six times larger than its source; `PdfSave.full(useObjectStreams: false)` writes the classic layout
- Added `PdfSave.full(deflate:)`, how hard a full save deflates its streams (`PdfDeflate.none`, `fast`, `balanced` or `best`, default `best`); a full save re-deflates Flate streams at that level and keeps a stream's source bytes when the result is not smaller ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `compress` and every full save to recompress copied page content, pack object streams fuller, drop orphan `/Length` objects, rewrite LZW as Flate and deflate like zlib level 9: on 13 public test files a lossless `compress` is smaller than pdf_document 12.0.0's on 12 and equal on 1, where it was up to 6 times larger ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `compress` to write the source unchanged when its result is not smaller ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `compress` to write one copy of identical images, ICC profiles and embedded fonts; `PdfSave.full(mergeDuplicates: true)` does the same for any full save, across every merged source ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `compress` to drop the fonts, images, colour spaces and other resources a page lists but no content of it uses, keeping any resource some content might use; `PdfSave.full(pruneResources: true)` does the same for any full save ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `compress` to subset embedded TrueType and CID CFF fonts: outlines no content shows are emptied, glyph ids and tables kept, fonts of form fields left whole; a subset that is not smaller is not written ([#268](https://github.com/whuppi/pdf_manipulator/issues/268) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Changed `PdfImagePolicy.screen` to re-encode a stored JPEG at its quality even when the image is not downsampled (`recompressJpeg: true`); `ebook` and `print` still keep stored JPEGs
- Changed `verifySignatures` to check each signature's digest and signer key, where it returned `false` for every document; `PdfSignatureInfo` has `isValid`, `coversWholeDocument` and `signingTime` filled
- Changed `registerFallbackFont` so a second registration of a kind replaces the first and reaches only the `Pdf` that made it, where the font was shared by every instance of the process
- Changed cancellation to stop text extraction, search, validation, redaction, `reduceImages`, `convertToPdfA`, image bounds changes and saves within one page or operator, and to reach `merge`, `split`, `compress`, rendering, `bookmarkRanges`, `classifyPages` and the opening of a damaged file, where each ran to its end; on the web this needs a cross-origin isolated page
- Changed `cancel()` when the operation finished before the cancel landed: the task resolves with its result, so a finished edit is not reported as cancelled; an `open` or `edit` that finished is closed and reports `PdfCancelled`
- Changed `Pdf` instances to lease their web workers and native threads from one shared pool, so creating and disposing instances in a loop reuses them instead of starting a new one each time
- Changed every engine worker, native and web, to be retired once an operation's heap peaked past 32 MB, where only a web worker past 256 MB of WebAssembly memory was
- Changed `convertFromOffice` and `convertToOffice` to bound hostile `.doc`, `.xls`, `.ppt` and ZIP input, to keep what a cut-off `.docx`, `.pptx` or `.xlsx` holds before the damage, and to write DOCX tables with no widths that Word no longer collapses (office_oxide 0.1.16)
- Changed the Rust needed to build the engine from source (`build: size`, `build: debug`, a trimmed `keep:`) to 1.93 or newer, since the engine's per-thread memory count needs it on Android; the build says so and names the `rustup` command
- Changed the size of the default engine to 25.5 MB native and 9.0 MB gzipped on the web, from 22.7 MB and 7.7 MB, with the code the bounded memory and the fixes need; `render` now adds 2.4 MB where it added 4.8 MB, and `office` adds 5.4 MB where it added 2.9 MB
- Fixed `keepPages`, `split` and `removePages` writing the pages they drop into the output, so the output kept its original size and the dropped pages' text, images and form values — a save now writes nothing only a dropped page reaches, and drops the links, bookmark targets and form fields that pointed at one ([#261](https://github.com/whuppi/pdf_manipulator/issues/261) reported by [@crurui](https://github.com/crurui))
- Fixed `sign` dropping the document's bookmarks, form fields, page labels and every other catalog entry, and replacing an earlier signature — the signature now appends to the existing form and page ([#263](https://github.com/whuppi/pdf_manipulator/issues/263))
- Fixed `sign` writing a cross-reference table that other readers had to repair — each entry is now 20 bytes
- Fixed `PdfSignatureInfo` showing a non-ASCII signer name, reason or location as garbled text — UTF-16 text strings are decoded
- Fixed a save that keeps an encrypted document's encryption setting its owner password to the password it was opened with, so anyone who could open the result had owner rights and its permissions were void — the save now reuses the source's own encryption dictionary and key
- Fixed `PdfEncryptionInfo.permissions` reporting the wrong flags (a print-allowed file read as `canPrint: false`) — the engine's `/P` word is read at its spec bit positions
- Fixed a save after `markRedaction` without `applyRedactions` drawing a black box over text it never removed, so the file looked redacted and the text could still be copied — an unapplied redaction is saved as a redaction mark (a `/Redact` annotation) and the page content is left as it was
- Fixed `applyRedactions` leaving the pixels of images under a redacted area in the file — a covered image is removed, a partly covered one is copied with the covered pixels filled (only the 8×8 blocks under the area for a JPEG), masks included, and other pages keep the original
- Fixed `applyRedactions` leaving drawings, clip shapes, gradient meshes and form content under a redacted area in the file — they are removed or cut at the area's edge, and a form other pages show is copied for the redacted page only
- Fixed `applyRedactions` leaving traces of the removed text in the file: font widths, Unicode mappings, Type 3 glyph procedures (a flattened field's font included) and alt text, in the structure tree or inside page content — entries only the removed text used are cleared
- Fixed `applyRedactions` dropping every annotation on a redacted page — only the annotations under a redacted area go, with their form fields
- Fixed a form field flattened and redacted on one page keeping its value under the box — flattening now runs before redaction
- Fixed an `applyRedactions` refused on a later page leaving the earlier pages redacted while the call reported the error — it redacts every page or none
- Fixed a cancelled or failed `reduceImages` leaving the images it had already re-encoded staged, so a later save wrote half the reduction — it stages nothing unless every image is done
- Fixed a cancelled or failed `convertToPdfA` leaving the editor half converted, or converted while the call reported the error — the editor is as it was before the call
- Fixed an operation whose last write failed or was cancelled still reporting success with its output cut short — the engine now flushes the final bytes before it answers, and a refusal fails or cancels the operation
- Fixed page labels shifting onto the wrong pages after `keepPages`, `split`, `removePages` or a reorder — each kept page keeps its label
- Fixed `PdfPageInfo.label` always being `null` — it now holds the page's label when the document has page labels
- Fixed a merged page losing the resources, page size and rotation it inherited from its source page tree, which could leave it blank
- Fixed a merge copying the source's whole page tree into the output when a merged page linked to a page that was not merged — such a link's target is written as null
- Fixed an empty input to `merge` or any other multi-source op shifting every source after it, so the op read the wrong documents — an empty input now throws `PdfCorrupted`
- Fixed `compress` and every other full-rewrite save dropping the document's title, author, dates and file identifier unless the title was edited — the saved file keeps the source's `/Info` and `/ID`, and an edited title replaces the old `/Info` instead of leaving it behind
- Fixed the same input saving to different bytes on every run, so `compress` and every other rewriting save could not be compared or cached by hash — objects are written in id order, so only the random AES IVs of an encrypted save differ
- Fixed a full-rewrite save of a file with no `/Size` writing new objects over existing ones, and dropping an object it could not read without a word — it now throws `PdfCorrupted`
- Fixed a full-rewrite save of a file holding objects above generation 0 writing references other readers resolve to nothing — each reference now names the generation its object is written at
- Fixed a full-rewrite save writing an object over 100 MB truncated — it throws instead
- Fixed `rotatePages` and other per-page edits slowing down with the square of the page count on large documents
- Fixed `flattenForms()` and `flattenAnnotations()` of every page leaving pages unflattened after a page was deleted or moved, `addImageStamp` stamping the page the index named before the deletion, and a second image stamp on a page replacing the first
- Fixed watermarks placed in a corner, tiled or at an exact rectangle all landing at default spots — every position is placed where it says; an unknown corner name is refused
- Fixed image bounds edits saving the page unchanged without an error when its content could not be rewritten — the save now fails
- Fixed `PdfPageBuilder.radioGroup` always failing with "unknown pageOp"
- Fixed a radio option named Yes, No, On or Off reading back as a checked flag instead of its name
- Fixed `formFields` misreading a field whose type, flags or value live on an ancestor field (a radio group read as a checkbox), and reporting a nameless parent as a field with an empty name
- Fixed page builder calls on a disposed or unknown builder being queued without an error — each call now applies at once and fails where it is made
- Fixed `image()` with bytes that are not an image succeeding and drawing nothing — it throws `PdfEngineFailed`
- Fixed a page index past the end reaching the engine as a huge number or a generic error — every operation that takes a page throws `PdfPageOutOfRange` with the page and the page count
- Fixed a source that fails to read while a document opens throwing `PdfCorrupted` — it now throws `PdfIoFailed`, so a broken source is told from a broken file
- Fixed a source whose read fails once being absorbed, so an open or an op went on and succeeded without the bytes — the op now ends with `PdfIoFailed`
- Fixed a web source read past 4 GiB returning the bytes at the offset modulo 4 GiB, with no error — the read offset crosses to the engine as a JS number, not a 32-bit integer
- Fixed `render` and `extractImages` returning an empty stream when the engine failed, a page past the end included — they throw the engine's error
- Fixed a page tree whose inner nodes each hold one page reporting those nodes as pages — every node is read before it counts as a page
- Fixed text extraction of a page with many separate text runs on one line taking minutes to hours — a million characters now extract in about three seconds
- Fixed text extraction of a page that names thousands of fonts holding every font at once (472 MB for 20,000 fonts, now 46 MB): font caches are bounded by bytes and a page reads the fonts it shows as it shows them
- Fixed text extraction of a tagged document holding its whole structure tree and every page's tagged content at once (1.75 GiB for 600,000 elements) — it walks the tree for the page it reads; XFA forms are parsed as a stream of events instead of read whole
- Fixed article threads longer than 4,096 beads being cut short and tables wider than 128 columns being missed, and a hostile CMap or xref stream size aborting the engine — XMP metadata is now read as a stream of events
- Fixed TrueType text rendering letters the PDF never named: "fi" shown as two glyphs drew the "fi" ligature, and other font substitutions changed what was drawn — the renderer draws exactly the glyphs the content names
- Fixed `render` ignoring line width, caps, joins, miter limit and dashes set through a graphics state resource (`gs`), which drew such lines 1 pt wide and solid
- Fixed `render` drawing outlined text (text rendering modes 1, 2, 5 and 6) filled in the fill colour — the glyph outline is stroked in the stroke colour and line style
- Fixed `render` drawing strokes and text painted with a tiling pattern in a flat colour — the pattern now shows inside the stroke or the glyphs
- Fixed fit and thumbnail sizes of `render` coming out smaller than asked on pages with a crop box
- Fixed images with fewer than 8 bits a sample and the TIFF predictor decoding to wrong pixels
- Fixed 16-bit images and images with several colours below 8 bits a sample decoding to wrong pixels when stored with a PNG or TIFF predictor
- Fixed a failed `open` or `edit` keeping its source channel until the instance was disposed
- Fixed a native crash when a job was cancelled while its sink was still writing: the late write touched freed memory
- Fixed a cancelled read on a document held open sending its late answer to the next job on that document, which then read the wrong bytes
- Fixed an operation on a disposed document reaching another open document that happened to have the same engine id — it fails with "document not found"
- Fixed `cancel()` on a job still waiting behind another one waiting for that job to end — it resolves at once; on JSPI a cancel during a sink write no longer waits for the write
- Fixed one failed web worker start making every later operation of that `Pdf` fail — the next operation starts a worker again
- Fixed a lane that panicked (native) or trapped (web) going on to serve jobs on broken engine state — the lane ends, operations on its documents fail with a typed error, and new work goes to a new lane
- Fixed `builder.save`, `editor.save` and `extractAttachment` succeeding in web OPFS mode when the sink threw, and a slow sink piling chunks up in memory — the worker now spools output to disk and the sink is awaited chunk by chunk, so its error fails the op
- Fixed a `Pdf` that was never disposed keeping its workers, lanes and registered fonts for good — they are released when it is garbage collected, with a debug warning
- Fixed the blob URL of a cross-origin worker bootstrap never being revoked — it goes once the worker has started or failed to
- Fixed text extraction giving wrong characters for fonts whose ToUnicode CMap ends lines with a bare CR, puts several ranges on one line or splits a range's array across lines — every range entry is read
- Fixed a full save writing a PDF name that contains a delimiter such as `(` or `<` unescaped, so the name ended early and the rest of its dictionary was misread — delimiters are written as `#XX`

## 5.0.1-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed a `keep:` list without `extract`, such as `keep: []`, failing to compile the engine with `cannot find search in crate` — the search module now compiles in every keep-set ([#256](https://github.com/whuppi/pdf_manipulator/issues/256) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed a PDF encrypted with Standard Security R2–R4 (RC4) failing to open on web with `compiled without 'legacy-crypto'` — the web engine now carries the same legacy encryption and ICC colour support as native ([#257](https://github.com/whuppi/pdf_manipulator/issues/257) reported by [@crurui](https://github.com/crurui))

## 5.0.0-dev.0

Migrating from 4.2.0: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-420-to-500) has the before and after code for every breaking change below.

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- **Breaking:** `PdfEditor.optimizeImages(quality:, minSize:)` is removed → use `reduceImages(PdfImagePolicy(jpegQuality: quality, minPixels: minSize, convertCmykToRgb: true))`; the count it returned is `report.changed`
- **Breaking:** `compress(imageQuality:)` → `compress(images:)`, a `PdfImagePolicy` defaulting to `PdfImagePolicy.ebook` (150 ppi, JPEG quality 75), so a plain `compress` now downsamples images drawn above 225 ppi; pass `PdfImagePolicy(jpegQuality: q)` for the old behaviour
- **Breaking:** the editor's reads are noun methods, never with a `get` prefix: `getTitle()` and the other metadata reads → `metadata()`, `getPageMediaBox(page)` → `pageInfo(pages:)`, and on `PdfDoc` `getSignatures()` → `signatures()`
- **Breaking:** `flattenAllAnnotations()` is `flattenAnnotations({int? page})`, and `flattenForms()` gains the same optional `page`; without it both flatten every page as before
- **Breaking:** `applyRedactions()` now returns a `PdfRedactionReport` (regions, glyphs removed, images modified or removed, paths pruned) instead of `void`; awaiting it still applies the redactions
- **Breaking:** `mergeFrom(other)` gains `pages:` (a 0-based list; `null` merges every page) and `embedFile(name, data)` gains `description:`, `mimeType:` and `relationship:`; positional callers are unchanged
- Added `PdfEditor.pageImages(page)` — every image XObject drawn on a page with its resource name, bounds and transform; the name is what `setImageBounds` takes
- Added `PdfEditor.setImageBounds(page, name, bounds)` — move, or move and resize, an image by the name `pageImages` lists
- Added `PdfEditor.reduceImages(PdfImagePolicy)` — downsamples images to the resolution they are drawn at and re-encodes them by kind (JPEG, predicted Flate, CCITT G4), soft masks included, presets `screen`/`ebook`/`print`/`lossless`, one `PdfImageReport` row per image with the reason when it is kept; images reached only through annotation appearances, patterns or inline `BI … EI` stay as stored
- Added `compress(images: PdfImagePolicy.screen)` — the one-shot takes the same policy
- Added `PdfImagePolicy.minSavings` (default 10%: a lossy re-encode must earn its bytes or the image is kept), `chromaSubsampling` (`auto` = 4:4:4 from quality 90, `full`, `half`; `print` pins `full`) and `recompressJpeg` (re-encode stored JPEGs at `jpegQuality` even when not downsampled; off by default)
- Added `PdfEditor.pageInfo({pages})` with each page's `mediaBox` and `cropBox` (`null` when the page has none), `setMediaBox`, `setCropBox` (`null` removes it) and `setRotation` (absolute, where `rotatePages` is relative), each over a `PdfPages`
- Added `PdfMetadata.copyWith`, and `modDate` is read from a document's info dictionary, where it stayed null
- Added `PdfEditor.clearEraseRegions(page)` to drop the regions queued by `eraseRegions` before save
- Added `PdfEditor.sanitize(PdfSanitizeOptions)` — strip metadata, JavaScript actions and embedded files in one pass; `scrubMetadata()` is its metadata-only form
- Added `PdfDoc.formFields` and `formField(name)` — every AcroForm field with its type, typed value, tooltip, bounds, max length, alignment and read-only/required flags
- Added the form field property setters on `PdfEditor`: `removeFormField`, `setFormFieldReadOnly`, `setFormFieldRequired`, `setFormFieldTooltip`, `setFormFieldBounds`, `setFormFieldMaxLength`, `setFormFieldAlignment`, `setFormFieldBackgroundColor`, `setFormFieldBorderColor`, `setFormFieldBorderWidth`, `setFormFieldAppearance` and `setFormFieldFlags` — each read back after save by `formFields`
- Added `PdfDoc.exportFormData(sink, format:)` — the filled values as FDF or XFDF
- Added `PdfDoc.xfa` (`PdfXfaInfo` with field count, page count and field types, or `null` without an XFA packet) and the one-shot `convertXfaToAcroForm(source, output)` that rewrites an XFA form as a plain AcroForm
- Added `PdfDoc.attachments` (name, size, description, MIME type, read from the name tree without decoding the files) and `extractAttachment(name, sink)`
- Fixed images optimized in an edit session being saved unchanged — the full-rewrite writer copied page-referenced XObjects from the source and skipped the staged replacement
- Fixed `pageImages` listing Form XObjects — only `/Subtype /Image` resources are listed, so every name is a valid `setImageBounds` target

## 4.2.1-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed a DOCX table converting to PDF several times wider than declared, columns off the page — the converter now honours the `w:tblGrid` widths, scaled to the printable width ([#243](https://github.com/whuppi/pdf_manipulator/issues/243) reported by [@kampmapa1-design](https://github.com/kampmapa1-design))
- Fixed a web instance failing with `WASM init failed: Out of memory` during rapid create-and-dispose churn — a worker slot is freed when the browser confirms the worker is gone, not at `terminate()`
- Fixed a page's media box reporting the far corner as its width and height whenever the MediaBox origin is not (0, 0)
- Fixed form field property changes being lost on save unless the form was also flattened — the engine wrote only the value; every property and a removed field now reach the saved file
- Fixed `eraseRegions` and `addRedaction` acting on the wrong rectangle — the width and height were passed where the far corner was expected, so every region past the origin was off by its own size
- Fixed `addStamp` losing the stamp on save when its rectangle sits high on the page — the same size-for-corner mix-up placed the label above the page edge; the builder's `image` was drawn at the wrong size for the same reason
- Fixed `mergeFrom` dropping the merged document's form fields — the pages arrived but no `/Fields` entry pointed at them, so they could not be listed or filled; the AcroForm is carried across now
- Fixed `compress` and full-rewrite saves taking 25 seconds on a 3.8 MB file whose object streams hold large arrays, and 460 ms on a 10-page file of 3,500 objects — each object read more of the file than it needed, and the first now takes half a second, the second 60 ms
- Fixed an LZW stream decoding to wrong bytes without an error when it sets `/EarlyChange 0` or needs the other code-width switch — `/EarlyChange` is read now (default 1), and LZW files decode about twice as fast
- Fixed an embedded file's MIME type being written as `text#232Fplain` — the solidus was escaped twice
- Vendored engines synced upstream: pdf_oxide v0.3.73 → v0.3.78 and office_oxide v0.1.3 → v0.1.11 (extraction, rendering, table-structure and legacy `.doc` fixes)

## 4.2.0-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Added `setCheckboxFieldValue(fieldName, checked)` — checks a checkbox without knowing its on-state name (`/Yes`, `/On`, `/1` …); `setFormFieldValue` still takes the name directly
- Fixed a checked checkbox flattening as an empty box and losing its value on reopen — button values are read, resolved and written as appearance-state names, and flattening draws the state that was set ([#215](https://github.com/whuppi/pdf_manipulator/issues/215) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed radio groups being impossible to select — the state is set on the kid widget that offers it (siblings cleared), and the Radio/Pushbutton flag bits are read per ISO 32000-1

## 4.1.0-dev.0

- **Action:** verify your app after upgrading: `keep: auto` now actually trims the native engine; if something is missing, state it with `keep: [render, …]`
- Added `scan-dirs` — extra directories for `keep: auto` to scan beyond `lib/` and `bin/` (`scan-dirs: [tools, packages/shared/lib]`, relative to your app); a directory that is not there keeps the full binary rather than scanning less
- Fixed `setup` ignoring your config when run from a subfolder of your project — both lanes now locate your app from its own `.dart_tool/`, not from the working directory
- Fixed `keep: auto` keeping every capability on native — the build hook scanned its own package instead of your app; it now derives your app from the hook's output path (web was never affected)
- Fixed the native keep decision never re-evaluating — your source is now a hook dependency, so adding a `sign()` call recompiles the engine with signatures

## 4.0.0-dev.0

Migrating from 3.0.0: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-300-to-400) has the before and after code for every breaking change below.

- **Breaking:** the engine is configured with three flat keys under `hooks: user_defines: pdf_manipulator:` — `keep` (`auto`, `[render, …]`, or omit for everything), `detector` (only with `keep: auto`) and `build`. Migrate: `trim: auto` → `keep: auto`, `trim: {keep: […]}` → `keep: […]`, `trim-detector: X` → `detector: X`, drop `setup --trim` and re-run `flutter pub run pdf_manipulator:setup`; an invalid config fails the build with a clear message
- Added `build:` in the same block — `speed` (default, prebuilt), `size` (smaller, opt-level z) or `debug` (symbols for native crash traces); `size` and `debug` compile from source and need [Rust](https://rustup.rs)
- Changed the prebuilt-binary download to retry and resume over HTTP Range, so one network blip on a large asset no longer forces a from-source compile
- Fixed a cryptic `feature edition2024 is required` cargo error on older Rust toolchains — the build checks the required Rust version first and names the `rustup` command to run ([#183](https://github.com/whuppi/pdf_manipulator/issues/183) reported by [@mrhazelh](https://github.com/mrhazelh))

## 3.0.0-dev.1

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Changed the web build to compile wasm-bindgen and wasm-opt inside the engine's cargo workspace — `wasm-bindgen-cli`, `binaryen` and `jq` are no longer needed, [Rust](https://rustup.rs) is the only requirement ([#177](https://github.com/whuppi/pdf_manipulator/issues/177) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed `trim: auto` counting member names inside comments as usage — the scan ignores comments and prints where each kept member matched, e.g. `render (lib/preview.dart:12)` ([#175](https://github.com/whuppi/pdf_manipulator/issues/175) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed source builds failing with "rustup: command not found" on Rust installs not managed by rustup — the build asks rustc which targets are installed and uses rustup only as the fallback ([#176](https://github.com/whuppi/pdf_manipulator/issues/176) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))

## 3.0.0-dev.0

Migrating from 2.1.4: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-214-to-300) has the before and after code for every breaking change below.

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- **Breaking:** flattening CJK or emoji form values no longer uses a bundled font (4.4 MB on every install) → register one: `await pdf.registerFallbackFont(PdfFallbackFontKind.cjk, fontBytes)` (`.emoji` for emoji); without one the value is still saved, only the baked-in look falls back to the field's font
- **Breaking** (only if you took the retracted 2.2.0): `trim-detector: analyzer` is now `scan` → change it or delete the line, it is the default
- Added trim — keep only the features your app uses: `trim: auto` under `hooks: user_defines: pdf_manipulator:`, or `trim: {keep: [render, signatures]}`; on web also run `flutter pub run pdf_manipulator:setup --trim`; needs [Rust](https://rustup.rs), compiled once and cached ([#167](https://github.com/whuppi/pdf_manipulator/issues/167))
- Added `Pdf.registerFallbackFont(PdfFallbackFontKind, Uint8List)`
- Changed the default binary — dead engine surfaces, barcode support and the embedded fonts are gone: native 28.7 MB → 21.1 MB, gzipped web download 11.3 MB → 7.2 MB; no action needed
- Fixed the package forcing an old `analyzer` version onto your app — the dependency is gone; `trim: auto` uses a dependency-free scan that can only keep slightly more than you use, never less ([#171](https://github.com/whuppi/pdf_manipulator/issues/171) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed the package archive missing the engine's `Cargo.lock`, which broke `trim` and every compile-from-source path ([#171](https://github.com/whuppi/pdf_manipulator/issues/171) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed the web compile error telling you to install `wasm-pack` — it now names the tool it actually misses, with the install command

## 2.2.0-dev.0

> Retracted on pub.dev: the published archive was missing a build file (the engine's `Cargo.lock`), breaking `trim` and compile-from-source installs. Superseded by 3.0.0, which consolidates everything here.
> Migrating from 2.1.4: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-214-to-300) has the before and after code for this change, in its 3.0.0 section.


- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- **Breaking:** flattening CJK or emoji form values no longer uses a bundled font (4.4 MB on every install) → register one: `await pdf.registerFallbackFont(PdfFallbackFontKind.cjk, fontBytes)` (`.emoji` for emoji); without one the value is still saved, only the baked-in look falls back to the field's font
- Added trim — keep only the features your app uses: `trim: auto` under `hooks: user_defines: pdf_manipulator:`, or `trim: {keep: [render, signatures]}`; on web also run `flutter pub run pdf_manipulator:setup --trim`; needs [Rust](https://rustup.rs), compiled once and cached ([#167](https://github.com/whuppi/pdf_manipulator/issues/167))
- Added `Pdf.registerFallbackFont(PdfFallbackFontKind, Uint8List)`
- Changed the default binary — dead engine surfaces, barcode support and the embedded fonts are gone: native 28.7 MB → 21.1 MB, gzipped web download 11.3 MB → 7.2 MB; no action needed

## 2.1.4-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `flattenForms` dropping a field's value when fill and flatten happen in separate editor sessions — the appearance is regenerated from the persisted `/V` ([#161](https://github.com/whuppi/pdf_manipulator/issues/161) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed `addImageStamp` erasing a page's form widgets when `/Annots` is an indirect reference ([#161](https://github.com/whuppi/pdf_manipulator/issues/161) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed a reopened filled form rendering blank where its value should appear — the renderer regenerates a widget's appearance from `/V` under `/NeedAppearances`, matching the flattener

## 2.1.3-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed `setFormFieldValue` reporting field-not-found on forms whose field names are raw UTF-8 (LibreOffice-class producers) — one spec-tolerant text-string decoder covers UTF-16, UTF-8 and PDFDocEncoding ([#155](https://github.com/whuppi/pdf_manipulator/issues/155))
- Fixed `flattenForms` baking mojibake for values outside ASCII (`ß` → `ÃŸ`) — values decode per ISO 32000-1 §7.9.2.2 and appearance text is written in WinAnsi ([#155](https://github.com/whuppi/pdf_manipulator/issues/155))
- Fixed fill → flatten silently dropping the value on widgets without an appearance stream when the field name is non-ASCII — the flattener and the form extractor decode names the same way ([#155](https://github.com/whuppi/pdf_manipulator/issues/155))
- Fixed flattening CJK and emoji values drawing nothing — the bundled fallback font ships in native and web builds ([#155](https://github.com/whuppi/pdf_manipulator/issues/155))
- Fixed document metadata (`getTitle` and friends) mangling non-ASCII on read, and writes now encode per spec ([#155](https://github.com/whuppi/pdf_manipulator/issues/155))

## 2.1.2-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Fixed a Flutter Web WASM (`dart2wasm`) compile failure — a switch over `Object?` that dart2js accepted was non-exhaustive under dart2wasm ([#145](https://github.com/whuppi/pdf_manipulator/issues/145) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed pub.dev not advertising Flutter Web support — the web runtime resolves to a stub default that `pana` can analyze

## 2.1.1-dev.0

- Fixed the README banner not rendering on pub.dev — the `<picture>` element is flattened to a plain image in the published package

## 2.1.0-dev.0

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- Added document producer and creation-date metadata — `PdfEditor.setProducer()` / `getProducer()` and `setCreationDate()` / `getCreationDate()` (raw PDF date strings, e.g. `D:20240101120000Z`), plus `PdfDoc.producer`, `PdfDoc.creator`, and `PdfDoc.creationDate` read on open

## 2.0.2-dev.0

- Fixed `addImageStamp` rendering a transparent-background PNG as a solid black box — the alpha channel ships as a grayscale `/SMask` ([#103](https://github.com/whuppi/pdf_manipulator/issues/103) reported by [@DarkWingMcQuack](https://github.com/DarkWingMcQuack))
- Fixed the `RenderedPage.data` doc — `render()` returns PNG-encoded bytes (decode to read pixels), not raw RGBA

## 2.0.1-dev.0

Docs-only — no code or API changes.

- README and every guide (architecture, capabilities, migration, updating, contributing) rewritten, restructured, and verified against the source

## 2.0.0-dev.0

The concurrency rewrite. Every operation now runs fully isolated on its
own *lane* — a dedicated Rust thread (native) or Web Worker (web).
Migrating from 1.0.6: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-106-to-200) has the before and after code for every breaking change below.

- **Action:** engine updated — web: re-run `flutter pub run pdf_manipulator:setup --force web` (native updates itself)
- **Breaking:** `webCoordinatorUrl` + `webWorkerUrl` → one `webLaneWorkerUrl`
- **Breaking:** web now ships `lane_worker.js` (was `coordinator.js` + `worker.js`)
- Every method returns `PdfTask<T>` — a `Future` plus `cancel()`; cancelling kills just that job
- `pdf.dispose()` is instant — no joins, no timeouts, no leaks; in-flight ops resolve with `PdfCancelled`
- Operations on different handles now run truly parallel on native (1.x serialized them)
- Lane budgets never error — past the cap, work queues instead of failing
- Added `PdfConfig.maxLanes` — concurrent lanes per instance (default: half the cores, min 2)
- All three web modes (JSPI, Atomics, OPFS) behave identically; a bad worker/WASM URL now fails instantly with a typed error instead of hanging
- Fixed flattening — translated appearances no longer land off-page, unfilled fields render their default value, stamps render their label
- Fixed missing WASM binaries in the 1.0.6 release
- Fixed Android 16 KB page-size alignment for Google Play API 35+ ([PR whuppi/pdf_oxide#1](https://github.com/whuppi/pdf_oxide/pull/1), [@Binary-Parse](https://github.com/Binary-Parse))

## 1.0.6-dev.0

- Fixed release build routing for consumer builds (by [@Binary-Parse](https://github.com/Binary-Parse))
- Fixed Windows NDK linker `.cmd` extension for Android cross-compilation (by [@Binary-Parse](https://github.com/Binary-Parse))
- Added CI verify tests — release builds now verified on all 6 targets (Android, iOS, macOS, Linux, Windows, Web)

## 1.0.5-dev.0

- Fixed README version not stamped on pub.dev
- Updated tracking links for web build hook support

## 1.0.4-dev.0

- Web setup now verifies all assets against release hashes — detects stale files automatically
- `setup` supports `--force` to re-download everything, `--native` to pre-fetch the native binary

## 1.0.3-dev.0

- Fixed changelog on pub.dev

## 1.0.2-dev.0

- Fixed changelog on pub.dev missing commit history between versions

## 1.0.1-dev.0

- Added public API doc comments across all exported classes and methods
- Minimum Android API corrected from 35 to 21 (Android 5.0)
- Setup command is now `flutter pub run pdf_manipulator:setup` (avoids triggering native build hooks with `dart run`)

## 1.0.0-dev.0

Complete ground-up rewrite — new Rust engine, new instance API, cross-platform (previously Android only). The package docs carry the migration guide and the full capability list.
Migrating from the Android-only 0.x plugin: the [migration guide](https://github.com/whuppi/pdf_manipulator/blob/dev/docs/MIGRATION.md#from-059-to-600) takes you straight to the current API, with the before and after code for every call.

- **Engine:** pdf_oxide (Rust, MIT/Apache-2.0) replaces the Android-only backend
- **Targets:** iOS, Android, macOS, Windows, Linux, Web — previously Android only
- **API:** instance-based `Pdf()` with `dispose()`; batch editing via `pdf.edit(source)`, create from scratch via `pdf.build()`
- **I/O:** `DataSource` in, `DataSink` out — no file paths, no `dart:io`, same code on every target
- **Errors:** typed `PdfError` sealed class — no more `PlatformException`
- **Performance:** every operation off the main thread, no full-file buffers
- **SDK:** requires Dart >=3.10.0
