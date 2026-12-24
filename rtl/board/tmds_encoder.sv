// ============================================================================
// File: tmds_encoder.sv
// Description: Pure RTL DVI/HDMI 8b/10b TMDS Channel Encoder with DC-balanced
//              running disparity tracking (DVI 1.0 specification compliant).
// ============================================================================

module tmds_encoder (
  input  logic       pix_clk_i,
  input  logic       pix_rst_ni,
  input  logic       de_i,
  input  logic [1:0] ctrl_i,
  input  logic [7:0] data_i,
  output logic [9:0] tmds_o
);

  // Stage 1: Minimize transitions (XOR vs XNOR)
  logic [3:0] n1_d;
  logic       use_xnor;
  logic [8:0] q_m;

  assign n1_d = {3'd0, data_i[0]} + {3'd0, data_i[1]} + {3'd0, data_i[2]} + {3'd0, data_i[3]}
              + {3'd0, data_i[4]} + {3'd0, data_i[5]} + {3'd0, data_i[6]} + {3'd0, data_i[7]};
  assign use_xnor = (n1_d > 4'd4) || ((n1_d == 4'd4) && (data_i[0] == 1'b0));

  logic qm0, qm1, qm2, qm3, qm4, qm5, qm6, qm7;
  assign qm0 = data_i[0];
  assign qm1 = use_xnor ? ~(qm0 ^ data_i[1]) : (qm0 ^ data_i[1]);
  assign qm2 = use_xnor ? ~(qm1 ^ data_i[2]) : (qm1 ^ data_i[2]);
  assign qm3 = use_xnor ? ~(qm2 ^ data_i[3]) : (qm2 ^ data_i[3]);
  assign qm4 = use_xnor ? ~(qm3 ^ data_i[4]) : (qm3 ^ data_i[4]);
  assign qm5 = use_xnor ? ~(qm4 ^ data_i[5]) : (qm4 ^ data_i[5]);
  assign qm6 = use_xnor ? ~(qm5 ^ data_i[6]) : (qm5 ^ data_i[6]);
  assign qm7 = use_xnor ? ~(qm6 ^ data_i[7]) : (qm6 ^ data_i[7]);
  assign q_m = {~use_xnor, qm7, qm6, qm5, qm4, qm3, qm2, qm1, qm0};

  // Stage 2: DC balance tracking
  logic signed [4:0] disp_q;
  logic [3:0]        n1_qm;
  logic [3:0]        n0_qm;
  logic signed [4:0] diff_qm;

  always_comb begin
    n1_qm   = {3'd0, q_m[0]} + {3'd0, q_m[1]} + {3'd0, q_m[2]} + {3'd0, q_m[3]}
            + {3'd0, q_m[4]} + {3'd0, q_m[5]} + {3'd0, q_m[6]} + {3'd0, q_m[7]};
    n0_qm   = 4'd8 - n1_qm;
    diff_qm = $signed({1'b0, n1_qm}) - $signed({1'b0, n0_qm});
  end

  always_ff @(posedge pix_clk_i or negedge pix_rst_ni) begin
    if (!pix_rst_ni) begin
      disp_q <= 5'sd0;
      tmds_o <= 10'b1101010100;
    end else if (!de_i) begin
      disp_q <= 5'sd0;
      unique case (ctrl_i)
        2'b00:   tmds_o <= 10'b1101010100;
        2'b01:   tmds_o <= 10'b0010101011;
        2'b10:   tmds_o <= 10'b0101010100;
        default: tmds_o <= 10'b1010101011;
      endcase
    end else begin
      if ((disp_q == 5'sd0) || (n1_qm == n0_qm)) begin
        tmds_o[9]   <= ~q_m[8];
        tmds_o[8]   <= q_m[8];
        tmds_o[7:0] <= q_m[8] ? q_m[7:0] : ~q_m[7:0];
        if (q_m[8] == 1'b0) begin
          disp_q <= disp_q - diff_qm;
        end else begin
          disp_q <= disp_q + diff_qm;
        end
      end else if (((disp_q > 5'sd0) && (n1_qm > n0_qm)) ||
                   ((disp_q < 5'sd0) && (n0_qm > n1_qm))) begin
        tmds_o[9]   <= 1'b1;
        tmds_o[8]   <= q_m[8];
        tmds_o[7:0] <= ~q_m[7:0];
        disp_q      <= disp_q + {3'd0, q_m[8], 1'b0} - diff_qm;
      end else begin
        tmds_o[9]   <= 1'b0;
        tmds_o[8]   <= q_m[8];
        tmds_o[7:0] <= q_m[7:0];
        disp_q      <= disp_q - {3'd0, ~q_m[8], 1'b0} + diff_qm;
      end
    end
  end

endmodule
