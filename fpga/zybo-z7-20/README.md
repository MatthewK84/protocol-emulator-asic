# Zybo Z7-20 pre-silicon plan

Target board: Digilent Zybo Z7-20, XC7Z020-1CLG400C.

This note is a verification plan only. No Vivado synthesis, implementation, or
timing numbers have been produced in this repository.

## Intent

Map `tt_um_matthewk84_dual_pin_cpu` onto the Zynq PL so the same host protocol
and example programs can be exercised before the Tiny Tapeout shuttle.

## Suggested pin mapping

- PL clock: board 125 MHz oscillator divided down to the same period used in
  RTL simulation until a closed timing report exists.
- Reset: BTN0, active-low after inversion, matching `rst_n`.
- Host SPI: four Pmod pins for SCK, CS_N, MOSI, MISO, plus RUN.
- Protocol pins: eight Pmod pins for `uio[7:0]`.
- Status LEDs: `L0_HALTED`, `L1_HALTED`, `TRIG_ANY`.

## Checks to run later

1. Behavioral simulation of the wrapper with the existing cocotb vectors.
2. Vivado synthesis and implementation. Record LUT/FF counts and WNS only from
   the tool report.
3. ILA capture of a UART TX frame and an SPI mode-0 transfer against a logic
   analyzer or the PS.
4. Power-down analogue: hold the design in reset, reload IMEM, and confirm the
   same program still runs.

Do not treat this file as evidence that those FPGA runs have already passed.
