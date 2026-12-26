fn main() {
    // Android 16 KB page-size alignment (Google Play API 35+). Cargo does not
    // inherit the NDK's 16 KB default, and a link arg of a dependency's build
    // script does not reach this crate's library, so it is emitted here.
    let target = std::env::var("TARGET").unwrap_or_default();
    // Size exploration: the linker writes its map where SIZE_MAP says.
    println!("cargo:rerun-if-env-changed=SIZE_MAP");
    println!("cargo:rerun-if-env-changed=SIZE_LINK_ARGS");
    if let Ok(args) = std::env::var("SIZE_LINK_ARGS") {
        for arg in args.split(';').filter(|a| !a.is_empty()) {
            println!("cargo:rustc-link-arg={arg}");
        }
    }
    if let Ok(map) = std::env::var("SIZE_MAP") {
        if target.starts_with("wasm32") {
            println!("cargo:rustc-link-arg=-Map={map}");
        } else if target.contains("apple") {
            println!("cargo:rustc-link-arg=-Wl,-map,{map}");
        }
    }
    if target.contains("android") {
        println!("cargo:rustc-link-arg=-Wl,-z,max-page-size=16384");
        println!("cargo:rustc-link-arg=-Wl,-z,common-page-size=16384");
    }
    // A macOS dylib names itself by the path it was linked at, which is a
    // folder of the building machine. Flutter renames it when it bundles it,
    // to a longer name, so the header keeps room for that. iOS sets the same
    // through its linker environment.
    if target.ends_with("apple-darwin") {
        println!("cargo:rustc-link-arg=-Wl,-headerpad_max_install_names");
        println!("cargo:rustc-link-arg=-Wl,-install_name,@rpath/libpdf_manipulator_engine.dylib");
    }
}
