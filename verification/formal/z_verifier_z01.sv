`timescale 1ns/1ps
// Z01 Depth: for a tracked pixel, a fragment passes exactly when its depth is strictly
// smaller than the depth the pixel should hold. Target faults: tie, stale, alias, broad_bypass.
module z_verifier_z01 #(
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

    z_verifier #(.PIXELS(PIXELS), .ZW(ZW), .TW(TW), .RAM(RAM), .BUG(BUG)) dut (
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

    // Reference for the one pending fragment, fed only from accepted inputs.
    logic          ref_valid;
    logic [AW-1:0] ref_addr;
    logic [ZW-1:0] ref_z;
    logic [TW-1:0] ref_tag;
    always_ff @(posedge clk) begin
        if (rst) begin
            ref_valid <= 1'b0;
        end else if (load) begin
            ref_valid <= 1'b1;
        end else if (fire) begin
            ref_valid <= 1'b0;
        end
    end
    always_ff @(posedge clk) begin
        if (load) begin
            ref_addr <= in_addr;
            ref_z    <= in_z;
            ref_tag  <= in_tag;
        end
    end

    // One arbitrary pixel, fixed for the whole trace, and the depth it should hold.
    (* anyconst *) logic [AW-1:0] track;
    logic [ZW-1:0] track_z;
    logic          expect_pass;
    assign expect_pass = ref_z < track_z;
    always_ff @(posedge clk) begin
        if (rst) begin
            track_z <= FAR;
        end else if (fire && ref_valid && ref_addr == track && expect_pass) begin
            track_z <= ref_z;
        end
    end
    always_ff @(posedge clk) begin
        a_track: assume(track < PIXELS);
    end

    // The verdict for the tracked pixel follows strict LESS against the reference depth.
    always_ff @(posedge clk) begin
        if (seen && !rst && fire && ref_valid && ref_addr == track) begin
            z01_depth: assert(out_pass == expect_pass);
        end
    end

    // A tie after an earlier winner must be reachable, or the tie rule was never tested.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            z01_c_tie: cover(fire && ref_valid && ref_addr == track && ref_z == track_z && track_z != FAR);
        end
    end

`ifdef INVARIANTS
    // Proof helpers: the pending slot matches the reference, nothing is pending during a clear,
    // and the RAM word and latched old depth for the tracked pixel agree with track_z.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            z01_inv_slot:  assert(out_valid == ref_valid);
            z01_inv_clear: assert(!clearing || (!out_valid && track_z == FAR));
            if (ref_valid) begin
                z01_inv_data: assert(out_addr == ref_addr && out_z == ref_z && out_tag == ref_tag);
            end
            if (ref_valid && ref_addr == track) begin
                z01_inv_old: assert(f_old == track_z);
            end
            if (!clearing || track < f_clear_addr) begin
                z01_inv_mem: assert(f_mem[track*ZW +: ZW] == track_z);
            end
        end
    end
`endif
endmodule
