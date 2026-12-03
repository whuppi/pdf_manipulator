//! Reading order of a page whose text is only form-field values, in boxes
//! that stand side by side.
//!
//! The row-aware sort reads a page line by line across its width, so two
//! multi-line boxes (the options of two list boxes) that share their rows are
//! woven together line by line. A reader takes the left box to its end first,
//! and goes on down the same column before it crosses to the next one.
//!
//! Only a page whose every span is a field value is read this way. A page
//! with text of its own has two multi-line blocks side by side as a table
//! too, whose rows the engine's readers keep, and the geometry of the two
//! cannot tell them apart.

use crate::layout::TextSpan;

/// The sequence number the first field value of a page carries: the spans an
/// annotation supplies sort after the spans the page draws, and none of those
/// reaches it.
pub(crate) const WIDGET_SEQUENCE_BASE: usize = 1_000_000;

/// A page with more blocks than this is a table or a form grid, whose rows
/// the row-aware sort reads correctly.
const MAX_BLOCKS: usize = 400;

/// Spans each span is tested against when blocks are joined, in reading order.
const JOIN_WINDOW: usize = 40;

struct Block {
    x0: f32,
    x1: f32,
    /// The upper edge: the largest y of the block, the page's y runs up.
    y_hi: f32,
    y_lo: f32,
    members: Vec<usize>,
}

/// The spans of `spans` in column order, or `None` when the page holds a span
/// that is not a field value, or has no two multi-line blocks side by side
/// (the caller's order then stands).
///
/// A block is a run of spans that touch: neighbours on one line with a gap
/// under one line height, or lines stacked over each other with a gap under
/// one and a half line heights. Two blocks are side by side when their x
/// ranges are apart, they share more than three line heights of y, and each
/// is wider than two line heights, which leaves out a rail of page numbers
/// beside a block of text.
pub(crate) fn order(spans: &[TextSpan]) -> Option<Vec<TextSpan>> {
    let n = spans.len();
    if n < 4 || spans.iter().any(|s| s.sequence < WIDGET_SEQUENCE_BASE) {
        return None;
    }
    let hi = |s: &TextSpan| s.bbox.bottom();
    let lo = |s: &TextSpan| s.bbox.top();
    let mut heights: Vec<f32> = spans
        .iter()
        .map(|s| (hi(s) - lo(s)).abs())
        .filter(|h| h.is_finite() && *h > 0.0)
        .collect();
    if heights.is_empty() {
        return None;
    }
    heights.sort_by(|a, b| a.total_cmp(b));
    let line = heights[heights.len() / 2].max(1.0);

    let mut reading: Vec<usize> = (0..n).collect();
    reading.sort_by(|&a, &b| {
        hi(&spans[b])
            .total_cmp(&hi(&spans[a]))
            .then_with(|| spans[a].bbox.left().total_cmp(&spans[b].bbox.left()))
    });
    let mut parent: Vec<usize> = (0..n).collect();
    fn find(parent: &mut [usize], mut x: usize) -> usize {
        while parent[x] != x {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        x
    }
    for (p, &i) in reading.iter().enumerate() {
        let a = &spans[i];
        for &j in reading.iter().skip(p + 1).take(JOIN_WINDOW) {
            let b = &spans[j];
            let dy_centers = ((hi(a) + lo(a)) - (hi(b) + lo(b))).abs() * 0.5;
            let joined = if dy_centers < line * 0.5 {
                let gap = a.bbox.left().max(b.bbox.left()) - a.bbox.right().min(b.bbox.right());
                gap < line
            } else {
                let x_overlap =
                    (a.bbox.right().min(b.bbox.right()) - a.bbox.left().max(b.bbox.left())).max(0.0);
                let near = (lo(a) - hi(b)).abs().min((lo(b) - hi(a)).abs());
                x_overlap > line * 0.3 && near < line * 1.5
            };
            if joined {
                let (ra, rb) = (find(&mut parent, i), find(&mut parent, j));
                if ra != rb {
                    parent[ra] = rb;
                }
            }
        }
    }

    let mut groups: std::collections::BTreeMap<usize, Vec<usize>> = Default::default();
    for i in 0..n {
        let root = find(&mut parent, i);
        groups.entry(root).or_default().push(i);
    }
    if groups.len() < 2 || groups.len() > MAX_BLOCKS {
        return None;
    }
    let blocks: Vec<Block> = groups
        .into_values()
        .map(|members| {
            let mut b = Block {
                x0: f32::MAX,
                x1: f32::MIN,
                y_hi: f32::MIN,
                y_lo: f32::MAX,
                members,
            };
            for &i in &b.members {
                let s = &spans[i];
                b.x0 = b.x0.min(s.bbox.left());
                b.x1 = b.x1.max(s.bbox.right());
                b.y_hi = b.y_hi.max(hi(s));
                b.y_lo = b.y_lo.min(lo(s));
            }
            b
        })
        .collect();

    let y_shared = |a: &Block, b: &Block| a.y_hi.min(b.y_hi) - a.y_lo.max(b.y_lo);
    let apart = |a: &Block, b: &Block| a.x1 <= b.x0 || b.x1 <= a.x0;
    let side_by_side = blocks.iter().enumerate().any(|(i, a)| {
        blocks.iter().skip(i + 1).any(|b| {
            apart(a, b)
                && y_shared(a, b) > line * 3.0
                && a.x1 - a.x0 > line * 2.0
                && b.x1 - b.x0 > line * 2.0
        })
    });
    if !side_by_side {
        return None;
    }

    // A block precedes the ones stacked under it, and the ones to its right
    // that share its rows.
    let before = |a: &Block, b: &Block| -> bool {
        let x_overlap = a.x1.min(b.x1) - a.x0.max(b.x0);
        if x_overlap > line * 0.3 && a.y_hi > b.y_hi && a.y_lo > b.y_lo {
            return true;
        }
        a.x1 <= b.x0 && y_shared(a, b) > line * 0.5
    };
    let nb = blocks.len();
    let mut successors: Vec<Vec<usize>> = vec![Vec::new(); nb];
    let mut indegree = vec![0usize; nb];
    for a in 0..nb {
        for b in 0..nb {
            if a != b && before(&blocks[a], &blocks[b]) {
                successors[a].push(b);
                indegree[b] += 1;
            }
        }
    }
    let reading_rank = |a: usize, b: usize| {
        blocks[b]
            .y_hi
            .total_cmp(&blocks[a].y_hi)
            .then_with(|| blocks[a].x0.total_cmp(&blocks[b].x0))
    };
    let mut ready: Vec<usize> = (0..nb).filter(|&i| indegree[i] == 0).collect();
    let mut emitted = vec![false; nb];
    let mut result: Vec<usize> = Vec::with_capacity(nb);
    let mut last: Option<usize> = None;
    while !ready.is_empty() {
        // The block that goes on down the column just read comes first; with
        // none, the top-left block that is ready.
        let under = |c: &usize| {
            last.is_some_and(|l| {
                blocks[*c].x1.min(blocks[l].x1) - blocks[*c].x0.max(blocks[l].x0) > line * 0.3
                    && blocks[*c].y_hi < blocks[l].y_lo + line * 0.5
            })
        };
        let pick = ready
            .iter()
            .copied()
            .filter(|c| under(c))
            .min_by(|&a, &b| reading_rank(a, b))
            .or_else(|| ready.iter().copied().min_by(|&a, &b| reading_rank(a, b)))?;
        ready.retain(|&c| c != pick);
        if emitted[pick] {
            continue;
        }
        emitted[pick] = true;
        result.push(pick);
        last = Some(pick);
        for &s in &successors[pick] {
            indegree[s] -= 1;
            if indegree[s] == 0 {
                ready.push(s);
            }
        }
    }
    if result.len() != nb {
        return None;
    }

    let mut out = Vec::with_capacity(n);
    for bi in result {
        let mut members = blocks[bi].members.clone();
        members.sort_by(|&a, &b| {
            hi(&spans[b])
                .total_cmp(&hi(&spans[a]))
                .then_with(|| spans[a].bbox.left().total_cmp(&spans[b].bbox.left()))
        });
        out.extend(members.into_iter().map(|i| spans[i].clone()));
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geometry::Rect;

    fn span(text: &str, x: f32, y: f32, w: f32) -> TextSpan {
        TextSpan {
            text: text.to_string(),
            bbox: Rect::new(x, y, w, 11.1),
            font_size: 12.0,
            sequence: WIDGET_SEQUENCE_BASE,
            ..TextSpan::default()
        }
    }

    fn texts(spans: &[TextSpan]) -> Vec<&str> {
        spans.iter().map(|s| s.text.as_str()).collect()
    }

    #[test]
    fn spans_drawn_by_the_page_keep_their_rows() {
        let mut spans = four_boxes();
        spans[3].sequence = 7;
        assert!(order(&spans).is_none());
    }

    /// A page of four boxes: a one-line box on the left, below it a
    /// four-line box on the left and one beside it on the right, and a
    /// one-line box under the left one. The right box is not between the
    /// left boxes in a reader's order.
    fn four_boxes() -> Vec<TextSpan> {
        let mut spans = vec![span("combo", 22.0, 254.0, 30.0)];
        for (k, word) in ["l1", "l2", "l3", "l4"].iter().enumerate() {
            spans.push(span(word, 22.0, 214.0 - 13.2 * k as f32, 30.0));
        }
        for (k, word) in ["m1", "m2", "m3", "m4"].iter().enumerate() {
            spans.push(span(word, 152.0, 214.0 - 13.2 * k as f32, 30.0));
        }
        spans.push(span("free", 22.0, 104.0, 30.0));
        spans
    }

    #[test]
    fn side_by_side_blocks_read_column_by_column() {
        let ordered = order(&four_boxes()).expect("two multi-line blocks stand side by side");
        assert_eq!(
            texts(&ordered),
            ["combo", "l1", "l2", "l3", "l4", "free", "m1", "m2", "m3", "m4"]
        );
    }

    #[test]
    fn single_line_pairs_keep_their_rows() {
        let spans = vec![
            span("name", 22.0, 200.0, 30.0),
            span("Ada", 152.0, 200.0, 30.0),
            span("city", 22.0, 180.0, 30.0),
            span("Rome", 152.0, 180.0, 30.0),
        ];
        assert!(order(&spans).is_none());
    }

    #[test]
    fn a_narrow_rail_beside_a_block_keeps_its_rows() {
        let mut spans = Vec::new();
        for k in 0..5 {
            spans.push(span("chapter title", 22.0, 214.0 - 13.2 * k as f32, 120.0));
            spans.push(span("1", 152.0, 214.0 - 13.2 * k as f32, 6.0));
        }
        assert!(order(&spans).is_none());
    }

    #[test]
    fn one_column_has_no_order_to_change() {
        let spans: Vec<TextSpan> = (0..6)
            .map(|k| span("line", 22.0, 214.0 - 13.2 * k as f32, 120.0))
            .collect();
        assert!(order(&spans).is_none());
    }
}
