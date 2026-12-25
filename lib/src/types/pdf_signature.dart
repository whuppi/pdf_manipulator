import 'package:meta/meta.dart';
import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// What the check of one signature found.
///
/// A later release may add a status: give a switch over this a `default`.
enum PdfSignatureStatus implements PdfWire {
  /// The covered bytes are the signed ones and the certificate's key verifies
  /// them. A valid signature does not mean the signer is trusted, the
  /// certificate is unrevoked, or the hash is strong; see
  /// [PdfSignatureInfo.digest].
  valid('valid'),

  /// The covered bytes or the signature are not what was signed, or the
  /// signature is not laid out as ISO 32000-1 asks: the `/ByteRange` gap holds
  /// exactly the `/Contents` string.
  invalid('invalid'),

  /// The engine cannot check this algorithm or format, such as a document
  /// timestamp. It says nothing about the file either way.
  notChecked('notChecked');

  const PdfSignatureStatus(this.wire);

  @override
  final String wire;
}

/// What the signatures of a document say about the file as it is now.
///
/// A later release may add a status: give a switch over this a `default`.
enum PdfDocumentSignatureStatus implements PdfWire {
  /// Every signature is [PdfSignatureStatus.valid] and one of them covers the
  /// whole file.
  valid('valid'),

  /// Every signature is valid, but bytes were appended after the newest one,
  /// so the pages shown may not be the pages signed. An honest update reports
  /// this too: a long-term validation store (`/DSS`) added after signing is an
  /// update like any other.
  changedAfterSigning('changedAfterSigning'),

  /// At least one signature is invalid.
  invalid('invalid'),

  /// None is invalid, and at least one could not be checked.
  notChecked('notChecked');

  const PdfDocumentSignatureStatus(this.wire);

  @override
  final String wire;
}

/// The hash a signature used.
///
/// A later release may add an algorithm: give a switch over this a `default`.
enum PdfSignatureDigest implements PdfWire {
  /// SHA-1 is broken for collisions: two different files can be made with one
  /// SHA-1 hash, so a valid signature that used it does not prove which of
  /// them was signed.
  sha1('sha1'),

  /// SHA-256.
  sha256('sha256'),

  /// SHA-384.
  sha384('sha384'),

  /// SHA-512.
  sha512('sha512'),

  /// An algorithm the engine does not check, such as MD5.
  other('other');

  const PdfSignatureDigest(this.wire);

  @override
  final String wire;
}

/// Information about a digital signature in a PDF.
@immutable
final class PdfSignatureInfo {
  /// Creates signature info.
  const PdfSignatureInfo({
    required this.status,
    required this.coversWholeDocument,
    this.digest,
    this.signerName,
    this.statedName,
    this.signingTime,
    this.reason,
    this.location,
    this.certificate,
  });

  /// What the check of this signature found.
  final PdfSignatureStatus status;

  /// Whether the signed ranges are the whole file but the signature's own
  /// `/Contents` string. False for an earlier signature of a file signed
  /// twice, and for a file changed after signing.
  final bool coversWholeDocument;

  /// The hash the signature used; null when the signature cannot be read.
  /// See [PdfSignatureDigest.sha1].
  final PdfSignatureDigest? digest;

  /// The signer's name from the certificate; null unless [status] is
  /// [PdfSignatureStatus.valid].
  final String? signerName;

  /// The name the file states. Not verified: anybody can write it.
  final String? statedName;

  /// The signing time the file states. No timestamp is verified.
  final DateTime? signingTime;

  /// The reason the file states, null when it states none.
  final String? reason;

  /// The location the file states, null when it states none.
  final String? location;

  /// The certificate whose key was checked; null when the signature holds
  /// none that can be read.
  final PdfCertificateInfo? certificate;

  @override
  bool operator ==(Object other) =>
      other is PdfSignatureInfo &&
      other.status == status &&
      other.coversWholeDocument == coversWholeDocument &&
      other.digest == digest &&
      other.signerName == signerName &&
      other.statedName == statedName &&
      other.signingTime == signingTime &&
      other.reason == reason &&
      other.location == location &&
      other.certificate == certificate;

  @override
  int get hashCode => Object.hash(
    status,
    coversWholeDocument,
    digest,
    signerName,
    statedName,
    signingTime,
    reason,
    location,
    certificate,
  );

  @override
  String toString() =>
      'PdfSignatureInfo(status: ${status.name}, '
      'coversWholeDocument: $coversWholeDocument, digest: ${digest?.name}, '
      'signerName: $signerName, statedName: $statedName, '
      'signingTime: $signingTime, reason: $reason, location: $location, '
      'certificate: $certificate)';
}

/// X.509 certificate information, as the certificate states it. Nothing here
/// says the certificate is trusted or unrevoked.
@immutable
final class PdfCertificateInfo {
  /// Creates certificate info.
  const PdfCertificateInfo({
    required this.sha256Fingerprint,
    this.subject,
    this.issuer,
    this.serialNumber,
    this.notBefore,
    this.notAfter,
  });

  /// SHA-256 of the certificate's DER, as lower-case hex: compare it to pin a
  /// signer you trust.
  final String sha256Fingerprint;

  /// Certificate subject (CN/O/OU).
  final String? subject;

  /// Certificate issuer.
  final String? issuer;

  /// Serial number, as hex.
  final String? serialNumber;

  /// Validity start date.
  final DateTime? notBefore;

  /// Validity end date.
  final DateTime? notAfter;

  @override
  bool operator ==(Object other) =>
      other is PdfCertificateInfo &&
      other.sha256Fingerprint == sha256Fingerprint &&
      other.subject == subject &&
      other.issuer == issuer &&
      other.serialNumber == serialNumber &&
      other.notBefore == notBefore &&
      other.notAfter == notAfter;

  @override
  int get hashCode => Object.hash(
    sha256Fingerprint,
    subject,
    issuer,
    serialNumber,
    notBefore,
    notAfter,
  );

  @override
  String toString() =>
      'PdfCertificateInfo(subject: $subject, issuer: $issuer, '
      'serialNumber: $serialNumber, notBefore: $notBefore, '
      'notAfter: $notAfter, sha256Fingerprint: $sha256Fingerprint)';
}
