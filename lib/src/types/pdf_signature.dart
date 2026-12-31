import 'package:meta/meta.dart';
import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// What the check of one signature found.
///
/// A later release may add a status: give a switch over this a `default`.
enum PdfSignatureStatus implements PdfWire {
  /// The covered bytes are the signed ones and the certificate's key verifies
  /// them. A valid signature does not mean the signer is trusted, the
  /// certificate is unrevoked, or the hash is strong; see
  /// [PdfSignatureInfo.digest]. It also stays valid when something was
  /// appended after it, [PdfUpdatesAfterSigning.other] included: see
  /// [PdfSignatureInfo.updatesAfterSigning].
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
  /// Every signature verifies, and after each one the file holds at most later
  /// signatures and validation data, or at most what that signature permits.
  valid('valid'),

  /// Every signature verifies, but after one of them the file holds more than
  /// that: the pages may not be the pages that signer signed.
  changedAfterSigning('changedAfterSigning'),

  /// At least one signature is invalid.
  invalid('invalid'),

  /// None is invalid, and at least one could not be checked.
  notChecked('notChecked');

  const PdfDocumentSignatureStatus(this.wire);

  @override
  final String wire;
}

/// What was appended to the file after the revision a signature covers, from
/// least to most.
///
/// A value means "this and everything above it in the list, and nothing else".
/// The engine decides it by a list of the updates it allows, so
/// [other] is also what it answers for an update it does not know.
///
/// A later release may add values that tell more updates apart: give a switch
/// over this a `default`.
enum PdfUpdatesAfterSigning implements PdfWire {
  /// Nothing: the signature covers the whole file.
  none('none'),

  /// Only validation data: a document security store (`/DSS`) or a document
  /// time-stamp.
  validationData('validationData'),

  /// Later signatures, each with its field and its appearance, drawn on a page
  /// or not. A drawn one can cover what the page showed.
  signatures('signatures'),

  /// Form field values, with what a viewer redraws for them. 7.0.0 reports such
  /// a change as [other]; this value is returned from a later release.
  formFilling('formFilling'),

  /// Annotations added, changed or removed. 7.0.0 reports such a change as
  /// [other]; this value is returned from a later release.
  annotations('annotations'),

  /// Something not recognized as one of the kinds above, so the pages may not
  /// be the pages signed.
  other('other');

  const PdfUpdatesAfterSigning(this.wire);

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
    required this.updatesAfterSigning,
    this.permittedUpdates,
    this.signedSizeBytes,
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

  /// What was appended to the file after the revision this signature covers.
  /// [PdfUpdatesAfterSigning.other] when that cannot be told: a signature that
  /// is not laid out as signed, or a file whose cross-reference table had to be
  /// rebuilt.
  final PdfUpdatesAfterSigning updatesAfterSigning;

  /// The most the signer permits after this signature (its DocMDP level), or
  /// null when it sets no limit.
  final PdfUpdatesAfterSigning? permittedUpdates;

  /// Size in bytes of the revision this signature covers: the first
  /// [signedSizeBytes] bytes of the file are the document as signed. Null when
  /// that cannot be told.
  final int? signedSizeBytes;

  /// Whether the signature covers the whole file: nothing was appended after
  /// it.
  bool get coversWholeDocument =>
      updatesAfterSigning == PdfUpdatesAfterSigning.none;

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
      other.updatesAfterSigning == updatesAfterSigning &&
      other.permittedUpdates == permittedUpdates &&
      other.signedSizeBytes == signedSizeBytes &&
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
    updatesAfterSigning,
    permittedUpdates,
    signedSizeBytes,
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
      'updatesAfterSigning: ${updatesAfterSigning.name}, '
      'permittedUpdates: ${permittedUpdates?.name}, '
      'signedSizeBytes: $signedSizeBytes, digest: ${digest?.name}, '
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
