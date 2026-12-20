`timescale 1ns/1ps
// F01 Count: occupancy equals accepted pushes minus pops since reset and stays
// within capacity. Target fault: PUSH_FULL (BUG = 2).
module fifo_f01 #(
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

    // independent count, one bit wider than the design so an overflow cannot wrap away
    logic [$clog2(DEPTH+1):0] ref_count;
    always_ff @(posedge clk) begin
        if (rst) begin
            ref_count <= '0;
        end else begin
            ref_count <= ref_count + push - pop;
        end
    end

    // Occupancy and both flags must agree with the reference count.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f01_count: assert(count == ref_count);
            f01_bound: assert(ref_count <= DEPTH);
            f01_ready: assert(in_ready == (ref_count < DEPTH));
            f01_valid: assert(out_valid == (ref_count != 0));
        end
    end

    // saturating pop counter so a cover can ask for empty after a wrap
    logic [3:0] pops;
    always_ff @(posedge clk) begin
        if (rst) begin
            pops <= '0;
        end else if (pop && pops != 4'd15) begin
            pops <= pops + 1'b1;
        end
    end

    // Covers guard against an empty pass: each must be reachable.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f01_c_full:       cover(count == DEPTH);
            f01_c_wrap_empty: cover(count == 0 && pops > DEPTH);
        end
        if (seen) begin
            f01_c_reset_busy: cover(rst && count != 0);
        end
    end
endmodule
