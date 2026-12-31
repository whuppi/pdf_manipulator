// Lifecycle — dispose, double dispose, error recovery, garbage input.
// Cross-cutting behavior that applies to all handle types.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/cancel_pages.dart';
import '../../harness/extract_text.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// A sink that awaits [call] before it takes a chunk.
class _CallingSink extends TestSink {
  _CallingSink(this.call);

  final Future<Object?> Function() call;

  @override
  Future<void> write(Uint8List chunk) async {
    await call();
    await super.write(chunk);
  }
}

void registerLifecycleTests(Pdf Function() createPdf) {
  group('lifecycle', () {
    // ── Error handling ──

    test('open garbage bytes throws the typed engine error', () async {
      final pdf = createPdf();
      await expectLater(
        pdf.open(PdfInput(TestSource(Uint8List.fromList([1, 2, 3, 4])))),
        throwsA(isA<PdfCorrupted>()),
        reason:
            'engine failures are PdfError — never StateError, which is '
            'reserved for use-after-dispose',
      );
      await pdf.dispose();
    }, timeout: t(1));

    test('open empty bytes throws PdfCorrupted', () async {
      final pdf = createPdf();
      await expectLater(
        pdf.open(PdfInput(TestSource(Uint8List(0)))),
        throwsA(isA<PdfCorrupted>()),
        reason: 'an empty file reaches the parser and fails its header check',
      );
      await pdf.dispose();
    }, timeout: t(1));

    test('an empty first source keeps the next one at its own index', () async {
      // A transport that drops an empty source slides the second
      // document into slot 0, and the merge writes it alone.
      final pdf = createPdf();
      await expectLater(
        pdf.merge([
          PdfInput(TestSource(Uint8List(0))),
          PdfInput(TestSource(minimalPdf)),
        ], TestSink()),
        throwsA(isA<PdfCorrupted>()),
      );
      await pdf.dispose();
    }, timeout: t(1));

    test('recover after error — next op works', () async {
      final pdf = createPdf();
      try {
        await pdf.open(PdfInput(TestSource(Uint8List.fromList([0xFF, 0xFE]))));
      } catch (_) {}

      final doc = await pdf.open(PdfInput(TestSource(recoverProbePdf)));
      expect(doc.pageCount, 1);
      await doc.dispose();
      await pdf.dispose();
    }, timeout: t(1));

    // ── Instance dispose ──

    test('instance dispose actually disposes — later ops refuse', () async {
      final pdf = createPdf();
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      expect(doc.pageCount, 1);
      await pdf.dispose();
      expect(
        () => pdf.open(PdfInput(src(minimalPdf))),
        throwsA(isA<StateError>()),
        reason:
            'dispose must leave the instance provably dead, '
            'not just return without error',
      );
    }, timeout: t(1));

    test('instance double dispose is safe and stays disposed', () async {
      final pdf = createPdf();
      await pdf.dispose();
      await pdf.dispose();
      expect(
        () => pdf.open(PdfInput(src(minimalPdf))),
        throwsA(isA<StateError>()),
      );
    }, timeout: t(1));

    test('operations after instance dispose throw', () async {
      final pdf = createPdf();
      await pdf.dispose();
      expect(
        () => pdf.open(PdfInput(src(minimalPdf))),
        throwsA(isA<StateError>()),
      );
    }, timeout: t(1));

    test('instance dispose returns quickly', () async {
      final pdf = createPdf();
      await pdf.open(PdfInput(src(minimalPdf)));
      final sw = Stopwatch()..start();
      await pdf.dispose();
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
    }, timeout: t(1));

    // ── A handle disposed with, or after, its Pdf ──

    // Flutter's State.dispose() is synchronous: it calls handle.dispose() and
    // pdf.dispose() one after the other without awaiting either.
    for (final (name, handleFirst, awaited) in const [
      ('the handle then the Pdf, not awaited', true, false),
      ('the Pdf then the handle, not awaited', false, false),
      ('the handle then the Pdf, awaited', true, true),
      ('the Pdf then the handle, awaited', false, true),
    ]) {
      test('dispose $name, completes for every kind of handle', () async {
        for (final kind in ['doc', 'editor', 'builder']) {
          final pdf = createPdf();
          final source = ClosableSource(minimalPdf);
          final appended = ClosableSource(minimalPdf);
          late Future<void> Function() dispose;
          switch (kind) {
            case 'doc':
              // teardown-exempt: the test disposes it, in the order under test.
              final doc = await pdf.open(PdfInput.owning(() => source));
              dispose = doc.dispose;
            case 'editor':
              // teardown-exempt: the test disposes it, in the order under test.
              final editor = await pdf.edit(PdfInput.owning(() => source));
              await editor.appendPages(PdfInput.owning(() => appended));
              dispose = editor.dispose;
            case 'builder':
              dispose = (await pdf.build()).dispose;
          }
          if (awaited) {
            if (handleFirst) {
              await dispose();
              await pdf.dispose();
            } else {
              await pdf.dispose();
              await dispose();
            }
          } else {
            final first = handleFirst ? dispose() : pdf.dispose();
            final second = handleFirst ? pdf.dispose() : dispose();
            await Future.wait([first, second]);
          }
          expect(source.closes, kind == 'builder' ? 0 : 1, reason: kind);
          expect(appended.closes, kind == 'editor' ? 1 : 0, reason: kind);
        }
      }, timeout: t(2));
    }

    // ── A callback that calls back into its own lane ──

    group('an op that would wait behind the callback awaiting it', () {
      test('throws from a render sink factory', () async {
        final pdf = createPdf();
        final doc = await pdf.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        addTearDown(pdf.dispose);
        await expectLater(
          doc.render((target) async {
            await doc.pageInfo();
            return TestSink();
          }),
          throwsA(failedBy(isStateError)),
        );
        expect(await doc.pageInfo(), isNotEmpty, reason: 'the doc is whole');
      }, timeout: t(2));

      test('fails a save whose sink awaits its editor', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        addTearDown(pdf.dispose);
        await expectLater(
          editor.save(_CallingSink(editor.pageCount)),
          throwsA(failedBy(isStateError)),
        );
        expect(await editor.pageCount(), 1);
      }, timeout: t(2));

      test('runs on another lane, or throws where there is none', () async {
        final one = Pdf(config: const PdfConfig(concurrency: 1));
        addTearDown(one.dispose);
        final blocked = await one.open(PdfInput(src(minimalPdf)));
        addTearDown(blocked.dispose);
        await expectLater(
          blocked.render((target) async {
            await one.info(PdfInput(src(minimalPdf)));
            return TestSink();
          }),
          throwsA(failedBy(isStateError)),
        );
        final two = Pdf(config: const PdfConfig(concurrency: 2));
        addTearDown(two.dispose);
        final doc = await two.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        final pages = await doc.render((target) async {
          final info = await two.info(PdfInput(src(minimalPdf)));
          expect(info.pageCount, 1);
          return TestSink();
        });
        expect(pages, hasLength(1));
      }, timeout: t(3));

      test('throws one level down too, through another document', () async {
        final pdf = Pdf(config: const PdfConfig(concurrency: 2));
        addTearDown(pdf.dispose);
        // Both opens are in flight at once, so each gets a lane of its own.
        final [first, second] = await Future.wait([
          pdf.open(PdfInput(src(minimalPdf))),
          pdf.open(PdfInput(src(minimalPdf))),
        ]);
        await expectLater(
          first.render((_) async {
            await second.render((_) async {
              await first.pageInfo();
              return TestSink();
            });
            return TestSink();
          }),
          throwsA(failedBy(isStateError)),
        );
      }, timeout: t(5));

      test('runs once the callback and its job are over', () async {
        final pdf = createPdf();
        addTearDown(pdf.dispose);
        final doc = await pdf.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        final later = Completer<int>();
        await doc.render((target) async {
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 300), () async {
              later.complete((await doc.pageInfo()).length);
            }),
          );
          return TestSink();
        });
        expect(await later.future, 1);
      }, timeout: t(3));
    });

    // ── Doc handle dispose ──

    test('doc dispose kills the doc, not the instance', () async {
      final pdf = createPdf();
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      expect(doc.pageCount, 1);
      await doc.dispose();
      expect(
        () => doc.extractText(MemorySink()),
        throwsA(isA<StateError>()),
        reason: 'a disposed doc refuses ops',
      );
      final doc2 = await pdf.open(PdfInput(src(minimalPdf)));
      expect(doc2.pageCount, 1, reason: 'the instance survives a doc dispose');
      await doc2.dispose();
      await pdf.dispose();
    }, timeout: t(1));

    test('doc double dispose is safe and stays disposed', () async {
      final pdf = createPdf();
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      await doc.dispose();
      await doc.dispose();
      expect(() => doc.extractText(MemorySink()), throwsA(isA<StateError>()));
      await pdf.dispose();
    }, timeout: t(1));

    // ── Editor handle lifecycle ──

    test('edit then dispose on a plain source', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      expect(await editor.pageCount(), 1);
      await editor.dispose();
      await editor.dispose();
      await pdf.dispose();
    }, timeout: t(1));

    test('an owning input appended to an editor stays open until the editor '
        'is disposed', () async {
      final pdf = createPdf();
      final appended = ClosableSource(minimalPdf);
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      await editor.appendPages(PdfInput.owning(() => appended));
      expect(appended.closes, 0, reason: 'the save reads it again');
      await editor.save(TestSink());
      expect(appended.closes, 0);
      await editor.dispose();
      expect(appended.closes, 1);
      await editor.dispose();
      expect(appended.closes, 1, reason: 'dispose is idempotent');
      expect(appended.readsAfterClose, 0);
      await pdf.dispose();
    }, timeout: t(1));

    test('merge reads every owning input until its save is done', () async {
      final pdf = createPdf();
      // More than twice the least read window of 64 KiB, so the save reads the
      // appended document again after its append returned.
      final first = ClosableSource(
        await buildTextPages(pdf, count: 60, label: 'first'),
      );
      final second = ClosableSource(
        await buildTextPages(pdf, count: 60, label: 'second'),
      );
      expect(second.length, greaterThan(2 * 64 * 1024));
      final sink = TestSink();
      await pdf.merge([
        PdfInput.owning(() => first),
        PdfInput.owning(() => second),
      ], sink);
      expect(second.readsAfterClose, 0);
      expect(first.readsAfterClose, 0);
      expect([first.closes, second.closes], [1, 1]);
      final merged = await pdf.open(PdfInput(src(sink.takeBytes())));
      expect(merged.pageCount, 120);
      expect(
        await extractTextToString(merged, pages: const PdfPages.single(119)),
        contains('second page 59'),
      );
      await merged.dispose();
      await pdf.dispose();
    }, timeout: t(2));

    test('edit then dispose on an encrypted source', () async {
      final pdf = createPdf();
      final encryptor = await pdf.edit(PdfInput(src(minimalPdf)));
      final encSink = TestSink();
      await encryptor.save(
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(
            ownerPassword: 'pw',
            userPassword: 'pw',
          ),
        ),
      );
      await encryptor.dispose();
      final encrypted = encSink.takeBytes();

      final doc = await pdf.open(PdfInput(src(encrypted), password: 'pw'));
      expect(doc.encryption, isNotNull);
      await doc.dispose();

      final editor = await pdf.edit(PdfInput(src(encrypted), password: 'pw'));
      expect(await editor.pageCount(), 1);
      await editor.dispose();
      await editor.dispose();
      await pdf.dispose();
    }, timeout: t(1));

    // ── Keeping the source's encryption ──

    group('save keeps the source encryption', () {
      const printOnly = PdfPermissions(
        canPrint: true,
        canPrintHighQuality: false,
        canModify: false,
        canCopy: false,
        canAnnotate: false,
        canFillForms: false,
        canExtractForAccessibility: false,
        canAssemble: false,
      );

      Future<Uint8List> encrypted(
        Pdf pdf,
        PdfEncryptionAlgorithm algorithm,
      ) async {
        final sink = TestSink();
        await pdf.resave(
          PdfInput(src(minimalPdf)),
          sink,
          save: PdfSave.full(
            encryption: PdfEncryption.password(
              ownerPassword: 'owner-pw',
              userPassword: 'user-pw',
              algorithm: algorithm,
              permissions: printOnly,
            ),
          ),
        );
        return sink.takeBytes();
      }

      Future<Uint8List> keepSave(Pdf pdf, Uint8List source) async {
        final editor = await pdf.edit(
          PdfInput(src(source), password: 'user-pw'),
        );
        addTearDown(editor.dispose);
        await editor.setMetadata(
          (await editor.metadata()).copyWith(title: 'kept'),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        return sink.takeBytes();
      }

      // The encryption dictionary's own bytes: a reader here reports no
      // owner-versus-user authentication, so the claim that the user
      // password stays a user password is read off /O, /U and /ID.
      String entry(Uint8List pdfBytes, String pattern) {
        // bytegrep-exempt: the claim is about the encryption dictionary.
        final text = String.fromCharCodes(pdfBytes); // bytegrep-exempt
        final match = RegExp(pattern).firstMatch(text);
        expect(match, isNotNull, reason: 'no $pattern in the output');
        return match!.group(1)!;
      }

      for (final algorithm in [
        PdfEncryptionAlgorithm.aesKey256,
        PdfEncryptionAlgorithm.aesKey128,
        PdfEncryptionAlgorithm.rc4Key128,
      ]) {
        test(
          '${algorithm.name}: owner, user and permissions survive',
          () async {
            final pdf = createPdf();
            final source = await encrypted(pdf, algorithm);
            final out = await keepSave(pdf, source);

            final asUser = await pdf.open(
              PdfInput(src(out), password: 'user-pw'),
            );
            expect(asUser.encryption, isNotNull);
            expect(asUser.metadata.title, 'kept');
            final original = await pdf.open(
              PdfInput(src(source), password: 'user-pw'),
            );
            expect(
              asUser.encryption?.permissions.bits,
              original.encryption?.permissions.bits,
              reason: 'the permissions read back are the source\'s',
            );
            await original.dispose();
            await asUser.dispose();

            final asOwner = await pdf.open(
              PdfInput(src(out), password: 'owner-pw'),
            );
            expect(asOwner.metadata.title, 'kept');
            await asOwner.dispose();

            expect(
              entry(out, r'/P\s*(-?\d+)'),
              printOnly.bits.toString(),
              reason: '/P is the print-only permission word',
            );
            for (final key in ['O', 'U']) {
              final pattern = '/$key\\s*<([0-9A-Fa-f]+)>';
              expect(
                entry(out, pattern),
                entry(source, pattern),
                reason: '/$key must be the source\'s, so owner != user',
              );
            }
            const idPattern = r'/ID\s*\[\s*<([0-9A-Fa-f]+)>';
            expect(entry(out, idPattern), entry(source, idPattern));
            await pdf.dispose();
          },
          timeout: t(1),
        );
      }

      test('remove opens with no password', () async {
        final pdf = createPdf();
        final source = await encrypted(pdf, PdfEncryptionAlgorithm.aesKey256);
        final editor = await pdf.edit(
          PdfInput(src(source), password: 'user-pw'),
        );
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(encryption: PdfEncryption.remove()),
        );
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        expect(doc.encryption, isNull);
        await doc.dispose();
        await pdf.dispose();
      }, timeout: t(1));

      test('an explicit config replaces the passwords', () async {
        final pdf = createPdf();
        final source = await encrypted(pdf, PdfEncryptionAlgorithm.aesKey256);
        final editor = await pdf.edit(
          PdfInput(src(source), password: 'user-pw'),
        );
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(
            encryption: PdfEncryption.password(
              ownerPassword: 'new-owner',
              userPassword: 'new-user',
            ),
          ),
        );
        await editor.dispose();
        final out = sink.takeBytes();

        final doc = await pdf.open(PdfInput(src(out), password: 'new-user'));
        expect(doc.encryption, isNotNull);
        await doc.dispose();
        for (final old in ['user-pw', 'owner-pw']) {
          await expectLater(
            pdf.open(PdfInput(src(out), password: old)),
            throwsA(isA<PdfWrongPassword>()),
            reason: 'the old $old must not open the new file',
          );
        }
        await pdf.dispose();
      }, timeout: t(1));
    });
  });
}
