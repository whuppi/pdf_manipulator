//! The colour profile a conversion writes into the output intent.

use crate::compliance::PdfAConverter;

/// The profile is the sRGB v2 profile of saucecontrol/Compact-ICC-Profiles,
/// whose copyright tag says CC0, and not a profile that carries another
/// licence. It is a whole, valid profile: the header size field equals the
/// length, the signature is `acsp`, the device space is RGB, and the tag table
/// holds the tags a display profile needs. No Dart battery can observe this: no
/// Dart read returns the bytes of the profile a converted file carries.
#[test]
fn the_output_intent_profile_is_the_cc0_srgb_profile() {
    let profile = PdfAConverter::get_srgb_icc_profile();
    assert_eq!(profile.len(), 736);
    assert_eq!(u32::from_be_bytes(profile[0..4].try_into().unwrap()) as usize, profile.len());
    assert_eq!(&profile[8..12], &[2, 0x10, 0, 0], "ICC version 2.1");
    assert_eq!(&profile[12..16], b"mntr");
    assert_eq!(&profile[16..20], b"RGB ");
    assert_eq!(&profile[20..24], b"XYZ ");
    assert_eq!(&profile[36..40], b"acsp");

    let count = u32::from_be_bytes(profile[128..132].try_into().unwrap()) as usize;
    let mut tags = std::collections::HashMap::new();
    for i in 0..count {
        let entry = &profile[132 + 12 * i..144 + 12 * i];
        let offset = u32::from_be_bytes(entry[4..8].try_into().unwrap()) as usize;
        let size = u32::from_be_bytes(entry[8..12].try_into().unwrap()) as usize;
        assert!(offset + size <= profile.len(), "a tag runs past the end of the profile");
        tags.insert(&entry[0..4], &profile[offset..offset + size]);
    }
    for tag in [b"desc", b"cprt", b"wtpt", b"rXYZ", b"gXYZ", b"bXYZ", b"rTRC", b"gTRC", b"bTRC"] {
        assert!(tags.contains_key(&tag[..]), "missing tag {}", String::from_utf8_lossy(tag));
    }
    assert_eq!(&tags[&b"cprt"[..]][8..], b"CC0\0");
}
