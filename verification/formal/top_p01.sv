`timescale 1ns/1ps
// P01 Bounded progress: safety alone allows a consumer to stall forever, so this
// check adds a fairness contract: out_ready is never low for more than K cycles in a row
// while a response waits. Under that contract every accepted fragment leaves.
// Target fault: lose_load.
module top_p01 #(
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

    localparam integer K = 2;

    // fairness contract: count how long the consumer has kept a response waiting
    logic [1:0] wait_n;
    always_ff @(posedge clk) begin
        if (rst || !(out_valid && !out_ready)) begin
            wait_n <= '0;
        end else if (wait_n != 2'd3) begin
            wait_n <= wait_n + 1'b1;
        end
    end

    // pending fragments, and how many cycles in a row they have made no progress
    logic [3:0] pending, idle_n;
    always_ff @(posedge clk) begin
        if (rst) begin
            pending <= '0;
        end else begin
            pending <= pending + push - fire;
        end
    end
    always_ff @(posedge clk) begin
        if (rst || clearing || fire || pending == 0) begin
            idle_n <= '0;
        end else if (idle_n != 4'd15) begin
            idle_n <= idle_n + 1'b1;
        end
    end

    // One cycle to load the slot plus at most K stalls, then the response must go.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            a_fair: assume(!(out_valid && !out_ready && wait_n == K));
            p01_progress: assert(idle_n <= K + 1);
            p01_c_tight: cover(idle_n == K + 1);
        end
    end
endmodule
