`timescale 1ns/1ps
module uart_tx #(
    parameter integer CLKS_PER_BIT = 100   // 100 MHz / 1 Mbaud
) (
    input  logic       clk,
    input  logic       rst,
    input  logic [7:0] data,
    input  logic       valid,
    output logic       ready,
    output logic       tx
);
    typedef enum logic [1:0] {
        IDLE,
        START,
        BITS,
        STOP
    } state_t;
    state_t state, next_state;

    logic [$clog2(CLKS_PER_BIT)-1:0] cnt;
    logic [2:0]                      bit_i;
    logic [7:0]                      shift;
    logic                            full;

    assign ready = (state == IDLE);
    assign full  = (cnt == CLKS_PER_BIT - 1);

    // state declaration
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
        end else begin
            state <= next_state;
        end
    end

    // bit counter: restarts on every state change and after every data bit
    always_ff @(posedge clk) begin
        if (rst || state != next_state || (state == BITS && full)) begin
            cnt <= '0;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end

    // which data bit we are on
    always_ff @(posedge clk) begin
        if (state != BITS) begin
            bit_i <= '0;
        end else if (full) begin
            bit_i <= bit_i + 1'b1;
        end
    end

    // latch the byte on the handshake, then shift it out LSB first
    always_ff @(posedge clk) begin
        if (valid && ready) begin
            shift <= data;
        end else if (state == BITS && full) begin
            shift <= {1'b0, shift[7:1]};
        end
    end

    // registered line so the pin never glitches; idle and stop are high
    always_ff @(posedge clk) begin
        if (rst) begin
            tx <= 1'b1;
        end else begin
            tx <= (state == START) ? 1'b0 : (state == BITS) ? shift[0] : 1'b1;
        end
    end

    // fsm
    always_comb begin
        next_state = state;
        case (state)
            IDLE:    if (valid) next_state = START;
            START:   if (full) next_state = BITS;
            BITS:    if (full && bit_i == 3'd7) next_state = STOP;
            STOP:    if (full) next_state = IDLE;
            default: next_state = IDLE;
        endcase
    end
endmodule
