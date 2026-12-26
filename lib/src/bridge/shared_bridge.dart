import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:pdf_manipulator/src/types/data_sink.dart';
import 'package:pdf_manipulator/src/types/data_source.dart';
import 'package:pdf_manipulator/src/types/errors.dart';
import 'package:pdf_manipulator/src/types/host_failure.dart';
import 'package:pdf_manipulator/src/types/pdf_annotation.dart';
import 'package:pdf_manipulator/src/types/pdf_attachment.dart';
import 'package:pdf_manipulator/src/types/pdf_enums.dart';
import 'package:pdf_manipulator/src/types/pdf_field_scripts.dart';
import 'package:pdf_manipulator/src/types/pdf_link.dart';
import 'package:pdf_manipulator/src/types/pdf_point.dart';
import 'package:pdf_manipulator/src/types/pdf_radio_option.dart';
import 'package:pdf_manipulator/src/types/pdf_form_field.dart';
import 'package:pdf_manipulator/src/types/pdf_image_page.dart';
import 'package:pdf_manipulator/src/types/pdf_input.dart';
import 'package:pdf_manipulator/src/types/pdf_metadata.dart';
import 'package:pdf_manipulator/src/types/pdf_page_size.dart';
import 'package:pdf_manipulator/src/types/pdf_pages.dart';
import 'package:pdf_manipulator/src/types/pdf_params.dart';
import 'package:pdf_manipulator/src/types/pdf_image_info.dart';
import 'package:pdf_manipulator/src/types/pdf_image_policy.dart';
import 'package:pdf_manipulator/src/types/pdf_image_report.dart';
import 'package:pdf_manipulator/src/types/pdf_image_placement.dart';
import 'package:pdf_manipulator/src/types/pdf_page_info.dart';
import 'package:pdf_manipulator/src/types/pdf_pdfa_conversion_report.dart';
import 'package:pdf_manipulator/src/types/pdf_rect.dart';
import 'package:pdf_manipulator/src/types/pdf_redaction_overlay.dart';
import 'package:pdf_manipulator/src/types/pdf_redaction_report.dart';
import 'package:pdf_manipulator/src/types/pdf_render.dart';
import 'package:pdf_manipulator/src/types/pdf_signature.dart';
import 'package:pdf_manipulator/src/types/pdf_stroke.dart';
import 'package:pdf_manipulator/src/types/pdf_table.dart';
import 'package:pdf_manipulator/src/types/pdf_text_style.dart';
import 'package:pdf_manipulator/src/types/pdf_xfa_info.dart';
import 'package:pdf_manipulator/src/types/pdf_search_hit.dart';
import 'package:pdf_manipulator/src/bridge/pdf_bridge.dart';
import 'package:pdf_manipulator/src/bridge/pdf_transport.dart';
import 'package:pdf_manipulator/src/types/pdf_task.dart';
import 'package:pdf_manipulator/src/types/pdf_sanitize_category.dart';
import 'package:pdf_manipulator/src/types/pdf_sanitize_report.dart';

import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart' as bin;
import 'package:pdf_manipulator/src/bridge/protocol/codec.dart' as codec;
import 'package:pdf_manipulator/src/bridge/protocol/op.dart';

part 'shared_bridge_doc.dart';
part 'shared_bridge_editor.dart';
part 'shared_bridge_builder.dart';

/// One bridge class for both platforms. Encodes ops to binary,
/// sends via PdfTransport, decodes binary response.
///
/// O(1)-memory I/O: source bytes served on demand via DataSource,
/// output chunks flow via DataSink. The binary codec handles only
/// the ~200 bytes of op arguments — PDF data travels through the
/// transport's dedicated I/O channels.
class SharedBridge extends PdfBridge {
  /// Creates a bridge backed by [_transport].
  SharedBridge(this._transport);
  final PdfTransport _transport;

  @override
  PdfIoMode? get ioMode => _transport.ioMode;

  @override
  Future<PdfIoMode> ensureInitialized() => _transport.ensureInitialized();

  /// Encode → send → decode. The core pattern for every operation.
  /// Births the op's [PdfTask]: the hook created here is what
  /// task.cancel() drives, and the Router binds it to the lane job.
  ///
  /// An op issued on a handle a combinator owns passes that handle's
  /// [scope]: the op's cancel is registered with it for as long as the op
  /// runs, and a scope already cancelled cancels the op before it is
  /// submitted.
  PdfTask<Map<String, Object?>> _exec(
    EngineOp op,
    Map<String, Object?> args, {
    List<DataSource> sources = const [],
    List<DataSink> sinks = const [],
    Set<int> keepSources = const {},
    CancelHook? scope,
  }) {
    final hook = CancelHook();
    final unregister = scope?.register(hook.cancel);
    final future = () async {
      try {
        final req = bin.encodeRequest(op.wire, args);
        final res = await _transport.execute(
          req,
          sources: sources,
          sinks: sinks,
          keepSources: keepSources,
          cancel: hook,
        );
        return bin.decodeResponse(res.bytes);
      } catch (error) {
        // An op that ends cancelled or failed leaves no partial output in the
        // sinks it was handed; one that finished first keeps what it wrote.
        await (scope ?? hook).abortSinks(sinks, error);
        rethrow;
      } finally {
        unregister?.call();
      }
    }();
    return PdfTask.internal(future, hook);
  }

  /// Execute holding sources[0] for handle lifetime. An op issued on a
  /// handle a combinator owns passes that handle's [scope], as [_exec] does.
  PdfTask<({Map<String, Object?> map, int? resourceId})> _execKeepSource(
    EngineOp op,
    Map<String, Object?> args, {
    required DataSource source,
    CancelHook? scope,
  }) {
    final hook = CancelHook();
    final unregister = scope?.register(hook.cancel);
    final future = () async {
      try {
        final req = bin.encodeRequest(op.wire, args);
        final res = await _transport.execute(
          req,
          sources: [source],
          keepSources: {0},
          cancel: hook,
        );
        return (
          map: bin.decodeResponse(res.bytes),
          resourceId: res.resourceIds[0],
        );
      } finally {
        unregister?.call();
      }
    }();
    return PdfTask.internal(future, hook);
  }

  /// Frees the engine handle [handleId] with its dispose [op]. A cancelled
  /// answer means the instance was disposed, which ended the lane that held
  /// the handle: there is nothing left to free.
  Future<void> _disposeOnEngine(EngineOp op, int handleId) async {
    try {
      await _exec(op, {'handleId': handleId});
    } on PdfCancelled {
      // The handle went with its lane.
    }
  }

  /// Opens a handle on [input], which the call owns: the engine holds its
  /// source until the handle is disposed, and [build] makes the handle that
  /// closes [input] then. An open that fails or is cancelled closes [input]
  /// before it completes with the error.
  PdfTask<H> _openHandle<H>(
    EngineOp op,
    Map<String, Object?> args,
    OpenedPdfInput input,
    H Function(Map<String, Object?> map, int? resourceId) build,
  ) {
    final hook = CancelHook();
    final future = () async {
      try {
        final req = bin.encodeRequest(op.wire, args);
        final res = await _transport.execute(
          req,
          sources: [input.source],
          keepSources: {0},
          cancel: hook,
        );
        return build(bin.decodeResponse(res.bytes), res.resourceIds[0]);
      } catch (_) {
        await input.close();
        rethrow;
      }
    }();
    return PdfTask.internal(future, hook);
  }

  // ══════════════════════════════════════════════════════════════════
  // Document handle — open once, query many, dispose
  // ══════════════════════════════════════════════════════════════════

  @override
  PdfTask<BridgeDocHandle> open(OpenedPdfInput input) => _openHandle(
    EngineOp.open,
    {'sourceLength': input.source.length, 'password': input.password},
    input,
    (map, resourceId) =>
        _SharedDocHandle(this, map['handleId'] as int, map, resourceId, input),
  );

  // ══════════════════════════════════════════════════════════════════
  // One-shot ops — source consumed in one call, no handle
  // ══════════════════════════════════════════════════════════════════

  @override
  PdfTask<void> sign(
    DataSource source,
    DataSink output, {
    required PdfSigningCredentials credentials,
    String? reason,
    String? location,
    CancelHook? scope,
  }) => PdfTask.group((hook) async {
    final args = <String, Object?>{
      'sourceLength': source.length,
      'reason': reason,
      'location': location,
      // The engine has no clock on the web; the signing time comes from here.
      'signedAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    };
    switch (credentials) {
      case PdfPkcs12Credentials(:final bundle, :final password):
        args['certificate'] = await readAllBytes(bundle);
        args['certificatePassword'] = password;
      case PdfPemCredentials(:final certPem, :final keyPem):
        args['certPem'] = certPem;
        args['keyPem'] = keyPem;
    }
    await hook.guard(
      _exec(
        EngineOp.sign,
        args,
        sources: [source],
        sinks: [output],
        scope: scope,
      ),
    );
  });

  @override
  PdfTask<void> convertToOffice(
    DataSource source,
    DataSink output, {
    required PdfOfficeFormat format,
    String? password,
    CancelHook? scope,
  }) => _exec(
    EngineOp.convertTo,
    {
      'sourceLength': source.length,
      'format': codec.putEnum(format),
      'password': password,
    },
    sources: [source],
    sinks: [output],
    scope: scope,
  );

  @override
  PdfTask<void> convertXfaToAcroForm(
    DataSource source,
    DataSink output, {
    String? password,
    CancelHook? scope,
  }) => _exec(
    EngineOp.convertXfaToAcroForm,
    {'sourceLength': source.length, 'password': password},
    sources: [source],
    sinks: [output],
    scope: scope,
  );

  @override
  PdfTask<void> convertFromOffice(
    DataSource document,
    DataSink output, {
    required PdfOfficeFormat format,
  }) => _exec(
    EngineOp.convertToPdf,
    {'sourceLength': document.length, 'format': codec.putEnum(format)},
    sources: [document],
    sinks: [output],
  );

  // ══════════════════════════════════════════════════════════════════
  // Editor + Builder — handle-based sessions
  // ══════════════════════════════════════════════════════════════════

  @override
  PdfTask<BridgeEditorHandle> openEditor(OpenedPdfInput input) => _openHandle(
    EngineOp.editorOpen,
    {'sourceLength': input.source.length, 'password': input.password},
    input,
    (map, resourceId) => _SharedEditorHandle(
      this,
      codec.decodeEditorOpen(map),
      resourceId,
      input,
    ),
  );

  @override
  PdfTask<BridgeBuilderHandle> createBuilder() =>
      _exec(EngineOp.builderCreate, {}).map((map) {
        final handleId = map['handleId'] as int;
        return _SharedBuilderHandle(this, handleId);
      });

  @override
  Future<void> dispose() {
    // In-flight ops resolve as PdfCancelled when their lanes die;
    // each op's PdfTask absorbs the cancelled outcome for
    // fire-and-forget callers, so nothing needs silencing here.
    return _transport.dispose();
  }

  // ── Helpers ──
}

/// The `render` request fields a [PdfRenderSize] stands for: its kind by
/// name (`dpi`, `fit`) and that kind's numbers. The engine works out the
/// page's pixel size from them.
Map<String, Object?> _renderSizeArgs(PdfRenderSize size) => switch (size) {
  PdfRenderDpi(:final dpi) => {'sizeKind': 'dpi', 'dpi': dpi},
  PdfRenderFit(:final maxWidth, :final maxHeight) => {
    'sizeKind': 'fit',
    'maxWidth': maxWidth,
    'maxHeight': maxHeight,
  },
};

// ── O(1)-memory framed sink for streaming ops ──────────────────────

/// Test hook: called once for every frame the engine writes, including
/// frames that arrive after the consumer cancelled its stream.
@visibleForTesting
void Function()? onEngineFrame;

/// The sink the engine's framed writes arrive through: it cuts the stream
/// into frames and hands each one to [onFrame], in order. Nothing is kept
/// between frames.
class _FrameSink implements DataSink {
  _FrameSink(this.onFrame);

  final FutureOr<void> Function(Uint8List frame) onFrame;

  final _buffer = BytesBuilder(copy: false);

  @override
  Future<void> write(Uint8List chunk) async {
    _buffer.add(chunk);
    for (final frame in _takeFrames()) {
      await onFrame(frame);
    }
  }

  /// Drops the partial frame: the caller's sink is aborted by whoever
  /// handed it to the op.
  @override
  void abort(Object reason) => _buffer.clear();

  @override
  void close() {}

  /// The frames the buffer holds, in order.
  List<Uint8List> _takeFrames() {
    final frames = <Uint8List>[];
    while (true) {
      final bytes = _buffer.toBytes();
      if (bytes.length < 4) break;
      final len = ByteData.sublistView(bytes).getUint32(0, Endian.little);
      if (len == 0) {
        _buffer.clear();
        if (bytes.length > 4) {
          _buffer.add(Uint8List.sublistView(bytes, 4));
        }
        break;
      }
      if (bytes.length < 4 + len) break;
      frames.add(Uint8List.sublistView(bytes, 4, 4 + len));
      _buffer.clear();
      if (bytes.length > 4 + len) {
        _buffer.add(Uint8List.sublistView(bytes, 4 + len));
      }
    }
    return frames;
  }
}

/// The inputs an editor handle owns: the one it was opened on and each one
/// [BridgeEditorHandle.appendPages] took. The engine reads an appended
/// document again when it saves, so each one is closed when the handle is
/// disposed, never when its append returns.
final class _OwnedInputs {
  _OwnedInputs(OpenedPdfInput first) : _inputs = [first];

  final List<OpenedPdfInput> _inputs;
  bool _closed = false;

  /// Keeps [input] until [closeAll]; closes it at once when that has run.
  Future<void> add(OpenedPdfInput input) async {
    if (_closed) return input.close();
    _inputs.add(input);
  }

  /// Closes every input, in the order they were added, even when one
  /// throws; the first error is rethrown after the last close.
  Future<void> closeAll() async {
    _closed = true;
    Object? failure;
    StackTrace? trace;
    for (final input in _inputs) {
      try {
        await input.close();
      } catch (error, stack) {
        failure ??= error;
        trace ??= stack;
      }
    }
    _inputs.clear();
    if (failure != null) Error.throwWithStackTrace(failure, trace!);
  }
}
