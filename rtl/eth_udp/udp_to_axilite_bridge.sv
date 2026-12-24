// ============================================================================
// File: udp_to_axilite_bridge.sv
// Description: Hardware UDP-to-AXI4-Lite Master Bridge for zero-CPU online
//              register tuning over Gigabit Ethernet.
//              Packet Format (7 bytes):
//                [0] Magic = 0xA7
//                [1] Op    = 0x01 (Write) / 0x00 (Read)
//                [2] Addr  = 8-bit CSR offset
//                [3..6] Data = 32-bit Big-Endian write payload
// ============================================================================

module udp_to_axilite_bridge
  import artixvision_pkg::*;
(
  input  logic                   clk_i,
  input  logic                   rst_ni,

  // Incoming 7-byte UDP control payload stream
  input  logic                   rx_valid_i,
  input  logic [7:0]             rx_data_i,
  input  logic                   rx_last_i,

  // AXI4-Lite Master Interface
  output logic [AXIL_ADDR_W-1:0] m_axil_awaddr_o,
  output logic                   m_axil_awvalid_o,
  input  logic                   m_axil_awready_i,

  output logic [AXIL_DATA_W-1:0] m_axil_wdata_o,
  output logic [3:0]             m_axil_wstrb_o,
  output logic                   m_axil_wvalid_o,
  input  logic                   m_axil_wready_i,

  input  logic [1:0]             m_axil_bresp_i,
  input  logic                   m_axil_bvalid_i,
  output logic                   m_axil_bready_o,

  output logic [AXIL_ADDR_W-1:0] m_axil_araddr_o,
  output logic                   m_axil_arvalid_o,
  input  logic                   m_axil_arready_i,

  input  logic [AXIL_DATA_W-1:0] m_axil_rdata_i,
  input  logic [1:0]             m_axil_rresp_i,
  input  logic                   m_axil_rvalid_i,
  output logic                   m_axil_rready_o,

  // Last readback value for host telemetry
  output logic                   rd_done_o,
  output logic [31:0]            rd_data_o
);

  typedef enum logic [2:0] {
    ST_RECV   = 3'd0,
    ST_WR_REQ = 3'd1,
    ST_WR_RSP = 3'd2,
    ST_RD_REQ = 3'd3,
    ST_RD_RSP = 3'd4
  } state_e;

  state_e      state_q;
  logic [2:0]  byte_idx_q;
  logic [7:0]  op_q;
  logic [7:0]  addr_q;
  logic [31:0] wdata_q;
  logic        aw_done_q;
  logic        w_done_q;

  logic unused_resp;
  assign unused_resp = (|m_axil_bresp_i) ^ (|m_axil_rresp_i) ^ rx_last_i;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q    <= ST_RECV;
      byte_idx_q <= 3'd0;
      op_q       <= 8'd0;
      addr_q     <= 8'd0;
      wdata_q    <= 32'd0;
      aw_done_q  <= 1'b0;
      w_done_q   <= 1'b0;
      rd_done_o  <= 1'b0;
      rd_data_o  <= 32'd0;
    end else begin
      rd_done_o <= 1'b0;

      unique case (state_q)
        ST_RECV: begin
          aw_done_q <= 1'b0;
          w_done_q  <= 1'b0;
          if (rx_valid_i) begin
            unique case (byte_idx_q)
              3'd0: begin
                if (rx_data_i == 8'hA7) byte_idx_q <= 3'd1;
                else                    byte_idx_q <= 3'd0;
              end
              3'd1: begin op_q           <= rx_data_i; byte_idx_q <= 3'd2; end
              3'd2: begin addr_q         <= rx_data_i; byte_idx_q <= 3'd3; end
              3'd3: begin wdata_q[31:24] <= rx_data_i; byte_idx_q <= 3'd4; end
              3'd4: begin wdata_q[23:16] <= rx_data_i; byte_idx_q <= 3'd5; end
              3'd5: begin wdata_q[15:8]  <= rx_data_i; byte_idx_q <= 3'd6; end
              3'd6: begin
                wdata_q[7:0] <= rx_data_i;
                byte_idx_q   <= 3'd0;
                if (op_q == 8'h01) state_q <= ST_WR_REQ;
                else               state_q <= ST_RD_REQ;
              end
              default: byte_idx_q <= 3'd0;
            endcase
          end
        end

        ST_WR_REQ: begin
          if (m_axil_awvalid_o && m_axil_awready_i) aw_done_q <= 1'b1;
          if (m_axil_wvalid_o  && m_axil_wready_i)  w_done_q  <= 1'b1;
          if ((aw_done_q || (m_axil_awvalid_o && m_axil_awready_i)) &&
              (w_done_q  || (m_axil_wvalid_o  && m_axil_wready_i))) begin
            state_q <= ST_WR_RSP;
          end
        end

        ST_WR_RSP: begin
          if (m_axil_bvalid_i && m_axil_bready_o) begin
            state_q <= ST_RECV;
          end
        end

        ST_RD_REQ: begin
          if (m_axil_arvalid_o && m_axil_arready_i) begin
            state_q <= ST_RD_RSP;
          end
        end

        ST_RD_RSP: begin
          if (m_axil_rvalid_i && m_axil_rready_o) begin
            rd_done_o <= 1'b1;
            rd_data_o <= m_axil_rdata_i;
            state_q   <= ST_RECV;
          end
        end

        default: begin
          state_q <= ST_RECV;
        end
      endcase
    end
  end

  assign m_axil_awaddr_o  = addr_q;
  assign m_axil_awvalid_o = (state_q == ST_WR_REQ) && !aw_done_q;
  assign m_axil_wdata_o   = wdata_q;
  assign m_axil_wstrb_o   = 4'hF;
  assign m_axil_wvalid_o  = (state_q == ST_WR_REQ) && !w_done_q;
  assign m_axil_bready_o  = (state_q == ST_WR_RSP);

  assign m_axil_araddr_o  = addr_q;
  assign m_axil_arvalid_o = (state_q == ST_RD_REQ);
  assign m_axil_rready_o  = (state_q == ST_RD_RSP);

endmodule
