`timescale 1ns/1ps
// Concurrent SVA versions of F01 and F03. The open-source Yosys front end rejects
// "assert property (@(posedge clk) ...)", so these run in simulation under Verilator --assert,
// bound into every fifo instance. A Verific front end (Tabby CAD) can read the same file.
module fifo_sva #(
    parameter integer DEPTH = 4,
    parameter integer WIDTH = 8
) (
    input logic                       clk,
    input logic                       rst,
    input logic                       in_ready,
    input logic                       out_valid,
    input logic                       out_ready,
    input logic [WIDTH-1:0]           out_data,
    input logic [$clog2(DEPTH+1)-1:0] count
);
    // F03: a stalled output holds its valid and data on the next edge, unless reset arrives.
    f03_hold: assert property (@(posedge clk)
        (!rst && out_valid && !out_ready) |=> (rst || (out_valid && $stable(out_data))));

    // F01: occupancy stays in range and both flags follow it.
    f01_bound: assert property (@(posedge clk) disable iff (rst) count <= DEPTH);
    f01_flags: assert property (@(posedge clk) disable iff (rst)
        in_ready == (count < DEPTH) && out_valid == (count != 0));
endmodule

bind fifo fifo_sva #(.DEPTH(DEPTH), .WIDTH(WIDTH)) sva (
    .clk(clk), .rst(rst), .in_ready(in_ready), .out_valid(out_valid),
    .out_ready(out_ready), .out_data(out_data), .count(count)
);
