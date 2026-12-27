`timescale 1ns / 1ps
// Replays a generated stimulus file into src/ and Hardcaml together and checks
// their full state on every clock. Also writes the trace the Rust model replays.
//
// Stimulus word: [23] start of a case (load the next program image),
// [22] drive a glitch between clock edges, [17] ena, [16] rst_n,
// [15:8] uio_in, [7:0] ui_in.
`default_nettype none

module tb_fuzz;
  parameter MAX_CYCLES = 131072;
  parameter MAX_WORDS  = 32768;

  reg        clk;
  reg        rst_n;
  reg        ena;
  reg  [7:0] ui_in;
  reg  [7:0] uio_in;
  wire [7:0] h_uo_cmp;
  integer    trace_fd;
  integer    cycle;
  integer    cycles;
  integer    case_no;
  integer    k;
  reg [23:0] stim   [0:MAX_CYCLES-1];
  reg [15:0] images [0:MAX_WORDS-1];
  reg [23:0] now;
  reg [1023:0] path;

  `include "dut_pair.vh"
  `include "core_trace.vh"
  assign h_uo_cmp = h_uo;

  initial clk = 1'b0;
  always #5 clk = ~clk;

  task fail_sig;
    input [255:0] name;
    input [63:0] expv;
    input [63:0] actv;
    begin
      $display("MISMATCH cycle=%0d case=%0d signal=%0s src=0x%0h hardcaml=0x%0h",
               cycle, case_no, name, expv, actv);
      $finish(1);
    end
  endtask

  initial begin
    trace_fd = 0;
    case_no  = -1;
    cycles   = 0;
    if (!$value$plusargs("IMAGES=%s", path)) $fatal(1, "need +IMAGES");
    $readmemh(path, images);
    if (!$value$plusargs("STIM=%s", path)) $fatal(1, "need +STIM");
    $readmemh(path, stim);
    if (!$value$plusargs("CYCLES=%d", cycles)) $fatal(1, "need +CYCLES");
    if (cycles > MAX_CYCLES) $fatal(1, "too many cycles for one run");
    if ($value$plusargs("TRACE=%s", path)) trace_fd = $fopen(path, "w");
    {ena, rst_n} = 2'b00;
    ui_in  = 8'h02;
    uio_in = 8'h00;
    for (cycle = 0; cycle < cycles; cycle = cycle + 1) begin
      @(posedge clk);
      #1;
      // Registers are defined only after the first reset clocks.
      if (cycle > 2) compare_state;
      now = stim[cycle];
      if (now[23]) begin
        case_no = case_no + 1;
        trace_load = case_no;
        for (k = 0; k < 256; k = k + 1) fill_word(k[7:0], images[256 * case_no + k]);
      end
      {ena, rst_n, uio_in, ui_in} = now[17:0];
      if (now[22]) begin
        // Between edges, away from setup and hold: nothing may notice this.
        #1 {uio_in, ui_in} = ~now[15:0];
        #1 {uio_in, ui_in} = now[15:0];
      end
    end
    $display("SRC_HARDCAML_MATCH cycles=%0d cases=%0d", cycles, case_no + 1);
    $finish(0);
  end
endmodule
