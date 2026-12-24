use pe_toolchain::asm::assemble;
use pe_toolchain::check::check_image;
use pe_toolchain::disasm::disasm;
use pe_toolchain::isa::*;
use pe_toolchain::sim::Machine;

#[test]
fn encodings_match_header() {
    assert_eq!(encode(OP_NOP, 0).unwrap(), 0x0000);
    assert_eq!(encode(OP_SET, 1 << 8).unwrap(), 0x0900);
    assert_eq!(encode(OP_HALT, 0).unwrap(), 0x8800);
    assert_eq!(ID_MAGIC, 0xD2C2);
}

#[test]
fn assemble_uart_snippet() {
    let src = "\
        ldi wdl, 16\n\
        oe p0, 1\n\
        set p0, 1\n\
        halt\n";
    let img = assemble(src).expect("assemble");
    assert_eq!(
        img.words[0],
        encode(OP_LDI, (REG_WDL as u16) << 8 | 16).unwrap()
    );
    assert_eq!(disasm(img.words[3]), "halt");
    let rep = check_image(&img.words, img.used);
    assert_eq!(rep.nerr, 0);
}

#[test]
fn sim_delay_and_halt() {
    let src = "ldi acc, 7\ndelay 3\nhalt\n";
    let img = assemble(src).unwrap();
    let mut m = Machine::new(img.words);
    m.start(1);
    let _ = m.run(32).unwrap();
    assert!(m.lane[0].halted);
    assert_eq!(m.lane[0].regs[0], 7);
}

#[test]
fn reject_illegal_opcode() {
    let mut words = [0u16; IMEM_WORDS];
    words[0] = 0xF800;
    let rep = check_image(&words, 1);
    assert!(rep.nerr > 0);
}
