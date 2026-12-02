// Non-UVM behavioural harness used to sanity-check the DUT bug in Icarus Verilog.
// It mirrors the UVM testbench: saturating/random traffic, a remote RX model with a
// finite buffer and configurable drain latency, an in-order data/seq check and a
// white-box credit range check.
`timescale 1ns/1ps
module sanity_tb;
  parameter NPKT      = 300;
  parameter GAP_MAX   = 0;
  parameter DRAIN_MIN = 6;
  parameter DRAIN_MAX = 10;
  parameter BUF_DEPTH = 4;

  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  reg         s_valid = 0;  wire s_ready;  reg [31:0] s_data = 0;
  wire        tx_valid;     wire [31:0] tx_data; wire [7:0] tx_seq;
  reg         credit_ret = 0;

  credit_link dut (.clk(clk), .rst_n(rst_n), .s_valid(s_valid), .s_ready(s_ready),
                   .s_data(s_data), .tx_valid(tx_valid), .tx_data(tx_data),
                   .tx_seq(tx_seq), .credit_ret(credit_ret));

  reg [31:0] exp_mem [0:65535];
  integer n_gen = 0, n_in = 0, n_sent = 0, n_stored = 0;
  integer occ = 0, wait_cnt = 0, gap_cnt = 0;
  integer n_overflow = 0, n_seqerr = 0, n_dataerr = 0, n_credit_viol = 0;
  integer first_ovf_t = -1, first_cred_t = -1, first_coinc_t = -1, first_ovf_seq = -1, first_ovf_data = 0, first_ovf_occ = -1, n_coinc = 0, seed, cyc = 0;

  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    repeat (3) @(posedge clk);
    rst_n <= 1;
  end

  // traffic generator
  always @(posedge clk) if (rst_n) begin
    if (s_valid && s_ready) begin
      exp_mem[n_in] = s_data;
      n_in = n_in + 1;
      s_valid <= 0;
    end
    if ((!s_valid || s_ready) && n_gen < NPKT) begin
      if (gap_cnt > 0) begin gap_cnt = gap_cnt - 1; s_valid <= 0; end
      else begin
        s_valid <= 1; s_data <= $random(seed); n_gen = n_gen + 1;
        gap_cnt = (GAP_MAX == 0) ? 0 : ({$random(seed)} % (GAP_MAX + 1));
      end
    end
  end

  // remote receiver model
  always @(posedge clk) if (rst_n) begin
    cyc = cyc + 1;
    credit_ret <= 0;
    if (occ > 0 && wait_cnt == 0) begin
      occ = occ - 1; credit_ret <= 1;
      wait_cnt = (DRAIN_MAX > DRAIN_MIN) ? DRAIN_MIN + ({$random(seed)} % (DRAIN_MAX - DRAIN_MIN + 1)) : DRAIN_MIN;
    end else if (wait_cnt > 0) wait_cnt = wait_cnt - 1;

    if (tx_valid && credit_ret) begin n_coinc = n_coinc + 1; if (first_coinc_t < 0) first_coinc_t = cyc; end
    if (tx_valid) begin
      if (tx_seq !== n_sent[7:0]) n_seqerr = n_seqerr + 1;
      if (tx_data !== exp_mem[n_sent]) n_dataerr = n_dataerr + 1;
      n_sent = n_sent + 1;
      if (occ >= BUF_DEPTH) begin
        n_overflow = n_overflow + 1;
        if (first_ovf_t < 0) begin first_ovf_t = cyc; first_ovf_seq = n_sent - 1; first_ovf_data = tx_data; first_ovf_occ = occ; end
      end else begin occ = occ + 1; n_stored = n_stored + 1; end
    end
    if (dut.credits > 4) begin
      n_credit_viol = n_credit_viol + 1;
      if (first_cred_t < 0) first_cred_t = cyc;
    end
  end

  integer done = 0;
  always @(posedge clk) if (rst_n && !done) begin
    if ((n_in == NPKT && n_sent == NPKT && occ == 0) || cyc > 400000) begin
      done = 1;
      repeat (20) @(posedge clk);
      $display("pkts=%0d sent=%0d stored=%0d lost=%0d overflow=%0d first_ovf_cyc=%0d credit_viol=%0d first_credit_viol_cyc=%0d coinc=%0d first_coinc_cyc=%0d first_ovf_seq=%0d first_ovf_data=%08h first_ovf_occ=%0d seqerr=%0d dataerr=%0d final_credits=%0d %0s",
        NPKT, n_sent, n_stored, NPKT - n_stored, n_overflow, first_ovf_t,
        n_credit_viol, first_cred_t, n_coinc, first_coinc_t, first_ovf_seq, first_ovf_data, first_ovf_occ, n_seqerr, n_dataerr, dut.credits,
        (n_overflow == 0 && n_credit_viol == 0 && n_stored == NPKT) ? "PASS" : "FAIL");
      $finish;
    end
  end
endmodule
