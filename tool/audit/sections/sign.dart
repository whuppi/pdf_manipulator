// The signing section: pdfsig and openssl verify a signature the engine wrote
// and refuse one over tampered bytes.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/sign.tsv';

final signSection = Section(
  name: 'sign',
  tools: const ['qpdf', 'pdfsig', 'openssl'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

final _cases = [
  Case('sign-pkcs12', (ctx) => _sign(ctx, pkcs12: true)),
  Case('sign-pem', (ctx) => _sign(ctx, pkcs12: false)),
  const Case('sign-tampered', _signTampered),
];

class _Signature {
  const _Signature(this.start, this.length, this.restStart, this.restLength);

  final int start;
  final int length;
  final int restStart;
  final int restLength;
}

Future<Uint8List> _signed(Ctx ctx, {required bool pkcs12}) async {
  final sink = MemorySink();
  await ctx.pdf.sign(
    input(leakProbePdf),
    sink,
    credentials: pkcs12
        ? PdfSigningCredentials.pkcs12(MemorySource(testPkcs12), 'changeit')
        : const PdfSigningCredentials.pem(testCertPem, testKeyPem),
  );
  return sink.takeBytes();
}

Future<bool> _verify(Ctx ctx, Uint8List bytes) async =>
    await ctx.pdf.read(input(bytes), (doc) => doc.verifySignatures()) ==
    PdfDocumentSignatureStatus.valid;

/// openssl's verdict over the signed bytes and the signature, taken from the
/// file alone: the exit code, or a reason the inputs could not be built.
Future<int?> _opensslVerify(Ctx ctx, Uint8List bytes) async {
  final text = latin1.decode(bytes);
  final range = RegExp(
    r'/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]',
  ).firstMatch(text);
  if (range == null) return null;
  final r = _Signature(
    int.parse(range.group(1)!),
    int.parse(range.group(2)!),
    int.parse(range.group(3)!),
    int.parse(range.group(4)!),
  );
  final hex = RegExp(r'/Contents\s*<([0-9A-Fa-f]+)>')
      .allMatches(text)
      .map((m) => m.group(1)!)
      .firstWhere((h) => h.length > 100, orElse: () => '');
  if (hex.isEmpty) return null;
  final der = Uint8List.fromList([
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
  final signed = BytesBuilder()
    ..add(bytes.sublist(r.start, r.start + r.length))
    ..add(bytes.sublist(r.restStart, r.restStart + r.restLength));
  File('${ctx.dir}/signed.bin').writeAsBytesSync(signed.takeBytes());
  File('${ctx.dir}/sig.der').writeAsBytesSync(der.sublist(0, _derLength(der)));
  final v = await runTool('openssl', [
    'cms',
    '-verify',
    '-binary',
    '-inform',
    'DER',
    '-in',
    '${ctx.dir}/sig.der',
    '-content',
    '${ctx.dir}/signed.bin',
    '-noverify',
    '-out',
    '/dev/null',
  ]);
  return v.exitCode;
}

/// The length of the DER element at the start of [der], header included; the
/// whole list when the header is not a definite length.
int _derLength(Uint8List der) {
  if (der.length < 2) return der.length;
  final first = der[1];
  if (first < 0x80) return 2 + first;
  final n = first & 0x7f;
  if (n == 0 || n > 4 || der.length < 2 + n) return der.length;
  var len = 0;
  for (var i = 0; i < n; i++) {
    len = (len << 8) | der[2 + i];
  }
  final total = 2 + n + len;
  return total > der.length ? der.length : total;
}

Future<void> _sign(Ctx ctx, {required bool pkcs12}) async {
  final out = await _signed(ctx, pkcs12: pkcs12);
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(leakProbePdf)],
  );
  final sig = await runTool('pdfsig', [file]);
  ctx.expect(
    'pdfsig-valid',
    sig.out.contains('Signature Validation: Signature is Valid.'),
    firstLines(
      sig.out.split('\n').where((l) => l.contains('Validation')).join('\n'),
      2,
    ),
  );
  final ssl = await _opensslVerify(ctx, out);
  ctx.expect('openssl-cms-verify', ssl == 0, 'exit $ssl');
  ctx.expect('verifySignatures', await _verify(ctx, out), 'returned false');
}

Future<void> _signTampered(Ctx ctx) async {
  final out = await _signed(ctx, pkcs12: true);
  final at = latin1.decode(out).indexOf(leakProbeMarker);
  if (at < 0) {
    ctx.expect(
      'marker-in-signed-bytes',
      false,
      'the marker is not in the file',
    );
    return;
  }
  final tampered = Uint8List.fromList(out);
  tampered[at] = tampered[at] == 0x4c ? 0x4d : 0x4c;
  final file = ctx.output('out.pdf', tampered);
  final sig = await runTool('pdfsig', [file]);
  ctx.expect(
    'pdfsig-invalid',
    !sig.out.contains('Signature is Valid.'),
    'pdfsig still prints "Signature is Valid."',
  );
  final ssl = await _opensslVerify(ctx, tampered);
  ctx.expect('openssl-cms-verify-fails', ssl != null && ssl != 0, 'exit $ssl');
  bool verdict;
  try {
    verdict = await _verify(ctx, tampered);
  } on PdfError catch (e) {
    ctx.notes.add('verifySignatures threw ${e.runtimeType}');
    verdict = false;
  }
  ctx.expect('verifySignatures-false', !verdict, 'returned true');
}
