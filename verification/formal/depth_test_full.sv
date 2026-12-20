`timescale 1ns/1ps
// Checker A: a full reference memory. Every retirement is compared on payload,
// verdict and the expected RAM write.
module depth_test_full #(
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

    // expected depth for every pixel, updated only when the reference expects a pass
    logic [ZW-1:0] shadow [PIXELS];
    logic          expect_pass;
    assign expect_pass = ref_z < shadow[ref_addr];
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < PIXELS; i++) begin
                shadow[i] <= FAR;
            end
        end else if (fire && ref_valid && expect_pass) begin
            shadow[ref_addr] <= ref_z;
        end
    end

    // Each response: something pending, in order, strict LESS, and the matching write.
    always_ff @(posedge clk) begin
        if (seen && !rst && fire) begin
            za_some: assert(ref_valid);
            if (ref_valid) begin
                za_payload: assert(out_addr == ref_addr && out_z == ref_z && out_tag == ref_tag);
                za_depth:   assert(out_pass == expect_pass);
            end
        end
        if (seen && !rst && !clearing) begin
            za_write: assert(wr_en == (fire && ref_valid && expect_pass));
            if (wr_en) begin
                za_write_at: assert(wr_addr == ref_addr && wr_z == ref_z);
            end
        end
    end

    // A fragment that beats a depth already written must be reachable.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            za_c_overwrite: cover(fire && ref_valid && expect_pass && shadow[ref_addr] != FAR);
        end
    end

`ifdef INVARIANTS
    // Proof helpers: slot matches the reference, and every RAM word matches its shadow once cleared.
    always_ff @(posedge clk) begin
        if (seen && !rst) begin
            za_inv_slot:  assert(out_valid == ref_valid);
            za_inv_clear: assert(!clearing || !out_valid);
            if (ref_valid) begin
                za_inv_data: assert(out_addr == ref_addr && out_z == ref_z && out_tag == ref_tag);
                za_inv_old:  assert(f_old == shadow[ref_addr]);
            end
        end
    end
    generate
        for (genvar i = 0; i < PIXELS; i++) begin : g_inv
            always_ff @(posedge clk) begin
                if (seen && !rst) begin
                    if (clearing) begin
                        za_inv_far: assert(shadow[i] == FAR);
                    end
                    if (!clearing || i < f_clear_addr) begin
                        za_inv_mem: assert(f_mem[i*ZW +: ZW] == shadow[i]);
                    end
                end
            end
        end
    endgenerate
`endif
endmodule
