`timescale 1ns/1ps
// Reusable reference queue: every pop must return the oldest pending push.
// It is a shift register, not a circular buffer, so it cannot share the
// pointer bugs of the design it checks.
module order_check #(
    parameter integer WIDTH = 8,
    parameter integer N     = 4
) (
    input  logic                   clk,
    input  logic                   rst,
    input  logic                   push,
    input  logic [WIDTH-1:0]       push_data,
    input  logic                   pop,
    input  logic [WIDTH-1:0]       pop_data,
    output logic [$clog2(N+2)-1:0] n,       // pending items, one spare value to show overflow
    output logic [N*WIDTH-1:0]     q_flat   // queue contents for proof invariants
);
    logic [WIDTH-1:0] q [N];

    // pending count since reset
    always_ff @(posedge clk) begin
        if (rst) begin
            n <= '0;
        end else begin
            n <= n + push - pop;
        end
    end

    // pop shifts everything down one place, then the push lands behind the last item
    always_ff @(posedge clk) begin
        if (pop) begin
            for (int i = 0; i < N - 1; i++) begin
                q[i] <= q[i+1];
            end
        end
        if (push && (n - pop) < N) begin
            q[n - pop] <= push_data;
        end
    end

    // A pop needs something pending and must return the head.
    always_ff @(posedge clk) begin
        if (!rst && pop) begin
            order_some: assert(n != 0);
            if (n != 0) begin
                order_head: assert(pop_data == q[0]);
            end
        end
    end

    generate
        for (genvar i = 0; i < N; i++) begin : g_flat
            assign q_flat[i*WIDTH +: WIDTH] = q[i];
        end
    endgenerate
endmodule
