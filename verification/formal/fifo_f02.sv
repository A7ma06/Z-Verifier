`timescale 1ns/1ps
// F02 Order: every pop returns the oldest pending input.
// Target faults: RD_ON_READY (BUG = 1) and SKIP_WRAP (BUG = 3).
module fifo_f02 #(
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
    logic [$clog2(DEPTH+2)-1:0] ref_n;
    logic [DEPTH*WIDTH-1:0]     ref_q;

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

    // The reference queue holds the asserts: each pop must match its head.
    order_check #(.WIDTH(WIDTH), .N(DEPTH)) f02_order (
        .clk(clk), .rst(rst),
        .push(push), .push_data(in_data),
        .pop(pop), .pop_data(out_data),
        .n(ref_n), .q_flat(ref_q)
    );

    // saturating pop counter so a cover can ask for two full pointer rotations
    logic [4:0] pops;
    always_ff @(posedge clk) begin
        if (rst) begin
            pops <= '0;
        end else if (pop && pops != 5'd31) begin
            pops <= pops + 1'b1;
        end
    end

    // Two rotations reach the wrap twice, which the skip bug needs.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f02_c_two_laps: cover(pops == 2 * DEPTH + 1);
        end
    end

`ifdef INVARIANTS
    // Proof helpers: the design's storage lines up with the reference queue,
    // so induction cannot start from a state no reset could reach.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            f02_inv_count: assert(count == ref_n && count <= DEPTH);
            f02_inv_ptr:   assert(f_wr_ptr == (f_rd_ptr + count) % DEPTH);
        end
    end
    generate
        for (genvar i = 0; i < DEPTH; i++) begin : g_inv
            always_ff @(posedge clk) begin
                if (seen && !rst && i < count) begin
                    f02_inv_slot: assert(f_mem[((f_rd_ptr + i) % DEPTH)*WIDTH +: WIDTH]
                                         == ref_q[i*WIDTH +: WIDTH]);
                end
            end
        end
    endgenerate
`endif
endmodule
