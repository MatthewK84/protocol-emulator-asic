/** What the page says about each block and protocol. Numbers from recordings are not here. */

export const SOURCE = "https://github.com/MatthewK84/protocol-emulator-asic/blob/main";

/** @typedef {{about: string[], files: string[], checks: string[]}} BlockFacts */

const LANE_CHECKS = [
  "Proved: every wait has a hard limit, an illegal instruction always halts the lane, and a paused lane changes nothing. Three planted bugs in the lane all break the proof.",
  "Two other models of the lane, in Hardcaml and Rust, agree with it on every clock of every program.",
];
const LANE_FILES = ["pe_lane.v", "pe_decode.v", "pe_alu.v", "pe_regfile.v", "pe_edge_sync.v", "pe_watchdog.v"];

/** @type {Record<string, BlockFacts>} */
export const BLOCKS = {
  lane0: {
    about: [
      "A small processor that runs one 16-bit instruction on every clock and drives four pins. It never waits for the other lane.",
      "Two lanes let one side send while the other receives, or one side forward while the other checks.",
    ],
    files: LANE_FILES,
    checks: LANE_CHECKS,
  },
  lane1: {
    about: [
      "The same design as lane 0, with its own program and its own four pins.",
      "The lanes signal each other through four trigger lines. The frame guard uses one of them to stop a bad order.",
    ],
    files: LANE_FILES,
    checks: LANE_CHECKS,
  },
  crc: {
    about: ["Each lane has a CRC engine that takes one bit per clock. Any polynomial up to 32 bits works, so CAN, USB, and Ethernet all use the same hardware."],
    files: ["pe_crc.v"],
    checks: [
      "Proved to match long division for every width, polynomial, starting value, and bit stream.",
      "Known answers for CRC-5, 15, 16, and 32 are read from the pins, also on the finished netlist.",
    ],
  },
  fifo: {
    about: [
      "Two packet buffers, one for each direction. Each holds 1,537 bytes, which is more than a whole Ethernet frame, in three memories.",
      "The host can fill a buffer slowly, and the lane can empty it at wire speed.",
    ],
    files: ["pe_fifo.v", "pe_pktbuf.v"],
    checks: [
      "Proved: every byte that goes in comes out once, unchanged and in order, at any fill level.",
      "A 1,514-byte frame crosses from one lane to the other at 10 Mbps with no wrong bit.",
    ],
  },
  host: {
    about: ["Loads programs and moves data over SPI. It also holds the four trigger lines and a counter that measures delay from pin to pin."],
    files: ["host_loader.v", "pe_core.v", "pe_trig.v", "pe_latmon.v", "project.v"],
    checks: [
      "Proved: only a complete and legal command does anything, and errors stay visible until they are read.",
      "The fuzzer sends unknown commands, short frames, and commands that break off in the middle of a byte.",
    ],
  },
  sram: {
    about: ["Two memories of 256 instructions, one for each lane. To support another protocol, the host writes another program here."],
    files: ["pe_imem.v", "sram_bb.v"],
    checks: ["Proved: each lane always runs the instruction stored at its own address."],
  },
  other: {
    about: ["The clock tree and cells that tie wires to a fixed level. The tools added these. The gray area between the blocks is empty filler."],
    files: [],
    checks: ["The Tiny Tapeout precheck and the layout-versus-schematic comparison both pass."],
  },
};

/** `start` is the clock where the recording opens, past a long preamble. `device` is a real part that answered. */
/** @typedef {{rate: string, netlist: boolean, note: string, start?: number, device?: string}} ProtocolFacts */

/** Keyed by the program name in evidence.json. @type {Record<string, ProtocolFacts>} */
export const PROTOCOLS = {
  uart_tx: { rate: "3.75 Mbit/s", netlist: true, note: "One byte, 8N1. The rate is set by one number in the program." },
  spi_mode0: { rate: "4.6 MHz", netlist: true, note: "MOSI is wired back to MISO, so the chip reads its own byte." },
  spi_mode1: { rate: "4.6 MHz", netlist: true, note: "MOSI is wired back to MISO, so the chip reads its own byte." },
  spi_mode2: { rate: "4.6 MHz", netlist: true, note: "MOSI is wired back to MISO, so the chip reads its own byte." },
  spi_mode3: { rate: "4.6 MHz", netlist: true, note: "MOSI is wired back to MISO, so the chip reads its own byte." },
  usb_ls: { rate: "1.5 Mbit/s", netlist: true, note: "A SETUP data packet and an ACK. The second lane receives both." },
  jtag_idcode: { rate: "1.71 MHz", netlist: true, note: "Lane 0 is the debugger and lane 1 is the chip under test." },
  i2c_regs: { rate: "400 kHz", netlist: true, device: "Audio chip", note: "Writes two bytes to a memory chip, then reads three back." },
  spi_target: { rate: "up to 2 MHz", netlist: true, note: "The chip pretends to be a flash memory and answers an identity request." },
  swd: { rate: "about 2 MHz", netlist: true, note: "Wakes a debug port, reads its identity, and powers it up." },
  ps2_keyboard: { rate: "12.5 kHz", netlist: true, note: "The chip is the keyboard: it presses and releases A, then presses Enter." },
  ws2812: { rate: "800 kbit/s", netlist: true, note: "Four colors for an LED strip." },
  onewire: { rate: "standard speed", netlist: true, note: "Finds a temperature sensor and reads its memory, CRC included." },
  can: { rate: "500 kbit/s", netlist: true, note: "Sends one message and acknowledges one from another node." },
  t55xx: { rate: "125 kHz field", netlist: false, start: 240000, note: "Picked by the draw. The chip makes the radio field and writes a tag by pausing it." },
  mdio: { rate: "2.5 MHz", netlist: true, note: "Picked by the draw. Sets up an Ethernet PHY, reads its identity, and reads an extended register." },
  st7735: { rate: "15 MHz", netlist: true, note: "Picked by the draw. Wakes a color display and paints six pixels." },
  em4305: { rate: "125 kHz field", netlist: false, start: 246000, note: "Picked by the draw. A different RFID tag with its own pauses and parity bits." },
  usb_power_delivery: { rate: "300 kbit/s", netlist: true, start: 12400, note: "Picked by the draw. A charger offers 5, 9, 15, and 20 volts, then says the power is ready." },
};
