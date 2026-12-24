fn main() {
    // Android 16 KB page-size alignment (Google Play API 35+). Cargo does not
    // inherit the NDK's 16 KB default, and a link arg of a dependency's build
    // script does not reach this crate's library, so it is emitted here.
    let target = std::env::var("TARGET").unwrap_or_default();
    if target.contains("android") {
        println!("cargo:rustc-link-arg=-Wl,-z,max-page-size=16384");
        println!("cargo:rustc-link-arg=-Wl,-z,common-page-size=16384");
    }
}
