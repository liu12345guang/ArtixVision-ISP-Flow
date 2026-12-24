// ============================================================================
// File: rgmii_udp_stack.sv
// Description: Pure RTL 1 Gbps Hardware Ethernet II / IPv4 / UDP Framing &
//              Parsing Engine (125 MHz GMII-side streaming interface).
//              - TX: Zero-copy line-based video/metadata UDP packetizer with
//                    hardware IPv4 header checksum & Ethernet CRC32 (IEEE 802.3).
//              - RX: Extracts incoming UDP control packets destined for
//                    UDP_CTRL_PORT to drive the UDP-to-AXI4-Lite bridge.
// ============================================================================

module rgmii_udp_stack
  import artixvision_pkg::*;
(
  input  logic        gmii_clk_i,   // 125 MHz
  input  logic        gmii_rst_ni,
  input  logic        udp_en_i,

  // Dynamic Host Config from CSR
  input  logic [47:0] dst_mac_i,
  input  logic [31:0] dst_ip_i,
  input  logic [15:0] src_port_i,
  input  logic [15:0] dst_port_i,

  // TX Payload Stream (Video Line + Flow Metadata)
  input  logic        tx_payload_valid_i,
  output logic        tx_payload_ready_o,
  input  logic [7:0]  tx_payload_data_i,
  input  logic [15:0] tx_payload_len_i, // e.g. 1280 bytes per packet
  input  logic        tx_payload_last_i,

  // GMII TX Output (to RGMII ODDR PHY bridge)
  output logic        gmii_tx_en_o,
  output logic [7:0]  gmii_txd_o,

  // GMII RX Input (from RGMII IDDR PHY bridge)
  input  logic        gmii_rx_dv_i,
  input  logic [7:0]  gmii_rxd_i,

  // Extracted UDP Control Packet Payload (to udp_to_axilite_bridge)
  output logic        ctrl_rx_valid_o,
  output logic [7:0]  ctrl_rx_data_o,
  output logic        ctrl_rx_last_o
);

  // --------------------------------------------------------------------------
  // IEEE 802.3 Ethernet CRC32 Combinational Byte-Update Function
  // --------------------------------------------------------------------------
  function automatic logic [31:0] crc32_byte(
    input logic [31:0] crc_in,
    input logic [7:0]  data_byte
  );
    logic [31:0] c;
    c = crc_in;
    for (int i = 0; i < 8; i++) begin
      if ((c[0] ^ data_byte[i]) == 1'b1) begin
        c = (c >> 1) ^ 32'hEDB8_8320;
      end else begin
        c = c >> 1;
      end
    end
    return c;
  endfunction

  // --------------------------------------------------------------------------
  // IPv4 Header Checksum (Combinational 1's Complement Sum)
  // --------------------------------------------------------------------------
  logic [15:0] ip_total_len;
  logic [15:0] udp_len;
  logic [19:0] ip_csum_acc;
  logic [15:0] ip_csum;

  always_comb begin
    udp_len      = tx_payload_len_i + 16'd8;
    ip_total_len = udp_len + 16'd20;
    ip_csum_acc  = 20'h0_4500
                 + {4'd0, ip_total_len}
                 + 20'h0_0000 // ID = 0
                 + 20'h0_4000 // Flags = Don't Fragment
                 + 20'h0_4011 // TTL=64, Proto=UDP(17)
                 + {4'd0, FPGA_IP_ADDR[31:16]}
                 + {4'd0, FPGA_IP_ADDR[15:0]}
                 + {4'd0, dst_ip_i[31:16]}
                 + {4'd0, dst_ip_i[15:0]};
    ip_csum_acc  = {4'd0, ip_csum_acc[15:0]} + {16'd0, ip_csum_acc[19:16]};
    ip_csum      = ~(ip_csum_acc[15:0] + {12'd0, ip_csum_acc[19:16]});
  end

  // --------------------------------------------------------------------------
  // TX Packetizer FSM (Preamble -> Eth/IP/UDP Header -> Payload -> FCS -> IFG)
  // --------------------------------------------------------------------------
  typedef enum logic [2:0] {
    TX_IDLE     = 3'd0,
    TX_PREAMBLE = 3'd1,
    TX_HEADER   = 3'd2,
    TX_PAYLOAD  = 3'd3,
    TX_FCS      = 3'd4,
    TX_IFG      = 3'd5
  } tx_state_e;

  tx_state_e   tx_state_q;
  logic [15:0] tx_cnt_q;
  logic [31:0] tx_crc_q;
  logic [7:0]  hdr_byte;

  // 42-byte Ethernet(14) + IPv4(20) + UDP(8) header ROM mux
  always_comb begin
    unique case (tx_cnt_q[5:0])
      // Ethernet II Header (14B)
      6'd0:  hdr_byte = dst_mac_i[47:40];
      6'd1:  hdr_byte = dst_mac_i[39:32];
      6'd2:  hdr_byte = dst_mac_i[31:24];
      6'd3:  hdr_byte = dst_mac_i[23:16];
      6'd4:  hdr_byte = dst_mac_i[15:8];
      6'd5:  hdr_byte = dst_mac_i[7:0];
      6'd6:  hdr_byte = FPGA_MAC_ADDR[47:40];
      6'd7:  hdr_byte = FPGA_MAC_ADDR[39:32];
      6'd8:  hdr_byte = FPGA_MAC_ADDR[31:24];
      6'd9:  hdr_byte = FPGA_MAC_ADDR[23:16];
      6'd10: hdr_byte = FPGA_MAC_ADDR[15:8];
      6'd11: hdr_byte = FPGA_MAC_ADDR[7:0];
      6'd12: hdr_byte = 8'h08; // EtherType IPv4
      6'd13: hdr_byte = 8'h00;
      // IPv4 Header (20B)
      6'd14: hdr_byte = 8'h45; // Ver=4, IHL=5
      6'd15: hdr_byte = 8'h00; // DSCP/ECN
      6'd16: hdr_byte = ip_total_len[15:8];
      6'd17: hdr_byte = ip_total_len[7:0];
      6'd18: hdr_byte = 8'h00; // ID
      6'd19: hdr_byte = 8'h00;
      6'd20: hdr_byte = 8'h40; // DF
      6'd21: hdr_byte = 8'h00;
      6'd22: hdr_byte = 8'h40; // TTL=64
      6'd23: hdr_byte = 8'h11; // Proto=UDP
      6'd24: hdr_byte = ip_csum[15:8];
      6'd25: hdr_byte = ip_csum[7:0];
      6'd26: hdr_byte = FPGA_IP_ADDR[31:24];
      6'd27: hdr_byte = FPGA_IP_ADDR[23:16];
      6'd28: hdr_byte = FPGA_IP_ADDR[15:8];
      6'd29: hdr_byte = FPGA_IP_ADDR[7:0];
      6'd30: hdr_byte = dst_ip_i[31:24];
      6'd31: hdr_byte = dst_ip_i[23:16];
      6'd32: hdr_byte = dst_ip_i[15:8];
      6'd33: hdr_byte = dst_ip_i[7:0];
      // UDP Header (8B)
      6'd34: hdr_byte = src_port_i[15:8];
      6'd35: hdr_byte = src_port_i[7:0];
      6'd36: hdr_byte = dst_port_i[15:8];
      6'd37: hdr_byte = dst_port_i[7:0];
      6'd38: hdr_byte = udp_len[15:8];
      6'd39: hdr_byte = udp_len[7:0];
      6'd40: hdr_byte = 8'h00; // UDP checksum optional in IPv4
      6'd41: hdr_byte = 8'h00;
      default: hdr_byte = 8'h00;
    endcase
  end

  assign tx_payload_ready_o = (tx_state_q == TX_PAYLOAD);

  always_ff @(posedge gmii_clk_i or negedge gmii_rst_ni) begin
    if (!gmii_rst_ni) begin
      tx_state_q   <= TX_IDLE;
      tx_cnt_q     <= 16'd0;
      tx_crc_q     <= 32'hFFFF_FFFF;
      gmii_tx_en_o <= 1'b0;
      gmii_txd_o   <= 8'h00;
    end else begin
      unique case (tx_state_q)
        TX_IDLE: begin
          gmii_tx_en_o <= 1'b0;
          gmii_txd_o   <= 8'h00;
          tx_cnt_q     <= 16'd0;
          tx_crc_q     <= 32'hFFFF_FFFF;
          if (udp_en_i && tx_payload_valid_i) begin
            tx_state_q <= TX_PREAMBLE;
          end
        end

        TX_PREAMBLE: begin
          gmii_tx_en_o <= 1'b1;
          gmii_txd_o   <= (tx_cnt_q == 16'd7) ? 8'hD5 : 8'h55;
          if (tx_cnt_q == 16'd7) begin
            tx_cnt_q   <= 16'd0;
            tx_state_q <= TX_HEADER;
          end else begin
            tx_cnt_q <= tx_cnt_q + 16'd1;
          end
        end

        TX_HEADER: begin
          gmii_tx_en_o <= 1'b1;
          gmii_txd_o   <= hdr_byte;
          tx_crc_q     <= crc32_byte(tx_crc_q, hdr_byte);
          if (tx_cnt_q == 16'd41) begin
            tx_cnt_q   <= 16'd0;
            tx_state_q <= TX_PAYLOAD;
          end else begin
            tx_cnt_q <= tx_cnt_q + 16'd1;
          end
        end

        TX_PAYLOAD: begin
          gmii_tx_en_o <= 1'b1;
          gmii_txd_o   <= tx_payload_valid_i ? tx_payload_data_i : 8'h00;
          tx_crc_q     <= crc32_byte(tx_crc_q, tx_payload_valid_i ? tx_payload_data_i : 8'h00);
          if ((tx_payload_valid_i && tx_payload_last_i) || (tx_cnt_q + 16'd1 >= tx_payload_len_i)) begin
            tx_cnt_q   <= 16'd0;
            tx_state_q <= TX_FCS;
          end else begin
            tx_cnt_q <= tx_cnt_q + 16'd1;
          end
        end

        TX_FCS: begin
          gmii_tx_en_o <= 1'b1;
          unique case (tx_cnt_q[1:0])
            2'd0: gmii_txd_o <= ~tx_crc_q[7:0];
            2'd1: gmii_txd_o <= ~tx_crc_q[15:8];
            2'd2: gmii_txd_o <= ~tx_crc_q[23:16];
            2'd3: gmii_txd_o <= ~tx_crc_q[31:24];
            default: gmii_txd_o <= 8'h00;
          endcase
          if (tx_cnt_q == 16'd3) begin
            tx_cnt_q   <= 16'd0;
            tx_state_q <= TX_IFG;
          end else begin
            tx_cnt_q <= tx_cnt_q + 16'd1;
          end
        end

        TX_IFG: begin
          // IEEE 802.3 minimum 12-byte Inter-Frame Gap
          gmii_tx_en_o <= 1'b0;
          gmii_txd_o   <= 8'h00;
          if (tx_cnt_q == 16'd11) begin
            tx_cnt_q   <= 16'd0;
            tx_state_q <= TX_IDLE;
          end else begin
            tx_cnt_q <= tx_cnt_q + 16'd1;
          end
        end

        default: begin
          tx_state_q <= TX_IDLE;
        end
      endcase
    end
  end

  // --------------------------------------------------------------------------
  // RX UDP Control Packet Extractor (Port = UDP_CTRL_PORT)
  // --------------------------------------------------------------------------
  typedef enum logic [2:0] {
    RX_WAIT_SFD = 3'd0,
    RX_HEADER   = 3'd1,
    RX_CTRL_PAY = 3'd2,
    RX_DROP     = 3'd3
  } rx_state_e;

  rx_state_e   rx_state_q;
  logic [15:0] rx_cnt_q;
  logic [15:0] rx_dst_port_q;
  logic [15:0] rx_udp_len_q;
  logic        rx_is_udp_q;

  always_ff @(posedge gmii_clk_i or negedge gmii_rst_ni) begin
    if (!gmii_rst_ni) begin
      rx_state_q      <= RX_WAIT_SFD;
      rx_cnt_q        <= 16'd0;
      rx_dst_port_q   <= 16'd0;
      rx_udp_len_q    <= 16'd0;
      rx_is_udp_q     <= 1'b0;
      ctrl_rx_valid_o <= 1'b0;
      ctrl_rx_data_o  <= 8'h00;
      ctrl_rx_last_o  <= 1'b0;
    end else begin
      ctrl_rx_valid_o <= 1'b0;
      ctrl_rx_last_o  <= 1'b0;

      if (!gmii_rx_dv_i) begin
        rx_state_q <= RX_WAIT_SFD;
        rx_cnt_q   <= 16'd0;
      end else begin
        unique case (rx_state_q)
          RX_WAIT_SFD: begin
            if (gmii_rxd_i == 8'hD5) begin
              rx_state_q  <= RX_HEADER;
              rx_cnt_q    <= 16'd0;
              rx_is_udp_q <= 1'b1;
            end
          end

          RX_HEADER: begin
            rx_cnt_q <= rx_cnt_q + 16'd1;
            if (rx_cnt_q == 16'd12 && gmii_rxd_i != 8'h08) rx_is_udp_q <= 1'b0;
            if (rx_cnt_q == 16'd13 && gmii_rxd_i != 8'h00) rx_is_udp_q <= 1'b0;
            if (rx_cnt_q == 16'd23 && gmii_rxd_i != 8'h11) rx_is_udp_q <= 1'b0;
            if (rx_cnt_q == 16'd36) rx_dst_port_q[15:8] <= gmii_rxd_i;
            if (rx_cnt_q == 16'd37) rx_dst_port_q[7:0]  <= gmii_rxd_i;
            if (rx_cnt_q == 16'd38) rx_udp_len_q[15:8]  <= gmii_rxd_i;
            if (rx_cnt_q == 16'd39) rx_udp_len_q[7:0]   <= gmii_rxd_i;

            if (rx_cnt_q == 16'd41) begin
              rx_cnt_q <= 16'd0;
              if (rx_is_udp_q && (rx_dst_port_q == UDP_CTRL_PORT) && (rx_udp_len_q > 16'd8)) begin
                rx_state_q <= RX_CTRL_PAY;
              end else begin
                rx_state_q <= RX_DROP;
              end
            end
          end

          RX_CTRL_PAY: begin
            ctrl_rx_valid_o <= 1'b1;
            ctrl_rx_data_o  <= gmii_rxd_i;
            if (rx_cnt_q + 16'd1 >= (rx_udp_len_q - 16'd8)) begin
              ctrl_rx_last_o <= 1'b1;
              rx_state_q     <= RX_DROP;
            end else begin
              rx_cnt_q <= rx_cnt_q + 16'd1;
            end
          end

          RX_DROP: begin
            // Wait until gmii_rx_dv_i deasserts
          end

          default: begin
            rx_state_q <= RX_WAIT_SFD;
          end
        endcase
      end
    end
  end

endmodule
