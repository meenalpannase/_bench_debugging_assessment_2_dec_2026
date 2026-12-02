// Reference (fixed) version of credit_link. Only the credit counter differs from
// rtl/credit_link.sv. See bugs/BUG-001_credit_inflation.md.
// -----------------------------------------------------------------------------
// credit_link : credit-based flow-controlled transmit adapter
//
//  Upstream  : valid/ready push interface (s_*), 2-entry input FIFO
//  Downstream: no ready. The remote receiver owns a buffer of CREDITS entries.
//              The DUT may send only while it holds >= 1 credit. The remote
//              returns one credit (credit_ret pulse) each time it frees a slot.
//  Each transmitted packet carries an 8-bit sequence number (tx_seq).
//
//  Rules:
//    - send  : consumes one credit
//    - return: gives back one credit
//    - send and return in the same cycle: credit count must not change
// -----------------------------------------------------------------------------
module credit_link #(
  parameter int CREDITS = 4,
  parameter int DEPTH   = 2
)(
  input  logic        clk,
  input  logic        rst_n,

  input  logic        s_valid,
  output logic        s_ready,
  input  logic [31:0] s_data,

  output logic        tx_valid,
  output logic [31:0] tx_data,
  output logic [7:0]  tx_seq,
  input  logic        credit_ret
);

  logic [31:0]              mem [DEPTH];
  logic [$clog2(DEPTH)-1:0] wp, rp;
  logic [$clog2(DEPTH):0]   cnt;
  logic [3:0]               credits;
  logic [7:0]               seq;

  wire push = s_valid && s_ready;
  wire send = tx_valid;

  assign s_ready  = (cnt != DEPTH);
  assign tx_valid = (cnt != 0) && (credits != 0);
  assign tx_data  = mem[rp];
  assign tx_seq   = seq;

  // Input FIFO and sequence number
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wp  <= '0;
      rp  <= '0;
      cnt <= '0;
      seq <= '0;
    end else begin
      if (push) begin
        mem[wp] <= s_data;
        wp      <= wp + 1'b1;
      end
      if (send) begin
        rp  <= rp + 1'b1;
        seq <= seq + 1'b1;
      end
      case ({push, send})
        2'b10:   cnt <= cnt + 1'b1;
        2'b01:   cnt <= cnt - 1'b1;
        default: ;
      endcase
    end
  end

  // Credit counter
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) credits <= CREDITS;
    else        credits <= credits + credit_ret - send;   // FIX: both events applied together
  end

endmodule
