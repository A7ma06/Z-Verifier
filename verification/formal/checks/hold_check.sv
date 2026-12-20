`timescale 1ns/1ps
// Reusable stall rule: once valid is high and ready is low, valid and data hold
// until the transfer happens or reset arrives. ASSUME = 1 constrains a producer,
// ASSUME = 0 checks a design output.
module hold_check #(
    parameter integer WIDTH  = 8,
    parameter bit     ASSUME = 1'b0
) (
    input logic             clk,
    input logic             rst,
    input logic             valid,
    input logic             ready,
    input logic [WIDTH-1:0] data
);
    // seen makes $past meaningful: it is low only on the very first step.
    logic seen = 1'b0;
    always_ff @(posedge clk) begin
        seen <= 1'b1;
    end

    // A stall on the last edge means this sample must look the same.
    always_ff @(posedge clk) begin
        if (seen && !rst && !$past(rst) && $past(valid && !ready)) begin
            if (ASSUME) begin
                hold_valid_in: assume(valid);
                hold_data_in:  assume(data == $past(data));
            end else begin
                hold_valid: assert(valid);
                hold_data:  assert(data == $past(data));
            end
        end
    end
endmodule
