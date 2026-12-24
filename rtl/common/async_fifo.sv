// ============================================================================
// File: async_fifo.sv
// Description: Parameterized Gray-code asynchronous FIFO with BRAM/DistRAM
//              inference, approximate fill-level outputs for QoS watermarking,
//              and inline SVA / formal properties.
// ============================================================================

module async_fifo #(
  parameter int unsigned DATA_W = 32,
  parameter int unsigned ADDR_W = 9   // Depth = 2^ADDR_W (default 512)
) (
  // Write clock domain
  input  logic              wr_clk_i,
  input  logic              wr_rst_ni,
  input  logic              wr_en_i,
  input  logic [DATA_W-1:0] wr_data_i,
  output logic              wr_full_o,
  output logic [ADDR_W:0]   wr_level_o,

  // Read clock domain
  input  logic              rd_clk_i,
  input  logic              rd_rst_ni,
  input  logic              rd_en_i,
  output logic [DATA_W-1:0] rd_data_o,
  output logic              rd_empty_o,
  output logic [ADDR_W:0]   rd_level_o
);

  localparam int unsigned DEPTH = 1 << ADDR_W;

  // Dual-port memory array (inferred as BRAM when DEPTH*DATA_W is large)
  logic [DATA_W-1:0] mem [0:DEPTH-1];

  // Binary and Gray pointers (extra MSB bit for full/empty distinction)
  logic [ADDR_W:0] wr_ptr_bin_q, wr_ptr_bin_d;
  logic [ADDR_W:0] wr_ptr_gray_q, wr_ptr_gray_d;
  logic [ADDR_W:0] rd_ptr_gray_sync_w;
  logic [ADDR_W:0] rd_ptr_bin_sync_w;

  logic [ADDR_W:0] rd_ptr_bin_q, rd_ptr_bin_d;
  logic [ADDR_W:0] rd_ptr_gray_q, rd_ptr_gray_d;
  logic [ADDR_W:0] wr_ptr_gray_sync_r;
  logic [ADDR_W:0] wr_ptr_bin_sync_r;

  logic wr_fire;
  logic rd_fire;

  // --------------------------------------------------------------------------
  // Helper Functions: Binary <-> Gray Conversion
  // --------------------------------------------------------------------------
  function automatic logic [ADDR_W:0] bin2gray(input logic [ADDR_W:0] bin);
    return (bin >> 1) ^ bin;
  endfunction

  function automatic logic [ADDR_W:0] gray2bin(input logic [ADDR_W:0] gray);
    logic [ADDR_W:0] bin;
    bin[ADDR_W] = gray[ADDR_W];
    for (int i = ADDR_W - 1; i >= 0; i--) begin
      bin[i] = bin[i+1] ^ gray[i];
    end
    return bin;
  endfunction

  // --------------------------------------------------------------------------
  // Write Clock Domain
  // --------------------------------------------------------------------------
  assign wr_fire      = wr_en_i && !wr_full_o;
  assign wr_ptr_bin_d = wr_ptr_bin_q + {{ADDR_W{1'b0}}, wr_fire};
  assign wr_ptr_gray_d = bin2gray(wr_ptr_bin_d);

  // Full when MSBs differ and remaining Gray bits match
  assign wr_full_o = (wr_ptr_gray_q == {~rd_ptr_gray_sync_w[ADDR_W:ADDR_W-1],
                                         rd_ptr_gray_sync_w[ADDR_W-2:0]});

  assign rd_ptr_bin_sync_w = gray2bin(rd_ptr_gray_sync_w);
  assign wr_level_o        = wr_ptr_bin_q - rd_ptr_bin_sync_w;

  always_ff @(posedge wr_clk_i or negedge wr_rst_ni) begin
    if (!wr_rst_ni) begin
      wr_ptr_bin_q  <= '0;
      wr_ptr_gray_q <= '0;
    end else begin
      wr_ptr_bin_q  <= wr_ptr_bin_d;
      wr_ptr_gray_q <= wr_ptr_gray_d;
    end
  end

  always_ff @(posedge wr_clk_i) begin
    if (wr_fire) begin
      mem[wr_ptr_bin_q[ADDR_W-1:0]] <= wr_data_i;
    end
  end

  // Synchronize read Gray pointer into write domain
  (* ASYNC_REG = "TRUE" *) logic [ADDR_W:0] rd_ptr_gray_sync1_q;
  (* ASYNC_REG = "TRUE" *) logic [ADDR_W:0] rd_ptr_gray_sync2_q;

  always_ff @(posedge wr_clk_i or negedge wr_rst_ni) begin
    if (!wr_rst_ni) begin
      rd_ptr_gray_sync1_q <= '0;
      rd_ptr_gray_sync2_q <= '0;
    end else begin
      rd_ptr_gray_sync1_q <= rd_ptr_gray_q;
      rd_ptr_gray_sync2_q <= rd_ptr_gray_sync1_q;
    end
  end
  assign rd_ptr_gray_sync_w = rd_ptr_gray_sync2_q;

  // --------------------------------------------------------------------------
  // Read Clock Domain (FWFT-compatible registered read)
  // --------------------------------------------------------------------------
  assign rd_fire      = rd_en_i && !rd_empty_o;
  assign rd_ptr_bin_d = rd_ptr_bin_q + {{ADDR_W{1'b0}}, rd_fire};
  assign rd_ptr_gray_d = bin2gray(rd_ptr_bin_d);

  assign rd_empty_o = (rd_ptr_gray_q == wr_ptr_gray_sync_r);

  assign wr_ptr_bin_sync_r = gray2bin(wr_ptr_gray_sync_r);
  assign rd_level_o        = wr_ptr_bin_sync_r - rd_ptr_bin_q;

  always_ff @(posedge rd_clk_i or negedge rd_rst_ni) begin
    if (!rd_rst_ni) begin
      rd_ptr_bin_q  <= '0;
      rd_ptr_gray_q <= '0;
      rd_data_o     <= '0;
    end else begin
      rd_ptr_bin_q  <= rd_ptr_bin_d;
      rd_ptr_gray_q <= rd_ptr_gray_d;
      if (rd_fire) begin
        rd_data_o <= mem[rd_ptr_bin_q[ADDR_W-1:0]];
      end
    end
  end

  // Synchronize write Gray pointer into read domain
  (* ASYNC_REG = "TRUE" *) logic [ADDR_W:0] wr_ptr_gray_sync1_q;
  (* ASYNC_REG = "TRUE" *) logic [ADDR_W:0] wr_ptr_gray_sync2_q;

  always_ff @(posedge rd_clk_i or negedge rd_rst_ni) begin
    if (!rd_rst_ni) begin
      wr_ptr_gray_sync1_q <= '0;
      wr_ptr_gray_sync2_q <= '0;
    end else begin
      wr_ptr_gray_sync1_q <= wr_ptr_gray_q;
      wr_ptr_gray_sync2_q <= wr_ptr_gray_sync1_q;
    end
  end
  assign wr_ptr_gray_sync_r = wr_ptr_gray_sync2_q;

  // --------------------------------------------------------------------------
  // Inline SVA / Formal Properties (Single-Bit Gray Transition & Bound Checks)
  // --------------------------------------------------------------------------
`ifdef FORMAL
  logic f_wr_past_valid;
  logic f_rd_past_valid;
  initial f_wr_past_valid = 1'b0;
  initial f_rd_past_valid = 1'b0;

  always @(posedge wr_clk_i) begin
    f_wr_past_valid <= 1'b1;
    if (f_wr_past_valid && wr_rst_ni && $past(wr_rst_ni)) begin
      // Gray pointer changes by at most 1 bit per cycle
      assert($countones(wr_ptr_gray_q ^ $past(wr_ptr_gray_q)) <= 1);
      // Level never exceeds DEPTH
      assert(wr_level_o <= DEPTH[ADDR_W:0]);
    end
  end

  always @(posedge rd_clk_i) begin
    f_rd_past_valid <= 1'b1;
    if (f_rd_past_valid && rd_rst_ni && $past(rd_rst_ni)) begin
      assert($countones(rd_ptr_gray_q ^ $past(rd_ptr_gray_q)) <= 1);
      assert(rd_level_o <= DEPTH[ADDR_W:0]);
    end
  end
`endif

endmodule
