// Whole chip with an abstract SRAM: outputs are quiet when deselected or reset,
// and each lane always executes the word stored at its own PC.
`default_nettype none
module top_props (
    input wire clk, input wire rst_n, input wire ena, input wire [7:0] ui_in,
    input wire [7:0] uio_in
);
  wire [7:0] uo_out, uio_out, uio_oe;
  tt_um_matthewk84_dual_pin_cpu dut (
      .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out),
      .uio_oe(uio_oe), .ena(ena), .clk(clk), .rst_n(rst_n));

  (* hierconn *) wire        \dut.u_core.fetch_valid ;
  (* hierconn *) wire        \dut.u_core.u_imem.men_q ;
  (* hierconn *) wire [7:0]  \dut.u_core.pc0 ;
  (* hierconn *) wire [7:0]  \dut.u_core.pc1 ;
  (* hierconn *) wire [15:0] \dut.u_core.ins0 ;
  (* hierconn *) wire [15:0] \dut.u_core.ins1 ;
  (* hierconn *) wire [7:0]  \dut.u_core.u_imem.sram0.last ;
  (* hierconn *) wire [7:0]  \dut.u_core.u_imem.sram1.last ;
  (* hierconn *) wire [7:0]  \dut.u_core.u_imem.sram0.track ;
  (* hierconn *) wire [7:0]  \dut.u_core.u_imem.sram1.track ;
  (* hierconn *) wire [15:0] \dut.u_core.u_imem.sram0.word ;
  (* hierconn *) wire [15:0] \dut.u_core.u_imem.sram1.word ;
  (* hierconn *) wire [7:0]  \dut.ui_sync ;
  (* hierconn *) wire        \dut.u_core.run_en ;
  (* hierconn *) wire        \dut.u_core.eng_rst_pulse ;
  (* hierconn *) wire        \dut.u_core.halt0 ;
  (* hierconn *) wire        \dut.u_core.halt1 ;
  (* hierconn *) wire        \dut.u_core.start_pulse ;
  wire live_fetch = \dut.u_core.fetch_valid && \dut.u_core.run_en ;

  // The first clock is a reset clock.
  reg live;
  initial live = 1'b0;
  always @(*) if (!live) assume (!rst_n);
  always @(posedge clk) begin
    live <= 1'b1;
    // Deselect is combinational. Reset takes effect on the next rising edge.
    if (!ena) assert ((uo_out == 8'd0) && (uio_out == 8'd0) && (uio_oe == 8'd0));
    if (live) begin
      if (!$past(rst_n && ena)) begin
        assert ((uio_out == 8'd0) && (uio_oe == 8'd0));
        assert (uo_out == (ena ? 8'h0E : 8'h00));
      end
      // Fetch cannot start before the SRAM enable is up.
      if (!\dut.u_core.u_imem.men_q ) assert (!\dut.u_core.fetch_valid );
      if (\dut.u_core.fetch_valid && !$past(\dut.u_core.eng_rst_pulse )) begin
        assert (\dut.u_core.u_imem.sram0.last == \dut.u_core.pc0 );
        assert (\dut.u_core.u_imem.sram1.last == \dut.u_core.pc1 );
      end
      if (live_fetch && !\dut.u_core.halt0 &&
          (\dut.u_core.pc0 == \dut.u_core.u_imem.sram0.track ))
        assert (\dut.u_core.ins0 == \dut.u_core.u_imem.sram0.word );
      if (live_fetch && !\dut.u_core.halt1 &&
          (\dut.u_core.pc1 == \dut.u_core.u_imem.sram1.track ))
        assert (\dut.u_core.ins1 == \dut.u_core.u_imem.sram1.word );
    end
  end
endmodule
