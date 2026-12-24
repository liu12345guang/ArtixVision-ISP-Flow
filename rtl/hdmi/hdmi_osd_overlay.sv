// ============================================================================
// File: hdmi_osd_overlay.sv
// Description: Zero-BRAM HDMI 720p60 Real-Time OSD Overlay.
//              Overlays Optical Flow motion highlight (color-coded velocity)
//              and split-screen vertical divider onto RGB565 video stream.
// ============================================================================

module hdmi_osd_overlay
  import artixvision_pkg::*;
(
  input  logic        pix_clk_i,
  input  logic        pix_rst_ni,
  input  logic        split_screen_i,
  input  logic        flow_overlay_en_i,

  input  logic        de_i,
  input  logic [10:0] x_i,
  input  logic [10:0] y_i,
  input  logic [15:0] rgb565_i,
  input  logic        motion_flag_i,
  input  logic [7:0]  flow_mag_i,

  output logic        de_o,
  output logic [23:0] rgb888_o
);

  logic [7:0] r8, g8, b8;
  assign r8 = {rgb565_i[15:11], rgb565_i[15:13]};
  assign g8 = {rgb565_i[10:5],  rgb565_i[10:9]};
  assign b8 = {rgb565_i[4:0],   rgb565_i[4:2]};

  logic unused_y;
  assign unused_y = ^y_i;

  always_ff @(posedge pix_clk_i or negedge pix_rst_ni) begin
    if (!pix_rst_ni) begin
      de_o     <= 1'b0;
      rgb888_o <= 24'd0;
    end else begin
      de_o <= de_i;
      if (!de_i) begin
        rgb888_o <= 24'd0;
      end else if (split_screen_i && (x_i == (FRAME_WIDTH[10:0] >> 1))) begin
        // Bright cyan vertical divider line for Raw vs ISP split screen
        rgb888_o <= 24'h00_FF_FF;
      end else if (flow_overlay_en_i && motion_flag_i) begin
        // Alpha-blend red/orange motion heatmap proportional to flow_mag_i
        rgb888_o <= {8'hFF, (g8 >> 1), (b8 >> 2) + (flow_mag_i >> 2)};
      end else begin
        rgb888_o <= {r8, g8, b8};
      end
    end
  end

endmodule
