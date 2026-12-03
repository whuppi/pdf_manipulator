// The encryption section: qpdf reads back the passwords and permissions the
// engine wrote, and a file that was encrypted keeps its text.

import 'dart:convert';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/handwritten.dart';
import '../../../test/fixtures/third_party/tp_encrypted.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/encrypt.tsv';

final encryptSection = Section(
  name: 'encrypt',
  tools: const ['qpdf', 'pdftotext'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

const _ownerPassword = 'own3r';
const _userPassword = 'us3r';

final _cases = [
  const Case('encrypt-print-only', _encryptPrintOnly),
  const Case('encrypt-empty-user', _encryptEmptyUser),
  Case('decrypt', (ctx) => _reopenEncrypted(ctx, remove: true)),
  Case('encrypt-keep', (ctx) => _reopenEncrypted(ctx, remove: false)),
];

String _line(String text, String key) => text
    .split('\n')
    .firstWhere((l) => l.startsWith(key), orElse: () => '$key <missing>');

Future<void> _encryptPrintOnly(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    leakProbePdf,
    (e) async {},
    save: const PdfSave.full(
      encryption: PdfEncryption.password(
        ownerPassword: _ownerPassword,
        userPassword: _userPassword,
        permissions: PdfPermissions(
          canPrint: true,
          canPrintHighQuality: true,
          canModify: false,
          canCopy: false,
          canAnnotate: false,
          canFillForms: false,
          canExtractForAccessibility: false,
          canAssemble: false,
        ),
      ),
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    password: _userPassword,
    sources: [CheckSource(leakProbePdf)],
  );
  final req = await qpdf(['--requires-password', file]);
  ctx.expect('requires-password', req.exitCode == 0, 'exit ${req.exitCode}');
  final asUser = await qpdf([
    '--show-encryption',
    '--password=$_userPassword',
    file,
  ]);
  ctx.expect(
    'user-password',
    asUser.out.contains('Supplied password is user password'),
    firstLines(asUser.out + asUser.err, 3),
  );
  final asOwner = await qpdf([
    '--show-encryption',
    '--password=$_ownerPassword',
    file,
  ]);
  ctx.expect(
    'owner-password',
    asOwner.out.contains('Supplied password is owner password'),
    firstLines(asOwner.out + asOwner.err, 3),
  );
  final wrong = await qpdf(['--check', '--password=wrong', file]);
  ctx.expect(
    'wrong-password-refused',
    wrong.exitCode != 0,
    'qpdf --check --password=wrong exit ${wrong.exitCode}',
  );
  const wanted = {
    'print low resolution': 'allowed',
    'print high resolution': 'allowed',
    'modify anything': 'not allowed',
    'modify other': 'not allowed',
    'modify annotations': 'not allowed',
    'modify forms': 'not allowed',
    'modify document assembly': 'not allowed',
    'extract for any purpose': 'not allowed',
    'extract for accessibility': 'not allowed',
  };
  final wrongPerms = [
    for (final e in wanted.entries)
      if (_line(asOwner.out, '${e.key}:') != '${e.key}: ${e.value}')
        _line(asOwner.out, '${e.key}:'),
  ];
  ctx.expect(
    'permissions',
    wrongPerms.isEmpty,
    'differs from print-only: ${wrongPerms.join(' | ')}',
  );
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
  );
  final text = await pdftotext(file, password: _userPassword);
  ctx.expect('pdftotext-has-marker', text.out.contains(leakProbeMarker));
  ctx.notes.addAll([
    _line(asOwner.out, 'R ='),
    _line(asOwner.out, 'stream encryption method'),
    _line(asOwner.out, 'string encryption method'),
  ]);
}

Future<void> _encryptEmptyUser(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    leakProbePdf,
    (e) async {},
    save: const PdfSave.full(
      encryption: PdfEncryption.password(
        ownerPassword: _ownerPassword,
        userPassword: '',
      ),
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(leakProbePdf)],
  );
  final req = await qpdf(['--requires-password', file]);
  ctx.expect('requires-password-no', req.exitCode == 3, 'exit ${req.exitCode}');
  final asUser = await qpdf(['--show-encryption', file]);
  ctx.expect(
    'empty-is-user-password',
    asUser.out.contains('Supplied password is user password'),
    firstLines(asUser.out + asUser.err, 3),
  );
  final asOwner = await qpdf([
    '--show-encryption',
    '--password=$_ownerPassword',
    file,
  ]);
  ctx.expect(
    'owner-password',
    asOwner.out.contains('Supplied password is owner password'),
    firstLines(asOwner.out + asOwner.err, 3),
  );
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
  );
  final text = await pdftotext(file);
  ctx.expect('pdftotext-has-marker', text.out.contains(leakProbeMarker));
}

Future<void> _reopenEncrypted(Ctx ctx, {required bool remove}) async {
  const password = 'user-pw';
  final source = ctx.output('source.pdf', tpEncrypted);
  final expected = await pdftotext(source, password: password);
  ctx.expect(
    'source-readable',
    expected.exitCode == 0 && expected.out.trim().isNotEmpty,
    'pdftotext -upw exit ${expected.exitCode}',
  );
  final out = await rewrite(
    ctx,
    tpEncrypted,
    (e) async {},
    save: PdfSave.full(
      encryption: remove
          ? const PdfEncryption.remove()
          : const PdfEncryption.keep(),
    ),
    password: password,
  );
  if (remove) {
    final file = await ctx.checked(
      'out.pdf',
      out,
      sources: [CheckSource(tpEncrypted, password: password)],
    );
    final enc = await qpdf(['--is-encrypted', file]);
    ctx.expect('not-encrypted', enc.exitCode == 2, 'exit ${enc.exitCode}');
    final text = await pdftotext(file);
    ctx.expect('text-equals-source', text.out == expected.out);
  } else {
    final file = await ctx.checked(
      'out.pdf',
      out,
      password: password,
      sources: [CheckSource(tpEncrypted, password: password)],
    );
    final req = await qpdf(['--requires-password', file]);
    ctx.expect('requires-password', req.exitCode == 0, 'exit ${req.exitCode}');
    final text = await pdftotext(file, password: password);
    ctx.expect('text-equals-source', text.out == expected.out);
  }
}
