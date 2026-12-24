// ============================================================================
// File: lk_optical_flow_core.sv
// Description: Pipelined Fixed-Point Lucas-Kanade Optical Flow Accelerator.
//              Designed for Artix-7 DSP48E1 inference (1 pixel/cycle @ 125 MHz).
//              Computes Ix, Iy, It -> 3x3 Structure Tensor (Sxx, Syy, Sxy, Sxt, Syt)
//              -> Determinant & Cramer numerators -> Leading-One normalized
//              signed velocity (u, v) + motion telemetry.
// ============================================================================

module lk_optical_flow_core #(
  parameter int unsigned IMG_W = 1280
) (
  input  logic               clk_i,
  input  logic               rst_ni,
  input  logic               frame_start_i,
  input  logic               flow_en_i,

  // CSR Thresholds
  input  logic [15:0]        det_min_thresh_i,
  input  logic [15:0]        mag_thresh_i,

  // Synchronized current & previous 8-bit denoised grayscale streams
  input  logic               pix_valid_i,
  input  logic [7:0]         curr_gray_i,
  input  logic [7:0]         prev_gray_i,

  // Optical Flow Output Stream (signed Q4.3 fixed-point u, v)
  output logic               flow_valid_o,
  output logic signed [7:0]  flow_u_o,
  output logic signed [7:0]  flow_v_o,
  output logic [7:0]         flow_mag_o,
  output logic               motion_flag_o,

  // Frame Telemetry to CSR
  output logic [15:0]        motion_pixel_cnt_o,
  output logic [15:0]        max_mag_o
);

  // --------------------------------------------------------------------------
  // Stage 0: 3x3 Line Buffer on Current Frame for Spatial Gradients (Ix, Iy)
  //          and 1-line aligned Previous Frame for Temporal Gradient (It)
  // --------------------------------------------------------------------------
  logic        win_valid;
  logic [10:0] win_x, win_y;
  logic [7:0]  c00, c01, c02, c10, c11, c12, c20, c21, c22;

  isp_line_buffer #(
    .IMG_W  (IMG_W),
    .DATA_W (8)
  ) u_curr_lb (
    .clk_i         (clk_i),
    .rst_ni        (rst_ni),
    .frame_start_i (frame_start_i),
    .pix_valid_i   (pix_valid_i),
    .pix_data_i    (curr_gray_i),
    .win_valid_o   (win_valid),
    .win_x_o       (win_x),
    .win_y_o       (win_y),
    .w00_o (c00), .w01_o (c01), .w02_o (c02),
    .w10_o (c10), .w11_o (c11), .w12_o (c12),
    .w20_o (c20), .w21_o (c21), .w22_o (c22)
  );

  localparam int unsigned COL_W = $clog2(IMG_W);

  // Align previous frame by 1 row + 2 cycles using a single BRAM line delay
  (* ram_style = "block" *) logic [7:0] prev_line_ram [0:IMG_W-1];
  logic [10:0] prev_col_q;
  logic [7:0]  prev_rd_q, prev_d1_q, prev_d2_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      prev_col_q <= 11'd0;
    end else if (frame_start_i) begin
      prev_col_q <= 11'd0;
    end else if (pix_valid_i) begin
      prev_col_q <= (prev_col_q == IMG_W[10:0] - 11'd1) ? 11'd0 : (prev_col_q + 11'd1);
    end
  end

  always_ff @(posedge clk_i) begin
    if (pix_valid_i) begin
      prev_rd_q                 <= prev_line_ram[prev_col_q[COL_W-1:0]];
      prev_line_ram[prev_col_q[COL_W-1:0]] <= prev_gray_i;
    end
    prev_d1_q <= prev_rd_q;
    prev_d2_q <= prev_d1_q;
  end

  logic unused_c_corners;
  assign unused_c_corners = (^c00) ^ (^c02) ^ (^c20) ^ (^c22) ^ (^win_x) ^ (^win_y);

  // --------------------------------------------------------------------------
  // Stage 1: Gradients Ix, Iy, It (signed 9-bit)
  // --------------------------------------------------------------------------
  logic signed [8:0] ix_q, iy_q, it_q;
  logic              valid_s1_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ix_q       <= 9'sd0;
      iy_q       <= 9'sd0;
      it_q       <= 9'sd0;
      valid_s1_q <= 1'b0;
    end else begin
      valid_s1_q <= win_valid && flow_en_i;
      ix_q       <= $signed({1'b0, c12}) - $signed({1'b0, c10});
      iy_q       <= $signed({1'b0, c21}) - $signed({1'b0, c01});
      it_q       <= $signed({1'b0, c11}) - $signed({1'b0, prev_d2_q});
    end
  end

  // --------------------------------------------------------------------------
  // Stage 2: Gradient Products (5 DSP48E1 multipliers)
  // --------------------------------------------------------------------------
  (* use_dsp = "yes" *) logic signed [17:0] ixx_q, iyy_q, ixy_q, ixt_q, iyt_q;
  logic valid_s2_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ixx_q <= 18'sd0; iyy_q <= 18'sd0; ixy_q <= 18'sd0;
      ixt_q <= 18'sd0; iyt_q <= 18'sd0;
      valid_s2_q <= 1'b0;
    end else begin
      valid_s2_q <= valid_s1_q;
      ixx_q <= ix_q * ix_q;
      iyy_q <= iy_q * iy_q;
      ixy_q <= ix_q * iy_q;
      ixt_q <= ix_q * it_q;
      iyt_q <= iy_q * it_q;
    end
  end

  // --------------------------------------------------------------------------
  // Stage 3: Local 3-tap Horizontal Tensor Accumulation (compact BRAM budget)
  // --------------------------------------------------------------------------
  logic signed [17:0] ixx_d1_q, ixx_d2_q;
  logic signed [17:0] iyy_d1_q, iyy_d2_q;
  logic signed [17:0] ixy_d1_q, ixy_d2_q;
  logic signed [17:0] ixt_d1_q, ixt_d2_q;
  logic signed [17:0] iyt_d1_q, iyt_d2_q;

  logic signed [19:0] sxx_q, syy_q, sxy_q, sxt_q, syt_q;
  logic               valid_s3_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      ixx_d1_q <= '0; ixx_d2_q <= '0;
      iyy_d1_q <= '0; iyy_d2_q <= '0;
      ixy_d1_q <= '0; ixy_d2_q <= '0;
      ixt_d1_q <= '0; ixt_d2_q <= '0;
      iyt_d1_q <= '0; iyt_d2_q <= '0;
      sxx_q <= '0; syy_q <= '0; sxy_q <= '0; sxt_q <= '0; syt_q <= '0;
      valid_s3_q <= 1'b0;
    end else begin
      valid_s3_q <= valid_s2_q;
      ixx_d1_q <= ixx_q; ixx_d2_q <= ixx_d1_q;
      iyy_d1_q <= iyy_q; iyy_d2_q <= iyy_d1_q;
      ixy_d1_q <= ixy_q; ixy_d2_q <= ixy_d1_q;
      ixt_d1_q <= ixt_q; ixt_d2_q <= ixt_d1_q;
      iyt_d1_q <= iyt_q; iyt_d2_q <= iyt_d1_q;

      // Scaled down by 4 (>>2) to keep DSP inputs within 18-bit signed range
      sxx_q <= ({{2{ixx_q[17]}}, ixx_q} + {{2{ixx_d1_q[17]}}, ixx_d1_q} + {{2{ixx_d2_q[17]}}, ixx_d2_q}) >>> 2;
      syy_q <= ({{2{iyy_q[17]}}, iyy_q} + {{2{iyy_d1_q[17]}}, iyy_d1_q} + {{2{iyy_d2_q[17]}}, iyy_d2_q}) >>> 2;
      sxy_q <= ({{2{ixy_q[17]}}, ixy_q} + {{2{ixy_d1_q[17]}}, ixy_d1_q} + {{2{ixy_d2_q[17]}}, ixy_d2_q}) >>> 2;
      sxt_q <= ({{2{ixt_q[17]}}, ixt_q} + {{2{ixt_d1_q[17]}}, ixt_d1_q} + {{2{ixt_d2_q[17]}}, ixt_d2_q}) >>> 2;
      syt_q <= ({{2{iyt_q[17]}}, iyt_q} + {{2{iyt_d1_q[17]}}, iyt_d1_q} + {{2{iyt_d2_q[17]}}, iyt_d2_q}) >>> 2;
    end
  end

  // --------------------------------------------------------------------------
  // Stage 4: Determinant & Cramer Numerators (6 DSP48E1 multipliers)
  //   det = Sxx*Syy - Sxy^2
  //   nu  = Sxy*Syt - Syy*Sxt
  //   nv  = Sxy*Sxt - Sxx*Syt
  // --------------------------------------------------------------------------
  (* use_dsp = "yes" *) logic signed [35:0] det_q, nu_q, nv_q;
  logic valid_s4_q;

  logic signed [17:0] sxx_18, syy_18, sxy_18, sxt_18, syt_18;
  assign sxx_18 = sxx_q[17:0];
  assign syy_18 = syy_q[17:0];
  assign sxy_18 = sxy_q[17:0];
  assign sxt_18 = sxt_q[17:0];
  assign syt_18 = syt_q[17:0];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      det_q      <= 36'sd0;
      nu_q       <= 36'sd0;
      nv_q       <= 36'sd0;
      valid_s4_q <= 1'b0;
    end else begin
      valid_s4_q <= valid_s3_q;
      det_q      <= (sxx_18 * syy_18) - (sxy_18 * sxy_18);
      nu_q       <= (sxy_18 * syt_18) - (syy_18 * sxt_18);
      nv_q       <= (sxy_18 * sxt_18) - (sxx_18 * syt_18);
    end
  end

  // --------------------------------------------------------------------------
  // Stage 5: Leading-One Power-of-2 Normalized Division (Zero Divider Stall)
  // --------------------------------------------------------------------------
  function automatic logic [4:0] find_msb32(input logic [31:0] val);
    logic [4:0] pos;
    pos = 5'd0;
    for (int i = 0; i < 32; i++) begin
      if (val[i]) pos = i[4:0];
    end
    return pos;
  endfunction

  function automatic logic signed [7:0] clamp_s8(input logic signed [35:0] x);
    if (x > 36'sd127)       return 8'sd127;
    else if (x < -36'sd128) return -8'sd128;
    else                    return x[7:0];
  endfunction

  logic [4:0]         det_shift;
  logic signed [35:0] u_scaled, v_scaled;
  logic signed [7:0]  u_clamped, v_clamped;
  logic [7:0]         abs_u, abs_v;
  logic [8:0]         mag_sum;
  logic               det_valid;

  always_comb begin
    det_valid = (det_q > $signed({20'd0, det_min_thresh_i}));
    det_shift = find_msb32(det_q[31:0]);
    if (det_valid) begin
      // Scale to Q4.3 (multiply by 8 -> << 3) then divide by 2^det_shift
      u_scaled  = (nu_q <<< 3) >>> det_shift;
      v_scaled  = (nv_q <<< 3) >>> det_shift;
      u_clamped = clamp_s8(u_scaled);
      v_clamped = clamp_s8(v_scaled);
    end else begin
      u_scaled  = 36'sd0;
      v_scaled  = 36'sd0;
      u_clamped = 8'sd0;
      v_clamped = 8'sd0;
    end
    abs_u   = u_clamped[7] ? (~u_clamped + 8'd1) : u_clamped;
    abs_v   = v_clamped[7] ? (~v_clamped + 8'd1) : v_clamped;
    mag_sum = {1'b0, abs_u} + {1'b0, abs_v};
  end

  logic [15:0] motion_cnt_q, motion_cnt_latched_q;
  logic [15:0] max_mag_q, max_mag_latched_q;
  logic [7:0]  mag_sat;
  assign mag_sat = (mag_sum > 9'd255) ? 8'd255 : mag_sum[7:0];

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      flow_valid_o         <= 1'b0;
      flow_u_o             <= 8'sd0;
      flow_v_o             <= 8'sd0;
      flow_mag_o           <= 8'd0;
      motion_flag_o        <= 1'b0;
      motion_cnt_q         <= 16'd0;
      motion_cnt_latched_q <= 16'd0;
      max_mag_q            <= 16'd0;
      max_mag_latched_q    <= 16'd0;
    end else begin
      flow_valid_o  <= valid_s4_q;
      flow_u_o      <= u_clamped;
      flow_v_o      <= v_clamped;
      flow_mag_o    <= mag_sat;
      motion_flag_o <= valid_s4_q && ({8'd0, mag_sat} >= mag_thresh_i);

      if (frame_start_i) begin
        motion_cnt_latched_q <= motion_cnt_q;
        max_mag_latched_q    <= max_mag_q;
        motion_cnt_q         <= 16'd0;
        max_mag_q            <= 16'd0;
      end else if (valid_s4_q) begin
        if ({8'd0, mag_sat} >= mag_thresh_i && motion_cnt_q != 16'hFFFF) begin
          motion_cnt_q <= motion_cnt_q + 16'd1;
        end
        if ({8'd0, mag_sat} > max_mag_q) begin
          max_mag_q <= {8'd0, mag_sat};
        end
      end
    end
  end

  assign motion_pixel_cnt_o = motion_cnt_latched_q;
  assign max_mag_o          = max_mag_latched_q;

endmodule
