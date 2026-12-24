// ============================================================================
// File: isp_demosaic_bayer.sv
// Description: Pipelined Bilinear Bayer RGGB Demosaic Engine (1 pixel/cycle).
//              Matches bit-accurate Python golden model (sim/golden_model/isp_golden.py).
//              RGGB phase: (y[0], x[0]) -> 00:R, 01:Gr, 10:Gb, 11:B
// ============================================================================

module isp_demosaic_bayer (
  input  logic        clk_i,
  input  logic        rst_ni,

  input  logic        win_valid_i,
  input  logic [10:0] win_x_i,
  input  logic [10:0] win_y_i,
  input  logic [7:0]  w00_i, w01_i, w02_i,
  input  logic [7:0]  w10_i, w11_i, w12_i,
  input  logic [7:0]  w20_i, w21_i, w22_i,

  output logic        rgb_valid_o,
  output logic [10:0] rgb_x_o,
  output logic [10:0] rgb_y_o,
  output logic [7:0]  r_o,
  output logic [7:0]  g_o,
  output logic [7:0]  b_o
);

  // Stage 1: Compute directional sums (10-bit to prevent overflow)
  logic [9:0] sum_hv_q;   // w01 + w21 + w10 + w12 (4-neighbor cross)
  logic [9:0] sum_diag_q; // w00 + w02 + w20 + w22 (4-neighbor diagonal)
  logic [8:0] sum_h_q;    // w10 + w12 (horizontal)
  logic [8:0] sum_v_q;    // w01 + w21 (vertical)
  logic [7:0] center_q;
  logic [1:0] phase_q;
  logic       valid_s1_q;
  logic [10:0] x_s1_q, y_s1_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      sum_hv_q   <= 10'd0;
      sum_diag_q <= 10'd0;
      sum_h_q    <= 9'd0;
      sum_v_q    <= 9'd0;
      center_q   <= 8'd0;
      phase_q    <= 2'd0;
      valid_s1_q <= 1'b0;
      x_s1_q     <= 11'd0;
      y_s1_q     <= 11'd0;
    end else begin
      valid_s1_q <= win_valid_i;
      x_s1_q     <= win_x_i;
      y_s1_q     <= win_y_i;
      phase_q    <= {win_y_i[0], win_x_i[0]};
      center_q   <= w11_i;
      sum_hv_q   <= {2'b0, w01_i} + {2'b0, w21_i} + {2'b0, w10_i} + {2'b0, w12_i};
      sum_diag_q <= {2'b0, w00_i} + {2'b0, w02_i} + {2'b0, w20_i} + {2'b0, w22_i};
      sum_h_q    <= {1'b0, w10_i} + {1'b0, w12_i};
      sum_v_q    <= {1'b0, w01_i} + {1'b0, w21_i};
    end
  end

  // Stage 2: Phase-selected Bilinear RGB assembly (pure shifts, zero DSP)
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rgb_valid_o <= 1'b0;
      rgb_x_o     <= 11'd0;
      rgb_y_o     <= 11'd0;
      r_o         <= 8'd0;
      g_o         <= 8'd0;
      b_o         <= 8'd0;
    end else begin
      rgb_valid_o <= valid_s1_q;
      rgb_x_o     <= x_s1_q;
      rgb_y_o     <= y_s1_q;

      unique case (phase_q)
        2'b00: begin // Center is R
          r_o <= center_q;
          g_o <= sum_hv_q[9:2];
          b_o <= sum_diag_q[9:2];
        end
        2'b01: begin // Center is Gr (R left/right, B up/down)
          r_o <= sum_h_q[8:1];
          g_o <= center_q;
          b_o <= sum_v_q[8:1];
        end
        2'b10: begin // Center is Gb (B left/right, R up/down)
          r_o <= sum_v_q[8:1];
          g_o <= center_q;
          b_o <= sum_h_q[8:1];
        end
        2'b11: begin // Center is B
          r_o <= sum_diag_q[9:2];
          g_o <= sum_hv_q[9:2];
          b_o <= center_q;
        end
        default: begin
          r_o <= center_q;
          g_o <= center_q;
          b_o <= center_q;
        end
      endcase
    end
  end

endmodule
