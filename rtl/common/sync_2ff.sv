// ============================================================================
// File: sync_2ff.sv
// Description: Two-stage flip-flop synchronizer for single-bit or Gray-coded
//              clock domain crossings. Annotated with Xilinx ASYNC_REG.
// ============================================================================

module sync_2ff #(
  parameter int unsigned WIDTH      = 1,
  parameter logic [WIDTH-1:0] RESET_VAL = '0
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [WIDTH-1:0] d_i,
  output logic [WIDTH-1:0] q_o
);

  (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] sync_stage1_q;
  (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] sync_stage2_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      sync_stage1_q <= RESET_VAL;
      sync_stage2_q <= RESET_VAL;
    end else begin
      sync_stage1_q <= d_i;
      sync_stage2_q <= sync_stage1_q;
    end
  end

  assign q_o = sync_stage2_q;

endmodule
