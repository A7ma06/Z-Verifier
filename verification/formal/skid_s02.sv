`timescale 1ns/1ps
// S02 Skid order: the F02 reference queue, reused unchanged on a two-entry skid buffer.
// Target fault: skid_overwrite.
module skid_s02 #(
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

    logic             in_ready, out_valid, push, pop, f_skid_valid;
    logic [WIDTH-1:0] out_data, f_skid_data;

    skid_buffer #(.WIDTH(WIDTH), .BUG(BUG)) dut (
        .clk(clk), .rst(rst),
        .in_data(in_data), .in_valid(in_valid), .in_ready(in_ready),
        .out_data(out_data), .out_valid(out_valid), .out_ready(out_ready),
        .f_skid_valid(f_skid_valid), .f_skid_data(f_skid_data)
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

    logic [1:0]         ref_n;
    logic [2*WIDTH-1:0] ref_q;
    order_check #(.WIDTH(WIDTH), .N(2)) s02_order (
        .clk(clk), .rst(rst),
        .push(push), .push_data(in_data),
        .pop(pop), .pop_data(out_data),
        .n(ref_n), .q_flat(ref_q)
    );

    // Both slots full must be reachable, or the skid path was never used.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            s02_c_full: cover(f_skid_valid && out_valid && !out_ready);
        end
    end

`ifdef INVARIANTS
    // Proof helpers: the two registers hold exactly the reference queue.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            s02_inv_n: assert(ref_n == out_valid + f_skid_valid && (out_valid || !f_skid_valid));
            if (out_valid) begin
                s02_inv_out: assert(out_data == ref_q[WIDTH-1:0]);
            end
            if (f_skid_valid) begin
                s02_inv_skid: assert(f_skid_data == ref_q[2*WIDTH-1:WIDTH]);
            end
        end
    end
`endif
endmodule
