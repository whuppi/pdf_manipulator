// Tests for the shared protocol codec.
// Verifies request encoding and response decoding — the shared contract
// that both native and web bridges depend on.

import 'dart:typed_data';

import 'package:pdf_manipulator/src/types/errors.dart';
import 'package:pdf_manipulator/src/types/pdf_annotation.dart';
import 'package:pdf_manipulator/src/types/pdf_enums.dart';
import 'package:pdf_manipulator/src/types/pdf_form_field.dart';
import 'package:pdf_manipulator/src/types/pdf_image_info.dart';
import 'package:pdf_manipulator/src/types/pdf_image_policy.dart';
import 'package:pdf_manipulator/src/types/pdf_image_report.dart';
import 'package:pdf_manipulator/src/types/pdf_metadata.dart';
import 'package:pdf_manipulator/src/types/pdf_params.dart';
import 'package:pdf_manipulator/src/types/pdf_pages.dart';
import 'package:pdf_manipulator/src/types/pdf_rect.dart';
import 'package:pdf_manipulator/src/types/pdf_redaction_overlay.dart';
import 'package:pdf_manipulator/src/types/pdf_render.dart';
import 'package:pdf_manipulator/src/types/pdf_signature.dart';
import 'package:pdf_manipulator/src/types/pdf_sanitize_category.dart';
import 'package:pdf_manipulator/src/types/pdf_unredacted_part.dart';
import 'package:pdf_manipulator/src/bridge/protocol/codec.dart';
import 'package:test/test.dart';

void main() {
  group('decodePageInfos', () {
    test('parses complete page list', () {
      final pages = decodePageInfos({
        'pages': [
          {
            'index': 0,
            'x': 0.0,
            'y': 0.0,
            'width': 612.0,
            'height': 792.0,
            'rotation': 'r0',
          },
          {
            'index': 1,
            'x': 0.0,
            'y': 0.0,
            'width': 612.0,
            'height': 792.0,
            'rotation': 'r90',
          },
          {
            'index': 2,
            'x': 0.0,
            'y': 0.0,
            'width': 842.0,
            'height': 595.0,
            'rotation': 'r0',
          },
        ],
      });
      expect(pages, hasLength(3));
      expect(pages[1].rotation, PdfRotation.r90);
      expect(pages[2].width, 842.0);
    });

    test('refuses a rotation that is not a wire name', () {
      expect(
        () => decodePageInfos({
          'pages': [
            {
              'index': 0,
              'x': 0.0,
              'y': 0.0,
              'width': 612.0,
              'height': 792.0,
              'rotation': 'r45',
            },
          ],
        }),
        throwsA(isA<PdfEngineFailed>()),
      );
    });

    test('handles missing pages key', () {
      final pages = decodePageInfos(<String, Object?>{});
      expect(pages, isEmpty);
    });
  });

  group('decodePageImages', () {
    test('parses name, bounds and transform', () {
      final images = decodePageImages({
        'images': [
          {
            'name': 'Im1',
            'x': 72.0,
            'y': 500.0,
            'width': 128.0,
            'height': 96.0,
            'a': 128.0,
            'b': 0.0,
            'c': 0.0,
            'd': 96.0,
            'e': 72.0,
            'f': 500.0,
          },
        ],
      });
      expect(images, hasLength(1));
      expect(images.single.name, 'Im1');
      expect(images.single.bounds.width, 128.0);
      expect(images.single.transform.d, 96.0);
      expect(images.single.transform.isAxisAligned, isTrue);
    });

    test('handles missing images key', () {
      expect(decodePageImages({}), isEmpty);
    });
  });

  group('encodeImagePolicy', () {
    test('omits null resolutions and carries every knob', () {
      final args = encodeImagePolicy(PdfImagePolicy.lossless);
      expect(args.containsKey('colorPpi'), isFalse);
      expect(args.containsKey('grayPpi'), isFalse);
      expect(args.containsKey('monoPpi'), isFalse);
      expect(args['allowLossy'], isFalse);
      expect(args['jpegQuality'], 75);
      expect(args['minPixels'], 32);
      expect(args['minSavings'], 0);
      expect(args['chroma'], 'auto');
      expect(args['recompressJpeg'], isFalse);
      final screen = encodeImagePolicy(PdfImagePolicy.screen);
      expect(screen['minSavings'], 0.10);
      expect(encodeImagePolicy(PdfImagePolicy.print)['chroma'], 'full');
      expect(screen['colorPpi'], 72);
      expect(screen['monoPpi'], 300);
      expect(screen['downsampleThreshold'], 1.5);
      expect(screen['convertCmykToRgb'], isTrue);
      expect(screen['recompressJpeg'], isTrue);
    });
  });

  group('decodeImageReport', () {
    Map<String, Object?> row({String action = 'kept', String reason = ''}) => {
      'objectId': 7,
      'encoding': 'jpeg',
      'color': 'cmyk',
      'indexed': false,
      'bits': 8,
      'width': 64,
      'height': 64,
      'softMask': true,
      'uses': 2,
      'ppiMin': 288.0,
      'action': action,
      'keepReason': reason,
      'bytesBefore': 1000,
      'bytesAfter': 400,
      'widthAfter': 16,
      'heightAfter': 16,
    };

    test('parses a row and the report sums', () {
      final report = decodeImageReport({
        'images': [row(action: 'downsampled'), row(reason: 'withinResolution')],
      });
      expect(report.images, hasLength(2));
      final first = report.images.first;
      expect(first.objectId, 7);
      expect(first.encoding, PdfImageEncoding.jpeg);
      expect(first.color, PdfImageColor.cmyk);
      expect(first.hasSoftMask, isTrue);
      expect(first.minPpi, 288.0);
      expect(first.action, PdfImageAction.downsampled);
      expect(first.keepReason, isNull);
      expect(first.widthAfter, 16);
      expect(
        report.images.last.keepReason,
        PdfImageKeepReason.withinResolution,
      );
      expect(report.changed, 1);
      expect(report.bytesBefore, 2000);
      expect(report.bytesAfter, 800);
    });

    test('a negative ppi means no placement', () {
      final r = row()..['ppiMin'] = -1.0;
      expect(
        decodeImageReport({
          'images': [r],
        }).images.single.minPpi,
        isNull,
      );
    });

    test('an unknown wire name is a typed error', () {
      expect(
        () => decodeImageReport({
          'images': [row(action: 'vanished')],
        }),
        throwsA(isA<PdfEngineFailed>()),
      );
    });

    test('missing key yields an empty report', () {
      expect(decodeImageReport({}).images, isEmpty);
    });
  });

  group('decodeEncryptionAlgorithm', () {
    test('parses known algorithms', () {
      expect(decodeEncryptionAlgorithm(1), PdfEncryptionAlgorithm.rc4Key40);
      expect(decodeEncryptionAlgorithm(4), PdfEncryptionAlgorithm.aesKey256);
      expect(decodeEncryptionAlgorithm(0), isNull);
      expect(decodeEncryptionAlgorithm(99), isNull);
    });
  });

  group('decodePermissions', () {
    test('reads the /P word at its spec bit positions', () {
      final perms = decodePermissions(-1);
      expect(perms.canPrint, isTrue);
      expect(perms.canCopy, isTrue);
      expect(perms.canPrintHighQuality, isTrue);
      expect(perms.canAssemble, isTrue);
    });

    test('decodes what bits encodes, flag by flag', () {
      const cases = [
        PdfPermissions(canPrint: true, canCopy: false),
        PdfPermissions(canPrint: false, canCopy: true, canFillForms: true),
        PdfPermissions(
          canPrintHighQuality: true,
          canAssemble: true,
          canExtractForAccessibility: false,
        ),
      ];
      for (final p in cases) {
        final back = decodePermissions(p.bits);
        expect(
          [
            back.canPrint,
            back.canPrintHighQuality,
            back.canModify,
            back.canCopy,
            back.canAnnotate,
            back.canFillForms,
            back.canExtractForAccessibility,
            back.canAssemble,
          ],
          [
            p.canPrint,
            p.canPrintHighQuality,
            p.canModify,
            p.canCopy,
            p.canAnnotate,
            p.canFillForms,
            p.canExtractForAccessibility,
            p.canAssemble,
          ],
        );
      }
    });

    test('zero bits means all false', () {
      final perms = decodePermissions(0);
      expect(perms.canPrint, isFalse);
      expect(perms.canCopy, isFalse);
    });
  });

  group('decodeSearchResults', () {
    test('parses hits', () {
      final results = decodeSearchResults({
        'truncated': true,
        'hits': [
          {
            'page': 0,
            'text': 'hello',
            'x': 72.0,
            'y': 700.0,
            'width': 50.0,
            'height': 12.0,
            'rects': [
              {'x': 72.0, 'y': 700.0, 'width': 50.0, 'height': 12.0},
            ],
          },
        ],
      });
      expect(results.isTruncated, isTrue);
      expect(results.hits, hasLength(1));
      expect(results.hits[0].text, 'hello');
      expect(results.hits[0].bounds.x, 72.0);
      expect(results.hits[0].rects, [results.hits[0].bounds]);
    });

    test('handles empty', () {
      expect(decodeSearchResults({'truncated': false}).hits, isEmpty);
    });
  });

  group('decodeSignatures', () {
    test('parses signature list', () {
      final sigs = decodeSignatures({
        'signatures': [
          {
            'status': 'valid',
            'updatesAfterSigning': 'none',
            'permittedUpdates': 'formFilling',
            'signedSizeBytes': 42,
            'digest': 'sha256',
            'signerName': 'Alice',
            'statedName': 'Alice A.',
            'reason': 'Approval',
            'signingTime': 0,
            'certSha256': 'ab',
            'certSubject': 'CN=Alice',
            'certIssuer': 'CN=Root',
            'certSerial': '01',
            'certNotBefore': 0,
            'certNotAfter': 60,
          },
        ],
      });
      expect(sigs, [
        PdfSignatureInfo(
          status: PdfSignatureStatus.valid,
          updatesAfterSigning: PdfUpdatesAfterSigning.none,
          permittedUpdates: PdfUpdatesAfterSigning.formFilling,
          signedSizeBytes: 42,
          digest: PdfSignatureDigest.sha256,
          signerName: 'Alice',
          statedName: 'Alice A.',
          reason: 'Approval',
          signingTime: DateTime.utc(1970),
          certificate: PdfCertificateInfo(
            sha256Fingerprint: 'ab',
            subject: 'CN=Alice',
            issuer: 'CN=Root',
            serialNumber: '01',
            notBefore: DateTime.utc(1970),
            notAfter: DateTime.utc(1970, 1, 1, 0, 1),
          ),
        ),
      ]);
    });

    test('absent keys stay null', () {
      final sigs = decodeSignatures({
        'signatures': [
          {'status': 'notChecked', 'updatesAfterSigning': 'other'},
        ],
      });
      expect(sigs, const [
        PdfSignatureInfo(
          status: PdfSignatureStatus.notChecked,
          updatesAfterSigning: PdfUpdatesAfterSigning.other,
        ),
      ]);
    });
  });

  group('decodeVerifySignatures', () {
    test('no status is an unsigned document', () {
      expect(decodeVerifySignatures({}), isNull);
    });

    test('every status the engine sends is read', () {
      for (final status in PdfDocumentSignatureStatus.values) {
        expect(decodeVerifySignatures({'status': status.wire}), status);
      }
    });
  });

  group('decodeValidationResult', () {
    test('parses compliant', () {
      final r = decodeValidationResult({
        'compliant': true,
        'errors': 0,
        'warnings': 2,
      });
      expect(r.isCompliant, isTrue);
      expect(r.warningCount, 2);
    });
  });

  group('decodeRenderFrame', () {
    test('a header carries the page descriptor and the format', () {
      final frame = decodeRenderFrame({
        'kind': 'header',
        'page': 3,
        'width': 800,
        'height': 600,
        'format': 'rgba',
      });
      expect(frame, isA<ChunkHeader<PdfRenderTarget>>());
      expect(
        (frame as ChunkHeader<PdfRenderTarget>).item,
        const PdfRenderTarget(page: 3, width: 800, height: 600),
      );
    });

    test('a data frame carries its bytes', () {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final frame = decodeRenderFrame({'kind': 'data', 'data': bytes});
      expect(frame, isA<ChunkData<PdfRenderTarget>>());
      expect((frame as ChunkData<PdfRenderTarget>).bytes, [1, 2, 3]);
    });

    test('an end frame carries what the page learned while it was drawn', () {
      final frame = decodeRenderFrame({
        'kind': 'end',
        'fontNames': ['Arial', 'Garamond'],
        'fontDrawnWith': ['Liberation Sans', ''],
      });
      expect(frame, isA<ChunkEnd<PdfRenderTarget>>());
      final page = finishRenderedPage(
        const PdfRenderTarget(page: 3, width: 800, height: 600),
        (frame as ChunkEnd<PdfRenderTarget>).fields,
      );
      expect(page.substitutedFonts, const [
        PdfSubstitutedFont(requested: 'Arial', drawnWith: 'Liberation Sans'),
        PdfSubstitutedFont(requested: 'Garamond'),
      ]);
      expect(page.substitutedFonts.last.isMissing, isTrue);
    });

    test('an end frame that names fonts unevenly is an engine error', () {
      final frame =
          decodeRenderFrame({
                'kind': 'end',
                'fontNames': ['Arial'],
                'fontDrawnWith': <String>[],
              })
              as ChunkEnd<PdfRenderTarget>;
      expect(
        () => finishRenderedPage(
          const PdfRenderTarget(page: 0, width: 1, height: 1),
          frame.fields,
        ),
        throwsA(isA<PdfEngineFailed>()),
      );
    });

    test('an unknown kind or format is an engine error, never a guess', () {
      expect(
        () => decodeRenderFrame({'kind': 'tile'}),
        throwsA(isA<PdfEngineFailed>()),
      );
      expect(
        () => decodeRenderFrame({
          'kind': 'header',
          'page': 0,
          'width': 1,
          'height': 1,
          'format': 'jpeg',
        }),
        throwsA(isA<PdfEngineFailed>()),
      );
    });
  });

  group('decodeImageFrame', () {
    test('a header carries the image descriptor', () {
      final frame = decodeImageFrame({
        'kind': 'header',
        'page': 2,
        'index': 1,
        'width': 100,
        'height': 200,
        'bitsPerComponent': 8,
        'encoding': 'jpeg',
        'color': 'rgb',
      });
      expect(frame, isA<ChunkHeader<PdfImageInfo>>());
      expect(
        (frame as ChunkHeader<PdfImageInfo>).item,
        const PdfImageInfo(
          page: 2,
          index: 1,
          width: 100,
          height: 200,
          bitsPerComponent: 8,
          encoding: PdfImageEncoding.jpeg,
          color: PdfImageColor.rgb,
        ),
      );
    });

    test('data and end frames are the same as a render has', () {
      final bytes = Uint8List.fromList([9, 8]);
      expect(
        decodeImageFrame({'kind': 'data', 'data': bytes}),
        isA<ChunkData<PdfImageInfo>>(),
      );
      expect(decodeImageFrame({'kind': 'end'}), isA<ChunkEnd<PdfImageInfo>>());
    });

    test('an unknown encoding or colour is an engine error', () {
      expect(
        () => decodeImageFrame({
          'kind': 'header',
          'page': 0,
          'index': 0,
          'width': 1,
          'height': 1,
          'bitsPerComponent': 8,
          'encoding': 'tiff',
          'color': 'rgb',
        }),
        throwsA(isA<PdfEngineFailed>()),
      );
    });
  });

  group('decodeEditorMetadata', () {
    test('parses all fields', () {
      final m = decodeEditorMetadata({
        'pageCount': 5,
        'version': '1.4',
        'title': 'My Doc',
        'author': 'DC',
        'subject': 'Sub',
        'keywords': 'kw',
      });
      expect(m.pageCount, 5);
      expect(m.metadata.title, 'My Doc');
      expect(m.metadata.creator, isNull, reason: 'an absent field is null');
    });
  });

  group('decodePageInfos boxes', () {
    test('the crop box is null when the page has none', () {
      final pages = decodePageInfos({
        'pages': [
          {
            'index': 0,
            'x': 0.0,
            'y': 0.0,
            'width': 612.0,
            'height': 792.0,
            'hasCrop': false,
          },
        ],
      });
      expect(pages.single.mediaBox.width, 612.0);
      expect(pages.single.cropBox, isNull);
    });

    test('parses both boxes when the page has a crop box', () {
      final pages = decodePageInfos({
        'pages': [
          {
            'index': 0,
            'x': 0.0,
            'y': 0.0,
            'width': 612.0,
            'height': 792.0,
            'hasCrop': true,
            'cropX': 72.0,
            'cropY': 72.0,
            'cropWidth': 468.0,
            'cropHeight': 648.0,
          },
        ],
      });
      expect(
        pages.single.cropBox,
        const PdfRect(x: 72, y: 72, width: 468, height: 648),
      );
    });
  });

  group('encodePages', () {
    test('every page is a flag, any other scope a list', () {
      expect(encodePages(const PdfPages.all()), {'pagesAll': true});
      expect(encodePages(const PdfPages.single(2)), {
        'pages': [2],
      });
      expect(encodePages(PdfPages.list([3, 1])), {
        'pages': [1, 3],
      });
      expect(encodePages(const PdfPages.range(1, 4)), {
        'pages': [1, 2, 3],
      });
    });
  });

  group('encodeRedactionOverlay', () {
    test('a fill carries its colour and none carries nothing else', () {
      expect(
        encodeRedactionOverlay(const PdfRedactionOverlay.fill(PdfColor.red)),
        {'overlay': 'fill', 'r': 1.0, 'g': 0.0, 'b': 0.0},
      );
      expect(encodeRedactionOverlay(const PdfRedactionOverlay.none()), {
        'overlay': 'none',
      });
    });
  });

  group('encodeMetadataArgs', () {
    test('a null field is left out', () {
      expect(encodeMetadataArgs(const PdfMetadata(title: 'T')), {'title': 'T'});
    });
  });

  group('decodeSanitizeReport', () {
    test('counts every category asked for, and no other', () {
      final r = decodeSanitizeReport(
        {PdfSanitizeCategory.scripts, PdfSanitizeCategory.webLinks},
        {'scripts': 3, 'metadata': 9},
      );
      expect(r.removedCounts, {
        PdfSanitizeCategory.scripts: 3,
        PdfSanitizeCategory.webLinks: 0,
      });
      expect(r.removedCount, 3);
    });
  });

  group('decodeRedactionReport', () {
    test('parses every count and every place that holds text', () {
      final r = decodeRedactionReport({
        'regions': 1,
        'removedGlyphCount': 2,
        'changedImageCount': 3,
        'removedImageCount': 4,
        'changedPathCount': 5,
        'copiedSharedObjectCount': 6,
        'unredactedParts': ['bookmarks', 'hiddenPages'],
      });
      expect(r.regionCount, 1);
      expect(r.removedGlyphCount, 2);
      expect(r.changedImageCount, 3);
      expect(r.removedImageCount, 4);
      expect(r.changedPathCount, 5);
      expect(r.copiedSharedObjectCount, 6);
      expect(r.unredactedParts, {
        PdfUnredactedPart.bookmarks,
        PdfUnredactedPart.hiddenPages,
      });
    });
  });

  group('decodeFormFields', () {
    test('parses a text field, a checkbox and bounds/property keys', () {
      final fields = decodeFormFields({
        'fields': [
          {
            'name': 'city',
            'type': 'text',
            'valueKind': 'text',
            'text': 'Berlin',
            'checked': false,
            'choices': <String>[],
            'tooltip': 'Your city',
            'hasBounds': true,
            'x': 1.0,
            'y': 2.0,
            'width': 3.0,
            'height': 4.0,
            'maxLength': 12,
            'alignment': 'center',
            'readOnly': true,
            'required': false,
          },
          {
            'name': 'ok',
            'type': 'checkbox',
            'valueKind': 'checked',
            'text': '',
            'checked': true,
            'choices': <String>[],
            'tooltip': '',
            'hasBounds': false,
            'x': 0.0,
            'y': 0.0,
            'width': 0.0,
            'height': 0.0,
            'maxLength': -1,
            'alignment': '',
            'readOnly': false,
            'required': false,
          },
        ],
      });
      expect(fields, hasLength(2));

      final city = fields[0];
      expect(city.name, 'city');
      expect(city.kind, PdfFormFieldKind.textField);
      expect((city.value as PdfTextValue).text, 'Berlin');
      expect(city.tooltip, 'Your city');
      expect(city.bounds?.x, 1.0);
      expect(city.bounds?.y, 2.0);
      expect(city.bounds?.width, 3.0);
      expect(city.bounds?.height, 4.0);
      expect(city.maxLength, 12);
      expect(city.alignment, PdfAlignment.center);
      expect(city.isReadOnly, isTrue);

      final ok = fields[1];
      expect(ok.kind, PdfFormFieldKind.checkbox);
      expect((ok.value as PdfCheckedValue).isChecked, isTrue);
      expect(ok.tooltip, isNull, reason: 'an empty tooltip decodes to null');
      expect(ok.bounds, isNull);
      expect(ok.maxLength, isNull, reason: '-1 on the wire decodes to null');
      expect(ok.alignment, isNull);
    });
  });

  group('decodeXfaInfo', () {
    test('null when the document has no XFA', () {
      expect(decodeXfaInfo({'has': false}), isNull);
    });

    test('parses counts and types, mapping -1 to null', () {
      final info = decodeXfaInfo({
        'has': true,
        'fieldCount': 2,
        'pageCount': -1,
        'fieldTypes': ['Checkbox', 'Text'],
      });
      expect(info, isNotNull);
      expect(info!.fieldCount, 2);
      expect(info.pageCount, isNull, reason: '-1 on the wire decodes to null');
      expect(info.fieldTypes, ['Checkbox', 'Text']);
    });
  });

  group('decodeAttachments', () {
    test('parses metadata, mapping the absent markers to null', () {
      final files = decodeAttachments({
        'attachments': [
          {
            'name': 'notes.txt',
            'size': 11,
            'description': 'Meeting notes',
            'mimeType': 'text/plain',
          },
          {'name': 'bare.bin', 'size': -1, 'description': '', 'mimeType': ''},
        ],
      });
      expect(files, hasLength(2));
      expect(files[0].name, 'notes.txt');
      expect(files[0].sizeBytes, 11);
      expect(files[0].description, 'Meeting notes');
      expect(files[0].mimeType, 'text/plain');
      expect(
        files[1].sizeBytes,
        isNull,
        reason: '-1 on the wire decodes to null',
      );
      expect(files[1].description, isNull);
      expect(files[1].mimeType, isNull);
    });
  });

  group('decodeAnnotations', () {
    test('parses a row with a rect and all strings', () {
      final rows = decodeAnnotations({
        'annotations': [
          {
            'subtype': 'Stamp',
            'hasRect': true,
            'x': 50.0,
            'y': 650.0,
            'width': 200.0,
            'height': 60.0,
            'contents': 'Approved',
            'author': 'Alice',
            'fieldName': 'sig1',
          },
        ],
      });
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(row.subtype, PdfAnnotationSubtype.stamp);
      expect(row.subtypeName, 'Stamp');
      expect(row.bounds, isNotNull);
      expect(row.bounds!.x, 50.0);
      expect(row.bounds!.y, 650.0);
      expect(row.bounds!.width, 200.0);
      expect(row.bounds!.height, 60.0);
      expect(row.contents, 'Approved');
      expect(row.author, 'Alice');
      expect(row.fieldName, 'sig1');
    });

    test('hasRect false and empty strings decode to null fields', () {
      final rows = decodeAnnotations({
        'annotations': [
          {
            'subtype': 'Link',
            'hasRect': false,
            'x': 0.0,
            'y': 0.0,
            'width': 0.0,
            'height': 0.0,
            'contents': '',
            'author': '',
            'fieldName': '',
          },
        ],
      });
      final row = rows.single;
      expect(row.subtype, PdfAnnotationSubtype.link);
      expect(row.bounds, isNull);
      expect(row.contents, isNull);
      expect(row.author, isNull);
      expect(row.fieldName, isNull);
    });

    test('maps "3D" to threeD, "Foo" and "" to unknown', () {
      final rows = decodeAnnotations({
        'annotations': [
          {'subtype': '3D', 'hasRect': false},
          {'subtype': 'Foo', 'hasRect': false},
          {'subtype': '', 'hasRect': false},
        ],
      });
      expect(rows[0].subtype, PdfAnnotationSubtype.threeD);
      expect(rows[1].subtype, PdfAnnotationSubtype.unknown);
      expect(rows[2].subtype, PdfAnnotationSubtype.unknown);
    });
  });

  // ════════════════════════════════════════════════════
  // HELPERS
  // ════════════════════════════════════════════════════

  group('helpers', () {
    test('resolvePageIndices all', () {
      expect(resolvePageIndices(const PdfPages.all(), 3), [0, 1, 2]);
    });

    test('resolvePageIndices range', () {
      expect(resolvePageIndices(const PdfPages.range(2, 5), 10), [2, 3, 4]);
    });

    test('encodeRegions', () {
      final r = encodeRegions([const PdfRect(x: 1, y: 2, width: 3, height: 4)]);
      expect(r, [1.0, 2.0, 3.0, 4.0]);
    });

    test('encodeColorArgs', () {
      final args = encodeColorArgs(const PdfColor(0.1, 0.2, 0.3));
      expect(args, {'r': 0.1, 'g': 0.2, 'b': 0.3});
    });

    test('encodeFormFieldFlags ORs the selected bits', () {
      final flags = encodeFormFieldFlags({
        PdfFormFieldFlag.readOnly,
        PdfFormFieldFlag.required,
      });
      expect(flags, 1 | 2);
    });

    test('encodeFormFieldFlags empty set is zero', () {
      expect(encodeFormFieldFlags(const {}), 0);
    });

    test('encodeWatermarkArgs includes style + position + layer', () {
      final args = encodeWatermarkArgs(
        'DRAFT',
        const PdfWatermarkStyle(),
        const PdfWatermarkPosition.center(),
        PdfWatermarkLayer.foreground,
      );
      expect(args['text'], 'DRAFT');
      expect(args['opacity'], 0.3);
      expect(args['fontSize'], 48);
      expect(args['rotation'], 45);
      expect(args['layer'], 'foreground');
      expect(args['posType'], 0);
    });

    test('encodeWatermarkArgs corner position includes corner + margins', () {
      final args = encodeWatermarkArgs(
        'X',
        const PdfWatermarkStyle(),
        const PdfWatermarkPosition.corner(
          PdfCorner.topRight,
          marginX: 10,
          marginY: 15,
        ),
        PdfWatermarkLayer.background,
      );
      expect(args['posType'], 1);
      expect(args['corner'], 'topRight');
      expect(args['marginX'], 10);
      expect(args['marginY'], 15);
      expect(args['layer'], 'background');
    });

    test('encodeWatermarkArgs tiled position includes columns + rows', () {
      final args = encodeWatermarkArgs(
        'T',
        const PdfWatermarkStyle(),
        const PdfWatermarkPosition.tiled(columns: 5, rows: 6),
        PdfWatermarkLayer.foreground,
      );
      expect(args['posType'], 2);
      expect(args['columns'], 5);
      expect(args['rows'], 6);
    });

    test('encodeWatermarkArgs exact position includes coordinates', () {
      final args = encodeWatermarkArgs(
        'E',
        const PdfWatermarkStyle(),
        const PdfWatermarkPosition.exact(
          PdfRect(x: 10, y: 20, width: 300, height: 50),
        ),
        PdfWatermarkLayer.foreground,
      );
      expect(args['posType'], 3);
      expect(args['posX'], 10);
      expect(args['posY'], 20);
      expect(args['posW'], 300);
      expect(args['posH'], 50);
    });
  });
}
