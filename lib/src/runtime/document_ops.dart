// Which ops write one document file into their sink. No PDF, office or form
// data file is empty, so on web such a job that ends ok with no byte in its
// sink did not write it: the worker and the engine beside it are of different
// versions, and the lane fails the job.

import 'package:pdf_manipulator/src/bridge/protocol/op.dart';

/// Whether a successful [op] with a sink has written a document into it. A new
/// op must be sorted here: the switch has no default.
///
/// An op whose output can be empty by nature is left out: the text and the
/// pictures of a document that has none, or an attachment's own bytes.
bool writesDocument(EngineOp op) => switch (op) {
  EngineOp.exportFormData ||
  EngineOp.sign ||
  EngineOp.convertTo ||
  EngineOp.convertToPdf ||
  EngineOp.convertXfaToAcroForm ||
  EngineOp.editorSave ||
  EngineOp.editorExtractPages ||
  EngineOp.builderSave => true,
  EngineOp.open ||
  EngineOp.docDispose ||
  EngineOp.pageInfo ||
  EngineOp.extract ||
  EngineOp.search ||
  EngineOp.render ||
  EngineOp.extractImages ||
  EngineOp.getSignatures ||
  EngineOp.verifySignatures ||
  EngineOp.validatePdfA ||
  EngineOp.validatePdfUa ||
  EngineOp.planSplitByBookmarks ||
  EngineOp.classifyPage ||
  EngineOp.classifyDocument ||
  EngineOp.formFields ||
  EngineOp.xfa ||
  EngineOp.attachments ||
  EngineOp.annotations ||
  EngineOp.extractAttachment ||
  EngineOp.registerFallbackFont ||
  EngineOp.editorOpen ||
  EngineOp.editorDispose ||
  EngineOp.editorMutate ||
  EngineOp.editorGetMetadata ||
  EngineOp.editorIsModified ||
  EngineOp.editorPageInfo ||
  EngineOp.editorPageImages ||
  EngineOp.editorRedactionCount ||
  EngineOp.editorMergeFrom ||
  EngineOp.builderCreate ||
  EngineOp.builderDispose ||
  EngineOp.builderSetMetadata ||
  EngineOp.builderAddPage ||
  EngineOp.builderAddImagePage ||
  EngineOp.builderPageOp ||
  EngineOp.builderPageDone => false,
};
