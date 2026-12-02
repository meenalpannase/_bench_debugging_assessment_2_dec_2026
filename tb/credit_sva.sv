`timescale 1ns/1ps
// White-box assertions bound into the DUT.
module credit_sva #(parameter int CREDITS = 4) (
  input logic       clk,
  input logic       rst_n,
  input logic [3:0] credits,
  input logic [7:0] tx_seq,
  input logic       tx_valid,
  input logic       credit_ret
);
  // The credit count can never exceed the size of the remote buffer.
  a_credit_range : assert property (@(posedge clk) disable iff (!rst_n)
      credits <= CREDITS)
    else $error("a_credit_range: credits=%0d exceeds remote buffer size %0d", credits, CREDITS);

  // Sequence number advances by exactly one per transmitted packet.
  a_seq_incr : assert property (@(posedge clk) disable iff (!rst_n)
      tx_valid |=> (tx_seq == $past(tx_seq) + 8'd1))
    else $error("a_seq_incr: tx_seq did not advance by one");

  // Corner case that must be exercised: send and credit return in the same cycle.
  c_send_and_return : cover property (@(posedge clk) disable iff (!rst_n)
      tx_valid && credit_ret);
endmodule

bind credit_link credit_sva #(.CREDITS(CREDITS)) u_sva (
  .clk(clk), .rst_n(rst_n), .credits(credits), .tx_seq(tx_seq),
  .tx_valid(tx_valid), .credit_ret(credit_ret));
