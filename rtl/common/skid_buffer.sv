// ============================================================================
// File: skid_buffer.sv
// Description: Full-throughput 1-entry registered ready/valid skid buffer.
//              Breaks combinational ready backpressure paths to improve Fmax
//              while sustaining 1 transfer/cycle. Includes formal invariants.
// ============================================================================

module skid_buffer #(
  parameter int unsigned DATA_W = 32
) (
  input  logic              clk_i,
  input  logic              rst_ni,

  // Upstream (Slave) interface
  input  logic              s_valid_i,
  output logic              s_ready_o,
  input  logic [DATA_W-1:0] s_data_i,

  // Downstream (Master) interface
  output logic              m_valid_o,
  input  logic              m_ready_i,
  output logic [DATA_W-1:0] m_data_o
);

  typedef enum logic [1:0] {
    ST_EMPTY = 2'b00,
    ST_BUSY  = 2'b01,
    ST_FULL  = 2'b10
  } state_e;

  state_e state_q, state_d;

  logic [DATA_W-1:0] out_data_q, out_data_d;
  logic [DATA_W-1:0] skid_data_q, skid_data_d;

  logic load_out_from_in;
  logic load_out_from_skid;
  logic load_skid_from_in;

  always_comb begin
    state_d            = state_q;
    load_out_from_in   = 1'b0;
    load_out_from_skid = 1'b0;
    load_skid_from_in  = 1'b0;

    unique case (state_q)
      ST_EMPTY: begin
        if (s_valid_i) begin
          state_d          = ST_BUSY;
          load_out_from_in = 1'b1;
        end
      end

      ST_BUSY: begin
        if (s_valid_i && m_ready_i) begin
          // Flow-through at full 100% throughput
          state_d          = ST_BUSY;
          load_out_from_in = 1'b1;
        end else if (s_valid_i && !m_ready_i) begin
          // Downstream stalled: capture upstream into skid register
          state_d           = ST_FULL;
          load_skid_from_in = 1'b1;
        end else if (!s_valid_i && m_ready_i) begin
          // Drained
          state_d = ST_EMPTY;
        end
      end

      ST_FULL: begin
        if (m_ready_i) begin
          // Drain output register and shift skid into output
          state_d            = ST_BUSY;
          load_out_from_skid = 1'b1;
        end
      end

      default: begin
        state_d = ST_EMPTY;
      end
    endcase
  end

  always_comb begin
    out_data_d  = out_data_q;
    skid_data_d = skid_data_q;

    if (load_out_from_in) begin
      out_data_d = s_data_i;
    end else if (load_out_from_skid) begin
      out_data_d = skid_data_q;
    end

    if (load_skid_from_in) begin
      skid_data_d = s_data_i;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q     <= ST_EMPTY;
      out_data_q  <= '0;
      skid_data_q <= '0;
    end else begin
      state_q     <= state_d;
      out_data_q  <= out_data_d;
      skid_data_q <= skid_data_d;
    end
  end

  // Registered outputs: zero combinational path between s_ready_o and m_ready_i
  assign s_ready_o = (state_q != ST_FULL);
  assign m_valid_o = (state_q != ST_EMPTY);
  assign m_data_o  = out_data_q;

  // --------------------------------------------------------------------------
  // Formal / SVA Contract Checks (AXI-Stream valid/ready stability)
  // --------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;

  always @(posedge clk_i) begin
    f_past_valid <= 1'b1;
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      // Downstream stability under stall: if m_valid && !m_ready, data & valid must hold
      if ($past(m_valid_o) && !$past(m_ready_i)) begin
        assert(m_valid_o);
        assert(m_data_o == $past(m_data_o));
      end
      // Never enter invalid enum state
      assert(state_q inside {ST_EMPTY, ST_BUSY, ST_FULL});
    end
  end
`endif

endmodule
