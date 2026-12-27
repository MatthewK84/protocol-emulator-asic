use pe_toolchain::cosim::replay;
use pe_toolchain::coverage::Coverage;
use pe_toolchain::fuzz::{generate, LOAD};

#[test]
fn a_case_depends_only_on_seed_and_index() {
    let a = generate(7, 41);
    let b = generate(7, 41);
    assert_eq!(a.image, b.image);
    assert_eq!(a.stim.as_slice(), b.stim.as_slice());
    assert_ne!(a.image, generate(8, 41).image);
    assert_ne!(a.image, generate(7, 42).image);
}

#[test]
fn every_case_starts_with_one_load_during_reset() {
    let mut index = 0u64;
    while index < 50 {
        let case = generate(3, index);
        let stim = case.stim.as_slice();
        assert_eq!(stim.iter().filter(|w| *w & LOAD != 0).count(), 1);
        assert!(stim[0] & LOAD != 0);
        assert!(stim[..4].iter().all(|w| (w >> 16) & 3 != 3));
        index += 1;
    }
}

#[test]
fn a_malformed_trace_is_an_error_not_a_pass() {
    let image = [[0u16; 256]];
    let mut cov = Coverage::new();
    assert!(replay("1 2 3".as_bytes(), &image, &mut cov).is_err());
    assert!(replay("0 0 | 0 0".as_bytes(), &image, &mut cov).is_err());
}
