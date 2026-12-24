// ============================================================================
// File: axi4_qos_arbiter.sv
// Description: Custom 4-Port AXI4 DDR3 QoS Arbiter for Xilinx MIG 7-Series.
//              - Write Channel: Dedicated to M0 (ISP Frame Writer) with
//                concurrent execution alongside Read Channel.
//              - Read Channel : Arbitrates M1 (CV Optical Flow), M2 (HDMI
//                Display), and M3 (Gigabit UDP Streamer) using Round-Robin
//                with strict HDMI Low-Watermark Urgent Preemption.
//              - Includes AXI4 4KB boundary assertion & live QoS telemetry.
// ============================================================================

module axi4_qos_arbiter
  import artixvision_pkg::*;
(
  input  logic                  clk_i,
  input  logic                  rst_ni,

  // Urgent QoS Watermark from HDMI Read FIFO
  input  logic                  hdmi_urgent_i,

  // --------------------------------------------------------------------------
  // Master 0: ISP Write-Only AXI4 Interface
  // --------------------------------------------------------------------------
  input  logic [AXI_ADDR_W-1:0] m0_awaddr_i,
  input  logic [7:0]            m0_awlen_i,
  input  logic [2:0]            m0_awsize_i,
  input  logic [1:0]            m0_awburst_i,
  input  logic                  m0_awvalid_i,
  output logic                  m0_awready_o,

  input  logic [AXI_DATA_W-1:0] m0_wdata_i,
  input  logic [AXI_STRB_W-1:0] m0_wstrb_i,
  input  logic                  m0_wlast_i,
  input  logic                  m0_wvalid_i,
  output logic                  m0_wready_o,

  output logic [1:0]            m0_bresp_o,
  output logic                  m0_bvalid_o,
  input  logic                  m0_bready_i,

  // --------------------------------------------------------------------------
  // Read Masters: M1 (CV), M2 (HDMI), M3 (UDP) packed arrays [0..2]
  //   idx 0 = M1 (CV Optical Flow)
  //   idx 1 = M2 (HDMI Display - Urgent QoS capable)
  //   idx 2 = M3 (UDP Streamer)
  // --------------------------------------------------------------------------
  input  logic [2:0][AXI_ADDR_W-1:0] rd_araddr_i,
  input  logic [2:0][7:0]            rd_arlen_i,
  input  logic [2:0][2:0]            rd_arsize_i,
  input  logic [2:0][1:0]            rd_arburst_i,
  input  logic [2:0]                 rd_arvalid_i,
  output logic [2:0]                 rd_arready_o,

  output logic [2:0][AXI_DATA_W-1:0] rd_rdata_o,
  output logic [2:0][1:0]            rd_rresp_o,
  output logic [2:0]                 rd_rlast_o,
  output logic [2:0]                 rd_rvalid_o,
  input  logic [2:0]                 rd_rready_i,

  // --------------------------------------------------------------------------
  // Downstream Slave Interface -> Xilinx MIG 7-Series AXI4 Port
  // --------------------------------------------------------------------------
  output logic [AXI_ID_W-1:0]   s_awid_o,
  output logic [AXI_ADDR_W-1:0] s_awaddr_o,
  output logic [7:0]            s_awlen_o,
  output logic [2:0]            s_awsize_o,
  output logic [1:0]            s_awburst_o,
  output logic                  s_awvalid_o,
  input  logic                  s_awready_i,

  output logic [AXI_DATA_W-1:0] s_wdata_o,
  output logic [AXI_STRB_W-1:0] s_wstrb_o,
  output logic                  s_wlast_o,
  output logic                  s_wvalid_o,
  input  logic                  s_wready_i,

  input  logic [AXI_ID_W-1:0]   s_bid_i,
  input  logic [1:0]            s_bresp_i,
  input  logic                  s_bvalid_i,
  output logic                  s_bready_o,

  output logic [AXI_ID_W-1:0]   s_arid_o,
  output logic [AXI_ADDR_W-1:0] s_araddr_o,
  output logic [7:0]            s_arlen_o,
  output logic [2:0]            s_arsize_o,
  output logic [1:0]            s_arburst_o,
  output logic                  s_arvalid_o,
  input  logic                  s_arready_i,

  input  logic [AXI_ID_W-1:0]   s_rid_i,
  input  logic [AXI_DATA_W-1:0] s_rdata_i,
  input  logic [1:0]            s_rresp_i,
  input  logic                  s_rlast_i,
  input  logic                  s_rvalid_i,
  output logic                  s_rready_o,

  // Telemetry Counters
  output logic [15:0]           hdmi_urgent_cnt_o,
  output logic [15:0]           total_burst_cnt_o
);

  // --------------------------------------------------------------------------
  // 1. Write Channel Pass-Through (Concurrent with Read Channel)
  // --------------------------------------------------------------------------
  assign s_awid_o     = 4'd0;
  assign s_awaddr_o   = m0_awaddr_i;
  assign s_awlen_o    = m0_awlen_i;
  assign s_awsize_o   = m0_awsize_i;
  assign s_awburst_o  = m0_awburst_i;
  assign s_awvalid_o  = m0_awvalid_i;
  assign m0_awready_o = s_awready_i;

  assign s_wdata_o    = m0_wdata_i;
  assign s_wstrb_o    = m0_wstrb_i;
  assign s_wlast_o    = m0_wlast_i;
  assign s_wvalid_o   = m0_wvalid_i;
  assign m0_wready_o  = s_wready_i;

  assign m0_bresp_o   = s_bresp_i;
  assign m0_bvalid_o  = s_bvalid_i;
  assign s_bready_o   = m0_bready_i;

  // Suppress unused bid warning cleanly
  logic unused_bid;
  assign unused_bid = |s_bid_i;

  // --------------------------------------------------------------------------
  // 2. Read Channel QoS + Round-Robin Arbiter FSM
  // --------------------------------------------------------------------------
  typedef enum logic [1:0] {
    RD_IDLE   = 2'b00,
    RD_AR_REQ = 2'b01,
    RD_DATA   = 2'b10
  } rd_state_e;

  rd_state_e   rd_state_q, rd_state_d;
  logic [1:0]  grant_idx_q, grant_idx_d;
  logic [1:0]  rr_ptr_q, rr_ptr_d;
  logic        grant_valid;
  logic [1:0]  next_grant;
  logic        urgent_preempt_hit;

  // Combinational arbitration: HDMI urgent preemption > Round-Robin
  always_comb begin
    grant_valid        = 1'b0;
    next_grant         = rr_ptr_q;
    urgent_preempt_hit = 1'b0;

    if (hdmi_urgent_i && rd_arvalid_i[1]) begin
      grant_valid        = 1'b1;
      next_grant         = 2'd1; // M2 HDMI urgent preemption
      urgent_preempt_hit = 1'b1;
    end else begin
      // 3-way Round-Robin starting from rr_ptr_q
      unique case (rr_ptr_q)
        2'd0: begin
          if (rd_arvalid_i[0])      begin grant_valid = 1'b1; next_grant = 2'd0; end
          else if (rd_arvalid_i[1]) begin grant_valid = 1'b1; next_grant = 2'd1; end
          else if (rd_arvalid_i[2]) begin grant_valid = 1'b1; next_grant = 2'd2; end
        end
        2'd1: begin
          if (rd_arvalid_i[1])      begin grant_valid = 1'b1; next_grant = 2'd1; end
          else if (rd_arvalid_i[2]) begin grant_valid = 1'b1; next_grant = 2'd2; end
          else if (rd_arvalid_i[0]) begin grant_valid = 1'b1; next_grant = 2'd0; end
        end
        default: begin
          if (rd_arvalid_i[2])      begin grant_valid = 1'b1; next_grant = 2'd2; end
          else if (rd_arvalid_i[0]) begin grant_valid = 1'b1; next_grant = 2'd0; end
          else if (rd_arvalid_i[1]) begin grant_valid = 1'b1; next_grant = 2'd1; end
        end
      endcase
    end
  end

  // Next-state logic
  always_comb begin
    rd_state_d  = rd_state_q;
    grant_idx_d = grant_idx_q;
    rr_ptr_d    = rr_ptr_q;

    unique case (rd_state_q)
      RD_IDLE: begin
        if (grant_valid) begin
          grant_idx_d = next_grant;
          rd_state_d  = RD_AR_REQ;
          // Advance RR pointer modulo 3
          if (next_grant == 2'd2) begin
            rr_ptr_d = 2'd0;
          end else begin
            rr_ptr_d = next_grant + 2'd1;
          end
        end
      end

      RD_AR_REQ: begin
        if (s_arvalid_o && s_arready_i) begin
          rd_state_d = RD_DATA;
        end
      end

      RD_DATA: begin
        if (s_rvalid_i && s_rready_o && s_rlast_i) begin
          rd_state_d = RD_IDLE;
        end
      end

      default: begin
        rd_state_d = RD_IDLE;
      end
    endcase
  end

  // Telemetry Counters
  logic [15:0] hdmi_urgent_cnt_q;
  logic [15:0] total_burst_cnt_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rd_state_q        <= RD_IDLE;
      grant_idx_q       <= 2'd0;
      rr_ptr_q          <= 2'd0;
      hdmi_urgent_cnt_q <= 16'd0;
      total_burst_cnt_q <= 16'd0;
    end else begin
      rd_state_q  <= rd_state_d;
      grant_idx_q <= grant_idx_d;
      rr_ptr_q    <= rr_ptr_d;

      if (rd_state_q == RD_IDLE && grant_valid) begin
        total_burst_cnt_q <= total_burst_cnt_q + 16'd1;
        if (urgent_preempt_hit) begin
          hdmi_urgent_cnt_q <= hdmi_urgent_cnt_q + 16'd1;
        end
      end
      if (s_awvalid_o && s_awready_i) begin
        total_burst_cnt_q <= total_burst_cnt_q + 16'd1;
      end
    end
  end

  assign hdmi_urgent_cnt_o = hdmi_urgent_cnt_q;
  assign total_burst_cnt_o = total_burst_cnt_q;

  // --------------------------------------------------------------------------
  // 3. Read Channel Multiplexing
  // --------------------------------------------------------------------------
  always_comb begin
    s_arid_o     = {2'b00, grant_idx_q} + 4'd1;
    s_araddr_o   = rd_araddr_i[grant_idx_q];
    s_arlen_o    = rd_arlen_i[grant_idx_q];
    s_arsize_o   = rd_arsize_i[grant_idx_q];
    s_arburst_o  = rd_arburst_i[grant_idx_q];
    s_arvalid_o  = (rd_state_q == RD_AR_REQ) ? rd_arvalid_i[grant_idx_q] : 1'b0;

    rd_arready_o = 3'b000;
    if (rd_state_q == RD_AR_REQ) begin
      rd_arready_o[grant_idx_q] = s_arready_i;
    end

    for (int i = 0; i < 3; i++) begin
      rd_rdata_o[i]  = s_rdata_i;
      rd_rresp_o[i]  = s_rresp_i;
      rd_rlast_o[i]  = s_rlast_i;
      rd_rvalid_o[i] = (rd_state_q == RD_DATA && grant_idx_q == i[1:0]) ? s_rvalid_i : 1'b0;
    end

    s_rready_o = (rd_state_q == RD_DATA) ? rd_rready_i[grant_idx_q] : 1'b0;
  end

  logic unused_rid;
  assign unused_rid = |s_rid_i;

  // --------------------------------------------------------------------------
  // 4. Formal / SVA Protocol & 4KB Boundary Assertions
  // --------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;

  always @(posedge clk_i) begin
    f_past_valid <= 1'b1;
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      // One-hot read grant guarantee: at most 1 master receives RVALID
      assert($onehot0(rd_rvalid_o));
      assert($onehot0(rd_arready_o));
      // Valid state invariant
      assert(rd_state_q inside {RD_IDLE, RD_AR_REQ, RD_DATA});
      // AXI4 4KB boundary check on accepted bursts (16 bytes per 128-bit beat)
      if (s_arvalid_o && s_arready_i) begin
        assert(({1'b0, s_araddr_o[11:0]} + (({5'd0, s_arlen_o} + 13'd1) << 4)) <= 13'd4096);
      end
      if (s_awvalid_o && s_awready_i) begin
        assert(({1'b0, s_awaddr_o[11:0]} + (({5'd0, s_awlen_o} + 13'd1) << 4)) <= 13'd4096);
      end
    end
  end
`endif

endmodule
