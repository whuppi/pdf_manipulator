// PdfEdits — every edit of a document, declared once.
//
// [PdfEditor] and the object `Pdf.editOnce` returns both extend it and add only
// `_run`, so an edit exists on both doors the moment it compiles. A new edit
// is a new member here. Members of PdfEditor that are not declared here are
// listed with their reason in test/guards/one_shot_exclusions.dart.
//
// A method whose only argument is the page selection takes it positional;
// every other method takes `pages` as a named parameter that defaults to every
// page.

part of 'pdf.dart';

/// The edits of a document. Extended by [PdfEditor], which applies each to
/// an open handle, and by the object [Pdf.editOnce] returns, which opens the
/// document, applies one edit, saves and closes.
abstract base class PdfEdits {
  PdfEdits._();

  /// Runs [apply] on the engine's editor handle: on the open one for
  /// [PdfEditor], on one opened, saved and closed for the call for a
  /// one-shot.
  PdfTask<T> _run<T>(PdfTask<T> Function(BridgeEditorHandle handle) apply);

  /// Replaces the document's standard info fields with [metadata]: a field
  /// it leaves null is removed, so `setMetadata(await editor.metadata())`
  /// changes nothing. Change one field with
  /// `setMetadata(m.copyWith(title: 'X'))`.
  PdfTask<void> setMetadata(PdfMetadata metadata) =>
      _run((handle) => handle.setMetadata(metadata));

  /// Turns every page in [pages] by [by] on top of its current rotation.
  /// A page the document does not have fails with [PdfPageOutOfRange] before
  /// any page is turned.
  PdfTask<void> rotatePages({
    required PdfRotation by,
    PdfPages pages = const PdfPages.all(),
  }) => _run((handle) => handle.rotatePages(pages, by: by));

  /// Sets the rotation of every page in [pages] to [rotation], replacing
  /// what each had. Refuses the same pages as [rotatePages].
  PdfTask<void> setRotation(
    PdfRotation rotation, {
    PdfPages pages = const PdfPages.all(),
  }) => _run((handle) => handle.setRotation(pages, rotation));

  /// Sets the media box, the physical size, of every page in [pages].
  /// Refuses the same pages as [rotatePages].
  PdfTask<void> setMediaBox(
    PdfRect box, {
    PdfPages pages = const PdfPages.all(),
  }) => _run((handle) => handle.setMediaBox(pages, box));

  /// Sets the crop box, the visible area, of every page in [pages]; a null
  /// [box] removes the page's own crop box. Refuses the same pages as
  /// [rotatePages].
  PdfTask<void> setCropBox(
    PdfRect? box, {
    PdfPages pages = const PdfPages.all(),
  }) => _run((handle) => handle.setCropBox(pages, box));

  /// Removes every page in [pages]. Removing every page of the document
  /// fails with [PdfEngineFailed], as does a page the document does not have.
  PdfTask<void> removePages(PdfPages pages) =>
      _run((handle) => handle.removePages(pages));

  /// Keeps only the pages in [pages], in document order, and removes all
  /// others. A page the document does not have fails with
  /// [PdfPageOutOfRange].
  PdfTask<void> keepPages(PdfPages pages) => _run(
    (handle) => PdfTask.group((hook) async {
      final order = await _keptOrder(hook, handle, pages);
      if (order != null) await hook.guard(handle.keepPages(order));
    }),
  );

  /// Puts the document's pages in [order]: the pages it names stay, in that
  /// order, and every page it leaves out is removed, as the engine keeps
  /// them. An order that names every page is a pure reorder; to drop pages
  /// and keep the document's order, use [keepPages] or [removePages]. A page
  /// the document does not have fails with [PdfPageOutOfRange].
  PdfTask<void> reorderPages(PdfPageOrder order) =>
      _run((handle) => handle.keepPages(order.indices));

  /// Moves the page at index [from] to index [to].
  PdfTask<void> movePage({required int from, required int to}) =>
      _run((handle) => handle.movePage(from: from, to: to));

  /// Adds a text watermark to every page in [pages]. Refuses the same pages
  /// as [rotatePages].
  ///
  /// Text that no font of the instance has a glyph for throws
  /// [PdfFontMissing] on either layer. A foreground watermark is an
  /// annotation whose rectangle is the box of the turned text, which can be
  /// larger than the box [position] names. An opacity below 1 is
  /// transparency, which PDF/A-1 does not allow: adding one after
  /// `convertToPdfA(level: PdfALevel.a1)` breaks the level the file claims.
  PdfTask<void> addWatermark(
    String text, {
    PdfPages pages = const PdfPages.all(),
    PdfWatermarkStyle style = const PdfWatermarkStyle(),
    PdfWatermarkPosition position = const PdfWatermarkPosition.center(),
    PdfWatermarkLayer layer = PdfWatermarkLayer.foreground,
  }) => _run(
    (handle) => handle.addWatermark(
      pages,
      text,
      style: style,
      position: position,
      layer: layer,
    ),
  );

  /// Adds a stamp annotation of [stamp] in [bounds] to every page in
  /// [pages] at [opacity], from 0 (clear) to 1 (opaque). Refuses the same
  /// pages as [rotatePages], and a merged-in page; no page is stamped then.
  PdfTask<void> addStamp(
    PdfStamp stamp, {
    required PdfRect bounds,
    PdfPages pages = const PdfPages.all(),
    double opacity = 1,
  }) => _run(
    (handle) =>
        handle.addStamp(pages, stamp: stamp, bounds: bounds, opacity: opacity),
  );

  /// Adds a stamp of the image in [image] (PNG or JPEG) in [bounds] to every
  /// page in [pages] at [opacity]. The pages share one copy of the image.
  /// Refuses the pages [addStamp] refuses, and an image the engine cannot
  /// decode; no page is stamped then. The save reads [image], so it must
  /// stay readable until the editor is disposed.
  PdfTask<void> addImageStamp(
    DataSource image, {
    required PdfRect bounds,
    PdfPages pages = const PdfPages.all(),
    double opacity = 1,
  }) => _run(
    (handle) =>
        handle.addImageStamp(pages, image, bounds: bounds, opacity: opacity),
  );

  /// Draws the form fields on every page in [pages] into the page content,
  /// each with its value, and removes them: the page looks the same and can
  /// no longer be filled. A hidden field and a signature field stay, by the
  /// rule of [flattenAnnotations], and no other annotation is touched. With
  /// every page the form is gone, unless such a field remains; with some, the
  /// other pages stay fillable. Refuses the pages [addStamp] refuses, and with
  /// every page a merged page that has a field: save, open the saved file and
  /// flatten there. A push button whose file holds no appearance for it is
  /// flattened without its caption, as an empty box.
  ///
  /// Throws [PdfFontMissing] when a field value that has to be drawn anew
  /// holds characters no font of the instance can draw, and
  /// [PdfFontNotEmbeddable] when the only font that can forbids embedding;
  /// the editor stays as it was.
  PdfTask<void> flattenForms({PdfPages pages = const PdfPages.all()}) =>
      _run((handle) => handle.flattenForms(pages));

  /// Draws the annotations on every page in [pages] into the page content and
  /// removes them: comments, markup, stamps, and form fields with their
  /// values. The page looks the same in a viewer and holds nothing a reader
  /// can move, edit or delete. It takes the annotations the document has when
  /// the call runs, those an earlier call of this session added among them;
  /// one added later stays an annotation.
  ///
  /// It draws what a viewer shows on the page and removes only what it drew.
  /// Everything else stays exactly as it was:
  ///
  /// - a link stays a link, and so does any annotation that acts or carries
  ///   data instead of marking the page (a file attachment, a media clip);
  /// - an annotation or field whose flags keep it off the screen (Hidden,
  ///   NoView) stays, still hidden: what it holds is never drawn;
  /// - a signature field stays a field, signed or empty. A signature is not a
  ///   picture, and this edit, like every edit, leaves a signature the file
  ///   had invalid;
  /// - a redaction mark (`/Redact`) stays pending and is not drawn: a drawn
  ///   mark would look like a redaction over text that is still there. Call
  ///   `PdfEditor.applyRedactions` first to remove what the marks cover;
  /// - an annotation the engine cannot draw stays.
  ///
  /// So a flattened file can still hold annotations: `PdfDocument.annotations`
  /// on the saved file lists them. Refuses the pages [addStamp] refuses, and
  /// with every page a merged page that has an annotation to draw: save, open
  /// the saved file and flatten there.
  ///
  /// Throws [PdfFontMissing] when a field value that has to be drawn anew
  /// holds characters no font of the instance can draw, and
  /// [PdfFontNotEmbeddable] when the only font that can forbids embedding;
  /// the editor stays as it was.
  PdfTask<void> flattenAnnotations({PdfPages pages = const PdfPages.all()}) =>
      _run((handle) => handle.flattenAnnotations(pages));

  /// Converts the document to PDF/A at conformance [level] and returns what it
  /// fixed and the level the file now claims. A file converted at `a1` is saved
  /// as PDF 1.4 with a classic cross-reference table and no object streams,
  /// whatever the save options say, and an incremental save of it is refused.
  ///
  /// A conversion either claims its file or changes nothing and throws: a
  /// problem it cannot fix is [PdfAConversionRefused], listing each; a font no
  /// face of `PdfConfig.fonts` stands for is [PdfFontMissing]; a font whose
  /// licence forbids embedding it is [PdfFontNotEmbeddable]. An edit made
  /// after the conversion, or a save that encrypts, can break the level the
  /// report claims; convert last.
  PdfTask<PdfAConversionReport> convertToPdfA({
    PdfALevel level = PdfALevel.a2,
  }) {
    KeepRecord.op('pdfa');
    return _run((handle) => handle.convertToPdfA(level: level));
  }

  /// Removes the content under every rectangle of [regions] on [page] for
  /// good, draws [overlay] over each, and reports what was removed. It
  /// applies only these regions: marks queued earlier with
  /// `PdfEditor.markRedaction` stay queued and are not applied. A failure
  /// leaves the page as it was and no mark queued. An empty [regions] throws
  /// [ArgumentError].
  ///
  /// What goes is what the page holds there: text, images, drawings,
  /// annotations and form fields with their values, the alternate text of
  /// each, and a viewport over the rectangle with its measures. The page also
  /// loses its thumbnail and private application data, and the document its
  /// XFA form. A page the engine cannot read well enough to
  /// tell what is under a rectangle throws [PdfUnsupported], which names the
  /// page.
  ///
  /// The rectangles are in the page's own space, before `/Rotate` turns it, as
  /// `PdfSearchHit.bounds` is. One that meets nothing is no error: check
  /// [PdfRedactionReport.removedGlyphCount].
  ///
  /// Text is under a rectangle where its letters are, by the outlines of the
  /// font: a rectangle over the white space between two lines takes nothing,
  /// and one that meets the letters of two lines, set tight, takes from both.
  /// Along the line a letter is where it is drawn and the width it takes up, so
  /// a rectangle over one italic letter also takes a neighbour that leans into
  /// it.
  ///
  /// A page that shows text in an embedded font whose program cannot be read
  /// throws [PdfUnsupported]: a damaged file, a program that never ends, or a
  /// CID-keyed Type 1 program, which PDF has no place for. What another reader
  /// draws for it is not known, so no rectangle is known to miss it.
  ///
  /// A font that is neither embedded nor one of the standard 14 has no outlines
  /// to read, and a reader draws it with a face of its own choice. There a
  /// letter counts from 0.3 of the font size under its baseline to the full
  /// size above it, so a rectangle close to the next line can take from that
  /// line too. Along the line it counts by its width alone: draw the rectangle
  /// over the letters, not over the tip of an italic one that hangs past them.
  ///
  /// Bookmark titles, the document's metadata and its attached files are not
  /// on the page and stay, even where they repeat a removed word: [sanitize]
  /// removes metadata and attached files. An embedded font program stays as it
  /// is, so it still holds the outlines of the removed letters. The report
  /// says which of these places the document has, in
  /// [PdfRedactionReport.unredactedParts].
  ///
  /// These stay too, and the report does not name them, so review them when
  /// a removed word may stand there: the notes and authors of annotations
  /// outside the rectangles, the names of link targets and the addresses of
  /// links, the titles of article threads, the names of layers, page labels,
  /// the metadata of document parts and the colour names of preseparated pages.
  /// So does a word that another page draws, even through the same form: the
  /// report is of the pages you redact.
  PdfTask<PdfRedactionReport> redact(
    int page,
    List<PdfRect> regions, {
    PdfRedactionOverlay overlay = const PdfRedactionOverlay.fill(
      PdfColor.black,
    ),
  }) {
    if (regions.isEmpty) {
      throw ArgumentError.value(regions, 'regions', 'must not be empty');
    }
    KeepRecord.op('render');
    return _run((handle) => handle.redact(page, regions, overlay));
  }

  /// Re-encodes and downsamples every image drawn on the document's pages
  /// under [policy] — `PdfImagePolicy.screen`, `.ebook`, `.print`,
  /// `.lossless`, or your own numbers — and reports one row per image.
  ///
  /// Placement never changes: `PdfEditor.pageImages` reads the same names,
  /// bounds and transforms afterwards. A replacement is written only when it
  /// is smaller than the original; soft masks are resampled with their
  /// image; JPEG 2000, JBIG2, spot-colour and colour-key-masked images are
  /// reported as kept. Only images drawn by page content (directly or
  /// through Form XObjects) are visited: an image referenced solely from an
  /// annotation appearance stream or a pattern, and inline `BI … EI`
  /// images, are left as stored and do not appear in the report.
  PdfTask<PdfImageReport> reduceImages(PdfImagePolicy policy) {
    KeepRecord.op('render');
    return _run((handle) => handle.reduceImages(policy));
  }

  /// Removes embedded copies of standard PDF fonts to reduce file size, and
  /// returns how many it removed.
  PdfTask<int> unembedStandardFonts() =>
      _run((handle) => handle.unembedStandardFonts());

  /// Attaches [data] to the document as a file with the given [name].
  ///
  /// [description] and [mimeType] go into the file spec, where
  /// `PdfDocument.attachments` reads them back; [relationship] states how the
  /// file relates to this document. The save reads [data], so it must stay
  /// readable until the editor is disposed.
  PdfTask<void> addAttachment(
    String name,
    DataSource data, {
    String? description,
    String? mimeType,
    PdfAttachmentRelationship? relationship,
  }) => _run(
    (handle) => handle.addAttachment(
      name,
      data,
      description: description,
      mimeType: mimeType,
      relationship: relationship,
    ),
  );

  /// Crops every page by the given margins, in points. The engine crops the
  /// whole document: to crop some pages, set their crop box with
  /// [setCropBox].
  PdfTask<void> cropMargins({
    double left = 0,
    double right = 0,
    double top = 0,
    double bottom = 0,
  }) => _run(
    (handle) =>
        handle.cropMargins(left: left, right: right, top: top, bottom: bottom),
  );

  /// Moves and resizes [image], a placement `PdfEditor.pageImages` listed for
  /// [page], to [bounds] in points.
  ///
  /// An image a form draws is moved on copies of the forms on its path: this
  /// page draws the copies, and every other page keeps the forms it had. An
  /// image the page draws more than once is one image, so it moves in each
  /// draw, and [bounds] is where the first placement listed for it lands.
  /// A placement the page no longer has fails with [PdfNotFound]; list the
  /// images again after an edit that changes them.
  ///
  /// A clip around the image stays where it is, so a move past its edge cuts
  /// the image off or hides it.
  ///
  /// [bounds] is the box the image is to fill as drawn on the page, as
  /// [PdfEditor.pageImages] lists it. The image keeps its turn and flips.
  PdfTask<void> setImageBounds(
    int page,
    PdfImagePlacement image,
    PdfRect bounds,
  ) => _run(
    (handle) => PdfTask.group((hook) async {
      final images = await hook.guard(handle.pageImages(page));
      final drawn = images.any(
        (other) =>
            other.name == image.name &&
            other.formPath.length == image.formPath.length &&
            [
              for (var i = 0; i < image.formPath.length; i++)
                other.formPath[i] == image.formPath[i],
            ].every((same) => same),
      );
      if (!drawn) {
        throw PdfNotFound(
          kind: 'image',
          name: [...image.formPath, image.name].join('/'),
        );
      }
      await hook.guard(
        handle.setImageBounds(
          page,
          image.name,
          bounds,
          formPath: image.formPath,
        ),
      );
    }),
  );

  /// Removes the [categories] of content from the whole document and reports
  /// how much of each it removed.
  ///
  /// ```dart
  /// final report = await editor.sanitize({.metadata, .scripts});
  /// print(report.removedCounts[PdfSanitizeCategory.scripts]);
  /// ```
  ///
  /// Pass `PdfSanitizeCategory.values.toSet()` for everything this version can
  /// remove; later versions add categories. An empty set removes nothing.
  ///
  /// An action that goes leaves the others of its chain in place, and they run
  /// in the same order.
  ///
  /// The call works the same before or after the other edits of a session:
  /// pages appended later are saved as clean as the rest. What you set
  /// yourself after it, with [setMetadata] or [addAttachment], stays.
  ///
  /// A form that has only an XFA layer cannot lose its scripts, since nothing of
  /// the form would be left: with [PdfSanitizeCategory.scripts], or with
  /// [PdfSanitizeCategory.externalActions] when it submits data, the call fails
  /// with [PdfUnsupported] and nothing is removed. Run
  /// `Pdf.convertXfaToAcroForm` first and sanitize its output.
  PdfTask<PdfSanitizeReport> sanitize(Set<PdfSanitizeCategory> categories) =>
      _run((handle) => handle.sanitize(categories));
}

/// The pages `keepPages` keeps, as the indices the engine keeps in order;
/// null when [pages] is every page and nothing is to be removed. A selection
/// from a page past the last names that page alone, which the engine refuses
/// with the page and the page count.
Future<List<int>?> _keptOrder(
  CancelHook hook,
  BridgeEditorHandle handle,
  PdfPages pages,
) async {
  switch (pages) {
    case PdfPagesAll():
      return null;
    case PdfPagesSingle(:final index):
      return [index];
    case PdfPagesList(:final indices):
      return indices;
    case PdfPagesRange(:final start, :final end):
      return [for (var page = start; page < end; page++) page];
    case PdfPagesFrom(:final start):
      final count = await hook.guard(handle.pageCount());
      return start < count
          ? [for (var page = start; page < count; page++) page]
          : [start];
  }
}

/// The object [Pdf.editOnce] returns: opens the document for its one edit,
/// saves it to the output and closes it, on success, error and cancel.
final class _OneShotEdits extends PdfEdits with _SingleUse {
  _OneShotEdits(this._pdf, this._input, this._output, this._save) : super._();

  final Pdf _pdf;
  final PdfInput _input;
  final DataSink _output;
  final PdfSave _save;

  @override
  PdfTask<T> _run<T>(PdfTask<T> Function(BridgeEditorHandle handle) apply) {
    _spend('edit', 'rewrite for several');
    return _own(_pdf.edit(_input), (editor, hook) async {
      final result = await hook.guard(apply(editor._handle));
      await hook.guard(editor.save(_output, save: _save));
      return result;
    }, output: _output);
  }
}
