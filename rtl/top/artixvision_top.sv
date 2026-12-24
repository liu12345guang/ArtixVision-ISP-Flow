// ============================================================================
// File: artixvision_top.sv
// Description: Top-Level Integration for ArtixVision-ISP-Flow on Alientek
//              DaVinci Artix-7 XC7A35T-2FGG484I.
//              [REV-2 FIXES]:
//                1. Added u_async_fifo_udp for strict mig_ui_clk -> gmii_clk CDC.
//                2. Packed {flow_motion_flag, flow_mag, rgb565} into
//                   u_async_fifo_hdmi (25-bit) to eliminate flow->HDMI CDC hazard.
//                3. Added 16-beat AXI4 write burst counter & 256B address
//                   generator so m0_wlast_i strictly obeys AXI4 burst protocol.
// ============================================================================

module artixvision_top
  import artixvision_pkg::*;
(
  // Clocks & Resets (External MMCM / MIG provides locked clocks)
  input  logic                  cam_pclk_i,
  input  logic                  cam_rst_ni,
  input  logic                  mig_ui_clk_i,
  input  logic                  mig_ui_rst_ni,
  input  logic                  hdmi_pix_clk_i,
  input  logic                  hdmi_pix_rst_ni,
  input  logic                  gmii_clk_i,
  input  logic                  gmii_rst_ni,

  // Board Status Inputs
  input  logic                  ddr_cal_done_i,
  input  logic                  hdmi_locked_i,

  // OV5640 Camera Raw Bayer Stream
  input  logic                  cam_vsync_i,
  input  logic                  cam_href_i,
  input  logic [7:0]            cam_data_i,

  // External Xilinx MIG 7-Series AXI4 Slave Interface
  output logic [AXI_ID_W-1:0]   mig_awid_o,
  output logic [AXI_ADDR_W-1:0] mig_awaddr_o,
  output logic [7:0]            mig_awlen_o,
  output logic [2:0]            mig_awsize_o,
  output logic [1:0]            mig_awburst_o,
  output logic                  mig_awvalid_o,
  input  logic                  mig_awready_i,

  output logic [AXI_DATA_W-1:0] mig_wdata_o,
  output logic [AXI_STRB_W-1:0] mig_wstrb_o,
  output logic                  mig_wlast_o,
  output logic                  mig_wvalid_o,
  input  logic                  mig_wready_i,

  input  logic [AXI_ID_W-1:0]   mig_bid_i,
  input  logic [1:0]            mig_bresp_i,
  input  logic                  mig_bvalid_i,
  output logic                  mig_bready_o,

  output logic [AXI_ID_W-1:0]   mig_arid_o,
  output logic [AXI_ADDR_W-1:0] mig_araddr_o,
  output logic [7:0]            mig_arlen_o,
  output logic [2:0]            mig_arsize_o,
  output logic [1:0]            mig_arburst_o,
  output logic                  mig_arvalid_o,
  input  logic                  mig_arready_i,

  input  logic [AXI_ID_W-1:0]   mig_rid_i,
  input  logic [AXI_DATA_W-1:0] mig_rdata_i,
  input  logic [1:0]            mig_rresp_i,
  input  logic                  mig_rlast_i,
  input  logic                  mig_rvalid_i,
  output logic                  mig_rready_o,

  // HDMI Pixel Timing & RGB888 Output (to TMDS Serializer)
  input  logic                  hdmi_vsync_i,
  input  logic                  hdmi_de_i,
  input  logic [10:0]           hdmi_x_i,
  input  logic [10:0]           hdmi_y_i,
  output logic                  hdmi_de_o,
  output logic [23:0]           hdmi_rgb888_o,

  // Gigabit Ethernet GMII Interface (to RGMII IDDR/ODDR PHY)
  output logic                  gmii_tx_en_o,
  output logic [7:0]            gmii_txd_o,
  input  logic                  gmii_rx_dv_i,
  input  logic [7:0]            gmii_rxd_i
);

  // --------------------------------------------------------------------------
  // 1. CSR Control & Telemetry Wires (mig_ui_clk domain)
  // --------------------------------------------------------------------------
  logic        isp_en, flow_en, udp_en, split_screen;
  logic [7:0]  awb_r_gain, awb_g_gain, awb_b_gain;
  logic        gamma_en, gauss_en;
  logic [15:0] flow_det_thresh, flow_mag_thresh;
  logic [31:0] udp_dest_ip;
  logic [15:0] udp_src_port, udp_dst_port;

  logic [1:0]  active_fb;
  logic [7:0]  ae_luma_mean_cam, ae_luma_mean_ui;
  logic [15:0] frame_cnt;
  logic [15:0] flow_motion_cnt, flow_max_mag;
  logic [15:0] arb_hdmi_urgent_cnt, arb_total_burst_cnt;

  logic [AXIL_ADDR_W-1:0] axil_awaddr, axil_araddr;
  logic [AXIL_DATA_W-1:0] axil_wdata, axil_rdata;
  logic [3:0]             axil_wstrb;
  logic [1:0]             axil_bresp, axil_rresp;
  logic                   axil_awvalid, axil_awready;
  logic                   axil_wvalid,  axil_wready;
  logic                   axil_bvalid,  axil_bready;
  logic                   axil_arvalid, axil_arready;
  logic                   axil_rvalid,  axil_rready;

  // --------------------------------------------------------------------------
  // 2. Camera Clock Domain: 720p60 3A ISP Pipeline
  // --------------------------------------------------------------------------
  logic        isp_rgb565_valid;
  logic [15:0] isp_rgb565_data;
  logic        isp_gray_valid;
  logic [7:0]  isp_gray_data;

  isp_pipeline_top #(
    .IMG_W (FRAME_WIDTH)
  ) u_isp_pipeline (
    .clk_i          (cam_pclk_i),
    .rst_ni         (cam_rst_ni),
    .frame_start_i  (cam_vsync_i),
    .isp_en_i       (isp_en),
    .split_screen_i (split_screen),
    .awb_r_gain_i   (awb_r_gain),
    .awb_g_gain_i   (awb_g_gain),
    .awb_b_gain_i   (awb_b_gain),
    .gamma_en_i     (gamma_en),
    .gauss_en_i     (gauss_en),
    .raw_valid_i    (cam_href_i),
    .raw_data_i     (cam_data_i),
    .rgb565_valid_o (isp_rgb565_valid),
    .rgb565_data_o  (isp_rgb565_data),
    .gray_valid_o   (isp_gray_valid),
    .gray_data_o    (isp_gray_data),
    .ae_luma_mean_o (ae_luma_mean_cam)
  );

  sync_2ff #(.WIDTH(8)) u_sync_ae (
    .clk_i (mig_ui_clk_i), .rst_ni (mig_ui_rst_ni),
    .d_i   (ae_luma_mean_cam), .q_o (ae_luma_mean_ui)
  );

  logic cam_vsync_ui, hdmi_vsync_ui;
  sync_2ff #(.WIDTH(1)) u_sync_cam_vs (
    .clk_i (mig_ui_clk_i), .rst_ni (mig_ui_rst_ni),
    .d_i   (cam_vsync_i), .q_o (cam_vsync_ui)
  );
  sync_2ff #(.WIDTH(1)) u_sync_hdmi_vs (
    .clk_i (mig_ui_clk_i), .rst_ni (mig_ui_rst_ni),
    .d_i   (hdmi_vsync_i), .q_o (hdmi_vsync_ui)
  );

  logic        isp_fifo_full, isp_fifo_empty;
  logic [9:0]  isp_fifo_wr_lvl, isp_fifo_rd_lvl;
  logic [23:0] isp_fifo_rd_data;
  logic        m0_awready, m0_wready;

  async_fifo #(
    .DATA_W (24),
    .ADDR_W (9)
  ) u_async_fifo_isp (
    .wr_clk_i   (cam_pclk_i),
    .wr_rst_ni  (cam_rst_ni),
    .wr_en_i    (isp_rgb565_valid),
    .wr_data_i  ({isp_gray_data, isp_rgb565_data}),
    .wr_full_o  (isp_fifo_full),
    .wr_level_o (isp_fifo_wr_lvl),
    .rd_clk_i   (mig_ui_clk_i),
    .rd_rst_ni  (mig_ui_rst_ni),
    .rd_en_i    (!isp_fifo_empty && m0_wready),
    .rd_data_o  (isp_fifo_rd_data),
    .rd_empty_o (isp_fifo_empty),
    .rd_level_o (isp_fifo_rd_lvl)
  );

  // --------------------------------------------------------------------------
  // 3. MIG UI Clock Domain: Triple-Buffer + 16-Beat Burst Writer + AXI4 Arbiter
  // --------------------------------------------------------------------------
  logic [AXI_ADDR_W-1:0] wr_base_addr, rd_curr_base_addr, rd_prev_base_addr;
  logic cam_vsync_d1_q, hdmi_vsync_d1_q;
  logic wr_frame_done_pulse, rd_vsync_pulse;

  always_ff @(posedge mig_ui_clk_i or negedge mig_ui_rst_ni) begin
    if (!mig_ui_rst_ni) begin
      cam_vsync_d1_q  <= 1'b0;
      hdmi_vsync_d1_q <= 1'b0;
    end else begin
      cam_vsync_d1_q  <= cam_vsync_ui;
      hdmi_vsync_d1_q <= hdmi_vsync_ui;
    end
  end

  assign wr_frame_done_pulse = cam_vsync_ui && !cam_vsync_d1_q;
  assign rd_vsync_pulse      = hdmi_vsync_ui && !hdmi_vsync_d1_q;

  triple_buf_ctrl u_triple_buf (
    .clk_i               (mig_ui_clk_i),
    .rst_ni              (mig_ui_rst_ni),
    .wr_frame_done_i     (wr_frame_done_pulse),
    .rd_vsync_pulse_i    (rd_vsync_pulse),
    .wr_base_addr_o      (wr_base_addr),
    .rd_curr_base_addr_o (rd_curr_base_addr),
    .rd_prev_base_addr_o (rd_prev_base_addr),
    .active_rd_idx_o     (active_fb),
    .frame_cnt_o         (frame_cnt)
  );

  // Strict 16-Beat AXI4 Write Burst Sequencer (256B per burst, 4KB-aligned)
  logic [3:0]            wr_beat_cnt_q;
  logic [AXI_ADDR_W-1:0] wr_offset_q;
  logic                  wr_aw_pending_q;
  logic                  m0_wvalid, m0_wlast, m0_awvalid;

  assign m0_awvalid = wr_aw_pending_q && ddr_cal_done_i;
  assign m0_wvalid  = !isp_fifo_empty && ddr_cal_done_i && !wr_aw_pending_q;
  assign m0_wlast   = (wr_beat_cnt_q == 4'd15);

  always_ff @(posedge mig_ui_clk_i or negedge mig_ui_rst_ni) begin
    if (!mig_ui_rst_ni) begin
      wr_beat_cnt_q   <= 4'd0;
      wr_offset_q     <= '0;
      wr_aw_pending_q <= 1'b0;
    end else if (wr_frame_done_pulse) begin
      wr_beat_cnt_q   <= 4'd0;
      wr_offset_q     <= '0;
      wr_aw_pending_q <= 1'b0;
    end else begin
      if (!wr_aw_pending_q && (isp_fifo_rd_lvl >= 10'd16) && (wr_beat_cnt_q == 4'd0)) begin
        wr_aw_pending_q <= 1'b1;
      end else if (m0_awvalid && m0_awready) begin
        wr_aw_pending_q <= 1'b0;
      end

      if (m0_wvalid && m0_wready) begin
        if (m0_wlast) begin
          wr_beat_cnt_q <= 4'd0;
          wr_offset_q   <= wr_offset_q + 28'd256; // 16 beats * 16 bytes
        end else begin
          wr_beat_cnt_q <= wr_beat_cnt_q + 4'd1;
        end
      end
    end
  end

  // HDMI Read CDC FIFO + Low-Watermark Urgent QoS Signal
  logic        hdmi_fifo_full, hdmi_fifo_empty;
  logic [9:0]  hdmi_fifo_wr_lvl, hdmi_fifo_rd_lvl;
  logic [24:0] hdmi_fifo_rd_data;
  logic        hdmi_urgent;

  assign hdmi_urgent = (hdmi_fifo_wr_lvl < 10'd128);

  logic [2:0][AXI_ADDR_W-1:0] rd_araddr;
  logic [2:0][7:0]            rd_arlen;
  logic [2:0][2:0]            rd_arsize;
  logic [2:0][1:0]            rd_arburst;
  logic [2:0]                 rd_arvalid;
  logic [2:0]                 rd_arready;
  logic [2:0][AXI_DATA_W-1:0] rd_rdata;
  logic [2:0][1:0]            rd_rresp;
  logic [2:0]                 rd_rlast;
  logic [2:0]                 rd_rvalid;
  logic [2:0]                 rd_rready;

  assign rd_araddr[0]  = rd_prev_base_addr;
  assign rd_araddr[1]  = rd_curr_base_addr;
  assign rd_araddr[2]  = rd_curr_base_addr;
  assign rd_arlen      = {8'd15, 8'd15, 8'd15};
  assign rd_arsize     = {3'd4, 3'd4, 3'd4};
  assign rd_arburst    = {2'b01, 2'b01, 2'b01};
  assign rd_arvalid    = {udp_en && ddr_cal_done_i, hdmi_urgent && ddr_cal_done_i, flow_en && ddr_cal_done_i};
  assign rd_rready     = 3'b111;

  axi4_qos_arbiter u_axi4_arbiter (
    .clk_i               (mig_ui_clk_i),
    .rst_ni              (mig_ui_rst_ni),
    .hdmi_urgent_i       (hdmi_urgent),
    .m0_awaddr_i         (wr_base_addr + wr_offset_q),
    .m0_awlen_i          (8'd15),
    .m0_awsize_i         (3'd4),
    .m0_awburst_i        (2'b01),
    .m0_awvalid_i        (m0_awvalid),
    .m0_awready_o        (m0_awready),
    .m0_wdata_i          ({8{isp_fifo_rd_data[15:0]}}),
    .m0_wstrb_i          (16'hFFFF),
    .m0_wlast_i          (m0_wlast),
    .m0_wvalid_i         (m0_wvalid),
    .m0_wready_o         (m0_wready),
    .m0_bresp_o          (),
    .m0_bvalid_o         (),
    .m0_bready_i         (1'b1),
    .rd_araddr_i         (rd_araddr),
    .rd_arlen_i          (rd_arlen),
    .rd_arsize_i         (rd_arsize),
    .rd_arburst_i        (rd_arburst),
    .rd_arvalid_i        (rd_arvalid),
    .rd_arready_o        (rd_arready),
    .rd_rdata_o          (rd_rdata),
    .rd_rresp_o          (rd_rresp),
    .rd_rlast_o          (rd_rlast),
    .rd_rvalid_o         (rd_rvalid),
    .rd_rready_i         (rd_rready),
    .s_awid_o            (mig_awid_o),
    .s_awaddr_o          (mig_awaddr_o),
    .s_awlen_o           (mig_awlen_o),
    .s_awsize_o          (mig_awsize_o),
    .s_awburst_o         (mig_awburst_o),
    .s_awvalid_o         (mig_awvalid_o),
    .s_awready_i         (mig_awready_i),
    .s_wdata_o           (mig_wdata_o),
    .s_wstrb_o           (mig_wstrb_o),
    .s_wlast_o           (mig_wlast_o),
    .s_wvalid_o          (mig_wvalid_o),
    .s_wready_i          (mig_wready_i),
    .s_bid_i             (mig_bid_i),
    .s_bresp_i           (mig_bresp_i),
    .s_bvalid_i          (mig_bvalid_i),
    .s_bready_o          (mig_bready_o),
    .s_arid_o            (mig_arid_o),
    .s_araddr_o          (mig_araddr_o),
    .s_arlen_o           (mig_arlen_o),
    .s_arsize_o          (mig_arsize_o),
    .s_arburst_o         (mig_arburst_o),
    .s_arvalid_o         (mig_arvalid_o),
    .s_arready_i         (mig_arready_i),
    .s_rid_i             (mig_rid_i),
    .s_rdata_i           (mig_rdata_i),
    .s_rresp_i           (mig_rresp_i),
    .s_rlast_i           (mig_rlast_i),
    .s_rvalid_i          (mig_rvalid_i),
    .s_rready_o          (mig_rready_o),
    .hdmi_urgent_cnt_o   (arb_hdmi_urgent_cnt),
    .total_burst_cnt_o   (arb_total_burst_cnt)
  );

  // Lucas-Kanade Hardware Optical Flow Core
  logic              flow_valid;
  logic signed [7:0] flow_u, flow_v;
  logic [7:0]        flow_mag;
  logic              flow_motion_flag;

  lk_optical_flow_core #(
    .IMG_W (FRAME_WIDTH)
  ) u_lk_flow (
    .clk_i              (mig_ui_clk_i),
    .rst_ni             (mig_ui_rst_ni),
    .frame_start_i      (wr_frame_done_pulse),
    .flow_en_i          (flow_en),
    .det_min_thresh_i   (flow_det_thresh),
    .mag_thresh_i       (flow_mag_thresh),
    .pix_valid_i        (!isp_fifo_empty),
    .curr_gray_i        (isp_fifo_rd_data[23:16]),
    .prev_gray_i        (rd_rdata[0][7:0]),
    .flow_valid_o       (flow_valid),
    .flow_u_o           (flow_u),
    .flow_v_o           (flow_v),
    .flow_mag_o         (flow_mag),
    .motion_flag_o      (flow_motion_flag),
    .motion_pixel_cnt_o (flow_motion_cnt),
    .max_mag_o          (flow_max_mag)
  );

  // --------------------------------------------------------------------------
  // 4. HDMI Pixel Clock Domain: 25-bit CDC FIFO ({motion, mag, rgb565}) + OSD
  // --------------------------------------------------------------------------
  async_fifo #(
    .DATA_W (25),
    .ADDR_W (9)
  ) u_async_fifo_hdmi (
    .wr_clk_i   (mig_ui_clk_i),
    .wr_rst_ni  (mig_ui_rst_ni),
    .wr_en_i    (rd_rvalid[1]),
    .wr_data_i  ({flow_motion_flag, flow_mag, rd_rdata[1][15:0]}),
    .wr_full_o  (hdmi_fifo_full),
    .wr_level_o (hdmi_fifo_wr_lvl),
    .rd_clk_i   (hdmi_pix_clk_i),
    .rd_rst_ni  (hdmi_pix_rst_ni),
    .rd_en_i    (hdmi_de_i),
    .rd_data_o  (hdmi_fifo_rd_data),
    .rd_empty_o (hdmi_fifo_empty),
    .rd_level_o (hdmi_fifo_rd_lvl)
  );

  hdmi_osd_overlay u_hdmi_osd (
    .pix_clk_i         (hdmi_pix_clk_i),
    .pix_rst_ni        (hdmi_pix_rst_ni),
    .split_screen_i    (split_screen),
    .flow_overlay_en_i (flow_en),
    .de_i              (hdmi_de_i),
    .x_i               (hdmi_x_i),
    .y_i               (hdmi_y_i),
    .rgb565_i          (hdmi_fifo_rd_data[15:0]),
    .motion_flag_i     (hdmi_fifo_rd_data[24]),
    .flow_mag_i        (hdmi_fifo_rd_data[23:16]),
    .de_o              (hdmi_de_o),
    .rgb888_o          (hdmi_rgb888_o)
  );

  // --------------------------------------------------------------------------
  // 5. Gigabit Ethernet GMII Domain: UDP TX CDC FIFO + UDP Stack + Ctrl Bridge
  // --------------------------------------------------------------------------
  logic       udp_tx_fifo_empty, udp_tx_ready;
  logic [8:0] udp_tx_fifo_rd_data;

  async_fifo #(
    .DATA_W (9),
    .ADDR_W (9)
  ) u_async_fifo_udp_tx (
    .wr_clk_i   (mig_ui_clk_i),
    .wr_rst_ni  (mig_ui_rst_ni),
    .wr_en_i    (rd_rvalid[2]),
    .wr_data_i  ({rd_rlast[2], rd_rdata[2][7:0]}),
    .wr_full_o  (),
    .wr_level_o (),
    .rd_clk_i   (gmii_clk_i),
    .rd_rst_ni  (gmii_rst_ni),
    .rd_en_i    (!udp_tx_fifo_empty && udp_tx_ready),
    .rd_data_o  (udp_tx_fifo_rd_data),
    .rd_empty_o (udp_tx_fifo_empty),
    .rd_level_o ()
  );

  logic       ctrl_rx_valid_gmii, ctrl_rx_last_gmii;
  logic [7:0] ctrl_rx_data_gmii;
  logic       ctrl_fifo_empty;
  logic [8:0] ctrl_fifo_rd_data;

  rgmii_udp_stack u_udp_stack (
    .gmii_clk_i         (gmii_clk_i),
    .gmii_rst_ni        (gmii_rst_ni),
    .udp_en_i           (udp_en),
    .dst_mac_i          (48'hFF_FF_FF_FF_FF_FF),
    .dst_ip_i           (udp_dest_ip),
    .src_port_i         (udp_src_port),
    .dst_port_i         (udp_dst_port),
    .tx_payload_valid_i (!udp_tx_fifo_empty),
    .tx_payload_ready_o (udp_tx_ready),
    .tx_payload_data_i  (udp_tx_fifo_rd_data[7:0]),
    .tx_payload_len_i   (16'd1280),
    .tx_payload_last_i  (udp_tx_fifo_rd_data[8]),
    .gmii_tx_en_o       (gmii_tx_en_o),
    .gmii_txd_o         (gmii_txd_o),
    .gmii_rx_dv_i       (gmii_rx_dv_i),
    .gmii_rxd_i         (gmii_rxd_i),
    .ctrl_rx_valid_o    (ctrl_rx_valid_gmii),
    .ctrl_rx_data_o     (ctrl_rx_data_gmii),
    .ctrl_rx_last_o     (ctrl_rx_last_gmii)
  );

  async_fifo #(
    .DATA_W (9),
    .ADDR_W (6)
  ) u_async_fifo_ctrl (
    .wr_clk_i   (gmii_clk_i),
    .wr_rst_ni  (gmii_rst_ni),
    .wr_en_i    (ctrl_rx_valid_gmii),
    .wr_data_i  ({ctrl_rx_last_gmii, ctrl_rx_data_gmii}),
    .wr_full_o  (),
    .wr_level_o (),
    .rd_clk_i   (mig_ui_clk_i),
    .rd_rst_ni  (mig_ui_rst_ni),
    .rd_en_i    (!ctrl_fifo_empty),
    .rd_data_o  (ctrl_fifo_rd_data),
    .rd_empty_o (ctrl_fifo_empty),
    .rd_level_o ()
  );

  udp_to_axilite_bridge u_udp_axilite (
    .clk_i            (mig_ui_clk_i),
    .rst_ni           (mig_ui_rst_ni),
    .rx_valid_i       (!ctrl_fifo_empty),
    .rx_data_i        (ctrl_fifo_rd_data[7:0]),
    .rx_last_i        (ctrl_fifo_rd_data[8]),
    .m_axil_awaddr_o  (axil_awaddr),
    .m_axil_awvalid_o (axil_awvalid),
    .m_axil_awready_i (axil_awready),
    .m_axil_wdata_o   (axil_wdata),
    .m_axil_wstrb_o   (axil_wstrb),
    .m_axil_wvalid_o  (axil_wvalid),
    .m_axil_wready_i  (axil_wready),
    .m_axil_bresp_i   (axil_bresp),
    .m_axil_bvalid_i  (axil_bvalid),
    .m_axil_bready_o  (axil_bready),
    .m_axil_araddr_o  (axil_araddr),
    .m_axil_arvalid_o (axil_arvalid),
    .m_axil_arready_i (axil_arready),
    .m_axil_rdata_i   (axil_rdata),
    .m_axil_rresp_i   (axil_rresp),
    .m_axil_rvalid_i  (axil_rvalid),
    .m_axil_rready_o  (axil_rready),
    .rd_done_o        (),
    .rd_data_o        ()
  );

  axi_lite_regfile u_csr_regfile (
    .clk_i                 (mig_ui_clk_i),
    .rst_ni                (mig_ui_rst_ni),
    .s_axil_awaddr_i       (axil_awaddr),
    .s_axil_awvalid_i      (axil_awvalid),
    .s_axil_awready_o      (axil_awready),
    .s_axil_wdata_i        (axil_wdata),
    .s_axil_wstrb_i        (axil_wstrb),
    .s_axil_wvalid_i       (axil_wvalid),
    .s_axil_wready_o       (axil_wready),
    .s_axil_bresp_o        (axil_bresp),
    .s_axil_bvalid_o       (axil_bvalid),
    .s_axil_bready_i       (axil_bready),
    .s_axil_araddr_i       (axil_araddr),
    .s_axil_arvalid_i      (axil_arvalid),
    .s_axil_arready_o      (axil_arready),
    .s_axil_rdata_o        (axil_rdata),
    .s_axil_rresp_o        (axil_rresp),
    .s_axil_rvalid_o       (axil_rvalid),
    .s_axil_rready_i       (axil_rready),
    .isp_en_o              (isp_en),
    .flow_en_o             (flow_en),
    .udp_en_o              (udp_en),
    .split_screen_o        (split_screen),
    .awb_r_gain_o          (awb_r_gain),
    .awb_g_gain_o          (awb_g_gain),
    .awb_b_gain_o          (awb_b_gain),
    .gamma_en_o            (gamma_en),
    .gauss_en_o            (gauss_en),
    .flow_det_thresh_o     (flow_det_thresh),
    .flow_mag_thresh_o     (flow_mag_thresh),
    .udp_dest_ip_o         (udp_dest_ip),
    .udp_src_port_o        (udp_src_port),
    .udp_dst_port_o        (udp_dst_port),
    .ddr_cal_done_i        (ddr_cal_done_i),
    .hdmi_locked_i         (hdmi_locked_i),
    .active_fb_i           (active_fb),
    .ae_luma_mean_i        (ae_luma_mean_ui),
    .frame_cnt_i           (frame_cnt),
    .flow_motion_cnt_i     (flow_motion_cnt),
    .flow_max_mag_i        (flow_max_mag),
    .arb_hdmi_urgent_cnt_i (arb_hdmi_urgent_cnt),
    .arb_total_burst_cnt_i (arb_total_burst_cnt)
  );

  logic unused_top;
  assign unused_top = isp_fifo_full ^ (^isp_fifo_wr_lvl) ^ (^isp_fifo_rd_lvl)
                    ^ hdmi_fifo_full ^ hdmi_fifo_empty ^ (^hdmi_fifo_rd_lvl)
                    ^ isp_gray_valid ^ flow_valid ^ (^flow_u) ^ (^flow_v)
                    ^ (^rd_arready) ^ (^rd_rresp);

endmodule
