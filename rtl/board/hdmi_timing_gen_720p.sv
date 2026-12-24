// ============================================================================
// File: hdmi_timing_gen_720p.sv
// Description: VESA / CEA-861 720p60 (1280x720 @ 60Hz) Video Timing Generator.
//              Pixel Clock: 74.25 MHz
//              Horizontal : 1280 active + 110 FP + 40 SYNC + 220 BP = 1650
//              Vertical   :  720 active +   5 FP +  5 SYNC +  20 BP =  750
// ============================================================================

module hdmi_timing_gen_720p (
  input  logic        pix_clk_i,
  input  logic        pix_rst_ni,

  output logic        hsync_o,
  output logic        vsync_o,
  output logic        de_o,
  output logic [10:0] x_o,
  output logic [10:0] y_o
);

  localparam logic [10:0] H_ACTIVE = 11'd1280;
  localparam logic [10:0] H_FP     = 11'd110;
  localparam logic [10:0] H_SYNC   = 11'd40;
  localparam logic [10:0] H_BP     = 11'd220;
  localparam logic [10:0] H_TOTAL  = H_ACTIVE + H_FP + H_SYNC + H_BP; // 1650

  localparam logic [10:0] V_ACTIVE = 11'd720;
  localparam logic [10:0] V_FP     = 11'd5;
  localparam logic [10:0] V_SYNC   = 11'd5;
  localparam logic [10:0] V_BP     = 11'd20;
  localparam logic [10:0] V_TOTAL  = V_ACTIVE + V_FP + V_SYNC + V_BP; // 750

  logic [10:0] h_cnt_q;
  logic [10:0] v_cnt_q;

  always_ff @(posedge pix_clk_i or negedge pix_rst_ni) begin
    if (!pix_rst_ni) begin
      h_cnt_q <= 11'd0;
      v_cnt_q <= 11'd0;
    end else begin
      if (h_cnt_q == H_TOTAL - 11'd1) begin
        h_cnt_q <= 11'd0;
        if (v_cnt_q == V_TOTAL - 11'd1) begin
          v_cnt_q <= 11'd0;
        end else begin
          v_cnt_q <= v_cnt_q + 11'd1;
        end
      end else begin
        h_cnt_q <= h_cnt_q + 11'd1;
      end
    end
  end

  always_ff @(posedge pix_clk_i or negedge pix_rst_ni) begin
    if (!pix_rst_ni) begin
      hsync_o <= 1'b0;
      vsync_o <= 1'b0;
      de_o    <= 1'b0;
      x_o     <= 11'd0;
      y_o     <= 11'd0;
    end else begin
      hsync_o <= (h_cnt_q >= (H_ACTIVE + H_FP)) && (h_cnt_q < (H_ACTIVE + H_FP + H_SYNC));
      vsync_o <= (v_cnt_q >= (V_ACTIVE + V_FP)) && (v_cnt_q < (V_ACTIVE + V_FP + V_SYNC));
      de_o    <= (h_cnt_q < H_ACTIVE) && (v_cnt_q < V_ACTIVE);
      x_o     <= (h_cnt_q < H_ACTIVE) ? h_cnt_q : 11'd0;
      y_o     <= (v_cnt_q < V_ACTIVE) ? v_cnt_q : 11'd0;
    end
  end

endmodule
