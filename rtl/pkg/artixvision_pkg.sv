// ============================================================================
// File: artixvision_pkg.sv
// Description: Central package defining video geometry, AXI4/AXI4-Lite
//              parameters, memory map, and CSR register offsets for
//              ArtixVision-ISP-Flow targeting Alientek DaVinci XC7A35T.
// Style: lowRISC Verilog Coding Style Guide
// ============================================================================

package artixvision_pkg;

  // --------------------------------------------------------------------------
  // 1. Video Frame Geometry (Locked to 720p60 for XC7A35T BRAM & DDR3 budget)
  // --------------------------------------------------------------------------
  localparam int unsigned FRAME_WIDTH       = 1280;
  localparam int unsigned FRAME_HEIGHT      = 720;
  localparam int unsigned PIXEL_BITS_RAW    = 8;
  localparam int unsigned PIXEL_BITS_RGB565 = 16;
  localparam int unsigned FRAME_BYTES_RGB565 = FRAME_WIDTH * FRAME_HEIGHT * 2; // 1,843,200 B

  // Aligned to 4 MB boundaries in 256 MB DDR3 (0x0000_0000 - 0x0FFF_FFFF)
  localparam logic [27:0] DDR_FB0_BASE_ADDR = 28'h000_0000;
  localparam logic [27:0] DDR_FB1_BASE_ADDR = 28'h040_0000;
  localparam logic [27:0] DDR_FB2_BASE_ADDR = 28'h080_0000;
  localparam logic [27:0] DDR_FLOW_BASE_ADDR = 28'h0C0_0000;

  // --------------------------------------------------------------------------
  // 2. AXI4 / AXI4-Lite Bus Parameters
  // --------------------------------------------------------------------------
  localparam int unsigned AXI_ADDR_W   = 28;  // 256 MB DDR3 byte address space
  localparam int unsigned AXI_DATA_W   = 128; // MIG 7-Series 16-bit DDR3 4:1 -> 128-bit UI
  localparam int unsigned AXI_STRB_W   = AXI_DATA_W / 8;
  localparam int unsigned AXI_ID_W     = 4;
  localparam int unsigned AXI_NUM_MSTR = 4;   // M0:ISP_WR, M1:CV_RD, M2:HDMI_RD, M3:UDP_RD

  localparam int unsigned AXIL_ADDR_W  = 8;
  localparam int unsigned AXIL_DATA_W  = 32;

  // --------------------------------------------------------------------------
  // 3. AXI4-Lite Control & Status Register (CSR) Offsets
  // --------------------------------------------------------------------------
  localparam logic [AXIL_ADDR_W-1:0] REG_VERSION       = 8'h00; // RO: 32'hA735_0100
  localparam logic [AXIL_ADDR_W-1:0] REG_CTRL          = 8'h04; // RW: [0]=isp_en [1]=flow_en [2]=udp_en [3]=split_screen
  localparam logic [AXIL_ADDR_W-1:0] REG_ISP_AWB_GAIN  = 8'h08; // RW: [31:24]=B_gain [15:8]=G_gain [7:0]=R_gain (UQ1.7)
  localparam logic [AXIL_ADDR_W-1:0] REG_ISP_GAMMA_CFG = 8'h0C; // RW: [0]=gamma_en [1]=gauss_en
  localparam logic [AXIL_ADDR_W-1:0] REG_FLOW_THRESH   = 8'h10; // RW: [15:0]=det_min_thresh [31:16]=mag_thresh
  localparam logic [AXIL_ADDR_W-1:0] REG_UDP_DEST_IP   = 8'h14; // RW: Host PC IPv4 address
  localparam logic [AXIL_ADDR_W-1:0] REG_UDP_PORTS     = 8'h18; // RW: [31:16]=src_port [15:0]=dst_port
  localparam logic [AXIL_ADDR_W-1:0] REG_STATUS        = 8'h20; // RO: [0]=ddr_cal_done [1]=hdmi_locked [3:2]=active_fb
  localparam logic [AXIL_ADDR_W-1:0] REG_AE_LUMA_MEAN  = 8'h24; // RO: [7:0]=frame_luma_mean [31:16]=frame_cnt
  localparam logic [AXIL_ADDR_W-1:0] REG_FLOW_MOTION   = 8'h28; // RO: [15:0]=motion_pixel_cnt [31:16]=max_mag
  localparam logic [AXIL_ADDR_W-1:0] REG_ARB_QOS_STATS = 8'h2C; // RO: [15:0]=hdmi_urgent_cnt [31:16]=total_burst_cnt

  localparam logic [31:0] HW_VERSION_ID = 32'hA735_0100;

  // --------------------------------------------------------------------------
  // 4. Ethernet / UDP Default Constants
  // --------------------------------------------------------------------------
  localparam logic [47:0] FPGA_MAC_ADDR = 48'h02_A7_35_15_F0_01;
  localparam logic [31:0] FPGA_IP_ADDR  = 32'hC0_A8_01_64; // 192.168.1.100
  localparam logic [15:0] UDP_CTRL_PORT = 16'd5000;
  localparam logic [15:0] UDP_DATA_PORT = 16'd5001;

endpackage
