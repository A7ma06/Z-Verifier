`timescale 1ns/1ps
module uart_rx #(
    parameter integer CLKS_PER_BIT = 100   // 100 MHz / 1 Mbaud
) (
    input  logic       clk,
    input  logic       rst,
    input  logic       rx,
    output logic [7:0] data,
    output logic       valid
);
    typedef enum logic [1:0] {
        IDLE,
        START,
        BITS,
        STOP
    } state_t;
    state_t state, next_state;

    logic [1:0]                      sync;
    logic [$clog2(CLKS_PER_BIT)-1:0] cnt;
    logic [2:0]                      bit_i;
    logic                            line, half, full;

    // two flops: rx comes from the USB bridge's clock domain
    always_ff @(posedge clk) begin
        if (rst) begin
            sync <= 2'b11;
        end else begin
            sync <= {sync[0], rx};
        end
    end
    assign line = sync[1];
    assign half = (cnt == CLKS_PER_BIT / 2 - 1);
    assign full = (cnt == CLKS_PER_BIT - 1);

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

    // sample in the middle of each bit, LSB first, so shift right
    always_ff @(posedge clk) begin
        if (state == BITS && full) begin
            data <= {line, data[7:1]};
        end
    end

    // a byte only counts if its stop bit is high
    always_ff @(posedge clk) begin
        if (rst) begin
            valid <= 1'b0;
        end else begin
            valid <= (state == STOP && full && line);
        end
    end

    // fsm: half a bit into the start bit puts every later sample mid-bit
    always_comb begin
        next_state = state;
        case (state)
            IDLE:    if (!line) next_state = START;
            START:   if (half) begin
                if (line) next_state = IDLE;
                else next_state = BITS;
            end
            BITS:    if (full && bit_i == 3'd7) next_state = STOP;
            STOP:    if (full) next_state = IDLE;
            default: next_state = IDLE;
        endcase
    end
endmodule
