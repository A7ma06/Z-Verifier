`timescale 1ns/1ps
// Nexys Video wrapper: FIFO + depth_test driven over the USB-UART at 1 Mbaud.
// Host -> board, one command per frame:
//   0x5H aa zz zz tt   fragment: addr = {H, aa}, depth = zzzz, tag = tt
//   0xA0               soft reset (flush, then depth_test clears its depth memory)
//   0xB0               go: release held responses until the pipeline is empty
//   0xB1 / 0xB2        hold mode off / on (on after power-up)
//   0xC0               status request
// Board -> host:
//   {3'b011, pass, addr[11:8]} aa zz zz tt   one response per fragment
//   {3'b100, overrun, clearing, hold, bug, ram}   status byte
module board_top #(
    parameter integer CLKS_PER_BIT = 100,
    parameter integer RAM          = 0,   // depth RAM structure: 0 LUT RAM, 1 block RAM
    parameter integer BUG          = 0    // depth_test fault, 1 = stale read
) (
    input  logic       clk,
    input  logic       cpu_resetn,
    input  logic       uart_tx_in,    // from the bridge: FPGA receives
    output logic       uart_rx_out,   // to the bridge: FPGA transmits
    output logic [7:0] led
);
    localparam integer PIXELS = 4096;
    localparam integer ZW     = 16;
    localparam integer TW     = 8;
    localparam integer DEPTH  = 4;

    typedef enum logic {
        T_IDLE,
        T_SEND
    } tstate_t;
    tstate_t tstate;

    logic [1:0]  btn_sync = 2'b00;
    logic [3:0]  por = 4'hF;
    logic        hard_rst, soft_rst, rst;
    logic [7:0]  rx_data, tx_data;
    logic        rx_valid, tx_valid, tx_ready;
    logic [2:0]  rx_n, tx_left;
    logic [31:0] rx_buf;
    logic [39:0] tx_buf;
    logic        frag_valid, in_ready, out_valid, out_ready, out_pass, fire;
    logic        wr_en, clearing, hold_mode, release_go, status_pending, overrun;
    logic        rx_led = 1'b0;
    logic        tx_led = 1'b0;
    logic [11:0] out_addr, wr_addr;
    logic [15:0] out_z, wr_z;
    logic [7:0]  out_tag;
    logic [2:0]  fifo_count;

    // reset: power-up count, the CPU_RESET button (synchronised), or the host's soft reset
    always_ff @(posedge clk) begin
        btn_sync <= {btn_sync[0], cpu_resetn};
    end
    always_ff @(posedge clk) begin
        if (por != 0) begin
            por <= por - 1'b1;
        end
    end
    assign hard_rst = (por != 0) || !btn_sync[1];
    assign rst      = hard_rst || soft_rst;

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) rx_i (
        .clk(clk), .rst(hard_rst), .rx(uart_tx_in), .data(rx_data), .valid(rx_valid)
    );
    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) tx_i (
        .clk(clk), .rst(hard_rst), .data(tx_data), .valid(tx_valid), .ready(tx_ready), .tx(uart_rx_out)
    );

    // byte position in the current fragment; a first byte that is not 0x5H is a command
    always_ff @(posedge clk) begin
        if (rst) begin
            rx_n <= '0;
        end else if (rx_valid) begin
            if (rx_n == 3'd4) begin
                rx_n <= '0;
            end else if (rx_n != 0 || rx_data[7:4] == 4'h5) begin
                rx_n <= rx_n + 1'b1;
            end
        end
    end

    // first four bytes of a fragment wait here; the fifth goes straight in with them
    always_ff @(posedge clk) begin
        if (rx_valid && rx_n != 3'd4) begin
            rx_buf <= {rx_buf[23:0], rx_data};
        end
    end
    assign frag_valid = rx_valid && rx_n == 3'd4;

    // single-byte commands, decoded only between fragments
    always_ff @(posedge clk) begin
        soft_rst <= !hard_rst && rx_valid && rx_n == 0 && rx_data == 8'hA0;
    end

    always_ff @(posedge clk) begin
        if (hard_rst) begin
            hold_mode <= 1'b1;
        end else if (rx_valid && rx_n == 0 && rx_data == 8'hB1) begin
            hold_mode <= 1'b0;
        end else if (rx_valid && rx_n == 0 && rx_data == 8'hB2) begin
            hold_mode <= 1'b1;
        end
    end

    // go: responses flow until the FIFO and the slot are both empty again
    always_ff @(posedge clk) begin
        if (rst) begin
            release_go <= 1'b0;
        end else if (rx_valid && rx_n == 0 && rx_data == 8'hB0) begin
            release_go <= 1'b1;
        end else if (fifo_count == 0 && !out_valid && !frag_valid) begin
            release_go <= 1'b0;
        end
    end

    // the host sent more than the window allows: a fragment arrived with the FIFO full
    always_ff @(posedge clk) begin
        if (rst) begin
            overrun <= 1'b0;
        end else if (frag_valid && !in_ready) begin
            overrun <= 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            status_pending <= 1'b0;
        end else if (rx_valid && rx_n == 0 && rx_data == 8'hC0) begin
            status_pending <= 1'b1;
        end else if (tstate == T_IDLE) begin
            status_pending <= 1'b0;
        end
    end

    // The verified design, unchanged: FIFO joined to depth_test at the 64 x 64, 16-bit size.
    top #(.PIXELS(PIXELS), .ZW(ZW), .TW(TW), .DEPTH(DEPTH), .RAM(RAM), .ZBUG(BUG)) dut (
        .clk(clk), .rst(rst),
        .in_valid(frag_valid), .in_ready(in_ready),
        .in_addr({rx_buf[27:24], rx_buf[23:16]}), .in_z(rx_buf[15:0]), .in_tag(rx_data),
        .out_valid(out_valid), .out_ready(out_ready),
        .out_addr(out_addr), .out_z(out_z), .out_tag(out_tag), .out_pass(out_pass),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_z(wr_z), .clearing(clearing), .fifo_count(fifo_count)
    );

    // A response retires only when the sender is free; in hold mode it also waits for go.
    // Holding is what lets a retirement and the next load land on the same edge.
    assign out_ready = (tstate == T_IDLE) && !status_pending && (!hold_mode || release_go);
    assign fire      = out_valid && out_ready;

    // response sender: latch five bytes (or one status byte), then feed the UART one at a time
    always_ff @(posedge clk) begin
        if (rst) begin
            tstate <= T_IDLE;
        end else if (tstate == T_IDLE && (status_pending || fire)) begin
            tstate <= T_SEND;
        end else if (tstate == T_SEND && tx_left == 0) begin
            tstate <= T_IDLE;
        end
    end

    always_ff @(posedge clk) begin
        if (tstate == T_IDLE && status_pending) begin
            tx_buf  <= {3'b100, overrun, clearing, hold_mode, BUG != 0, RAM != 0, 32'd0};
            tx_left <= 3'd1;
        end else if (tstate == T_IDLE && fire) begin
            tx_buf  <= {3'b011, out_pass, out_addr, out_z, out_tag};
            tx_left <= 3'd5;
        end else if (tx_valid) begin
            tx_buf  <= {tx_buf[31:0], 8'd0};
            tx_left <= tx_left - 1'b1;
        end
    end
    assign tx_valid = (tstate == T_SEND) && tx_ready && tx_left != 0;
    assign tx_data  = tx_buf[39:32];

    // LEDs: toggles show traffic, the rest show state and which bitstream is loaded
    always_ff @(posedge clk) begin
        if (frag_valid) begin
            rx_led <= !rx_led;
        end
        if (fire) begin
            tx_led <= !tx_led;
        end
    end
    assign led = {BUG != 0, RAM != 0, tx_led, rx_led, release_go, hold_mode, overrun, clearing};

`ifdef ILA
    // On-chip logic analyser: the response port, the RAM write port and the FIFO level.
    ila_0 ila_i (
        .clk(clk),
        .probe0(frag_valid), .probe1(in_ready), .probe2(out_valid), .probe3(out_ready),
        .probe4(out_pass), .probe5(out_addr), .probe6(out_z), .probe7(wr_en), .probe8(wr_z),
        .probe9(fifo_count)
    );
`endif
endmodule
