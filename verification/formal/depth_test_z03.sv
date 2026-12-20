`timescale 1ns/1ps
// Z03 Bypass: a load on the same edge as a committed write to its address must use the
// just-committed depth. Target fault: stale.
module depth_test_z03 #(
    parameter integer PIXELS = 4,
    parameter integer ZW     = 3,
    parameter integer TW     = 2,
    parameter integer RAM    = 0,
    parameter integer BUG    = 0
) (
    input logic clk
);
    localparam integer AW = $clog2(PIXELS);
    localparam logic [ZW-1:0] FAR = '1;

    // The solver picks every input freely on every step.
    (* anyseq *) logic          rst;
    (* anyseq *) logic          in_valid;
    (* anyseq *) logic [AW-1:0] in_addr;
    (* anyseq *) logic [ZW-1:0] in_z;
    (* anyseq *) logic [TW-1:0] in_tag;
    (* anyseq *) logic          out_ready;

    logic                 in_ready, out_valid, out_pass, wr_en, clearing, load, fire;
    logic [AW-1:0]        out_addr, wr_addr, f_clear_addr;
    logic [ZW-1:0]        out_z, wr_z, f_old;
    logic [TW-1:0]        out_tag;
    logic [PIXELS*ZW-1:0] f_mem;

    depth_test #(.PIXELS(PIXELS), .ZW(ZW), .TW(TW), .RAM(RAM), .BUG(BUG)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_addr(in_addr), .in_z(in_z), .in_tag(in_tag),
        .out_valid(out_valid), .out_ready(out_ready), .out_addr(out_addr), .out_z(out_z),
        .out_tag(out_tag), .out_pass(out_pass),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_z(wr_z), .clearing(clearing),
        .f_mem(f_mem), .f_old(f_old), .f_clear_addr(f_clear_addr)
    );
    assign load = in_valid && in_ready;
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

    // Remember a load that landed on the edge of a committed write to the same address.
    logic          byp;
    logic [ZW-1:0] byp_z;
    always_ff @(posedge clk) begin
        if (rst) begin
            byp <= 1'b0;
        end else if (load) begin
            byp   <= fire && out_pass && in_addr == out_addr;
            byp_z <= out_z;
        end else if (fire) begin
            byp <= 1'b0;
        end
    end

    // When that fragment retires, its verdict must use the committed depth.
    always_ff @(posedge clk) begin
        if (seen && !rst && fire && byp) begin
            z03_bypass: assert(out_pass == (out_z < byp_z));
        end
    end

    // The losing case (the 50 after 20) must be reachable.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            z03_c_hazard: cover(fire && byp && !out_pass);
        end
    end

`ifdef INVARIANTS
    // Proof helper: a remembered bypass is still in the slot with the committed depth latched.
    always_ff @(posedge clk) begin
        if (seen && !rst && byp) begin
            z03_inv_old: assert(out_valid && f_old == byp_z);
        end
    end
`endif
endmodule
