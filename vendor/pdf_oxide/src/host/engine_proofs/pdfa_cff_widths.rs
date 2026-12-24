//! The width the font dictionary gives for a glyph of a CID-keyed CFF font
//! program is checked against the width the program gives (ISO 19005-2,
//! 6.2.11.5), the same as for the other kinds of font program.

use super::support::{open_editor_from_bytes, pdf_from_objects, stream_object};
use crate::cancel::CancelCheck;
use crate::host::pdfa_graphics::check;

/// A CFF number operand, for 0 to 1131.
fn number(n: u16) -> Vec<u8> {
    match n {
        0..=107 => vec![(n + 139) as u8],
        _ => {
            let n = n - 108;
            vec![((n >> 8) + 247) as u8, (n & 0xFF) as u8]
        },
    }
}

/// An INDEX with one-byte offsets.
fn index(items: &[Vec<u8>]) -> Vec<u8> {
    let mut out = (items.len() as u16).to_be_bytes().to_vec();
    out.extend([1, 1]);
    let mut end = 1;
    for item in items {
        end += item.len();
        out.push(end as u8);
    }
    for item in items {
        out.extend(item);
    }
    out
}

/// A DICT operand that always takes five bytes, so the size of a DICT does not
/// depend on where what it points to lands.
fn offset(n: usize) -> Vec<u8> {
    [&[29u8][..], &(n as u32).to_be_bytes()].concat()
}

/// A CID-keyed CFF program of four glyphs and two Font DICTs. Glyphs 0 and 1
/// are drawn with the Private DICT of Font DICT 0, whose default width is 500
/// and nominal width 100, glyphs 2 and 3 with Font DICT 1 (700 and 200). The
/// charstring of glyph 1 gives 50 and the one of glyph 3 gives 30, so the
/// widths are 500, 150, 700 and 230.
fn cid_keyed_cff() -> Vec<u8> {
    let private = |default: u16, nominal: u16| [number(default), vec![20], number(nominal), vec![21]].concat();
    let private_0 = private(500, 100);
    let private_1 = private(700, 200);
    let endchar = 14u8;
    let char_strings = index(&[vec![endchar], [number(50), vec![endchar]].concat(), vec![endchar], [number(30), vec![endchar]].concat()]);
    // Format 0 charset: the CIDs of glyphs 1 to 3.
    let charset = vec![0, 0, 1, 0, 2, 0, 3];
    // Format 0 FDSelect.
    let fd_select = vec![0, 0, 0, 1, 1];
    let top_dict = |charset: usize, fd_select: usize, char_strings: usize, fd_array: usize| {
        let mut dict = [number(0), number(0), number(0), vec![12, 30]].concat(); // ROS
        dict.extend([offset(charset), vec![15]].concat());
        dict.extend([offset(char_strings), vec![17]].concat());
        dict.extend([offset(fd_array), vec![12, 36]].concat());
        dict.extend([offset(fd_select), vec![12, 37]].concat());
        dict
    };
    let font_dict = |private_len: usize, private_at: usize| [number(private_len as u16), offset(private_at), vec![18]].concat();

    let top_dict_index_len = 2 + 1 + 2 + top_dict(0, 0, 0, 0).len();
    let fd_array_len = 2 + 1 + 3 + 2 * font_dict(0, 0).len();
    // Header, Name INDEX, Top DICT INDEX, then the empty String and Global Subr INDEXes.
    let charset_at = 4 + 2 + top_dict_index_len + 2 + 2;
    let fd_select_at = charset_at + charset.len();
    let char_strings_at = fd_select_at + fd_select.len();
    let fd_array_at = char_strings_at + char_strings.len();
    let private_0_at = fd_array_at + fd_array_len;
    let private_1_at = private_0_at + private_0.len();

    let mut cff = vec![1, 0, 4, 0, 0, 0];
    cff.extend(index(&[top_dict(charset_at, fd_select_at, char_strings_at, fd_array_at)]));
    cff.extend([0, 0, 0, 0]);
    cff.extend(charset);
    cff.extend(fd_select);
    cff.extend(char_strings);
    cff.extend(index(&[font_dict(private_0.len(), private_0_at), font_dict(private_1.len(), private_1_at)]));
    cff.extend(&private_0);
    cff.extend(&private_1);
    cff
}

/// A page that shows the glyphs 1, 2 and 3 of `cid_keyed_cff` in a Type 0 font,
/// the dictionary giving `widths` for them.
fn document(widths: [u16; 3]) -> Vec<u8> {
    let [w1, w2, w3] = widths;
    pdf_from_objects(&[
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n".to_vec(),
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n".to_vec(),
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>\nendobj\n".to_vec(),
        stream_object(4, "", b"BT /F1 12 Tf 20 100 Td <000100020003> Tj ET"),
        b"5 0 obj\n<< /Type /Font /Subtype /Type0 /BaseFont /ABCDEF+Probe /Encoding /Identity-H /DescendantFonts [6 0 R] >>\nendobj\n".to_vec(),
        format!(
            "6 0 obj\n<< /Type /Font /Subtype /CIDFontType0 /BaseFont /ABCDEF+Probe \
             /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> \
             /FontDescriptor 7 0 R /DW 1000 /W [1 [{w1} {w2} {w3}]] >>\nendobj\n"
        )
        .into_bytes(),
        b"7 0 obj\n<< /Type /FontDescriptor /FontName /ABCDEF+Probe /Flags 4 /FontBBox [0 0 1000 1000] \
          /ItalicAngle 0 /Ascent 800 /Descent -200 /CapHeight 700 /StemV 80 /FontFile3 8 0 R >>\nendobj\n"
            .to_vec(),
        stream_object(8, "/Subtype /CIDFontType0C", &cid_keyed_cff()),
    ])
}

fn width_issues(widths: [u16; 3]) -> Vec<String> {
    let mut editor = open_editor_from_bytes(&document(widths), "pdfa_cff_widths");
    let issues = check(editor.source_mut(), &CancelCheck::none(), false).unwrap();
    issues.into_iter().filter(|issue| issue.clause == "6.2.11.5").map(|issue| issue.message).collect()
}

/// Widths that agree with the program (150 from the nominal width of Font DICT
/// 0, 700 from the default width of Font DICT 1, 230 from the nominal width of
/// Font DICT 1) are not reported. No Dart battery builds a CID-keyed CFF
/// program by hand with two Font DICTs whose Private DICTs differ, which is
/// what tells the right Private DICT from the wrong one.
#[test]
fn widths_that_agree_with_a_cid_keyed_cff_program_are_not_reported() {
    assert_eq!(width_issues([150, 700, 230]), Vec::<String>::new());
}

/// A width that differs from the program's by more than the tolerance is
/// reported, whichever Font DICT the glyph is drawn with. No Dart battery
/// builds a CID-keyed CFF program by hand with two Font DICTs whose Private
/// DICTs differ, which is what tells the right Private DICT from the wrong one.
#[test]
fn a_width_that_differs_from_a_cid_keyed_cff_program_is_reported() {
    let messages = width_issues([150, 500, 232]);
    assert_eq!(messages.len(), 2, "{messages:?}");
    assert!(messages[0].contains("The width 500 of the code 2") && messages[0].contains("is not the width 700"), "{}", messages[0]);
    assert!(messages[1].contains("The width 232 of the code 3") && messages[1].contains("is not the width 230"), "{}", messages[1]);
}
