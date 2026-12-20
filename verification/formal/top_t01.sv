`timescale 1ns/1ps
// T01 Join: accepted inputs minus retirements equal FIFO occupancy plus the Z-Verifier slot,
// and every response carries the oldest pending fragment. Target fault: lose_load.
module top_t01 #(
    parameter integer PIXELS = 4,
    parameter integer ZW     = 3,
    parameter integer TW     = 2,
    parameter integer DEPTH  = 4,
    parameter integer RAM    = 0,
    parameter integer BUG    = 0,
    parameter integer ZBUG   = 0
) (
    input logic clk
);
    localparam integer AW = $clog2(PIXELS);
    localparam integer FW = AW + ZW + TW;
    localparam logic [ZW-1:0] FAR = '1;

    // The solver picks every input freely on every step.
    (* anyseq *) logic          rst;
    (* anyseq *) logic          in_valid;
    (* anyseq *) logic [AW-1:0] in_addr;
    (* anyseq *) logic [ZW-1:0] in_z;
    (* anyseq *) logic [TW-1:0] in_tag;
    (* anyseq *) logic          out_ready;

    logic                       in_ready, out_valid, out_pass, wr_en, clearing, push, fire;
    logic [AW-1:0]              out_addr, wr_addr;
    logic [ZW-1:0]              out_z, wr_z;
    logic [TW-1:0]              out_tag;
    logic [$clog2(DEPTH+1)-1:0] fifo_count;

    top #(.PIXELS(PIXELS), .ZW(ZW), .TW(TW), .DEPTH(DEPTH), .RAM(RAM), .BUG(BUG), .ZBUG(ZBUG)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_addr(in_addr), .in_z(in_z), .in_tag(in_tag),
        .out_valid(out_valid), .out_ready(out_ready), .out_addr(out_addr), .out_z(out_z),
        .out_tag(out_tag), .out_pass(out_pass),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_z(wr_z), .clearing(clearing), .fifo_count(fifo_count)
    );
    assign push = in_valid && in_ready;
    assign fire = out_valid && out_ready;

    // The first edge is a reset, and addresses stay inside the pixel range.
    logic seen = 1'b0;
    always_ff @(posedge clk) begin
        seen <= 1'b1;
        if (!seen) begin
            a_reset: assume(rst);
        end
        a_range: assume(in_addr < PIXELS);
    end

    // The same reusable reference queue as F02, now across the FIFO-to-Z-Verifier boundary.
    logic [$clog2(DEPTH+3)-1:0] pending;
    logic [(DEPTH+1)*FW-1:0]    ref_q;
    order_check #(.WIDTH(FW), .N(DEPTH + 1)) t01_order (
        .clk(clk), .rst(rst),
        .push(push), .push_data({in_addr, in_z, in_tag}),
        .pop(fire), .pop_data({out_addr, out_z, out_tag}),
        .n(pending), .q_flat(ref_q)
    );

    // Nothing is created or lost at the join, outside reset and clear.
    always_ff @(posedge clk) begin
        if (seen && !rst && !clearing) begin
            t01_join: assert(pending == fifo_count + out_valid);
        end
    end

    // A full pipeline (FIFO full and slot busy) must be reachable.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            t01_c_full: cover(fifo_count == DEPTH && out_valid && !out_ready);
        end
    end
endmodule
