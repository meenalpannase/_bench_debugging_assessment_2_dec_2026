`timescale 1ns/1ps
// Upstream push interface (testbench drives, DUT is the slave)
interface up_if (input logic clk, input logic rst_n);
  logic        s_valid;
  logic        s_ready;
  logic [31:0] s_data;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output s_valid, s_data;
    input  s_ready;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input s_valid, s_ready, s_data;
  endclocking
endinterface

// Downstream link interface (DUT drives tx_*, testbench models the remote receiver)
interface link_if (input logic clk, input logic rst_n);
  logic        tx_valid;
  logic [31:0] tx_data;
  logic [7:0]  tx_seq;
  logic        credit_ret;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output credit_ret;
    input  tx_valid, tx_data, tx_seq;
  endclocking
endinterface
