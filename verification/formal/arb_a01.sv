`timescale 1ns/1ps
// A01 Grant safety: at most one grant, only to a requester, and someone is granted
// whenever anyone asks. Target fault: double_grant.
module arb_a01 #(
    parameter integer N   = 4,
    parameter integer BUG = 0
) (
    input logic clk
);
    // The solver picks requests and ready freely on every step.
    (* anyseq *) logic         rst;
    (* anyseq *) logic [N-1:0] req;
    (* anyseq *) logic         ready;
    logic [N-1:0] grant;

    rr_arbiter #(.N(N), .BUG(BUG)) dut (
        .clk(clk), .rst(rst), .req(req), .ready(ready), .grant(grant)
    );

    // The first edge is a reset, so every register starts from a known state.
    logic seen = 1'b0;
    always_ff @(posedge clk) begin
        seen <= 1'b1;
        if (!seen) begin
            a_reset: assume(rst);
        end
    end

    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            a01_onehot: assert((grant & (grant - 1'b1)) == '0);
            a01_asked:  assert((grant & ~req) == '0);
            a01_busy:   assert((req == '0) || (grant != '0));
            a01_c_all:  cover(req == '1 && ready);
        end
    end
endmodule
