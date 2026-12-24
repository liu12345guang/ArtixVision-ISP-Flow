// ============================================================================
// File: isp_pipeline_top.sv
// Description: Top-level 720p60 3A ISP Pipeline combining:
//              Bayer LineBuffer -> Bilinear Demosaic -> AWB/AE/Gamma ->
//              RGB565 Pack + Denoised 8-bit Luma (for Optical Flow) +
//              Split-Screen Raw vs ISP Debug Comparison Mode.
// ============================================================================

module isp_pipeline_top #(
  parameter int unsigned IMG_W = 1280
) (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        frame_start_i,

  // CSR Control
  input  logic        isp_en_i,
  input  logic        split_screen_i,
  input  logic [7:0]  awb_r_gain_i,
  input  logic [7:0]  awb_g_gain_i,
  input  logic [7:0]  awb_b_gain_i,
  input  logic        gamma_en_i,
  input  logic        gauss_en_i,

  // Raw 8-bit Bayer Input
  input  logic        raw_valid_i,
  input  logic [7:0]  raw_data_i,

  // Processed Outputs
  output logic        rgb565_valid_o,
  output logic [15:0] rgb565_data_o,
  output logic        gray_valid_o,
  output logic [7:0]  gray_data_o,
  output logic [7:0]  ae_luma_mean_o
);

  // 1. Bayer 3x3 Line Buffer
  logic        win_valid;
  logic [10:0] win_x, win_y;
  logic [7:0]  w00, w01, w02, w10, w11, w12, w20, w21, w22;

  isp_line_buffer #(
    .IMG_W  (IMG_W),
    .DATA_W (8)
  ) u_bayer_lb (
    .clk_i         (clk_i),
    .rst_ni        (rst_ni),
    .frame_start_i (frame_start_i),
    .pix_valid_i   (raw_valid_i),
    .pix_data_i    (raw_data_i),
    .win_valid_o   (win_valid),
    .win_x_o       (win_x),
    .win_y_o       (win_y),
    .w00_o (w00), .w01_o (w01), .w02_o (w02),
    .w10_o (w10), .w11_o (w11), .w12_o (w12),
    .w20_o (w20), .w21_o (w21), .w22_o (w22)
  );

  // 2. Bilinear Demosaic
  logic        dm_valid;
  logic [10:0] dm_x, dm_y;
  logic [7:0]  dm_r, dm_g, dm_b;

  isp_demosaic_bayer u_demosaic (
    .clk_i       (clk_i),
    .rst_ni      (rst_ni),
    .win_valid_i (win_valid),
    .win_x_i     (win_x),
    .win_y_i     (win_y),
    .w00_i (w00), .w01_i (w01), .w02_i (w02),
    .w10_i (w10), .w11_i (w11), .w12_i (w12),
    .w20_i (w20), .w21_i (w21), .w22_i (w22),
    .rgb_valid_o (dm_valid),
    .rgb_x_o     (dm_x),
    .rgb_y_o     (dm_y),
    .r_o         (dm_r),
    .g_o         (dm_g),
    .b_o         (dm_b)
  );

  // 3. AWB + AE + Gamma
  logic        awb_valid;
  logic [10:0] awb_x, awb_y;
  logic [7:0]  awb_r, awb_g, awb_b;

  isp_awb_ae_gamma u_awb_ae_gamma (
    .clk_i          (clk_i),
    .rst_ni         (rst_ni),
    .frame_start_i  (frame_start_i),
    .awb_r_gain_i   (awb_r_gain_i),
    .awb_g_gain_i   (awb_g_gain_i),
    .awb_b_gain_i   (awb_b_gain_i),
    .gamma_en_i     (gamma_en_i),
    .rgb_valid_i    (dm_valid),
    .rgb_x_i        (dm_x),
    .rgb_y_i        (dm_y),
    .r_i            (dm_r),
    .g_i            (dm_g),
    .b_i            (dm_b),
    .rgb_valid_o    (awb_valid),
    .rgb_x_o        (awb_x),
    .rgb_y_o        (awb_y),
    .r_o            (awb_r),
    .g_o            (awb_g),
    .b_o            (awb_b),
    .ae_luma_mean_o (ae_luma_mean_o)
  );

  logic unused_awb_y;
  assign unused_awb_y = ^awb_y;

  // Compute 8-bit grayscale from RGB and run 3x3 Gaussian denoise for CV engine
  logic [9:0] gray_sum;
  logic [7:0] gray_pre;
  assign gray_sum = {2'b0, awb_r} + {1'b0, awb_g, 1'b0} + {2'b0, awb_b};
  assign gray_pre = gray_sum[9:2];

  isp_gauss3x3 #(
    .IMG_W (IMG_W)
  ) u_gray_gauss (
    .clk_i         (clk_i),
    .rst_ni        (rst_ni),
    .frame_start_i (frame_start_i),
    .gauss_en_i    (gauss_en_i),
    .pix_valid_i   (awb_valid),
    .pix_data_i    (gray_pre),
    .pix_valid_o   (gray_valid_o),
    .pix_data_o    (gray_data_o)
  );

  // Split-screen or bypass selection -> RGB565 packing
  logic [7:0] raw_bypass_d1_q, raw_bypass_d2_q, raw_bypass_d3_q, raw_bypass_d4_q;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      raw_bypass_d1_q <= 8'd0;
      raw_bypass_d2_q <= 8'd0;
      raw_bypass_d3_q <= 8'd0;
      raw_bypass_d4_q <= 8'd0;
    end else begin
      raw_bypass_d1_q <= w11;
      raw_bypass_d2_q <= raw_bypass_d1_q;
      raw_bypass_d3_q <= raw_bypass_d2_q;
      raw_bypass_d4_q <= raw_bypass_d3_q;
    end
  end

  logic use_raw_side;
  assign use_raw_side = (!isp_en_i) || (split_screen_i && (awb_x < (IMG_W[10:0] >> 1)));

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rgb565_valid_o <= 1'b0;
      rgb565_data_o  <= 16'd0;
    end else begin
      rgb565_valid_o <= awb_valid;
      if (use_raw_side) begin
        // Render grayscale Raw Bayer on left half in split-screen mode
        rgb565_data_o <= {raw_bypass_d4_q[7:3], raw_bypass_d4_q[7:2], raw_bypass_d4_q[7:3]};
      end else begin
        rgb565_data_o <= {awb_r[7:3], awb_g[7:2], awb_b[7:3]};
      end
    end
  end

endmodule
