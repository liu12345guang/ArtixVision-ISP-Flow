// ============================================================================
// File: rgmii_gmii_bridge.sv
// Description: Dual-mode RGMII (125 MHz DDR 4-bit) <-> GMII (125 MHz SDR 8-bit)
//              PHY bridge. Instantiates Xilinx 7-Series IDDR/ODDR primitives
//              under SYNTHESIS and clean behavioral DDR registers under sim.
// ============================================================================

module rgmii_gmii_bridge (
  input  logic       gmii_tx_clk_i,      // 125 MHz 0-deg
  input  logic       gmii_tx_clk_90_i,   // 125 MHz 90-deg shifted for RGMII TXC
  input  logic       rst_ni,

  // Internal GMII TX
  input  logic       gmii_tx_en_i,
  input  logic [7:0] gmii_txd_i,

  // External RGMII TX Pins
  output logic       rgmii_txc_o,
  output logic       rgmii_tx_ctl_o,
  output logic [3:0] rgmii_txd_o,

  // External RGMII RX Pins
  input  logic       rgmii_rxc_i,
  input  logic       rgmii_rx_ctl_i,
  input  logic [3:0] rgmii_rxd_i,

  // Internal GMII RX
  output logic       gmii_rx_dv_o,
  output logic [7:0] gmii_rxd_o
);

`ifdef SYNTHESIS
  // 90-degree phase-shifted RGMII TX clock via ODDR
  ODDR #(
    .DDR_CLK_EDGE ("SAME_EDGE"),
    .INIT         (1'b0),
    .SRTYPE       ("SYNC")
  ) u_oddr_txc (
    .Q  (rgmii_txc_o),
    .C  (gmii_tx_clk_90_i),
    .CE (1'b1),
    .D1 (1'b1),
    .D2 (1'b0),
    .R  (!rst_ni),
    .S  (1'b0)
  );

  ODDR #(
    .DDR_CLK_EDGE ("SAME_EDGE"),
    .INIT         (1'b0),
    .SRTYPE       ("SYNC")
  ) u_oddr_txctl (
    .Q  (rgmii_tx_ctl_o),
    .C  (gmii_tx_clk_i),
    .CE (1'b1),
    .D1 (gmii_tx_en_i),
    .D2 (gmii_tx_en_i),
    .R  (!rst_ni),
    .S  (1'b0)
  );

  genvar i;
  generate
    for (i = 0; i < 4; i++) begin : gen_rgmii_ddr
      ODDR #(
        .DDR_CLK_EDGE ("SAME_EDGE"),
        .INIT         (1'b0),
        .SRTYPE       ("SYNC")
      ) u_oddr_txd (
        .Q  (rgmii_txd_o[i]),
        .C  (gmii_tx_clk_i),
        .CE (1'b1),
        .D1 (gmii_txd_i[i]),
        .D2 (gmii_txd_i[i+4]),
        .R  (!rst_ni),
        .S  (1'b0)
      );

      IDDR #(
        .DDR_CLK_EDGE ("SAME_EDGE_PIPELINED"),
        .INIT_Q1      (1'b0),
        .INIT_Q2      (1'b0),
        .SRTYPE       ("SYNC")
      ) u_iddr_rxd (
        .Q1 (gmii_rxd_o[i]),
        .Q2 (gmii_rxd_o[i+4]),
        .C  (rgmii_rxc_i),
        .CE (1'b1),
        .D  (rgmii_rxd_i[i]),
        .R  (!rst_ni),
        .S  (1'b0)
      );
    end
  endgenerate

  logic rx_ctl_hi;
  IDDR #(
    .DDR_CLK_EDGE ("SAME_EDGE_PIPELINED"),
    .INIT_Q1      (1'b0),
    .INIT_Q2      (1'b0),
    .SRTYPE       ("SYNC")
  ) u_iddr_rxctl (
    .Q1 (gmii_rx_dv_o),
    .Q2 (rx_ctl_hi),
    .C  (rgmii_rxc_i),
    .CE (1'b1),
    .D  (rgmii_rx_ctl_i),
    .R  (!rst_ni),
    .S  (1'b0)
  );
`else
  // Behavioral model for Verilator / cocotb simulation
  assign rgmii_txc_o    = gmii_tx_clk_90_i;
  assign rgmii_tx_ctl_o = gmii_tx_en_i;
  assign rgmii_txd_o    = gmii_tx_clk_i ? gmii_txd_i[3:0] : gmii_txd_i[7:4];

  logic [3:0] rxd_lo_q;
  logic       rx_dv_q;
  always_ff @(posedge rgmii_rxc_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rxd_lo_q <= 4'd0;
      rx_dv_q  <= 1'b0;
    end else begin
      rxd_lo_q <= rgmii_rxd_i;
      rx_dv_q  <= rgmii_rx_ctl_i;
    end
  end

  always_ff @(negedge rgmii_rxc_i or negedge rst_ni) begin
    if (!rst_ni) begin
      gmii_rxd_o   <= 8'd0;
      gmii_rx_dv_o <= 1'b0;
    end else begin
      gmii_rxd_o   <= {rgmii_rxd_i, rxd_lo_q};
      gmii_rx_dv_o <= rx_dv_q;
    end
  end
`endif

endmodule
