`timescale 1ns/1ps
module tb_top;
  import uvm_pkg::*;
  import credit_pkg::*;
  `include "uvm_macros.svh"

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  initial begin
    repeat (3) @(posedge clk);
    rst_n <= 1'b1;
  end

  up_if   upi (clk, rst_n);
  link_if lki (clk, rst_n);

  credit_link dut (
    .clk        (clk),
    .rst_n      (rst_n),
    .s_valid    (upi.s_valid),
    .s_ready    (upi.s_ready),
    .s_data     (upi.s_data),
    .tx_valid   (lki.tx_valid),
    .tx_data    (lki.tx_data),
    .tx_seq     (lki.tx_seq),
    .credit_ret (lki.credit_ret)
  );

  initial begin
    uvm_config_db#(virtual up_if  )::set(null, "uvm_test_top.env.up_agt*", "vif", upi);
    uvm_config_db#(virtual link_if)::set(null, "uvm_test_top.env.rx",       "vif", lki);
    run_test();
  end
endmodule
