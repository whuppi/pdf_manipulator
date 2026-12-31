// The browser support table is computed from the Dart seams and from what
// tool/support.yaml lists for the worker JavaScript, which the support tool
// cannot scan. A browser call that file does not know about would claim a
// floor nothing measured, so every global the JavaScript uses is named here:
// with the key tool/support.yaml lists it under, or `null` where every browser
// of the floors has it.
//
// A failure means: add the name here, and where a browser may lack it, its
// compat key to `needs_features` (an API) or `extra_calls` (a language
// feature) in tool/support.yaml, then `make support-lock support-write`.
//
// io-exempt: the scan reads the worker JavaScript from disk.

import 'dart:io';

import 'package:test/test.dart';

const _files = [
  'web_assets/executor_worker.js',
  'web_assets/pdf_manipulator_engine.js',
];

const _calls = <String, String?>{
  'AbortController': null,
  'Array': null,
  'Array.from': null,
  'Array.isArray': null,
  'ArrayBuffer': null,
  'Atomics.load': 'javascript.builtins.Atomics.wait',
  'Atomics.store': 'javascript.builtins.Atomics.wait',
  'Atomics.wait': 'javascript.builtins.Atomics.wait',
  'DataView': null,
  'Date': null,
  'Error': null,
  'FileReaderSync': 'api.FileReaderSync',
  'Int32Array': null,
  'Map': null,
  'Math.floor': null,
  'Math.max': null,
  'Math.min': null,
  'Math.round': null,
  'Object.entries': null,
  'Object.getPrototypeOf': null,
  'Object.prototype': null,
  'Promise': null,
  'Promise.all': null,
  'Promise.allSettled': 'javascript.builtins.Promise.allSettled',
  'Promise.race': null,
  'Promise.resolve': null,
  'ReadableStream': null,
  'Response': null,
  'Set': null,
  'TextDecoder': 'api.TextDecoder',
  'TransformStream': 'api.TransformStream',
  'Blob': null,
  'URL': null,
  'Uint32Array': null,
  'Uint8Array': null,
  'WebAssembly.Instance': null,
  'WebAssembly.Module': null,
  'WebAssembly.RuntimeError': null,
  'WebAssembly.Suspending': 'webassembly.api.Suspending',
  'WebAssembly.compileStreaming': 'webassembly.api.compileStreaming_static',
  'WebAssembly.instantiate': null,
  'WebAssembly.instantiateStreaming': null,
  'WebAssembly.promising': 'webassembly.api.Suspending',
  'XMLHttpRequest': null,
  'createSyncAccessHandle': 'api.FileSystemFileHandle.createSyncAccessHandle',
  'crypto.getRandomValues': 'api.Crypto.getRandomValues',
  'globalThis.crypto.getRandomValues': 'api.Crypto.getRandomValues',
  'navigator.locks.request': null,
  'navigator.storage.getDirectory': 'api.StorageManager.getDirectory',
  'performance.now': null,
  'self.location.href': null,
  'self.onmessage': null,
  'self.postMessage': null,
};

/// Syntax and methods newer than some floor: none of them may appear without a
/// key here and in tool/support.yaml.
final _newSyntax = <String, RegExp>{
  '??=': RegExp(r'\?\?='),
  '||=': RegExp(r'\|\|='),
  '&&=': RegExp(r'&&='),
  'static block': RegExp(r'\bstatic\s*\{'),
  'private field': RegExp(r'this\.#\w'),
  '.at()': RegExp(r'\.at\('),
  '.findLast()': RegExp(r'\.findLast'),
  '.toSorted()': RegExp(r'\.toSorted\('),
  'Object.hasOwn': RegExp(r'Object\.hasOwn\b'),
  'structuredClone': RegExp(r'\bstructuredClone\b'),
};

final _noise = RegExp(
  r'''/\*[\s\S]*?\*/|//[^\n]*|'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*"|`(?:[^`\\]|\\.)*`''',
);

final _global = RegExp(
  r'(?<![\w.$])(?:new\s+)?'
  r'((?:globalThis\.crypto|navigator|self|WebAssembly|Atomics|crypto|performance|Promise|Object|Array|Math)(?:\.[A-Za-z_]\w*)+|'
  r'(?:AbortController|ArrayBuffer|Array|DataView|Date|Error|FileReaderSync|Int32Array|Map|Promise|ReadableStream|Response|Set|TextDecoder|TransformStream|URL|Uint32Array|Uint8Array|XMLHttpRequest)(?![\w.]))',
);

/// Constructors this file does not list yet: any `new X` of a capitalised
/// global that no script of ours declares.
final _constructed = RegExp(r'\bnew\s+([A-Z][\w.]*)');
final _declared = RegExp(r'\b(?:class|function|const|let)\s+([A-Z]\w*)');

Set<String> _callsOf(String source) {
  final code = source.replaceAll(_noise, ' ');
  final own = {for (final m in _declared.allMatches(code)) m[1]!};
  return {
    for (final m in _global.allMatches(code))
      // The engine's own functions, hung on `self` by the worker.
      if (!m[1]!.startsWith('self.host_')) m[1]!,
    for (final m in _constructed.allMatches(code))
      if (!own.contains(m[1])) m[1]!,
    if (code.contains('.createSyncAccessHandle(')) 'createSyncAccessHandle',
  };
}

void main() {
  final model = File('tool/support.yaml').readAsStringSync();

  test('every browser call of the worker JavaScript is named', () {
    for (final path in _files) {
      final unknown = _callsOf(
        File(path).readAsStringSync(),
      ).difference(_calls.keys.toSet());
      expect(unknown, isEmpty, reason: '$path calls what no table names');
    }
  });

  test('every key named here is one the support file lists', () {
    for (final key in _calls.values.whereType<String>().toSet()) {
      expect(model, contains(key), reason: 'tool/support.yaml lacks $key');
    }
  });

  test('the worker JavaScript uses no syntax newer than the floors', () {
    for (final path in _files) {
      final code = File(path).readAsStringSync().replaceAll(_noise, ' ');
      for (final MapEntry(:key, :value) in _newSyntax.entries) {
        expect(value.hasMatch(code), isFalse, reason: '$path uses $key');
      }
    }
  });
}
