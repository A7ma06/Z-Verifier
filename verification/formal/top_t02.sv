`timescale 1ns/1ps
// T02 Reset: reset flushes pending work, clearing blocks transfers into Z-Verifier, and the
// first read of a pixel after the clear sees maximum depth. Target fault: keep_valid.
module top_t02 #(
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

    // One arbitrary pixel: has it retired since the last reset?
    (* anyconst *) logic [AW-1:0] track;
    logic first_done, reset_busy;
    always_ff @(posedge clk) begin
        if (rst) begin
            first_done <= 1'b0;
        end else if (fire && out_addr == track) begin
            first_done <= 1'b1;
        end
    end

    // reset_busy remembers a reset that arrived while a response was stalled
    always_ff @(posedge clk) begin
        if (rst) begin
            reset_busy <= $past(out_valid && !out_ready) || reset_busy;
        end else if (fire) begin
            reset_busy <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        a_track: assume(track < PIXELS);
        if (seen && !rst && $past(rst)) begin
            t02_flush: assert(fifo_count == 0 && !out_valid);
        end
        if (seen && !rst && clearing) begin
            t02_quiet: assert(!out_valid);
        end
        if (seen && !rst && !$past(rst) && $past(clearing)) begin
            t02_no_load: assert(fifo_count == $past(fifo_count) + $past(push));
        end
        if (seen && !rst && fire && out_addr == track && !first_done) begin
            t02_first: assert(out_pass == (out_z < FAR));
        end
    end

    // Reset while stalled, then fresh work accepted and retired.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            t02_c_reset_stalled: cover(fire && reset_busy);
        end
    end
endmodule
