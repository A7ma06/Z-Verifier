`timescale 1ns/1ps
// S03 Skid hold: the F03 stall checker, reused unchanged on the skid buffer.
// Target fault: out_change.
module skid_s03 #(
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

    // Same rule on both sides: the producer is assumed to hold, the design must hold.
    hold_check #(.WIDTH(WIDTH), .ASSUME(1'b1)) s03_in (
        .clk(clk), .rst(rst), .valid(in_valid), .ready(in_ready), .data(in_data)
    );
    hold_check #(.WIDTH(WIDTH), .ASSUME(1'b0)) s03_out (
        .clk(clk), .rst(rst), .valid(out_valid), .ready(out_ready), .data(out_data)
    );

    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            s03_c_stall_push: cover(out_valid && !out_ready && push);
        end
    end
endmodule
