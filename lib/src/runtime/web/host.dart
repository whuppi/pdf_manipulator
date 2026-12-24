// WebExecutorBooter — executor booting for the web runtime.
//
// Part of lease.dart (the lease adapter lives there). This file owns
// everything about WORKERS AS A RESOURCE, nothing about jobs and nothing
// about how many exist or who holds them (the pool does):
//
//   - the boot handshake (start → booted → init → ready): the worker
//     announces when its message handler is attached, because a
//     message posted before that is silently dropped
//   - terminating a worker and reclaiming its OPFS directory
//   - the wasm manifest, WASM module compile-once caching, and the I/O mode
//     decision, which waits for what the app shipped

part of 'lease.dart';

// ── Host ────────────────────────────────────────────────────────────

/// Boots web executors. Decides the I/O mode once, from the manifest the app
/// shipped, and pre-compiles the WASM module once per page (workers receive
/// the compiled module).
class WebExecutorBooter implements ExecutorBooter {
  /// Creates a host. [laneWorkerUrl] locates executor_worker.js;
  /// [forceMode] overrides auto-detection (test runners use this).
  WebExecutorBooter({String? laneWorkerUrl, PdfIoMode? forceMode})
    : _laneWorkerUrl = _workerUrl(laneWorkerUrl),
      _forceMode = forceMode ?? _cachedForceMode {
    // Page-level config inheritance: assets live in ONE place per
    // page, so explicitly-configured URLs/mode become the default
    // for later bare Pdf() instances (test generators, secondary
    // instances in apps).
    if (laneWorkerUrl != null) _cachedWorkerUrl = laneWorkerUrl;
    if (forceMode != null) _cachedForceMode = forceMode;
    // Claim this page-session's liveness lock and reclaim dead
    // sessions' OPFS files (once per page).
    _startSessionOnce();
  }

  static String? _cachedWorkerUrl;
  static PdfIoMode? _cachedForceMode;

  static String _workerUrl(String? configured) =>
      configured ?? _cachedWorkerUrl ?? 'pdf_manipulator/executor_worker.js';

  // ── OPFS namespace + liveness-keyed reclamation ──
  //
  // Pre-copied source files live under ONE package-owned directory,
  // namespaced per page session, then per worker:
  //
  //     pdf_manipulator_executors/{sessionId}/{workerId}/pdf_executor_…
  //
  // The cleanup rule: NEVER race the living, ONLY sweep the dead.
  //
  //   living — a worker deletes its own files (job end, release):
  //            same agent as the open handles, so no race exists.
  //   dead   — every owner holds a Web Lock for its lifetime; the
  //            browser releases it on agent death (a spec guarantee
  //            — the web's analogue of the native lane's every-job-
  //            posts-exactly-once contract). An acquirable lock IS
  //            proof the agent is dead; only then is the directory
  //            reclaimed.
  //
  // Two reclaim layers, same key: a retired worker's dir (its lock,
  // on terminate) and a dead page's whole session dir (its lock, at
  // the next session's boot). GC hooks are deliberately NOT used:
  // FinalizationRegistry is best-effort by spec and never fires on
  // tab close.

  /// The source bytes a lane may hold as copies in its worker. Internal:
  /// tests lower it to send every source down the mode's own path.
  static int transferBudget = kTransferBytes;

  /// The package-owned OPFS directory. Everything inside it is
  /// reconciled by this host; nothing outside is ever touched.
  static const opfsRootDir = 'pdf_manipulator_executors';

  /// The name 5.x apps gave [opfsRootDir]. A user's device can still hold a
  /// directory of this name, which no executor of this version touches; the
  /// start-up reclaim removes it once no live session holds a lock in it.
  static const legacyOpfsRootDir = 'pdf_manipulator_lanes';

  /// This page session's namespace (random per page load).
  static final String opfsSessionId = _newSessionId();

  static String _newSessionId() {
    final r = math.Random();
    return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  static String _sessionLockName(
    String sessionId, [
    String root = opfsRootDir,
  ]) => '$root/$sessionId';

  static String _workerLockName(String workerId) =>
      '$opfsRootDir/$opfsSessionId/$workerId';

  static bool _sessionStarted = false;

  static void _startSessionOnce() {
    if (_sessionStarted) return;
    _sessionStarted = true;
    // Hold this session's lock until the page dies — the browser
    // releases it on tab close/crash, which is exactly the liveness
    // signal the reclaimer keys on.
    final never = Completer<JSAny?>();
    unawaited(
      web.window.navigator.locks
          .request(
            _sessionLockName(opfsSessionId),
            ((web.Lock? lock) => never.future.toJS).toJS,
          )
          .toDart
          .catchError((Object _) => null),
    );
    unawaited(reclaimDeadSessions());
  }

  /// Opens (creating as needed) this session's OPFS directory.
  static Future<web.FileSystemDirectoryHandle> sessionDir() async {
    final root = await web.window.navigator.storage.getDirectory().toDart;
    final ours = await root
        .getDirectoryHandle(
          opfsRootDir,
          web.FileSystemGetDirectoryOptions(create: true),
        )
        .toDart;
    return ours
        .getDirectoryHandle(
          opfsSessionId,
          web.FileSystemGetDirectoryOptions(create: true),
        )
        .toDart;
  }

  /// Deletes every session directory whose liveness lock is free —
  /// its page is gone, so its files are garbage. Never touches a
  /// directory whose lock is held (including the current session's).
  /// The same sweep runs over [legacyOpfsRootDir], and the old root itself
  /// goes once nothing is left in it. Safe to call any time; visible for
  /// tests.
  static Future<void> reclaimDeadSessions() async {
    await _reclaimDeadSessionsIn(opfsRootDir);
    await _reclaimDeadSessionsIn(legacyOpfsRootDir, removeRoot: true);
  }

  static Future<void> _reclaimDeadSessionsIn(
    String rootDir, {
    bool removeRoot = false,
  }) async {
    final web.FileSystemDirectoryHandle top;
    final web.FileSystemDirectoryHandle ours;
    try {
      top = await web.window.navigator.storage.getDirectory().toDart;
      ours = await top.getDirectoryHandle(rootDir).toDart;
    } catch (_) {
      return; // no directory yet — nothing to reclaim
    }

    final sessions = <String>[];
    final iter = (ours as JSObject).callMethod<JSObject>('keys'.toJS);
    while (true) {
      final next = await iter
          .callMethod<JSPromise<JSObject>>('next'.toJS)
          .toDart;
      if ((next['done']! as JSBoolean).toDart) break;
      sessions.add((next['value']! as JSString).toDart);
    }

    for (final session in sessions) {
      if (session == opfsSessionId) continue;
      await web.window.navigator.locks
          .request(
            _sessionLockName(session, rootDir),
            web.LockOptions(ifAvailable: true),
            ((web.Lock? lock) {
              if (lock == null) return null; // owner alive — skip
              return ours
                  .removeEntry(
                    session,
                    web.FileSystemRemoveOptions(recursive: true),
                  )
                  .toDart
                  .catchError((Object _) => null)
                  .toJS;
            }).toJS,
          )
          .toDart
          .catchError((Object _) => null);
    }

    if (removeRoot) {
      try {
        // Not recursive: a directory a live session still holds keeps its root.
        await top.removeEntry(rootDir).toDart;
      } catch (_) {
        // A live session is inside, or the browser refused — next start-up.
      }
    }
  }

  /// Reclaims a terminated worker's OPFS directory once the browser
  /// confirms the agent is dead. `terminate()` is a request: the worker's
  /// WASM memory — and the handles it held on its files — are released
  /// later, asynchronously, so the directory cannot be deleted at the call.
  ///
  /// The worker's liveness lock is the proof of death (the same signal
  /// OPFS session reclaim keys on); a used OPFS worker's directory is
  /// deleted under the same grant. Where Web Locks are unavailable
  /// (non-secure context) no death signal exists, and the next session
  /// sweep remains the OPFS backstop.
  static Future<void> _reapDeadWorker(WebExecutor worker) async {
    try {
      await web.window.navigator.locks
          .request(
            worker.lockName,
            ((web.Lock? lock) {
              final dir = worker.opfsDir;
              final done = dir == null
                  ? Future<void>.value()
                  : _deleteDeadWorkerDir(dir);
              return done.toJS;
            }).toJS,
          )
          .toDart;
    } catch (_) {
      // No death signal available — the session sweep reclaims it.
    }
  }

  static final List<String> _abandonedDirs = [];
  static int _setAsideRetirements = 0;
  static int _retriedCreates = 0;
  static final List<String> _setAsideNotes = [];

  /// The last set-aside reports of every worker, oldest first
  /// (`worker directory: file: why and what became of it`; a worker a test
  /// marked [WebExecutor.provoked] says so after its directory). A
  /// diagnostic: the runtime battery prints it at the end of every run.
  static List<String> get setAsideNotes => List.unmodifiable(_setAsideNotes);

  static void _noteSetAsides(String worker, List<String> lines) {
    for (final line in lines) {
      _setAsideNotes.add('$worker: $line');
    }
    if (_setAsideNotes.length > 40) {
      _setAsideNotes.removeRange(0, _setAsideNotes.length - 40);
    }
  }

  /// Workers retired since the process started because their reset reported
  /// a handle creation the browser never answered. Tests assert it is zero;
  /// nothing decides on it. Workers a test marked [WebExecutor.provoked] are
  /// not counted.
  static int get setAsideRetirements => _setAsideRetirements;

  /// Pre-copy writes since the process started that created their handle a
  /// second time because the first call passed [kCreateHandleWait]
  /// unanswered. Tests assert it is zero; nothing decides on it. Workers a
  /// test marked [WebExecutor.provoked] are not counted.
  static int get retriedCreates => _retriedCreates;

  /// Directories of dead workers that [_deleteDeadWorkerDir] gave up on,
  /// by name: each one stays on disk until the next session's sweep. Tests
  /// assert it is empty; nothing decides on it.
  static List<String> get abandonedWorkerDirs =>
      List.unmodifiable(_abandonedDirs);

  /// Deletes a PROVABLY-DEAD worker's directory. The only convergent
  /// loop in the runtime, and the only one that is sound: the owner
  /// is gone, so the browser's asynchronous reaping of its handles is
  /// the sole obstacle — and it always completes. (Against a LIVE
  /// owner the same loop could lose forever; that case cannot reach
  /// here.)
  static Future<void> _deleteDeadWorkerDir(String workerId) async {
    final session = await sessionDir();
    var delay = const Duration(milliseconds: 25);
    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        await session.getDirectoryHandle(workerId).toDart;
      } catch (_) {
        return; // no directory — the worker never wrote a file
      }
      try {
        await session
            .removeEntry(workerId, web.FileSystemRemoveOptions(recursive: true))
            .toDart;
        return;
      } catch (_) {
        // Handles not reaped yet — converge.
      }
      await Future<void>.delayed(delay);
      delay *= 2;
    }
    _abandonedDirs.add(workerId);
  }

  final String _laneWorkerUrl;
  final PdfIoMode? _forceMode;
  Future<PdfIoMode>? _resolved;

  /// Decides the I/O mode: forced, it must be one the browser can run and the
  /// app shipped, or [PdfUnsupported]. Auto-detected, best first: Atomics,
  /// JSPI, OPFS when the origin private file system opens, Asyncify when
  /// the manifest lists its module. The manifest is fetched once per page; a
  /// missing one is [PdfUnsupported] too.
  @override
  Future<PdfIoMode> resolveMode() async {
    final deciding = _resolved ??= _decideMode();
    try {
      return await deciding;
    } catch (_) {
      if (identical(_resolved, deciding)) _resolved = null;
      rethrow;
    }
  }

  Future<PdfIoMode> _decideMode() async {
    final manifest = await _manifestOf(_baseUrl);
    unawaited(_assetNoteOf(_baseUrl));
    final force = _forceMode;
    if (force != null) {
      await _requireRunnable(force, manifest);
      return force;
    }
    if (_hasSharedArrayBuffer) return PdfIoMode.atomics;
    if (_hasJspi) return PdfIoMode.jspi;
    if (await _opfsRuns()) return PdfIoMode.opfs;
    if (manifest.modules.containsKey(asyncifyWasmModule)) {
      return PdfIoMode.asyncify;
    }
    throw PdfUnsupported(
      'no web I/O mode can run here: opfs needs the origin private file '
      'system, which this browser does not open, and asyncify needs the '
      'Asyncify wasm, which the app did not ship (set asyncify: true under '
      'hooks: user_defines: pdf_manipulator: and run $_setupCommand).',
    );
  }

  static const _setupCommand = 'flutter pub run pdf_manipulator:setup';

  @override
  int get defaultConcurrency =>
      suggestedLaneCount(web.window.navigator.hardwareConcurrency);

  /// The wasm module a mode runs: the Asyncify engine only in Asyncify mode,
  /// so a browser fetches the parts of the one module it runs.
  static String wasmModuleOf(PdfIoMode mode) =>
      mode == PdfIoMode.asyncify ? asyncifyWasmModule : normalWasmModule;

  /// The module of the instrumented engine in the manifest, present only in
  /// an app that set `asyncify: true`.
  static const asyncifyWasmModule = 'pdf_oxide_asyncify_bg';

  /// The module every other mode runs.
  static const normalWasmModule = 'pdf_oxide_bg';

  static final Map<String, JSObject> _cachedModules = {};

  /// Per location and module: the compile that location got, null when it
  /// failed.
  static final Map<String, Future<JSObject?>> _compilesInFlight = {};

  @override
  String get poolKey => '$_laneWorkerUrl#${_forceMode?.name ?? 'auto'}';

  @override
  Future<Executor> boot() => _bootWorker();

  /// Start a worker and drive its boot handshake to `ready`. The
  /// temporary listener is detached before the worker is handed out;
  /// an idle ready worker sends nothing, so no message can be lost.
  Future<WebExecutor> _bootWorker() async {
    final clock = Stopwatch()..start();
    final marks = <String, int>{};
    void mark(String phase) => marks[phase] = clock.elapsedMilliseconds;
    final mode = await resolveMode();
    final manifest = await _manifestOf(_baseUrl);
    final entry = manifest.modules[wasmModuleOf(mode)]!;
    mark('manifest');
    // Every worker holds a liveness lock for its lifetime, in every
    // mode: it is the death signal that reclaims its files. Only OPFS mode
    // also gives the worker a directory under the same name.
    final workerId = _newSessionId();
    final lockName = _workerLockName(workerId);
    final opfsDir = mode == PdfIoMode.opfs ? workerId : null;
    final (worker, bootstrapUrl) = _spawnWorker();
    // The bootstrap blob is read once, when the worker starts: it goes once
    // the worker has announced itself, or failed to.
    void revokeBootstrap() {
      if (bootstrapUrl != null) web.URL.revokeObjectURL(bootstrapUrl);
    }

    // Everything after the start runs inside the try: a throw anywhere here
    // must still terminate the worker.
    StreamSubscription<web.MessageEvent>? sub;
    StreamSubscription<web.Event>? errSub;
    // True from the first message of a worker of an older version on.
    var oldWorker = false;
    try {
      final booted = Completer<void>();
      // Answers whether the worker's engine gives a job its own sources alone.
      // A worker of an older version says nothing, which means it does not.
      final ready = Completer<bool>();
      // On boot failure both completers carry the error but only `booted`
      // is awaited (its throw aborts before the `ready` await exists) —
      // mark `ready` observed so the abandoned error can't surface as an
      // unhandled async error in the caller's zone. `booted` is awaited only
      // after the module compile, which a slow network outlasts: a worker
      // that fails meanwhile must not surface its error unobserved either.
      booted.future.ignore();
      ready.future.ignore();
      sub = EventStreamProviders.messageEvent.forTarget(worker).listen((event) {
        final obj = event.data as JSObject?;
        if (obj == null) return;
        final type = (obj[LaneMsgFields.type] as JSString?)?.toDart;
        if (type == LaneMsg.booted && !booted.isCompleted) {
          revokeBootstrap();
          oldWorker = obj[LaneMsgFields.tellsHeld] == null;
          booted.complete();
        } else if (type == LaneMsg.ready && !ready.isCompleted) {
          final apart = obj[LaneMsgFields.heldApart];
          ready.complete((apart as JSBoolean?)?.toDart ?? false);
        } else if ((type == LaneMsg.error || type == LaneMsg.bootFailed) &&
            !ready.isCompleted) {
          final error = StateError(
            (obj['error'] as JSString?)?.toDart ?? 'web lane init failed',
          );
          if (!booted.isCompleted) booted.completeError(error);
          ready.completeError(error);
        }
      });
      errSub = EventStreamProviders.errorEvent.forTarget(worker).listen((
        event,
      ) {
        if (!ready.isCompleted) {
          final error = StateError('worker script failed to load');
          if (!booted.isCompleted) booted.completeError(error);
          ready.completeError(error);
        }
      });

      final wasmModule = await _wasmModule(wasmModuleOf(mode), entry);
      mark('module');
      // The worker announces `booted` once its message handler is
      // attached; posting before that drops the message silently
      // (the blob bootstrap's dynamic import is not part of module
      // evaluation, so the port enables before the handler exists).
      // No deadline: every boot-failure class completes this future
      // with a typed error (bootfailed post / worker error event), so
      // a wall clock here would only fail healthy boots on slow
      // networks. Timeouts are never load-bearing.
      await booted.future;
      mark('script');
      final init = JSObject()
        ..[LaneMsgFields.type] = LaneMsg.init.toJS
        ..['ioMode'] = mode.name.toJS
        ..['baseUrl'] = _baseUrl.toJS
        ..['wasmEntry'] = entry.json.jsify()
        ..['protocol'] = () {
          final p = JSObject();
          laneProtocolCodes().forEach((k, v) => p[k] = v.toJS);
          return p;
        }();
      if (wasmModule != null) init['wasmModule'] = wasmModule;
      init['livenessLock'] = lockName.toJS;
      if (opfsDir != null) {
        init['opfsDir'] = [
          opfsRootDir.toJS,
          opfsSessionId.toJS,
          opfsDir.toJS,
        ].toJS;
      }
      worker.postMessage(init);

      // No deadline here either: asset-fetch and engine-init failures
      // arrive as worker error messages; a 21MB wasm on a slow network
      // takes as long as it takes and is not a failure.
      final heldApart = await ready.future;
      mark('ready');
      _recordBoot(mode, marks);
      if (!heldApart) _warnOldFiles(_baseUrl);
      return WebExecutor._(
        worker,
        opfsDir,
        lockName,
        mode,
        _baseUrl,
        heldApart,
        oldWorker,
      )..attach();
    } catch (error, stack) {
      // A worker that never readied wrote no files (writing requires
      // work, work requires ready) — no directory to reclaim.
      revokeBootstrap();
      worker.terminate();
      final said = oldWorker && error is StateError
          ? StateError('${error.message} ${_oldWorkerNote(_baseUrl)}')
          : error;
      Error.throwWithStackTrace(await _explained(said, manifest), stack);
    } finally {
      unawaited(sub?.cancel() ?? Future<void>.value());
      unawaited(errSub?.cancel() ?? Future<void>.value());
    }
  }

  static final List<String> _recentBoots = [];

  /// The last boots of this page, oldest first: each phase's end in ms since
  /// the boot began (`manifest`: mode and manifest, `module`: the compiled
  /// module, compiled or awaited, `script`: the worker's script announced,
  /// `ready`: the engine initialised), and each compile of a module with its
  /// time or its failure. Internal: a test prints them when a
  /// boot was slow, so the phase that took the time is named.
  static List<String> get recentBoots => List.unmodifiable(_recentBoots);

  static void _recordBoot(PdfIoMode mode, Map<String, int> marks) => _note(
    '${mode.name}: ${[for (final m in marks.entries) '${m.key} ${m.value}'].join(', ')} ms',
  );

  static void _note(String line) {
    _recentBoots.add(line);
    if (_recentBoots.length > 40) _recentBoots.removeAt(0);
  }

  static bool get _hasJspi {
    final wasm = globalContext['WebAssembly'];
    return wasm != null &&
        (wasm as JSObject).hasProperty('Suspending'.toJS).toDart;
  }

  static bool get _hasSharedArrayBuffer =>
      globalContext.hasProperty('SharedArrayBuffer'.toJS).toDart;

  /// Whether the origin private file system opens: `getDirectory()` resolves.
  /// Some private-browsing modes reject it, so the property merely existing
  /// proves nothing.
  static Future<bool> _opfsRuns() async {
    try {
      await web.window.navigator.storage.getDirectory().toDart;
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _requireRunnable(
    PdfIoMode mode,
    _WasmManifest manifest,
  ) async {
    final String? lacks = switch (mode) {
      PdfIoMode.native => 'the native mode runs only outside a browser',
      PdfIoMode.jspi =>
        _hasJspi ? null : 'this browser has no JSPI (WebAssembly.Suspending)',
      PdfIoMode.atomics =>
        _hasSharedArrayBuffer
            ? null
            : 'this page has no SharedArrayBuffer (it needs the COOP and '
                  'COEP headers)',
      PdfIoMode.asyncify =>
        manifest.modules.containsKey(asyncifyWasmModule)
            ? null
            : 'the app did not ship the Asyncify wasm: '
                  '$_manifestFile has no $asyncifyWasmModule entry (set '
                  'asyncify: true under hooks: user_defines: '
                  'pdf_manipulator: and run $_setupCommand)',
      PdfIoMode.opfs =>
        await _opfsRuns()
            ? null
            : 'this browser does not open its origin private file system',
    };
    if (lacks != null) {
      throw PdfUnsupported('webIoMode ${mode.name} cannot run here: $lacks.');
    }
  }

  static const _manifestFile = 'pdf_oxide_manifest.json';

  static final Map<String, Future<_WasmManifest>> _manifests = {};

  /// The manifest beside the worker script, fetched once per page and
  /// location. The manifest is the only way the runtime learns which modules
  /// exist: no probe, no guessing, so a host that answers any path with an
  /// HTML page cannot pass for one that shipped a module.
  static Future<_WasmManifest> _manifestOf(String baseUrl) async {
    final loading = _manifests[baseUrl] ?? _fetchManifest(baseUrl);
    _manifests[baseUrl] = loading;
    try {
      return await loading;
    } catch (_) {
      _manifests.removeWhere((_, kept) => identical(kept, loading));
      rethrow;
    }
  }

  static Future<_WasmManifest> _fetchManifest(String baseUrl) async {
    final url = '$baseUrl$_manifestFile';
    String why;
    try {
      final response = await _fetchFresh(url);
      if (response.ok) {
        final text = await response.text().toDart;
        try {
          return _WasmManifest.parse(text.toDart);
        } on PdfUnsupported catch (e) {
          why = 'it is not a manifest (${e.message})';
        }
      } else {
        why = 'HTTP ${response.status}';
      }
    } catch (e) {
      why = 'it could not be fetched ($e)';
    }
    throw PdfUnsupported(
      'the web assets are incomplete: $url — $why. Run $_setupCommand to '
      'provide the wasm parts, $_manifestFile and executor_worker.js '
      'beside each other.',
    );
  }

  /// The record setup writes beside the assets: the version they came from.
  static const _recordFile = 'pdf_manipulator_setup.json';

  /// The version the assets must have come from. Internal: a source checkout
  /// is 0.0.0 and checks nothing, so tests set another.
  static String assetVersion = packageVersion;

  /// How long the check waits for the record. Internal: a test sets it past
  /// its own bound to show that no open waits for the check.
  static Duration recordWait = const Duration(seconds: 5);

  static final Map<String, Future<String?>> _assetNotes = {};

  /// The notes the checks have answered with: an executor reads its own here,
  /// so nothing waits for a check.
  static final Map<String, String> _knownNotes = {};
  static bool _assetWarned = false;
  static bool _oldFilesWarned = false;
  static bool _firstJobSeen = false;

  /// Forgets what the page has checked and said about its assets. Internal:
  /// for the tests of the warning.
  static void forgetAssetChecks() {
    _assetNotes.clear();
    _knownNotes.clear();
    _assetWarned = false;
    _oldFilesWarned = false;
    _firstJobSeen = false;
  }

  /// What a call refused over the files at [baseUrl] says.
  static String _oldFilesMessage(String baseUrl) =>
      'the web assets at $baseUrl are from an older version and would read '
      'another file than the one given to this call. Run $_setupCommand '
      '--force web.';

  /// What a failure of an older worker at [baseUrl] carries: its engine may be
  /// newer than it, and then nothing it calls is there.
  static String _oldWorkerNote(String baseUrl) =>
      'executor_worker.js at $baseUrl is from an older version of '
      'pdf_manipulator than the app runs. Run $_setupCommand --force web.';

  /// What a call says that ended ok at [baseUrl] with no byte of its document.
  static String _noDocumentMessage(String baseUrl) =>
      'the web assets at $baseUrl wrote no byte of the document and answered '
      'ok: they are not of this version of pdf_manipulator. Run '
      '$_setupCommand --force web.';

  static void _warnOldFiles(String baseUrl) {
    if (_oldFilesWarned) return;
    _oldFilesWarned = true;
    web.console.warn(
      ('The web assets at $baseUrl are from an older version: some operations '
              'will refuse until $_setupCommand --force web has run.')
          .toJS,
    );
  }

  /// Returns once every check started so far has answered. Internal: for the
  /// tests of the warning.
  static Future<void> assetChecksDone() => Future.wait(_assetNotes.values);

  /// What is out of date about the assets at [baseUrl], or null. Checked once
  /// per location; the first note of the page is also written to the console.
  static Future<String?> _assetNoteOf(String baseUrl) =>
      _assetNotes[baseUrl] ??= _checkAssets(baseUrl);

  static Future<String?> _checkAssets(String baseUrl) async {
    if (assetVersion == '0.0.0') return null;
    final String? installed;
    try {
      // Only advice hangs on the answer: no open waits for it, and a failed
      // boot waits this long at most.
      installed = await _recordedVersion(
        '$baseUrl$_recordFile',
      ).timeout(recordWait);
    } catch (_) {
      return null; // Not reachable now, which says nothing about the files.
    }
    if (installed == assetVersion) return null;
    final note =
        'The web assets at $baseUrl '
        '${installed == null ? 'have no setup record (an older setup made them)' : 'were set up by pdf_manipulator $installed'}, '
        'and the app runs pdf_manipulator $assetVersion: run $_setupCommand.';
    _knownNotes[baseUrl] = note;
    if (!_assetWarned) {
      _assetWarned = true;
      web.console.warn(note.toJS);
    }
    return note;
  }

  /// The version in the record at [url], or null when the host has none.
  static Future<String?> _recordedVersion(String url) async {
    final response = await _fetchFresh(url);
    if (!response.ok) return null;
    try {
      final json = jsonDecode((await response.text().toDart).toDart);
      return (json as Map<String, dynamic>)['version'] as String?;
    } on Object {
      return null; // A host that answers every path with a page.
    }
  }

  /// [error] with what may explain it: the app was updated on the server since
  /// the page loaded [loaded], or the assets are out of date.
  Future<Object> _explained(Object error, _WasmManifest loaded) async {
    String? note;
    try {
      if ((await _fetchManifest(_baseUrl)).text != loaded.text) {
        note =
            'The app was updated on the server since this page loaded: '
            'reload the page.';
      }
    } on PdfUnsupported {
      // Nothing to compare with.
    }
    note ??= await _assetNoteOf(_baseUrl);
    if (note == null) return error;
    return switch (error) {
      PdfIoFailed(:final message, :final cause) => PdfIoFailed(
        '$message $note',
        cause: cause,
      ),
      PdfUnsupported(:final message) => PdfUnsupported('$message $note'),
      StateError(:final message) => StateError('$message $note'),
      _ => error,
    };
  }

  /// The page's first finished job, whose failure carries [note] when the
  /// assets are out of date.
  static JobResult _notedFirstJob(JobResult result, String? note) {
    final bytes = result.bytes;
    if (_firstJobSeen || bytes.isEmpty || bytes[0] == 2) return result;
    _firstJobSeen = true;
    if (note == null || bytes[0] != 0) return result;
    String? message;
    try {
      decodeResponse(bytes);
    } on PdfError catch (e) {
      // The kinds with no message of their own say all they know already.
      if (e is! PdfPasswordRequired &&
          e is! PdfWrongPassword &&
          e is! PdfPageOutOfRange) {
        message = e.message;
      }
    }
    if (message == null) return result;
    return JobResult(
      buildErrorResponse(
        '$message $note',
        kind: WireErrorKind.fromByte(bytes[1]),
      ),
      result.holds,
      executorDied: result.executorDied,
    );
  }

  static String _baseUrlOf(String workerUrl) {
    final s = web.URL(workerUrl, web.window.location.href).href;
    return s.substring(0, s.lastIndexOf('/') + 1);
  }

  String get _baseUrl => _baseUrlOf(_laneWorkerUrl);

  /// Compiles a module once per page, keyed by what it is: the SHA-256 of
  /// its parts, which the manifest lists. A page that reaches the same engine
  /// at two locations compiles it once.
  ///
  /// A part at fault (an HTTP error, a wrong size or SHA-256) fails the boot
  /// with the [PdfIoFailed] that names it: the worker would fetch the same
  /// part and fail the same way, after a second download and compile. The
  /// failure is not kept, so a later boot fetches the parts again. Any other
  /// failure (the page cannot compile wasm on its main thread, a fetch the
  /// browser refused) is kept per location, and each worker there compiles
  /// its own copy from the manifest entry.
  Future<JSObject?> _wasmModule(String module, _WasmModuleEntry entry) async {
    final key = '$module:${entry.parts.map((p) => p.sha256).join(',')}';
    final compiled = _cachedModules[key];
    if (compiled != null) return compiled;
    final here = '$_baseUrl $key';
    final compiling = _compilesInFlight.putIfAbsent(here, () async {
      final clock = Stopwatch()..start();
      try {
        final compiled = _cachedModules[key] = await _compileParts(
          _baseUrl,
          entry,
        );
        _note('compile $module: ${clock.elapsedMilliseconds} ms');
        return compiled;
      } on PdfIoFailed catch (error) {
        _note(
          'compile $module failed after ${clock.elapsedMilliseconds} ms: '
          '$error',
        );
        rethrow;
      } catch (error) {
        _note(
          'compile $module failed after ${clock.elapsedMilliseconds} ms: '
          '$error (each worker compiles its own)',
        );
        return null;
      }
    });
    try {
      return await compiling;
    } on PdfIoFailed {
      if (identical(_compilesInFlight[here], compiling)) {
        _compilesInFlight.remove(here)?.ignore();
      }
      rethrow;
    }
  }

  /// Sets every compiled module aside, so the next boot fetches and compiles
  /// its parts again, and returns them for [restoreCompiledModules].
  /// Internal: for tests that watch that fetch, without costing the rest of
  /// the page a compile.
  static Map<String, JSObject> setCompiledModulesAside() {
    final aside = Map.of(_cachedModules);
    _cachedModules.clear();
    _compilesInFlight.clear();
    return aside;
  }

  /// Puts back what [setCompiledModulesAside] returned.
  static void restoreCompiledModules(Map<String, JSObject> aside) {
    _cachedModules
      ..clear()
      ..addAll(aside);
    _compilesInFlight.clear();
  }

  /// The worker URL and I/O mode the page's later bare instances inherit.
  /// Internal: a test that boots instances against its own server puts these
  /// back afterwards, so the suite's other tests keep theirs.
  static ({String? workerUrl, PdfIoMode? mode}) get pageDefaults =>
      (workerUrl: _cachedWorkerUrl, mode: _cachedForceMode);

  static set pageDefaults(({String? workerUrl, PdfIoMode? mode}) defaults) {
    _cachedWorkerUrl = defaults.workerUrl;
    _cachedForceMode = defaults.mode;
  }

  /// The worker, and the blob URL its cross-origin bootstrap runs from (null
  /// for a same-origin script): the caller revokes it.
  (web.Worker, String?) _spawnWorker() {
    final url = _laneWorkerUrl;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      // Cross-origin: bootstrap through a same-origin blob. The import
      // failure MUST be caught and posted — a rejected dynamic import
      // is an unhandled rejection inside the worker, which never fires
      // the Worker error event. Without this post, an unreachable URL
      // would hang the boot forever.
      final script =
          "import('${url.replaceAll("'", r"\'")}')"
          ".catch((e) => postMessage({type: 'bootfailed', error: String(e)}));";
      final blob = web.Blob(
        [script.toJS].toJS,
        web.BlobPropertyBag(type: 'application/javascript'),
      );
      final bootstrapUrl = web.URL.createObjectURL(blob);
      return (
        web.Worker(bootstrapUrl.toJS, web.WorkerOptions(type: 'module')),
        bootstrapUrl,
      );
    }
    return (web.Worker(url.toJS, web.WorkerOptions(type: 'module')), null);
  }
}

// ── A booted worker: the web executor ─────────────────────────────

/// A ready worker with its OPFS identity, as the pool leases it. [opfsDir]
/// is the worker's own directory name under the session (OPFS mode only) —
/// the key the host reclaims by after the worker is terminated.
class WebExecutor implements Executor {
  WebExecutor._(
    this.js,
    this.opfsDir,
    this.lockName,
    this._mode,
    this._assetsAt,
    this._heldApart,
    this._oldWorker,
  );

  /// The underlying Web Worker.
  final web.Worker js;

  /// The worker's own directory name under the session, or null when
  /// the mode touches no disk.
  final String? opfsDir;

  /// The Web Lock the worker holds from before `ready` until the
  /// browser tears it down — the host's death signal.
  final String lockName;

  final PdfIoMode _mode;
  final String _assetsAt;

  /// Whether this worker's engine gives a job its own sources alone.
  final bool _heldApart;

  /// Whether the worker is from a version that says nothing about it.
  final bool _oldWorker;

  /// What is out of date about the assets this worker booted from, once the
  /// check has answered; null until then.
  String? get _assetNote => WebExecutorBooter._knownNotes[_assetsAt];
  WebLease? _lane;
  StreamSubscription<web.MessageEvent>? _sub;
  int _lastLease = 0;
  int _heapBytes = 0;
  int _memBytes = 0;
  int _heldBytes = 0;
  bool _dead = false;
  bool _terminated = false;

  /// Set by a test that makes the browser's handle creation hang on purpose:
  /// this worker's set-aside files and retried creates are kept here and
  /// stay out of [WebExecutorBooter.setAsideRetirements] and
  /// [WebExecutorBooter.retriedCreates], which judge the runs that did not.
  bool provoked = false;

  /// The files this worker reported set aside at its last reset: each one's
  /// handle creation passed [kCreateHandleWait] unanswered.
  List<String> get setAsideFiles => List.unmodifiable(_setAside);
  List<String> _setAside = const [];

  /// How many creates of this worker were retried.
  int get retriedCreates => _retriedCreates;
  int _retriedCreates = 0;

  void _retriedCreate() {
    _retriedCreates++;
    if (!provoked) WebExecutorBooter._retriedCreates++;
  }

  void _setAsideNow(List<String> names) {
    _setAside = names;
    if (names.isNotEmpty && !_terminated && !provoked) {
      WebExecutorBooter._setAsideRetirements++;
    }
  }

  @override
  bool get reusable => _setAside.isEmpty;

  @override
  int get heapBytes => _heapBytes;

  /// The worker's WASM linear memory as of its last answer; it never falls.
  /// A diagnostic: no decision reads it.
  int get memBytes => _memBytes;

  /// The bytes of source copies the worker held as of its last `result` or
  /// `resetDone`. A diagnostic: no decision reads it.
  int get heldBytes => _heldBytes;

  /// Routes the worker's messages to the lane that holds the lease now.
  void attach() {
    _sub = EventStreamProviders.messageEvent.forTarget(js).listen((event) {
      _lane?.deliver(event.data as JSObject?);
    });
  }

  /// Starts a new lease and returns its lane. One counter per worker: ids
  /// count up from 1 and are never reused, so a smaller id always names a
  /// lease that has ended.
  @override
  Lease beginLane() {
    if (_dead || _terminated) throw const LeaseProtocolError(engineDeadMessage);
    return _lane = WebLease._(this, ++_lastLease);
  }

  @override
  void terminate() {
    if (_terminated) return;
    _terminated = true;
    // Browser terminate: frees the worker, its WASM heap, and every open
    // SyncAccessHandle in one stroke. Nothing can call back after.
    unawaited(_sub?.cancel());
    _sub = null;
    js.terminate();
    _lane?._abandon();
    unawaited(WebExecutorBooter._reapDeadWorker(this));
  }
}
