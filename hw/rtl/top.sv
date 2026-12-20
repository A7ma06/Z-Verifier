`timescale 1ns/1ps
module top #(
    parameter integer PIXELS = 4096,
    parameter integer ZW     = 16,
    parameter integer TW     = 8,
    parameter integer DEPTH  = 4,
    parameter integer AW     = $clog2(PIXELS),
    parameter integer RAM    = 0,  // depth RAM structure, passed down to depth_test
    parameter integer BUG    = 0,  // 1: the FIFO pops while depth_test clears, so those loads vanish
    parameter integer ZBUG   = 0   // passed down to depth_test
) (
    input  logic                       clk,
    input  logic                       rst,

    input  logic                       in_valid,
    output logic                       in_ready,
    input  logic [AW-1:0]              in_addr,
    input  logic [ZW-1:0]              in_z,
    input  logic [TW-1:0]              in_tag,

    output logic                       out_valid,
    input  logic                       out_ready,
    output logic [AW-1:0]              out_addr,
    output logic [ZW-1:0]              out_z,
    output logic [TW-1:0]              out_tag,
    output logic                       out_pass,

    output logic                       wr_en,
    output logic [AW-1:0]              wr_addr,
    output logic [ZW-1:0]              wr_z,
    output logic                       clearing,
    output logic [$clog2(DEPTH+1)-1:0] fifo_count
);
    localparam integer LOSE_LOAD = 1;
    localparam integer FW = AW + ZW + TW;

    logic [FW-1:0] q_data;
    logic          q_valid, q_ready, zg_ready;

    // input queue: fragments packed as {addr, z, tag}
    fifo #(.DEPTH(DEPTH), .WIDTH(FW)) frags (
        .clk(clk), .rst(rst),
        .in_data({in_addr, in_z, in_tag}), .in_valid(in_valid), .in_ready(in_ready),
        .out_data(q_data), .out_valid(q_valid), .out_ready(q_ready), .count(fifo_count)
    );

    // The join: the FIFO pops exactly when depth_test loads, nothing is dropped in between.
    assign q_ready = (BUG == LOSE_LOAD) ? (zg_ready || clearing) : zg_ready;

    depth_test #(.PIXELS(PIXELS), .ZW(ZW), .TW(TW), .AW(AW), .RAM(RAM), .BUG(ZBUG)) depth (
        .clk(clk), .rst(rst),
        .in_valid(q_valid), .in_ready(zg_ready),
        .in_addr(q_data[FW-1 -: AW]), .in_z(q_data[TW +: ZW]), .in_tag(q_data[TW-1:0]),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_addr(out_addr), .out_z(out_z), .out_tag(out_tag), .out_pass(out_pass),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_z(wr_z), .clearing(clearing)
    );
endmodule
