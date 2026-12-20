`timescale 1ns/1ps
module rr_arbiter #(
    parameter integer N   = 4,
    parameter integer BUG = 0
) (
    input  logic         clk,
    input  logic         rst,
    input  logic [N-1:0] req,
    input  logic         ready,   // the granted requester is served on this edge
    output logic [N-1:0] grant
`ifdef FORMAL
    ,
    output logic [$clog2(N)-1:0] f_ptr
`endif
);
    // BUG picks one injected fault.
    localparam integer FIXED_PRIORITY = 1;  // pointer never moves, so low indices always win
    localparam integer DOUBLE_GRANT   = 2;  // requester 0 is granted on top of the real winner

    localparam integer IW = $clog2(N);

    logic [IW-1:0] ptr, idx;

    // Search from the pointer and grant the first requester found.
    always_comb begin
        grant = '0;
        for (int k = 0; k < N; k++) begin
            if (grant == '0 && req[(ptr + k) % N]) begin
                grant[(ptr + k) % N] = 1'b1;
            end
        end
        if (BUG == DOUBLE_GRANT) begin
            grant[0] = grant[0] | req[0];
        end
    end

    // index of the winner, so the pointer can move just past it
    always_comb begin
        idx = '0;
        for (int k = 0; k < N; k++) begin
            if (grant[k]) begin
                idx = IW'(k);
            end
        end
    end

    // pointer: after a served grant, the winner becomes the lowest priority
    always_ff @(posedge clk) begin
        if (rst) begin
            ptr <= '0;
        end else if (ready && grant != '0 && BUG != FIXED_PRIORITY) begin
            ptr <= (idx == N - 1) ? '0 : idx + 1'b1;
        end
    end

`ifdef FORMAL
    assign f_ptr = ptr;
`endif
endmodule
