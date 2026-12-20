`timescale 1ns/1ps
module skid_buffer #(
    parameter integer WIDTH = 8,
    parameter integer BUG   = 0
) (
    input  logic             clk,
    input  logic             rst,

    input  logic [WIDTH-1:0] in_data,
    input  logic             in_valid,
    output logic             in_ready,

    output logic [WIDTH-1:0] out_data,
    output logic             out_valid,
    input  logic             out_ready
`ifdef FORMAL
    ,
    output logic             f_skid_valid,
    output logic [WIDTH-1:0] f_skid_data
`endif
);
    // BUG picks one injected fault.
    localparam integer SKID_OVERWRITE = 1;  // stays ready when the skid slot is full
    localparam integer OUT_CHANGE     = 2;  // output reloads from the input while stalled

    logic [WIDTH-1:0] skid_data;
    logic             skid_valid, stall, push;

    // in_ready comes from a register, so the upstream path never sees out_ready.
    assign in_ready = !rst && (BUG == SKID_OVERWRITE || !skid_valid);
    assign push     = in_valid && in_ready;
    assign stall    = out_valid && !out_ready;

    // output valid: refilled whenever the output is not stalled
    always_ff @(posedge clk) begin
        if (rst) begin
            out_valid <= 1'b0;
        end else if (!stall) begin
            out_valid <= skid_valid || push;
        end
    end

    // output data: the skid slot goes first because it arrived first
    always_ff @(posedge clk) begin
        if (!stall) begin
            if (skid_valid) begin
                out_data <= skid_data;
            end else if (push) begin
                out_data <= in_data;
            end
        end else if (BUG == OUT_CHANGE && push) begin
            out_data <= in_data;
        end
    end

    // skid slot: catches the one input that lands while the output stalls
    always_ff @(posedge clk) begin
        if (rst) begin
            skid_valid <= 1'b0;
        end else if (stall && push) begin
            skid_valid <= 1'b1;
        end else if (!stall) begin
            skid_valid <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (stall && push) begin
            skid_data <= in_data;
        end
    end

`ifdef FORMAL
    assign f_skid_valid = skid_valid;
    assign f_skid_data  = skid_data;
`endif
endmodule
