// ============================================================================
// File: isp_gauss3x3.sv
// Description: Zero-DSP 3x3 Gaussian Denoising Filter ([1 2 1; 2 4 2; 1 2 1]/16)
//              on 8-bit grayscale or single-channel stream with bypass support.
// ============================================================================

module isp_gauss3x3 #(
  parameter int unsigned IMG_W = 1280
) (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        frame_start_i,
  input  logic        gauss_en_i,

  input  logic        pix_valid_i,
  input  logic [7:0]  pix_data_i,

  output logic        pix_valid_o,
  output logic [7:0]  pix_data_o
);

  logic        win_valid;
  logic [10:0] win_x, win_y;
  logic [7:0]  w00, w01, w02;
  logic [7:0]  w10, w11, w12;
  logic [7:0]  w20, w21, w22;

  isp_line_buffer #(
    .IMG_W  (IMG_W),
    .DATA_W (8)
  ) u_gauss_lb (
    .clk_i         (clk_i),
    .rst_ni        (rst_ni),
    .frame_start_i (frame_start_i),
    .pix_valid_i   (pix_valid_i),
    .pix_data_i    (pix_data_i),
    .win_valid_o   (win_valid),
    .win_x_o       (win_x),
    .win_y_o       (win_y),
    .w00_o (w00), .w01_o (w01), .w02_o (w02),
    .w10_o (w10), .w11_o (w11), .w12_o (w12),
    .w20_o (w20), .w21_o (w21), .w22_o (w22)
  );

  logic unused_xy;
  assign unused_xy = (^win_x) ^ (^win_y);

  // Stage 1: Row weighted sums (1*a + 2*b + 1*c)
  logic [9:0] row0_sum_q, row1_sum_q, row2_sum_q;
  logic [7:0] center_s1_q;
  logic       valid_s1_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      row0_sum_q  <= 10'd0;
      row1_sum_q  <= 10'd0;
      row2_sum_q  <= 10'd0;
      center_s1_q <= 8'd0;
      valid_s1_q  <= 1'b0;
    end else begin
      valid_s1_q  <= win_valid;
      center_s1_q <= w11;
      row0_sum_q  <= {2'b0, w00} + {1'b0, w01, 1'b0} + {2'b0, w02};
      row1_sum_q  <= {2'b0, w10} + {1'b0, w11, 1'b0} + {2'b0, w12};
      row2_sum_q  <= {2'b0, w20} + {1'b0, w21, 1'b0} + {2'b0, w22};
    end
  end

  // Stage 2: Column weighted sum + divide by 16 (>> 4)
  logic [11:0] total_sum_comb;
  assign total_sum_comb = {2'b0, row0_sum_q} + {1'b0, row1_sum_q, 1'b0} + {2'b0, row2_sum_q};

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      pix_valid_o <= 1'b0;
      pix_data_o  <= 8'd0;
    end else begin
      pix_valid_o <= valid_s1_q;
      pix_data_o  <= gauss_en_i ? total_sum_comb[11:4] : center_s1_q;
    end
  end

endmodule
