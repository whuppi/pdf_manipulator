// Builder + page-builder handles — create from scratch.
//
// Part of shared_bridge.dart — same library so the handles reach the
// bridge's private _exec/_execKeepSource (where every PdfTask is
// born). One handle concern per file; zero logic beyond
// encode → _exec → decode.

part of 'shared_bridge.dart';

// ══════════════════════════════════════════════════════════════════
// Builder handle
// ══════════════════════════════════════════════════════════════════

class _SharedBuilderHandle extends BridgeBuilderHandle {
  _SharedBuilderHandle(this._bridge, this._handleId);
  final SharedBridge _bridge;
  final int _handleId;

  /// The one resource that covers every image source the builder holds; null
  /// until the first image is added.
  int? _heldResourceId;

  /// How many pages have been asked for. The engine writes into the last one,
  /// so only that page's handle may write.
  int _pages = 0;

  /// The calls that wait their turn or send more than one engine op, and the
  /// end of the last of them.
  int _queued = 0;
  Future<void> _tail = Future<void>.value();

  /// Makes [call] now, or after the queued calls: the engine gets the
  /// builder's ops in the order they were asked for.
  PdfTask<T> _inOrder<T>(PdfTask<T> Function() call) =>
      _queued == 0 ? call() : _queue((hook) => hook.guard(call()));

  /// Runs [body] after every call made before it, and holds back every call
  /// made while it runs. A cancel ends a wait at once.
  PdfTask<T> _queue<T>(Future<T> Function(CancelHook hook) body) {
    final before = _tail;
    final over = Completer<void>();
    _tail = over.future;
    _queued++;
    return PdfTask.group((hook) async {
      try {
        final turn = Completer<void>();
        void go() {
          if (!turn.isCompleted) turn.complete();
        }

        final unregister = hook.register(go);
        unawaited(before.whenComplete(go));
        await turn.future;
        unregister();
        if (hook.isCancelled) throw const PdfCancelled();
        return await body(hook);
      } finally {
        unawaited(
          before.whenComplete(() {
            _queued--;
            over.complete();
          }),
        );
      }
    });
  }

  /// Numbers the page [add] adds, at the call: ops issued after it reach the
  /// engine after it. A page that was never added gives its number back.
  PdfTask<T> _addingPage<T>(PdfTask<T> Function(int page) add) {
    final page = ++_pages;
    final task = add(page);
    task
        .then<void>(
          (_) {},
          onError: (Object _) {
            if (_pages == page) _pages--;
          },
        )
        .ignore();
    return task;
  }

  /// Runs [op] with [source] held until the builder is disposed: the engine
  /// reads an image from it when the builder is saved, not when it is added.
  PdfTask<Map<String, Object?>> _holdingSource(
    EngineOp op,
    Map<String, Object?> args,
    DataSource source,
  ) => _inOrder(
    // In the task, so that a source with no length fails it and not the call.
    () => PdfTask.group(
      (hook) async => hook.guard(
        _bridge
            ._execKeepSource(
              op,
              {
                'handleId': _handleId,
                'sourceLength': sourceLength(source),
                ...args,
              },
              source: source,
              scope: scope,
            )
            .map((res) {
              _heldResourceId ??= res.resourceId;
              return res.map;
            }),
      ),
    ),
  );

  PdfTask<Map<String, Object?>> _exec(EngineOp op, Map<String, Object?> args) =>
      _inOrder(
        () => _bridge._exec(op, {'handleId': _handleId, ...args}, scope: scope),
      );

  @override
  PdfTask<void> setMetadata(PdfMetadata metadata) =>
      _exec(EngineOp.builderSetMetadata, {
        'title': metadata.title,
        'author': metadata.author,
        'subject': metadata.subject,
        'keywords': metadata.keywords,
        'creator': metadata.creator,
        'producer': metadata.producer,
        'creationDate': _dateArg(metadata.creationDate),
        'modDate': _dateArg(metadata.modificationDate),
      });

  @override
  PdfTask<BridgePageBuilderHandle> addPage(PdfPageSize size) => _addingPage(
    (page) => _exec(EngineOp.builderAddPage, _pageSizeArgs(size)).map(
      (_) => _SharedPageBuilderHandle(this, _bridge, _handleId, scope, page),
    ),
  );

  @override
  PdfTask<BridgePageBuilderHandle> addImagePage(
    DataSource imageData, {
    PdfImagePage page = const PdfImagePage(),
  }) => _addingPage(
    (number) =>
        _holdingSource(EngineOp.builderAddImagePage, {
          if (page.size case PdfImagePageSizeFixed(:final size)) ...{
            'width': size.width,
            'height': size.height,
          },
          'fit': page.fit.wire,
          'margin': page.margin,
        }, imageData).map(
          (_) =>
              _SharedPageBuilderHandle(this, _bridge, _handleId, scope, number),
        ),
  );

  @override
  PdfTask<void> save(DataSink output, {bool deflate = true}) => _inOrder(
    () => _bridge._exec(
      EngineOp.builderSave,
      {'handleId': _handleId, 'deflate': deflate},
      sinks: [output],
      scope: scope,
    ),
  );
  @override
  Future<void> dispose() async {
    await _tail;
    await _bridge._disposeOnEngine(EngineOp.builderDispose, _handleId);
    final resourceId = _heldResourceId;
    if (resourceId != null) {
      await _bridge._transport.releaseSource(resourceId);
    }
  }
}

/// The wire arguments of a page size: the engine's own names for the two
/// it knows, the dimensions for the rest.
Map<String, Object?> _pageSizeArgs(PdfPageSize size) => switch (size) {
  PdfPageSizeA4() => {'pageType': 'a4'},
  PdfPageSizeLetter() => {'pageType': 'letter'},
  _ => {'width': size.width, 'height': size.height},
};

/// The wire argument of a date: the PDF date string the editor's dates
/// travel as.
String? _dateArg(DateTime? value) =>
    value == null ? null : codec.putDate(value);

// ══════════════════════════════════════════════════════════════════
// Page builder handle
// ══════════════════════════════════════════════════════════════════

class _SharedPageBuilderHandle extends BridgePageBuilderHandle {
  _SharedPageBuilderHandle(
    this._builder,
    this._bridge,
    this._handleId,
    this._scope,
    this._page,
  );
  final _SharedBuilderHandle _builder;
  final SharedBridge _bridge;
  final int _handleId;
  final CancelHook? _scope;

  /// This page's number in the builder, from 1.
  final int _page;

  @override
  bool get ended => _page != _builder._pages;

  /// Sends one page op, without waiting for its turn.
  PdfTask<void> _send(PageOp op, [Map<String, Object?> extra = const {}]) =>
      _bridge._exec(EngineOp.builderPageOp, {
        'handleId': _handleId,
        'pageOp': op.wire,
        ...extra,
      }, scope: _scope);

  PdfTask<void> _op(PageOp op, [Map<String, Object?> extra = const {}]) =>
      _builder._inOrder(() => _send(op, extra));

  /// Runs [first], then each of [then] that is not null, one engine op
  /// after the other, in one cancellable task that no other call of the
  /// builder gets between.
  PdfTask<void> _sequence(
    PdfTask<void> Function() first,
    List<PdfTask<void> Function()?> then,
  ) {
    final steps = then.nonNulls.toList();
    if (steps.isEmpty) return _builder._inOrder(first);
    return _builder._queue((hook) async {
      await hook.guard(first());
      for (final step in steps) {
        await hook.guard(step());
      }
    });
  }

  /// The ops that anchor [link] and [markup] on the text just written.
  List<PdfTask<void> Function()?> _anchors(PdfLink? link, PdfMarkup? markup) =>
      [
        if (link != null) () => _link(link),
        if (markup != null) () => _markup(markup),
      ];

  PdfTask<void> _link(PdfLink link) => switch (link) {
    PdfLinkUrl(:final url) => _send(PageOp.linkUrl, {'url': url}),
    PdfLinkPage(:final page) => _send(PageOp.linkPage, {'targetPage': page}),
    PdfLinkNamed(:final destination) => _send(PageOp.linkNamed, {
      'destination': destination,
    }),
    PdfLinkJavaScript(:final script) => _send(PageOp.linkJavaScript, {
      'script': script,
    }),
  };

  PdfTask<void> _markup(PdfMarkup markup) {
    final op = switch (markup.kind) {
      PdfMarkupKind.highlight => PageOp.highlight,
      PdfMarkupKind.underline => PageOp.underline,
      PdfMarkupKind.strikeout => PageOp.strikeout,
      PdfMarkupKind.squiggly => PageOp.squiggly,
    };
    final ink =
        markup.color ??
        (markup.kind == PdfMarkupKind.highlight
            ? PdfColor.yellow
            : PdfColor.black);
    return _send(op, codec.encodeColorArgs(ink));
  }

  /// The ops that attach the scripts a field carries, after the field.
  List<PdfTask<void> Function()?> _scripts(PdfFieldScripts scripts) => [
    if (scripts.keystroke case final script?)
      () => _send(PageOp.fieldKeystroke, {'script': script}),
    if (scripts.format case final script?)
      () => _send(PageOp.fieldFormat, {'script': script}),
    if (scripts.validate case final script?)
      () => _send(PageOp.fieldValidate, {'script': script}),
    if (scripts.calculate case final script?)
      () => _send(PageOp.fieldCalculate, {'script': script}),
  ];

  @override
  PdfTask<void> setFont(String name, double size) =>
      _op(PageOp.font, {'name': name, 'size': size});
  @override
  PdfTask<void> moveTo(PdfPoint point) =>
      _op(PageOp.at, {'x': point.x, 'y': point.y});
  @override
  PdfTask<void> text(
    String text, {
    PdfTextStyle? style,
    PdfLink? link,
    PdfMarkup? markup,
  }) => _sequence(
    () => _send(PageOp.text, {'text': text, ..._styleArgs(style)}),
    _anchors(link, markup),
  );
  @override
  PdfTask<void> heading(int level, String text) =>
      _op(PageOp.heading, {'level': level, 'text': text});
  @override
  PdfTask<void> paragraph(String text) => _op(PageOp.paragraph, {'text': text});
  @override
  PdfTask<void> space(double points) => _op(PageOp.space, {'points': points});
  @override
  PdfTask<void> horizontalRule() => _op(PageOp.horizontalRule);
  @override
  PdfTask<void> image(
    DataSource imageData,
    PdfRect bounds, {
    String? altText,
  }) => _builder._holdingSource(EngineOp.builderPageOp, {
    'pageOp': (altText == null ? PageOp.imageArtifact : PageOp.image).wire,
    ...codec.encodeRectArgs(bounds),
    if (altText != null) 'altText': altText,
  }, imageData);

  @override
  PdfTask<void> watermark(String text) => _op(PageOp.watermark, {'text': text});
  @override
  PdfTask<void> textField(
    String name,
    PdfRect bounds, {
    String? value,
    required bool isReadOnly,
    required PdfFieldScripts scripts,
  }) => _sequence(
    () => _send(PageOp.textField, {
      'name': name,
      ...codec.encodeRectArgs(bounds),
      'defaultValue': value,
      'readOnly': isReadOnly,
    }),
    _scripts(scripts),
  );
  @override
  PdfTask<void> checkbox(
    String name,
    PdfRect bounds, {
    required bool isChecked,
    required bool isReadOnly,
    required PdfFieldScripts scripts,
  }) => _sequence(
    () => _send(PageOp.checkbox, {
      'name': name,
      ...codec.encodeRectArgs(bounds),
      'checked': isChecked,
      'readOnly': isReadOnly,
    }),
    _scripts(scripts),
  );
  @override
  PdfTask<void> comboBox(
    String name,
    PdfRect bounds,
    List<String> options, {
    String? selected,
    required bool isReadOnly,
    required PdfFieldScripts scripts,
  }) => _sequence(
    () => _send(PageOp.comboBox, {
      'name': name,
      ...codec.encodeRectArgs(bounds),
      'options': options,
      'selected': selected,
      'readOnly': isReadOnly,
    }),
    _scripts(scripts),
  );
  @override
  PdfTask<void> pushButton(
    String name,
    PdfRect bounds,
    String caption, {
    required bool isReadOnly,
  }) => _op(PageOp.pushButton, {
    'name': name,
    ...codec.encodeRectArgs(bounds),
    'caption': caption,
    'readOnly': isReadOnly,
  });
  @override
  PdfTask<void> signatureField(String name, PdfRect bounds) => _op(
    PageOp.signatureField,
    {'name': name, ...codec.encodeRectArgs(bounds)},
  );
  @override
  PdfTask<void> radioGroup(
    String name,
    List<PdfRadioOption> options, {
    String? selected,
    required bool isReadOnly,
    required PdfFieldScripts scripts,
  }) => _sequence(
    () => _send(PageOp.radioGroup, {
      'readOnly': isReadOnly,
      'name': name,
      'options': options
          .map(
            (o) => <String, Object?>{
              'value': o.value,
              ...codec.encodeRectArgs(o.bounds),
            },
          )
          .toList(),
      'selected': selected,
    }),
    _scripts(scripts),
  );
  @override
  PdfTask<void> footnote(String mark, String note) =>
      _op(PageOp.footnote, {'refMark': mark, 'noteText': note});
  @override
  PdfTask<void> appendText(
    String text, {
    PdfTextStyle? style,
    PdfLink? link,
    PdfMarkup? markup,
  }) => _sequence(
    () => _send(PageOp.inline, {'text': text, ..._styleArgs(style)}),
    _anchors(link, markup),
  );
  @override
  PdfTask<void> textIn(
    PdfRect bounds,
    String text, {
    PdfAlignment align = PdfAlignment.left,
  }) => _op(PageOp.textIn, {
    ...codec.encodeRectArgs(bounds),
    'text': text,
    'align': codec.putEnum(align),
  });
  @override
  PdfTask<void> rect(PdfRect rect, {PdfColor? fill, PdfStroke? stroke}) {
    final steps = [
      if (fill != null)
        () => _send(PageOp.filledRect, {
          ...codec.encodeRectArgs(rect),
          ...codec.encodeColorArgs(fill),
        }),
      if (stroke != null)
        () => _send(PageOp.strokeRect, {
          ...codec.encodeRectArgs(rect),
          ..._strokeArgs(stroke),
        }),
    ];
    if (steps.isEmpty) return PdfTask.group((_) async {});
    return _sequence(steps.first, steps.sublist(1));
  }

  @override
  PdfTask<void> line(
    PdfPoint from,
    PdfPoint to, {
    PdfStroke stroke = const PdfStroke(),
  }) => _op(PageOp.strokeLine, {
    'x1': from.x,
    'y1': from.y,
    'x2': to.x,
    'y2': to.y,
    ..._strokeArgs(stroke),
  });

  @override
  PdfTask<void> stickyNote(String text, {PdfPoint? at}) =>
      _op(PageOp.stickyNote, {'text': text, 'x': at?.x, 'y': at?.y});

  @override
  PdfTask<void> stamp(PdfStamp stamp) =>
      _op(PageOp.stamp, {'stampType': codec.putEnum(stamp)});
  @override
  PdfTask<void> freeText(PdfRect bounds, String text) =>
      _op(PageOp.freeText, {...codec.encodeRectArgs(bounds), 'text': text});
  @override
  PdfTask<void> table(
    List<PdfTableColumn> columns,
    List<List<PdfTableCell>> rows, {
    PdfTableOptions options = const PdfTableOptions(),
  }) {
    // The engine measures one sample of rows: `autoAll` sends every row
    // as the sample, so every row is measured.
    final autoAll = options.sizing == PdfTableSizing.autoAll;
    final mode = autoAll ? PdfTableSizing.sample : options.sizing;
    return _op(PageOp.streamingTable, {
      'headers': columns.map((c) => c.header).toList(),
      // -1: no width; the engine keeps its own default for the column.
      'widths': columns.map((c) => c.width ?? -1.0).toList(),
      'aligns': codec.putEnums(columns.map((c) => c.align)),
      'cells': [for (final row in rows) ...row.map((c) => c.text)],
      'rowSpans': [for (final row in rows) ...row.map((c) => c.rowSpan)],
      'columnCount': columns.length,
      'repeatHeader': options.repeatHeader,
      'hasHeader': options.header,
      'mode': mode.wire,
      'sampleRows': autoAll
          ? (rows.isEmpty ? 1 : rows.length)
          : options.sampleRows,
      'minColWidth': options.minColumnWidth,
      'maxColWidth': options.maxColumnWidth,
      'maxRowSpan': options.maxRowSpan,
    });
  }

  @override
  PdfTask<void> columns(int count, double gap, String text) =>
      _op(PageOp.columns, {'columnCount': count, 'gapPt': gap, 'text': text});
  @override
  PdfTask<void> newline() => _op(PageOp.newline);
  @override
  PdfTask<void> onOpen(String script) => _op(PageOp.onOpen, {'script': script});
  @override
  PdfTask<void> onClose(String script) =>
      _op(PageOp.onClose, {'script': script});
}

/// The wire arguments of a text style: only the fields that override the
/// page's own font, size and colour travel.
Map<String, Object?> _styleArgs(PdfTextStyle? style) {
  if (style == null) return const {};
  final color = style.color;
  return {
    if (style.font != null) 'font': style.font,
    if (style.size != null) 'size': style.size,
    if (style.bold) 'bold': true,
    if (style.italic) 'italic': true,
    if (color != null) ...codec.encodeColorArgs(color),
  };
}

/// The wire arguments of a stroke: the line width, its colour and its
/// dash pattern.
Map<String, Object?> _strokeArgs(PdfStroke stroke) => {
  'lineWidth': stroke.width,
  ...codec.encodeColorArgs(stroke.color),
  'dash': stroke.dash,
  'dashPhase': stroke.dashPhase,
};
