// ============================================================================
// File: ov5640_sccb_init.sv
// Description: Synthesizable OV5640 SCCB (I2C) Master & Initialization Table
//              configuring OV5640 for 1280x720@60fps 8-bit Raw Bayer RGGB.
// ============================================================================

module ov5640_sccb_init #(
  parameter int unsigned CLK_FREQ_HZ = 50_000_000,
  parameter int unsigned I2C_FREQ_HZ = 100_000
) (
  input  logic clk_i,
  input  logic rst_ni,
  input  logic start_i,

  output logic sccb_scl_o,
  output logic sccb_sda_oe_o, // 1 = drive low, 0 = tri-state (pull-up high)
  output logic init_done_o
);

  localparam int unsigned DIV_CNT = CLK_FREQ_HZ / (I2C_FREQ_HZ * 4);
  localparam int unsigned NUM_REGS = 8;

  // Compact core register sequence (Soft Reset -> System Clock -> 720p Raw Bayer)
  function automatic logic [23:0] get_init_reg(input logic [3:0] idx);
    unique case (idx)
      4'd0:    return 24'h3103_11; // System clock from PLL
      4'd1:    return 24'h3008_82; // Software reset
      4'd2:    return 24'h3008_42; // Power down during config
      4'd3:    return 24'h3034_18; // 8-bit mode
      4'd4:    return 24'h4300_F8; // Format: Raw Bayer RGGB
      4'd5:    return 24'h3808_05; // Output width high (1280 = 0x0500)
      4'd6:    return 24'h3809_00; // Output width low
      4'd7:    return 24'h3008_02; // Wake up & start streaming
      default: return 24'h3008_02;
    endcase
  endfunction

  typedef enum logic [2:0] {
    ST_IDLE  = 3'd0,
    ST_START = 3'd1,
    ST_BIT   = 3'd2,
    ST_STOP  = 3'd3,
    ST_DONE  = 3'd4
  } state_e;

  state_e      state_q;
  logic [15:0] div_cnt_q;
  logic [1:0]  phase_q;
  logic [3:0]  reg_idx_q;
  logic [5:0]  bit_idx_q;
  logic [35:0] shift_q; // 4 bytes * (8 data + 1 ACK/don't-care bit)

  logic tick;
  assign tick = (div_cnt_q == DIV_CNT[15:0] - 16'd1);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q       <= ST_IDLE;
      div_cnt_q     <= 16'd0;
      phase_q       <= 2'd0;
      reg_idx_q     <= 4'd0;
      bit_idx_q     <= 6'd0;
      shift_q       <= 36'd0;
      sccb_scl_o    <= 1'b1;
      sccb_sda_oe_o <= 1'b0;
      init_done_o   <= 1'b0;
    end else begin
      if (state_q == ST_IDLE) begin
        sccb_scl_o    <= 1'b1;
        sccb_sda_oe_o <= 1'b0;
        div_cnt_q     <= 16'd0;
        if (start_i) begin
          logic [23:0] cfg;
          cfg        = get_init_reg(4'd0);
          // 0x78 OV5640 write ID + 16-bit reg addr + 8-bit reg val (with 1'b1 ACK slots)
          shift_q    <= {8'h78, 1'b1, cfg[23:16], 1'b1, cfg[15:8], 1'b1, cfg[7:0], 1'b1};
          reg_idx_q  <= 4'd0;
          bit_idx_q  <= 6'd0;
          phase_q    <= 2'd0;
          state_q    <= ST_START;
        end
      end else if (state_q == ST_DONE) begin
        sccb_scl_o    <= 1'b1;
        sccb_sda_oe_o <= 1'b0;
        init_done_o   <= 1'b1;
      end else begin
        if (tick) begin
          div_cnt_q <= 16'd0;
          phase_q   <= phase_q + 2'd1;

          unique case (state_q)
            ST_START: begin
              if (phase_q == 2'd0) begin sccb_scl_o <= 1'b1; sccb_sda_oe_o <= 1'b0; end
              if (phase_q == 2'd1) begin sccb_scl_o <= 1'b1; sccb_sda_oe_o <= 1'b1; end
              if (phase_q == 2'd2) begin sccb_scl_o <= 1'b0; sccb_sda_oe_o <= 1'b1; end
              if (phase_q == 2'd3) begin state_q <= ST_BIT; bit_idx_q <= 6'd0; end
            end

            ST_BIT: begin
              if (phase_q == 2'd0) begin
                sccb_scl_o    <= 1'b0;
                sccb_sda_oe_o <= ~shift_q[35];
              end else if (phase_q == 2'd1) begin
                sccb_scl_o <= 1'b1;
              end else if (phase_q == 2'd2) begin
                sccb_scl_o <= 1'b1;
              end else begin
                sccb_scl_o <= 1'b0;
                shift_q    <= {shift_q[34:0], 1'b1};
                if (bit_idx_q == 6'd35) begin
                  state_q <= ST_STOP;
                end else begin
                  bit_idx_q <= bit_idx_q + 6'd1;
                end
              end
            end

            ST_STOP: begin
              if (phase_q == 2'd0) begin sccb_scl_o <= 1'b0; sccb_sda_oe_o <= 1'b1; end
              if (phase_q == 2'd1) begin sccb_scl_o <= 1'b1; sccb_sda_oe_o <= 1'b1; end
              if (phase_q == 2'd2) begin sccb_scl_o <= 1'b1; sccb_sda_oe_o <= 1'b0; end
              if (phase_q == 2'd3) begin
                if (reg_idx_q == NUM_REGS[3:0] - 4'd1) begin
                  state_q <= ST_DONE;
                end else begin
                  logic [23:0] cfg_next;
                  cfg_next  = get_init_reg(reg_idx_q + 4'd1);
                  reg_idx_q <= reg_idx_q + 4'd1;
                  shift_q   <= {8'h78, 1'b1, cfg_next[23:16], 1'b1, cfg_next[15:8], 1'b1, cfg_next[7:0], 1'b1};
                  state_q   <= ST_START;
                end
              end
            end

            default: state_q <= ST_IDLE;
          endcase
        end else begin
          div_cnt_q <= div_cnt_q + 16'd1;
        end
      end
    end
  end

endmodule
