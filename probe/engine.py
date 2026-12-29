"""Gives the engine two voices: its panic message, and a refused allocation."""

import pathlib

SRC = pathlib.Path("vendor/pdf_oxide/src")


def swap(name, old, new, count=1):
    p = SRC / name
    t = p.read_text()
    assert t.count(old) == count, (name, old, t.count(old))
    p.write_text(t.replace(old, new))


WASM = '#[cfg(all(target_arch = "wasm32", feature = "wasm"))]'

(SRC / "host/probe_hooks.rs").write_text(
    """//! A one-off probe: what failed, said before the trap.
use wasm_bindgen::prelude::wasm_bindgen;

#[wasm_bindgen]
extern "C" {
    #[wasm_bindgen(js_namespace = self, js_name = probeSay)]
    fn probe_say(s: &str);
    #[wasm_bindgen(js_namespace = self, js_name = probeAlloc)]
    fn probe_alloc(size: u32, pages: u32, grown: i32);
}

pub(crate) fn install() {
    std::panic::set_hook(Box::new(|info| probe_say(&info.to_string())));
}

/// The allocator gave nothing for `size` bytes: how large the memory is, and
/// whether it would still grow by as much. No allocation is made to say it.
pub(crate) fn refused(size: usize) {
    let pages = core::arch::wasm32::memory_size(0);
    let grown = core::arch::wasm32::memory_grow(0, size.div_ceil(65536));
    probe_alloc(size as u32, pages as u32, if grown == usize::MAX { -1 } else { 1 });
}

/// Provokes each report once: 1 a panic, 2 allocations until one is refused.
#[wasm_bindgen]
pub fn probe_provoke(kind: u32) {
    install();
    if kind == 1 {
        panic!("probe panic");
    }
    for _ in 0..16 {
        // SAFETY: a non-zero size and a power-of-two alignment; never read.
        let layout = unsafe { std::alloc::Layout::from_size_align_unchecked(1 << 30, 8) };
        // SAFETY: the layout has a non-zero size.
        if std::hint::black_box(unsafe { std::alloc::alloc(layout) }).is_null() {
            return;
        }
    }
}
"""
)
swap("host/mod.rs", "pub mod engine_state;\n", f"pub mod engine_state;\n{WASM}\npub(crate) mod probe_hooks;\n")
swap(
    "host/engine_state.rs",
    "    pub fn new() -> Self {\n        let caches = Box::new(EngineCaches::new());\n",
    f"    pub fn new() -> Self {{\n        {WASM}\n        crate::host::probe_hooks::install();\n        let caches = Box::new(EngineCaches::new());\n",
)
for call, size in (
    ("let p = System.alloc(layout);\n", "layout.size()"),
    ("let p = System.alloc_zeroed(layout);\n", "layout.size()"),
    ("let q = System.realloc(p, layout, new_size);\n", "new_size"),
):
    got = call.split()[1]
    swap(
        "host/heap.rs",
        "        " + call,
        "        " + call + f"        {WASM}\n        if {got}.is_null() {{\n            crate::host::probe_hooks::refused({size});\n        }}\n",
    )
