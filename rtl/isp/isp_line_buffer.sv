// ============================================================================
// File: isp_line_buffer.sv
// Description: Dual-line BRAM-inferred 3x3 sliding window generator for
//              720p60 (1280 px/line) streaming video pipelines.
//              Uses 2 simple-dual-port BRAMs (2 x 1280 x DATA_W).
//              [REV-2 FIX]: Fixed 1-column horizontal skew on line_buf1 write
//              by addressing line_buf1 write port with delayed col_d1_q.
// ============================================================================

module isp_line_buffer #(
  parameter int unsigned IMG_W  = 1280,
  parameter int unsigned DATA_W = 8
) (
  input  logic              clk_i,
  input  logic              rst_ni,
  input  logic              frame_start_i,
  input  logic              pix_valid_i,
  input  logic [DATA_W-1:0] pix_data_i,

  output logic              win_valid_o,
  output logic [10:0]       win_x_o,
  output logic [10:0]       win_y_o,
  output logic [DATA_W-1:0] w00_o, w01_o, w02_o,
  output logic [DATA_W-1:0] w10_o, w11_o, w12_o,
  output logic [DATA_W-1:0] w20_o, w21_o, w22_o
);

  localparam int unsigned COL_W = $clog2(IMG_W);

  // Two line buffers inferred as Xilinx Simple-Dual-Port Block RAM
  (* ram_style = "block" *) logic [DATA_W-1:0] line_buf0 [0:IMG_W-1];
  (* ram_style = "block" *) logic [DATA_W-1:0] line_buf1 [0:IMG_W-1];

  logic [10:0] col_cnt_q;
  logic [10:0] row_cnt_q;

  logic [DATA_W-1:0] lb0_rd_q;
  logic [DATA_W-1:0] lb1_rd_q;
  logic [DATA_W-1:0] pix_d1_q;
  logic              valid_d1_q;
  logic              valid_d2_q;
  logic [10:0]       col_d1_q, col_d2_q;
  logic [10:0]       row_d1_q, row_d2_q;

  // 3x3 shift register taps
  logic [DATA_W-1:0] r0_0_q, r0_1_q, r0_2_q;
  logic [DATA_W-1:0] r1_0_q, r1_1_q, r1_2_q;
  logic [DATA_W-1:0] r2_0_q, r2_1_q, r2_2_q;

  // Column & row counters
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      col_cnt_q <= 11'd0;
      row_cnt_q <= 11'd0;
    end else if (frame_start_i) begin
      col_cnt_q <= 11'd0;
      row_cnt_q <= 11'd0;
    end else if (pix_valid_i) begin
      if (col_cnt_q == IMG_W[10:0] - 11'd1) begin
        col_cnt_q <= 11'd0;
        row_cnt_q <= row_cnt_q + 11'd1;
      end else begin
        col_cnt_q <= col_cnt_q + 11'd1;
      end
    end
  end

  // Clean Simple-Dual-Port BRAM access:
  //   Cycle T   : Read line_buf0[col_cnt_q[COL_W-1:0]], line_buf1[col_cnt_q[COL_W-1:0]], write line_buf0[col_cnt_q[COL_W-1:0]]
  //   Cycle T+1 : Write lb0_rd_q into line_buf1[col_d1_q[COL_W-1:0]] (exact same column, zero skew)
  always_ff @(posedge clk_i) begin
    if (pix_valid_i) begin
      lb0_rd_q             <= line_buf0[col_cnt_q[COL_W-1:0]];
      lb1_rd_q             <= line_buf1[col_cnt_q[COL_W-1:0]];
      line_buf0[col_cnt_q[COL_W-1:0]] <= pix_data_i;
    end
    if (valid_d1_q) begin
      line_buf1[col_d1_q[COL_W-1:0]]  <= lb0_rd_q;
    end
  end

  // Pipeline alignment + 3x3 shift register
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pix_d1_q   <= '0;
      valid_d1_q <= 1'b0;
      valid_d2_q <= 1'b0;
      col_d1_q   <= 11'd0;
      col_d2_q   <= 11'd0;
      row_d1_q   <= 11'd0;
      row_d2_q   <= 11'd0;
      r0_0_q <= '0; r0_1_q <= '0; r0_2_q <= '0;
      r1_0_q <= '0; r1_1_q <= '0; r1_2_q <= '0;
      r2_0_q <= '0; r2_1_q <= '0; r2_2_q <= '0;
    end else if (frame_start_i) begin
      valid_d1_q <= 1'b0;
      valid_d2_q <= 1'b0;
    end else begin
      valid_d1_q <= pix_valid_i;
      pix_d1_q   <= pix_data_i;
      col_d1_q   <= col_cnt_q;
      row_d1_q   <= row_cnt_q;

      valid_d2_q <= valid_d1_q;
      col_d2_q   <= col_d1_q;
      row_d2_q   <= row_d1_q;

      if (valid_d1_q) begin
        // Top row (row - 2)
        r0_0_q <= r0_1_q;
        r0_1_q <= r0_2_q;
        r0_2_q <= lb1_rd_q;
        // Middle row (row - 1)
        r1_0_q <= r1_1_q;
        r1_1_q <= r1_2_q;
        r1_2_q <= lb0_rd_q;
        // Bottom row (current row)
        r2_0_q <= r2_1_q;
        r2_1_q <= r2_2_q;
        r2_2_q <= pix_d1_q;
      end
    end
  end

  assign win_valid_o = valid_d2_q;
  assign win_x_o     = col_d2_q;
  assign win_y_o     = row_d2_q;

  assign w00_o = r0_0_q; assign w01_o = r0_1_q; assign w02_o = r0_2_q;
  assign w10_o = r1_0_q; assign w11_o = r1_1_q; assign w12_o = r1_2_q;
  assign w20_o = r2_0_q; assign w21_o = r2_1_q; assign w22_o = r2_2_q;

endmodule
