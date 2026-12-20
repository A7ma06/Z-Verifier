`timescale 1ns/1ps
module fifo #(
    parameter integer DEPTH = 4,
    parameter integer WIDTH = 8,
    parameter integer BUG   = 0
) (
    input  logic                       clk,
    input  logic                       rst,

    input  logic [WIDTH-1:0]           in_data,
    input  logic                       in_valid,
    output logic                       in_ready,

    output logic [WIDTH-1:0]           out_data,
    output logic                       out_valid,
    input  logic                       out_ready,
    output logic [$clog2(DEPTH+1)-1:0] count
`ifdef FORMAL
    ,
    output logic [$clog2(DEPTH)-1:0]   f_rd_ptr,
    output logic [$clog2(DEPTH)-1:0]   f_wr_ptr,
    output logic [DEPTH*WIDTH-1:0]     f_mem
`endif
);
    // BUG picks one injected fault so the same file covers every variant.
    localparam integer RD_ON_READY = 1;  // read pointer moves on out_ready alone
    localparam integer PUSH_FULL   = 2;  // accepts a push when full
    localparam integer SKIP_WRAP   = 3;  // read pointer wraps to 1 and skips slot 0
    localparam integer RD_ON_VALID = 4;  // head moves on out_valid alone
    localparam integer AW = $clog2(DEPTH);  // DEPTH >= 2, checked by the runner

    logic [WIDTH-1:0] mem [DEPTH];
    logic [AW-1:0]    wr_ptr, rd_ptr;
    logic             push, pop, rd_move;

    // A transfer happens only when valid and ready are both high before the edge.
    assign in_ready  = !rst && (BUG == PUSH_FULL || count < DEPTH);
    assign out_valid = !rst && (count != 0);
    assign push      = in_valid && in_ready;
    assign pop       = out_valid && out_ready;
    assign out_data  = mem[rd_ptr];

    // The read pointer normally moves on a pop; the bugs widen that condition.
    assign rd_move = (BUG == RD_ON_READY) ? out_ready :
                     (BUG == RD_ON_VALID) ? out_valid : pop;

    // occupancy: reset wins, otherwise add the push and remove the pop
    always_ff @(posedge clk) begin
        if (rst) begin
            count <= '0;
        end else begin
            count <= count + push - pop;
        end
    end

    // write pointer with an explicit wrap so DEPTH need not be a power of two
    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= '0;
        end else if (push) begin
            wr_ptr <= (wr_ptr == DEPTH - 1) ? '0 : wr_ptr + 1'b1;
        end
    end

    // read pointer, same wrap rule unless the skip bug sends it to slot 1
    always_ff @(posedge clk) begin
        if (rst) begin
            rd_ptr <= '0;
        end else if (rd_move) begin
            if (rd_ptr == DEPTH - 1) begin
                rd_ptr <= (BUG == SKIP_WRAP) ? AW'(1) : '0;
            end else begin
                rd_ptr <= rd_ptr + 1'b1;
            end
        end
    end

    // storage has no reset, like a RAM; count decides what is valid
    always_ff @(posedge clk) begin
        if (push) begin
            mem[wr_ptr] <= in_data;
        end
    end

`ifdef FORMAL
    // Formal-only view of the internals so a harness can state invariants.
    assign f_rd_ptr = rd_ptr;
    assign f_wr_ptr = wr_ptr;
    generate
        for (genvar i = 0; i < DEPTH; i++) begin : g_view
            assign f_mem[i*WIDTH +: WIDTH] = mem[i];
        end
    endgenerate
`endif
endmodule
