`timescale 1ns/1ps
// A02 Fairness: a requester that keeps asking is served before N-1 other grants are
// served. Requests are assumed to stay up until served. Target fault: fixed_priority.
module arb_a02 #(
    parameter integer N   = 4,
    parameter integer BUG = 0
) (
    input logic clk
);
    // The solver picks requests and ready freely on every step.
    (* anyseq *) logic         rst;
    (* anyseq *) logic [N-1:0] req;
    (* anyseq *) logic         ready;
    logic [N-1:0]         grant;
    logic [$clog2(N)-1:0] f_ptr;

    rr_arbiter #(.N(N), .BUG(BUG)) dut (
        .clk(clk), .rst(rst), .req(req), .ready(ready), .grant(grant), .f_ptr(f_ptr)
    );

    // The first edge is a reset, so every register starts from a known state.
    logic seen = 1'b0;
    always_ff @(posedge clk) begin
        seen <= 1'b1;
        if (!seen) begin
            a_reset: assume(rst);
        end
    end

    // One arbitrary requester to watch, and how many others were served while it waited.
    (* anyconst *) logic [$clog2(N)-1:0] w;
    logic [3:0] others;
    logic       served;
    assign served = ready && grant[w];
    always_ff @(posedge clk) begin
        if (rst || !req[w] || served) begin
            others <= '0;
        end else if (ready && grant != '0 && others != 4'd15) begin
            others <= others + 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        a_w: assume(w < N);
        // A waiting requester keeps asking until it is served.
        if (seen && !rst && !$past(rst) && $past(req[w] && !served)) begin
            a_hold: assume(req[w]);
        end
        if (seen && !rst) begin
            a02_wait: assert(others <= N - 1);
            a02_c_worst: cover(others == N - 1 && served);
        end
    end

`ifdef INVARIANTS
    // Proof helper: every other grant served while w waits moves the pointer closer to w,
    // so served-others plus the remaining distance can never pass N - 1.
    always_ff @(posedge clk) begin
        if (seen && !rst && req[w]) begin
            a02_inv_dist: assert(others + ((w - f_ptr) % N) <= N - 1);
        end
    end
`endif
endmodule
