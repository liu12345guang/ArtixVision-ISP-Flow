// ============================================================================
// File: triple_buf_ctrl.sv
// Description: Tear-free Triple-Buffering DDR3 Frame Scheduler.
//              Tracks 3 disjoint framebuffers (FB0, FB1, FB2) so the ISP
//              writer, HDMI/UDP reader, and Optical Flow (curr + prev frame)
//              never access the same framebuffer simultaneously.
// ============================================================================

module triple_buf_ctrl
  import artixvision_pkg::*;
(
  input  logic                  clk_i,
  input  logic                  rst_ni,

  // Pulse from ISP writer upon completing a full 720p frame write to DDR3
  input  logic                  wr_frame_done_i,

  // Pulse from HDMI VSYNC (synchronized to ui_clk) to latch newest frame
  input  logic                  rd_vsync_pulse_i,

  // Base addresses for each active consumer/producer
  output logic [AXI_ADDR_W-1:0] wr_base_addr_o,
  output logic [AXI_ADDR_W-1:0] rd_curr_base_addr_o,
  output logic [AXI_ADDR_W-1:0] rd_prev_base_addr_o,
  output logic [1:0]            active_rd_idx_o,
  output logic [15:0]           frame_cnt_o
);

  logic [1:0] wr_idx_q;
  logic [1:0] latest_idx_q;
  logic [1:0] rd_curr_idx_q;
  logic [1:0] rd_prev_idx_q;
  logic [15:0] frame_cnt_q;

  function automatic logic [AXI_ADDR_W-1:0] idx_to_addr(input logic [1:0] idx);
    unique case (idx)
      2'd0:    return DDR_FB0_BASE_ADDR;
      2'd1:    return DDR_FB1_BASE_ADDR;
      default: return DDR_FB2_BASE_ADDR;
    endcase
  endfunction

  // Pick a free buffer index in {0, 1, 2} that is neither latest nor currently read
  function automatic logic [1:0] pick_next_wr_idx(
    input logic [1:0] latest_i,
    input logic [1:0] rd_i
  );
    if (latest_i != 2'd0 && rd_i != 2'd0)      return 2'd0;
    else if (latest_i != 2'd1 && rd_i != 2'd1) return 2'd1;
    else                                       return 2'd2;
  endfunction

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      wr_idx_q      <= 2'd0;
      latest_idx_q  <= 2'd1;
      rd_curr_idx_q <= 2'd2;
      rd_prev_idx_q <= 2'd1;
      frame_cnt_q   <= 16'd0;
    end else begin
      if (wr_frame_done_i) begin
        latest_idx_q <= wr_idx_q;
        wr_idx_q     <= pick_next_wr_idx(wr_idx_q, rd_curr_idx_q);
        frame_cnt_q  <= frame_cnt_q + 16'd1;
      end

      if (rd_vsync_pulse_i) begin
        if (rd_curr_idx_q != latest_idx_q) begin
          rd_prev_idx_q <= rd_curr_idx_q;
          rd_curr_idx_q <= latest_idx_q;
        end
      end
    end
  end

  assign wr_base_addr_o      = idx_to_addr(wr_idx_q);
  assign rd_curr_base_addr_o = idx_to_addr(rd_curr_idx_q);
  assign rd_prev_base_addr_o = idx_to_addr(rd_prev_idx_q);
  assign active_rd_idx_o     = rd_curr_idx_q;
  assign frame_cnt_o         = frame_cnt_q;

endmodule
