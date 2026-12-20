`timescale 1ns/1ps
// Concurrent SVA versions of Z02 and the response hold rule, bound into depth_test for simulation.
module depth_test_sva #(
    parameter integer AW = 12,
    parameter integer ZW = 16,
    parameter integer TW = 8
) (
    input logic          clk,
    input logic          rst,
    input logic          out_valid,
    input logic          out_ready,
    input logic          out_pass,
    input logic [AW-1:0] out_addr,
    input logic [ZW-1:0] out_z,
    input logic [TW-1:0] out_tag,
    input logic          wr_en,
    input logic [AW-1:0] wr_addr,
    input logic          clearing
);
    // Z02: after clearing, the RAM is written exactly on a passing retirement, at its address.
    z02_when: assert property (@(posedge clk) disable iff (rst)
        !clearing |-> (wr_en == (out_valid && out_ready && out_pass)));
    z02_where: assert property (@(posedge clk) disable iff (rst)
        (!clearing && wr_en) |-> (wr_addr == out_addr));

    // A stalled response keeps its payload until accepted or reset.
    zg_hold: assert property (@(posedge clk)
        (!rst && out_valid && !out_ready) |=> (rst || (out_valid && $stable({out_addr, out_z, out_tag}))));
endmodule

bind depth_test depth_test_sva #(.AW(AW), .ZW(ZW), .TW(TW)) sva (
    .clk(clk), .rst(rst), .out_valid(out_valid), .out_ready(out_ready), .out_pass(out_pass),
    .out_addr(out_addr), .out_z(out_z), .out_tag(out_tag),
    .wr_en(wr_en), .wr_addr(wr_addr), .clearing(clearing)
);
