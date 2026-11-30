//! A TrueType font with the character map a simple font needs.
//!
//! A subset of a face carries no `cmap`, and a simple PDF font reads its
//! glyphs from one: a Macintosh Roman subtable that maps each code byte to a
//! glyph id.

use crate::host::font_subset::truetype::{checksum, tables};

const CHECKSUM_TARGET: u32 = 0xB1B0_AFBA;

/// A cmap table with one Macintosh Roman (1,0) format 0 subtable: byte `code` → `glyphs[code]`.
pub(crate) fn mac_cmap(glyphs: &[u8; 256]) -> Vec<u8> {
    let mut out = Vec::with_capacity(274);
    out.extend_from_slice(&0u16.to_be_bytes()); // version
    out.extend_from_slice(&1u16.to_be_bytes()); // number of subtables
    out.extend_from_slice(&1u16.to_be_bytes()); // platform: Macintosh
    out.extend_from_slice(&0u16.to_be_bytes()); // encoding: Roman
    out.extend_from_slice(&12u32.to_be_bytes()); // offset of the subtable
    out.extend_from_slice(&0u16.to_be_bytes()); // format 0
    out.extend_from_slice(&262u16.to_be_bytes()); // length of the subtable
    out.extend_from_slice(&0u16.to_be_bytes()); // language
    out.extend_from_slice(glyphs);
    out
}

/// `font` with its cmap table replaced by `cmap` (added when it has none).
pub(crate) fn with_cmap(font: &[u8], cmap: &[u8]) -> Option<Vec<u8>> {
    let mut parts: Vec<([u8; 4], Vec<u8>)> = Vec::new();
    for table in tables(font)? {
        if &table.tag != b"cmap" {
            parts.push((table.tag, font[table.offset..table.offset + table.length].to_vec()));
        }
    }
    parts.push((*b"cmap", cmap.to_vec()));
    parts.sort_by_key(|(tag, _)| *tag);
    let head_at = parts.iter().position(|(tag, _)| tag == b"head")?;
    if parts[head_at].1.len() < 12 {
        return None;
    }
    parts[head_at].1[8..12].fill(0);

    let count = parts.len();
    let entry_selector = usize::BITS - 1 - count.leading_zeros();
    let search_range = 16usize << entry_selector;
    let mut out = font[..4].to_vec();
    out.extend_from_slice(&(count as u16).to_be_bytes());
    out.extend_from_slice(&(search_range as u16).to_be_bytes());
    out.extend_from_slice(&(entry_selector as u16).to_be_bytes());
    out.extend_from_slice(&((count * 16 - search_range) as u16).to_be_bytes());
    out.resize(12 + 16 * count, 0);

    let mut head_offset = 0usize;
    for (i, (tag, bytes)) in parts.iter().enumerate() {
        while out.len() % 4 != 0 {
            out.push(0);
        }
        let offset = out.len();
        if tag == b"head" {
            head_offset = offset;
        }
        let at = 12 + 16 * i;
        out[at..at + 4].copy_from_slice(tag);
        out[at + 4..at + 8].copy_from_slice(&checksum(bytes).to_be_bytes());
        out[at + 8..at + 12].copy_from_slice(&(offset as u32).to_be_bytes());
        out[at + 12..at + 16].copy_from_slice(&(bytes.len() as u32).to_be_bytes());
        out.extend_from_slice(bytes);
    }
    while out.len() % 4 != 0 {
        out.push(0);
    }
    let adjustment = CHECKSUM_TARGET.wrapping_sub(checksum(&out));
    out[head_offset + 8..head_offset + 12].copy_from_slice(&adjustment.to_be_bytes());
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SANS: &[u8] = include_bytes!("../../compliance/fonts/LiberationSans-Regular.ttf");

    fn subset_of_sans() -> Vec<u8> {
        let used = std::collections::BTreeSet::from([36u16, 37, 38]);
        crate::fonts::subset_font_bytes(SANS, 0, &used).unwrap().0
    }

    #[test]
    fn mac_cmap_maps_each_byte() {
        let mut glyphs = [0u8; 256];
        for (code, glyph) in glyphs.iter_mut().enumerate() {
            *glyph = (code as u8).wrapping_mul(3);
        }
        let table = mac_cmap(&glyphs);
        assert_eq!(table.len(), 274);
        let cmap = ttf_parser::cmap::Table::parse(&table).unwrap();
        let subtables: Vec<_> = cmap.subtables.into_iter().collect();
        assert_eq!(subtables.len(), 1);
        let sub = &subtables[0];
        assert_eq!(sub.platform_id, ttf_parser::PlatformId::Macintosh);
        assert_eq!(sub.encoding_id, 0);
        for code in 0u32..256 {
            let want = u16::from((code as u8).wrapping_mul(3));
            let got = sub.glyph_index(code);
            // glyph 0 is "no glyph" to the parser
            assert_eq!(got.map_or(0, |g| g.0), want, "code {code}");
        }
    }

    #[test]
    fn with_cmap_gives_a_font_with_one_cmap_and_a_valid_checksum() {
        let subset = subset_of_sans();
        let mut glyphs = [0u8; 256];
        glyphs[65] = 1;
        glyphs[66] = 2;
        let font = with_cmap(&subset, &mac_cmap(&glyphs)).unwrap();
        assert_eq!(checksum(&font), CHECKSUM_TARGET);
        let face = ttf_parser::Face::parse(&font, 0).unwrap();
        let cmap = face.tables().cmap.unwrap();
        assert_eq!(cmap.subtables.into_iter().count(), 1);
        let table_tags: Vec<_> = tables(&font).unwrap().iter().map(|t| t.tag).collect();
        assert_eq!(table_tags.iter().filter(|t| *t == b"cmap").count(), 1);
        let mut sorted = table_tags.clone();
        sorted.sort();
        assert_eq!(table_tags, sorted);
        // the face's own cmap, when it has one, is replaced
        let again = with_cmap(&font, &mac_cmap(&glyphs)).unwrap();
        assert_eq!(again, font);
    }
}
