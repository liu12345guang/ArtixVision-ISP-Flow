// ============================================================================
// File: axi_lite_regfile.sv
// Description: Hand-written AXI4-Lite Slave CSR Register Bank.
//              Supports independent AW/W channel arrival ordering without
//              deadlock, byte-level WSTRB masking, and inline SVA assertions.
// ============================================================================

module axi_lite_regfile
  import artixvision_pkg::*;
(
  input  logic                   clk_i,
  input  logic                   rst_ni,

  // AXI4-Lite Slave Write Address Channel
  input  logic [AXIL_ADDR_W-1:0] s_axil_awaddr_i,
  input  logic                   s_axil_awvalid_i,
  output logic                   s_axil_awready_o,

  // AXI4-Lite Slave Write Data Channel
  input  logic [AXIL_DATA_W-1:0] s_axil_wdata_i,
  input  logic [3:0]             s_axil_wstrb_i,
  input  logic                   s_axil_wvalid_i,
  output logic                   s_axil_wready_o,

  // AXI4-Lite Slave Write Response Channel
  output logic [1:0]             s_axil_bresp_o,
  output logic                   s_axil_bvalid_o,
  input  logic                   s_axil_bready_i,

  // AXI4-Lite Slave Read Address Channel
  input  logic [AXIL_ADDR_W-1:0] s_axil_araddr_i,
  input  logic                   s_axil_arvalid_i,
  output logic                   s_axil_arready_o,

  // AXI4-Lite Slave Read Data Channel
  output logic [AXIL_DATA_W-1:0] s_axil_rdata_o,
  output logic [1:0]             s_axil_rresp_o,
  output logic                   s_axil_rvalid_o,
  input  logic                   s_axil_rready_i,

  // Control Outputs to Datapath
  output logic                   isp_en_o,
  output logic                   flow_en_o,
  output logic                   udp_en_o,
  output logic                   split_screen_o,
  output logic [7:0]             awb_r_gain_o,
  output logic [7:0]             awb_g_gain_o,
  output logic [7:0]             awb_b_gain_o,
  output logic                   gamma_en_o,
  output logic                   gauss_en_o,
  output logic [15:0]            flow_det_thresh_o,
  output logic [15:0]            flow_mag_thresh_o,
  output logic [31:0]            udp_dest_ip_o,
  output logic [15:0]            udp_src_port_o,
  output logic [15:0]            udp_dst_port_o,

  // Live Status Inputs from Datapath
  input  logic                   ddr_cal_done_i,
  input  logic                   hdmi_locked_i,
  input  logic [1:0]             active_fb_i,
  input  logic [7:0]             ae_luma_mean_i,
  input  logic [15:0]            frame_cnt_i,
  input  logic [15:0]            flow_motion_cnt_i,
  input  logic [15:0]            flow_max_mag_i,
  input  logic [15:0]            arb_hdmi_urgent_cnt_i,
  input  logic [15:0]            arb_total_burst_cnt_i
);

  // --------------------------------------------------------------------------
  // Write Channel Decoupled Latches (AW and W may arrive in any order)
  // --------------------------------------------------------------------------
  logic                   aw_captured_q;
  logic [AXIL_ADDR_W-1:0] aw_addr_q;
  logic                   w_captured_q;
  logic [AXIL_DATA_W-1:0] w_data_q;
  logic [3:0]             w_strb_q;
  logic                   bvalid_q;

  logic aw_fire;
  logic w_fire;
  logic do_write;

  assign s_axil_awready_o = !aw_captured_q && !bvalid_q;
  assign s_axil_wready_o  = !w_captured_q  && !bvalid_q;

  assign aw_fire  = s_axil_awvalid_i && s_axil_awready_o;
  assign w_fire   = s_axil_wvalid_i  && s_axil_wready_o;
  assign do_write = (aw_captured_q || aw_fire) && (w_captured_q || w_fire) && !bvalid_q;

  logic [AXIL_ADDR_W-1:0] wr_addr_eff;
  logic [AXIL_DATA_W-1:0] wr_data_eff;
  logic [3:0]             wr_strb_eff;

  assign wr_addr_eff = aw_captured_q ? aw_addr_q : s_axil_awaddr_i;
  assign wr_data_eff = w_captured_q  ? w_data_q  : s_axil_wdata_i;
  assign wr_strb_eff = w_captured_q  ? w_strb_q  : s_axil_wstrb_i;

  // --------------------------------------------------------------------------
  // RW CSR Registers
  // --------------------------------------------------------------------------
  logic [31:0] reg_ctrl_q;
  logic [31:0] reg_awb_gain_q;
  logic [31:0] reg_gamma_cfg_q;
  logic [31:0] reg_flow_thresh_q;
  logic [31:0] reg_udp_dest_ip_q;
  logic [31:0] reg_udp_ports_q;

  function automatic logic [31:0] apply_wstrb(
    input logic [31:0] old_val,
    input logic [31:0] new_val,
    input logic [3:0]  strb
  );
    logic [31:0] res;
    for (int b = 0; b < 4; b++) begin
      res[b*8 +: 8] = strb[b] ? new_val[b*8 +: 8] : old_val[b*8 +: 8];
    end
    return res;
  endfunction

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      aw_captured_q     <= 1'b0;
      aw_addr_q         <= '0;
      w_captured_q      <= 1'b0;
      w_data_q          <= '0;
      w_strb_q          <= '0;
      bvalid_q          <= 1'b0;
      reg_ctrl_q        <= 32'h0000_0007; // ISP, Flow, UDP enabled by default
      reg_awb_gain_q    <= 32'h80_00_80_80; // 1.0x gain (UQ1.7 = 128)
      reg_gamma_cfg_q   <= 32'h0000_0003; // Gamma + 3x3 Gauss enabled
      reg_flow_thresh_q <= 32'h0010_0400; // mag_thresh=16, det_min=1024
      reg_udp_dest_ip_q <= 32'hC0_A8_01_0A; // 192.168.1.10
      reg_udp_ports_q   <= {UDP_DATA_PORT, UDP_DATA_PORT};
    end else begin
      if (do_write) begin
        aw_captured_q <= 1'b0;
        w_captured_q  <= 1'b0;
        bvalid_q      <= 1'b1;

        unique case (wr_addr_eff)
          REG_CTRL:          reg_ctrl_q        <= apply_wstrb(reg_ctrl_q,        wr_data_eff, wr_strb_eff);
          REG_ISP_AWB_GAIN:  reg_awb_gain_q    <= apply_wstrb(reg_awb_gain_q,    wr_data_eff, wr_strb_eff);
          REG_ISP_GAMMA_CFG: reg_gamma_cfg_q   <= apply_wstrb(reg_gamma_cfg_q,   wr_data_eff, wr_strb_eff);
          REG_FLOW_THRESH:   reg_flow_thresh_q <= apply_wstrb(reg_flow_thresh_q, wr_data_eff, wr_strb_eff);
          REG_UDP_DEST_IP:   reg_udp_dest_ip_q <= apply_wstrb(reg_udp_dest_ip_q, wr_data_eff, wr_strb_eff);
          REG_UDP_PORTS:     reg_udp_ports_q   <= apply_wstrb(reg_udp_ports_q,   wr_data_eff, wr_strb_eff);
          default:           ; // RO or unmapped addresses safely ignored (OKAY response)
        endcase
      end else begin
        if (aw_fire) begin
          aw_captured_q <= 1'b1;
          aw_addr_q     <= s_axil_awaddr_i;
        end
        if (w_fire) begin
          w_captured_q <= 1'b1;
          w_data_q     <= s_axil_wdata_i;
          w_strb_q     <= s_axil_wstrb_i;
        end
        if (bvalid_q && s_axil_bready_i) begin
          bvalid_q <= 1'b0;
        end
      end
    end
  end

  assign s_axil_bvalid_o = bvalid_q;
  assign s_axil_bresp_o  = 2'b00; // OKAY

  // --------------------------------------------------------------------------
  // Read Channel
  // --------------------------------------------------------------------------
  logic                   rvalid_q;
  logic [AXIL_DATA_W-1:0] rdata_q;
  logic                   ar_fire;

  assign s_axil_arready_o = !rvalid_q || s_axil_rready_i;
  assign ar_fire          = s_axil_arvalid_i && s_axil_arready_o;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rvalid_q <= 1'b0;
      rdata_q  <= '0;
    end else begin
      if (ar_fire) begin
        rvalid_q <= 1'b1;
        unique case (s_axil_araddr_i)
          REG_VERSION:       rdata_q <= HW_VERSION_ID;
          REG_CTRL:          rdata_q <= reg_ctrl_q;
          REG_ISP_AWB_GAIN:  rdata_q <= reg_awb_gain_q;
          REG_ISP_GAMMA_CFG: rdata_q <= reg_gamma_cfg_q;
          REG_FLOW_THRESH:   rdata_q <= reg_flow_thresh_q;
          REG_UDP_DEST_IP:   rdata_q <= reg_udp_dest_ip_q;
          REG_UDP_PORTS:     rdata_q <= reg_udp_ports_q;
          REG_STATUS:        rdata_q <= {28'd0, active_fb_i, hdmi_locked_i, ddr_cal_done_i};
          REG_AE_LUMA_MEAN:  rdata_q <= {frame_cnt_i, 8'd0, ae_luma_mean_i};
          REG_FLOW_MOTION:   rdata_q <= {flow_max_mag_i, flow_motion_cnt_i};
          REG_ARB_QOS_STATS: rdata_q <= {arb_total_burst_cnt_i, arb_hdmi_urgent_cnt_i};
          default:           rdata_q <= 32'hDEAD_BEEF;
        endcase
      end else if (rvalid_q && s_axil_rready_i) begin
        rvalid_q <= 1'b0;
      end
    end
  end

  assign s_axil_rvalid_o = rvalid_q;
  assign s_axil_rdata_o  = rdata_q;
  assign s_axil_rresp_o  = 2'b00; // OKAY

  // --------------------------------------------------------------------------
  // Output Assignments
  // --------------------------------------------------------------------------
  assign isp_en_o          = reg_ctrl_q[0];
  assign flow_en_o         = reg_ctrl_q[1];
  assign udp_en_o          = reg_ctrl_q[2];
  assign split_screen_o    = reg_ctrl_q[3];
  assign awb_r_gain_o      = reg_awb_gain_q[7:0];
  assign awb_g_gain_o      = reg_awb_gain_q[15:8];
  assign awb_b_gain_o      = reg_awb_gain_q[31:24];
  assign gamma_en_o        = reg_gamma_cfg_q[0];
  assign gauss_en_o        = reg_gamma_cfg_q[1];
  assign flow_det_thresh_o = reg_flow_thresh_q[15:0];
  assign flow_mag_thresh_o = reg_flow_thresh_q[31:16];
  assign udp_dest_ip_o     = reg_udp_dest_ip_q;
  assign udp_dst_port_o    = reg_udp_ports_q[15:0];
  assign udp_src_port_o    = reg_udp_ports_q[31:16];

  // --------------------------------------------------------------------------
  // Inline SVA Protocol Assertions (Huawei/NVIDIA Interview Standard)
  // --------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;

  always @(posedge clk_i) begin
    f_past_valid <= 1'b1;
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      // BVALID must remain asserted until BREADY
      if ($past(s_axil_bvalid_o) && !$past(s_axil_bready_i)) begin
        assert(s_axil_bvalid_o);
      end
      // RVALID and RDATA must remain stable until RREADY
      if ($past(s_axil_rvalid_o) && !$past(s_axil_rready_i)) begin
        assert(s_axil_rvalid_o);
        assert(s_axil_rdata_o == $past(s_axil_rdata_o));
      end
    end
  end
`endif

endmodule
