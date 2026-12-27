use pe_toolchain::asm::assemble;
use pe_toolchain::hex::read_hex;
use std::fs;
use std::path::PathBuf;

/// Every committed .hex must be what its .s assembles to.
fn check_images(dir: &str) {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join(dir);
    let mut checked = 0usize;
    for entry in fs::read_dir(&dir).expect("image directory") {
        let src = entry.expect("entry").path();
        if src.extension().is_none_or(|e| e != "s") {
            continue;
        }
        let text = fs::read_to_string(&src).expect("source");
        let img = assemble(&text).unwrap_or_else(|e| panic!("{}: {e}", src.display()));
        let hex_path = src.with_extension("hex");
        // Combined images are built from several sources and have no single .s.
        if !hex_path.exists() {
            continue;
        }
        let hex = read_hex(&hex_path).expect("hex");
        assert_eq!(hex[..], img.words[..], "{}", src.display());
        checked += 1;
    }
    assert!(checked > 0, "no images in {}", dir.display());
}

#[test]
fn regression_images_match_sources() {
    check_images("test/regressions");
}

#[test]
fn program_images_match_sources() {
    check_images("programs");
}
