/// Shared asset resolver for native build hook and web setup.
///
/// Both construct [ResolveRequest]s and pass them to [resolveAsset].
/// The resolver doesn't know or care who created the request — it
/// runs the same 5-step waterfall for every asset:
///
///   1. Cached — existing file, ONLY with a proof (see below)
///   2. Download — fetch from GitHub Releases; used with a hash proof,
///      or a loud warning when neither hash nor source exists
///   3. Compile — vendor source on disk → build → use it
///   4. Submodule — .gitmodules exists → init recursive + compile → use it
///   5. Error — nothing worked, clear message with options
///
/// Every step obeys one rule: **a binary is only used with a proof** —
/// a matching content hash, or cargo's own freshness receipts (by
/// falling through to the compile step). "The file exists" is never a
/// proof: a stale binary looks exactly like a current one until it
/// crashes on a missing symbol. The one unprovable case — a release asset
/// with no pinned hash and no source to rebuild from — is used only with a
/// loud warning, never silently.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('pdf_manipulator:resolver');

/// Which step of the waterfall answered an asset.
enum ResolveRung {
  /// The file already on disk, with a proof.
  cache,

  /// The release's copy.
  download,

  /// A build from the vendored source.
  compile,
}

/// Everything the resolver needs to resolve one asset.
///
/// Built by the Flutter build hook or by setup.dart. The resolver
/// treats both identically.
class ResolveRequest {
  /// Create a resolve request.
  const ResolveRequest({
    required this.assetName,
    required this.downloadUrl,
    required this.dest,
    required this.version,
    required this.packageRoot,
    required this.compile,
    this.cacheFile,
    this.expectedHash,
    this.force = false,
    this.onRung,
    this.maxBytes = maxAssetBytes,
    this.attemptTime = maxAttemptTime,
  });

  /// GitHub Release asset name (e.g. `macos-arm64-libpdf_manipulator_engine.dylib`
  /// or `wasm-pdf_manipulator_engine_bg.0.wasm`). Used as the hash lookup key.
  final String assetName;

  /// Full download URL for this asset on GitHub Releases.
  final String downloadUrl;

  /// Final output location for the resolved file.
  final File dest;

  /// Optional shared cache location. The build hook provides one via
  /// the Flutter build system's shared output directory; setup.dart
  /// may not.
  final File? cacheFile;

  /// Expected SHA-256 hash from asset_hashes.dart, or null if unknown.
  final String? expectedHash;

  /// Package version (e.g. `1.0.3`). Used to build the download URL.
  /// `0.0.0` means dev version — skip download, go straight to compile.
  final String version;

  /// Package root URI. Used to locate vendor source and .gitmodules.
  final Uri packageRoot;

  /// When true, skip the cache check and re-resolve from download or
  /// compile. Used by `setup --force`.
  final bool force;

  /// Told which rung answers: when the file is in place for [ResolveRung.cache]
  /// and [ResolveRung.download], before the build for [ResolveRung.compile].
  /// `verified` says that the file matches the pinned hash, and `refused` why
  /// the release's copy was turned away, when it was.
  final void Function(
    ResolveRung rung, {
    required bool verified,
    String? refused,
  })?
  onRung;

  /// The most one download takes, in bytes.
  final int maxBytes;

  /// The longest one download attempt takes.
  final Duration attemptTime;

  /// Compile callback — builds the asset from vendor source and writes
  /// to the provided [File]. The resolver calls this when download fails
  /// and vendor source exists, with the failure, or with null when there
  /// was no download to make.
  final Future<void> Function(File dest, DownloadFailure? failure) compile;
}

/// Why the release's copy of an asset is not used.
class DownloadFailure {
  /// Creates a failure with the [reason] a user reads.
  const DownloadFailure(
    this.reason, {
    this.missing = false,
    this.refused = false,
    this.unpinned = false,
  });

  /// An HTTP status, the exception, or how the bytes differ.
  final String reason;

  /// The release holds no such asset (HTTP 404 or 410).
  final bool missing;

  /// A rule of ours turned the release's file away: no pinned hash, a hash
  /// that differs, a limit, a redirect off https. It is said on stderr and not
  /// tried again.
  final bool refused;

  /// The file was turned away because no hash is pinned for it.
  final bool unpinned;
}

/// The largest release asset is about 180 MB.
const maxAssetBytes = 512 * 1024 * 1024;

/// The longest one download attempt takes.
const maxAttemptTime = Duration(minutes: 15);

/// Resolve a single asset through the 5-step waterfall.
/// Returns true if the asset was freshly resolved (downloaded, compiled),
/// false if it was served from cache.
Future<bool> resolveAsset(ResolveRequest req) async {
  // Step 1 — Cached
  if (!req.force && await tryCache(req)) {
    req.onRung?.call(ResolveRung.cache, verified: req.expectedHash != null);
    return false;
  }

  // Step 2 — Download (dev builds have no release to download from)
  DownloadFailure? failure;
  if (req.version != '0.0.0') {
    final target = req.cacheFile ?? req.dest;
    // Downloaded beside the target and renamed once verified, so a failed or
    // killed download leaves the file that was there.
    final partial = File('${target.path}.partial');
    failure = await _download(
      req.downloadUrl,
      partial,
      maxBytes: req.maxBytes,
      attemptTime: req.attemptTime,
    );
    if (failure == null) {
      // Verify at download time, not on the next run's cache check:
      // release assets are not immutable by construction, the hash is. A file
      // with no pinned hash has nothing to be proved by, so it is not used.
      final expected = req.expectedHash;
      if (expected == null) {
        failure = DownloadFailure(
          'no hash is pinned for v${req.version}, so it is not used',
          refused: true,
          unpinned: true,
        );
      } else {
        final got = await sha256Of(partial);
        if (got != expected) {
          failure = DownloadFailure(
            'the hash differs: got $got, want $expected. It does not match the '
            'pinned hash of v${req.version}: the release file or the network '
            'in between changed it',
            refused: true,
          );
        }
      }
      if (failure == null) {
        partial.renameSync(target.path);
        _copyIfNeeded(target, req.dest);
        req.onRung?.call(ResolveRung.download, verified: true);
        return true;
      }
    }
    if (partial.existsSync()) partial.deleteSync();
    if (failure.refused) {
      stderr.writeln(
        'pdf_manipulator: the release file ${req.assetName} is not used: '
        '${failure.reason}.',
      );
    }
    _log.warning('could not download ${req.downloadUrl}: ${failure.reason}');
  }

  return _resolveFromSource(req, failure);
}

/// Step 1 of the waterfall: serve an existing file ONLY with a proof.
///
/// Exactly two reuses are legitimate:
///   - the file's content matches the pinned hash, or
///   - a dev version (no release, so no hash) with no source to rebuild
///     from.
///
/// Everything else falls through: when vendor sources are present,
/// freshness is cargo's question — its fingerprint check is ~1s when
/// nothing changed, and the alternative is trusting an unprovable
/// binary.
Future<bool> tryCache(ResolveRequest req) async {
  final cached = req.cacheFile ?? req.dest;
  if (!cached.existsSync()) return false;

  if (req.expectedHash != null) {
    if (await sha256Of(cached) == req.expectedHash) {
      _log.info('using cached ${cached.path} (hash verified)');
      _copyIfNeeded(cached, req.dest);
      return true;
    }
    _log.info('cached file hash mismatch — resolving fresh');
    return false;
  }

  if (hasVendorSource(req.packageRoot)) {
    _log.info(
      'no hash for ${req.assetName} (v${req.version}) — '
      'delegating freshness to source compile',
    );
    return false;
  }

  if (req.version != '0.0.0') {
    _log.info('${cached.path} has no pinned hash: resolving fresh');
    return false;
  }
  _log.info('using cached ${cached.path} (dev, no sources to rebuild)');
  _copyIfNeeded(cached, req.dest);
  return true;
}

/// The SHA-256 of [file] in hex, read as a stream: an asset can be 180 MB.
Future<String> sha256Of(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// Steps 3 + 4 of the waterfall: vendor-source compile, then
/// submodule init + compile, then the explanatory failure.
Future<bool> _resolveFromSource(
  ResolveRequest req,
  DownloadFailure? failure,
) async {
  // Step 3 — Compile from vendor source
  if (hasVendorSource(req.packageRoot)) {
    _log.info('compiling from vendor source');
    req.dest.parent.createSync(recursive: true);
    _compiles(req, failure);
    await req.compile(req.dest, failure);
    _cacheIfNeeded(req.dest, req.cacheFile);
    return true;
  }

  // Step 4 — Init submodules + compile
  if (hasGitmodules(req.packageRoot)) {
    _log.warning(
      'No pre-built binary. Initializing submodules and compiling '
      'from source (requires Rust toolchain).',
    );
    await initSubmodules(req.packageRoot);
    if (hasVendorSource(req.packageRoot)) {
      req.dest.parent.createSync(recursive: true);
      _compiles(req, failure);
      await req.compile(req.dest, failure);
      _cacheIfNeeded(req.dest, req.cacheFile);
      return true;
    }
  }

  // Step 5 — Error
  throw StateError(
    'Could not resolve ${req.assetName}.\n\n'
    '${failure == null ? '' : 'Download: ${failure.reason}\n\n'}'
    'Tried: cache → download → source compile → submodule init.\n\n'
    'Options:\n'
    '  1. Use a published version: pdf_manipulator: ^X.Y.Z\n'
    '  2. Use a git tag with binaries: ref: vX.Y.Z\n'
    '  3. Install Rust (https://rustup.rs) for source compilation\n'
    '  4. Clone with --recursive for submodule access\n',
  );
}

void _compiles(ResolveRequest req, DownloadFailure? failure) =>
    req.onRung?.call(
      ResolveRung.compile,
      verified: false,
      refused: failure != null && failure.refused ? failure.reason : null,
    );

/// Copy [src] to [dest] if they're different paths.
void _copyIfNeeded(File src, File dest) {
  if (src.path == dest.path) return;
  _replaceWithCopy(src, dest);
}

/// Cache [src] to [cacheFile] if cache is configured.
void _cacheIfNeeded(File src, File? cacheFile) {
  if (cacheFile == null || src.path == cacheFile.path) return;
  _replaceWithCopy(src, cacheFile);
}

/// Copies [src] onto [dest] through a file beside it, so [dest] is never half
/// written.
void _replaceWithCopy(File src, File dest) {
  dest.parent.createSync(recursive: true);
  final partial = src.copySync('${dest.path}.partial');
  partial.renameSync(dest.path);
}

/// Check if `vendor/pdf_oxide/Cargo.toml` exists.
bool hasVendorSource(Uri packageRoot) {
  return File.fromUri(
    packageRoot.resolve('vendor/pdf_oxide/Cargo.toml'),
  ).existsSync();
}

/// Check if `.gitmodules` exists in the package root.
bool hasGitmodules(Uri packageRoot) {
  return File.fromUri(packageRoot.resolve('.gitmodules')).existsSync();
}

/// Run `git submodule update --init --recursive`.
Future<void> initSubmodules(Uri packageRoot) async {
  final result = await Process.run('git', [
    'submodule',
    'update',
    '--init',
    '--recursive',
  ], workingDirectory: p.fromUri(packageRoot));
  if (result.exitCode != 0) {
    throw StateError(
      'Failed to initialize submodules.\n'
      'stderr: ${result.stderr}\n\n'
      'Clone manually with --recursive and use a path dependency.',
    );
  }
}

/// Read the package version from pubspec.yaml.
String readVersion(Uri packageRoot) {
  final lines = File.fromUri(
    packageRoot.resolve('pubspec.yaml'),
  ).readAsLinesSync();
  for (final line in lines) {
    if (line.startsWith('version:')) {
      return line.substring('version:'.length).trim();
    }
  }
  throw StateError('No version in pubspec.yaml');
}

/// Downloads [url] to [dest], following redirects, retrying transient
/// failures and RESUMING from the bytes already on disk via an HTTP Range
/// request. Returns null on success, else why it gave up: a persistent
/// failure falls through to the source compile. Large assets (an engine
/// library is ~30 MB) are on the wire long enough to hit a transient blip; a
/// bare restart-from-zero retry would keep failing at the same point, so each
/// retry continues where the last one stopped (issue #183 follow-up).
///
/// Proxies named by `http_proxy`, `https_proxy` and `no_proxy` are used:
/// `HttpClient` reads them by default.
Future<DownloadFailure?> _download(
  String url,
  File dest, {
  required int maxBytes,
  required Duration attemptTime,
}) async {
  dest.parent.createSync(recursive: true);
  // Start clean: any pre-existing file here is a stale/invalid artifact (the
  // cache check already ran), and resuming a Range request onto a DIFFERENT
  // file would corrupt it. Resume only against this call's own partial.
  if (dest.existsSync()) dest.deleteSync();

  _log.info('downloading $url');
  const maxAttempts = 4;
  var last = const DownloadFailure('it never started');
  for (var attempt = 1; attempt <= maxAttempts; attempt++) {
    if (attempt > 1) {
      // Exponential backoff with jitter: ~1s, 2s, 4s (+ up to 1s).
      final backoff =
          Duration(seconds: 1 << (attempt - 2)) +
          Duration(milliseconds: Random().nextInt(1000));
      _log.info(
        'download retry $attempt/$maxAttempts in ${backoff.inMilliseconds}ms',
      );
      await Future<void>.delayed(backoff);
    }

    final failure = await _downloadAttempt(url, dest, maxBytes, attemptTime);
    if (failure == null) {
      final mb = (dest.lengthSync() / 1024 / 1024).toStringAsFixed(1);
      _log.info('downloaded ${dest.path} ($mb MB)');
      return null;
    }
    // Absent, or turned away by a rule: retrying can't help; fall to compile.
    if (failure.missing || failure.refused) return failure;
    // Retried, resuming from the bytes now on disk.
    last = failure;
  }
  return DownloadFailure('${last.reason} (after $maxAttempts attempts)');
}

/// One download attempt: null on success. Resumes from `dest`'s current
/// length with a Range request when possible; leaves whatever it managed to
/// write on disk so the next attempt can continue from there.
Future<DownloadFailure?> _downloadAttempt(
  String url,
  File dest,
  int maxBytes,
  Duration attemptTime,
) async {
  final existing = dest.existsSync() ? dest.lengthSync() : 0;
  // connectionTimeout caps connection ESTABLISHMENT (a handshake hint on most
  // platforms), not the transfer — a stalled mid-download socket is caught by
  // the 60s idle timeout on `response` below. If large assets ever hang during
  // the TLS handshake specifically, this is the knob to raise.
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  // The idle timeout below never ends a server that sends a byte a minute.
  var late = false;
  final deadline = Timer(attemptTime, () {
    late = true;
    client.close(force: true);
  });
  final tooLate = DownloadFailure(
    'it is past the time limit of ${attemptTime.inSeconds} seconds an attempt',
    refused: true,
  );
  final tooLarge = DownloadFailure(
    'it is past the size limit of $maxBytes bytes',
    refused: true,
  );
  var over = false;
  try {
    var uri = Uri.parse(url);
    HttpClientResponse response;
    var redirects = 0;
    while (true) {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      // Ask to resume; the redirect target (S3/Azure) honors it. Set on every
      // hop so it survives the GitHub → storage redirect.
      if (existing > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
      }
      response = await req.close();
      if (response.isRedirect && response.headers.value('location') != null) {
        await response.drain<void>();
        final next = uri.resolve(response.headers.value('location')!);
        if (uri.scheme == 'https' && next.scheme != 'https') {
          return const DownloadFailure('a redirect left https', refused: true);
        }
        uri = next;
        if (++redirects >= 5) break;
      } else {
        break;
      }
    }

    final code = response.statusCode;
    if (code != 200 && code != 206) {
      await response.drain<void>();
      _log.info('download attempt failed (HTTP $code)');
      return DownloadFailure('HTTP $code', missing: code == 404 || code == 410);
    }

    // 206 = server honored the Range → append to the partial. 200 = a full
    // body (first attempt, or the server ignored Range) → start clean.
    final resume = code == 206 && existing > 0;
    var held = resume ? existing : 0;
    if (response.contentLength > maxBytes - held) return tooLarge;
    final bounded = response.map((chunk) {
      held += chunk.length;
      if (held > maxBytes) {
        over = true;
        throw const HttpException('the download passed the size bound');
      }
      return chunk;
    });
    final sink = dest.openWrite(
      mode: resume ? FileMode.append : FileMode.write,
    );
    try {
      // Idle timeout: abort if no bytes arrive for 60s (a stalled socket),
      // so the retry loop can kick in instead of hanging. pipe() closes the
      // sink; bytes already flushed stay on disk for the next attempt.
      await bounded.timeout(const Duration(seconds: 60)).pipe(sink);
      return late ? tooLate : null;
    } on Exception catch (e) {
      _log.info('download interrupted: $e');
      if (over) return tooLarge;
      return late
          ? tooLate
          : DownloadFailure('the download was interrupted: $e');
    }
  } on Exception catch (e) {
    _log.info('download error: $e');
    return late ? tooLate : DownloadFailure('$e');
  } finally {
    deadline.cancel();
    client.close();
  }
}
