`timescale 1ns/1ps
// F03 Hold: while stalled, out_valid and out_data persist until accept or reset.
// Target fault: RD_ON_VALID (BUG = 4).
module fifo_f03 #(
    parameter integer DEPTH = 4,
    parameter integer WIDTH = 8,
    parameter integer BUG   = 0
) (
    input logic clk
);
    // The solver picks every input freely on every step.
    (* anyseq *) logic             rst;
    (* anyseq *) logic             in_valid;
    (* anyseq *) logic [WIDTH-1:0] in_data;
    (* anyseq *) logic             out_ready;

    logic                       in_ready, out_valid, push, pop;
    logic [WIDTH-1:0]           out_data;
    logic [$clog2(DEPTH+1)-1:0] count;
    logic [$clog2(DEPTH)-1:0]   f_rd_ptr, f_wr_ptr;
    logic [DEPTH*WIDTH-1:0]     f_mem;

    fifo #(.DEPTH(DEPTH), .WIDTH(WIDTH), .BUG(BUG)) dut (
        .clk(clk), .rst(rst),
        .in_data(in_data), .in_valid(in_valid), .in_ready(in_ready),
        .out_data(out_data), .out_valid(out_valid), .out_ready(out_ready), .count(count),
        .f_rd_ptr(f_rd_ptr), .f_wr_ptr(f_wr_ptr), .f_mem(f_mem)
    );
    assign push = in_valid && in_ready;
    assign pop  = out_valid && out_ready;

    // The first edge is a reset, so every register starts from a known state.
    logic seen = 1'b0;
    always_ff @(posedge clk) begin
        seen <= 1'b1;
        if (!seen) begin
            a_reset: assume(rst);
        end
    end

    // Same rule on both sides: the producer is assumed to hold, the design must hold.
    // out_ready stays free so the solver can stall for any length.
    hold_check #(.WIDTH(WIDTH), .ASSUME(1'b1)) f03_in (
        .clk(clk), .rst(rst), .valid(in_valid), .ready(in_ready), .data(in_data)
    );
    hold_check #(.WIDTH(WIDTH), .ASSUME(1'b0)) f03_out (
        .clk(clk), .rst(rst), .valid(out_valid), .ready(out_ready), .data(out_data)
    );

    // stall length on the output, saturating at 3
    logic [1:0] stall;
    always_ff @(posedge clk) begin
        if (rst || !(out_valid && !out_ready)) begin
            stall <= '0;
        end else if (stall != 2'd3) begin
            stall <= stall + 1'b1;
        end
    end

    // A stall of two clocks followed by a transfer must be reachable.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f03_c_stall_then_go: cover(pop && stall >= 2);
        end
    end

`ifdef INVARIANTS
    // Proof helpers: a push can only overwrite the head from a broken pointer state.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f03_inv_count: assert(count <= DEPTH);
            f03_inv_ptr:   assert(f_wr_ptr == (f_rd_ptr + count) % DEPTH);
        end
    end
`endif
endmodule
