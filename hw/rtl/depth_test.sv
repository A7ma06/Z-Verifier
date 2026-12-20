`timescale 1ns/1ps
module depth_test #(
    parameter integer PIXELS = 4096,
    parameter integer ZW     = 16,
    parameter integer TW     = 8,
    parameter integer AW     = $clog2(PIXELS),
    parameter integer RAM    = 0,  // 0: RAM read muxed into the slot (LUT RAM), 1: registered read (block RAM)
    parameter integer BUG    = 0
) (
    input  logic          clk,
    input  logic          rst,

    // fragment in: pixel address, depth and a tag Python uses to look up colour
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [AW-1:0] in_addr,
    input  logic [ZW-1:0] in_z,
    input  logic [TW-1:0] in_tag,

    // response out: every fragment gets exactly one, pass or fail
    output logic          out_valid,
    input  logic          out_ready,
    output logic [AW-1:0] out_addr,
    output logic [ZW-1:0] out_z,
    output logic [TW-1:0] out_tag,
    output logic          out_pass,

    // write monitor and status, so checks and tests can see the RAM port
    output logic          wr_en,
    output logic [AW-1:0] wr_addr,
    output logic [ZW-1:0] wr_z,
    output logic          clearing
`ifdef FORMAL
    ,
    output logic [PIXELS*ZW-1:0] f_mem,
    output logic [ZW-1:0]        f_old,
    output logic [AW-1:0]        f_clear_addr
`endif
);
    // BUG picks one injected fault; each changes one behaviour only.
    localparam integer STALE        = 1;  // no forwarding: the RAM returns its pre-write value
    localparam integer TIE          = 2;  // <= instead of <, so a tie replaces the colour
    localparam integer ALIAS        = 3;  // RAM address forced to zero
    localparam integer STALL_WRITE  = 4;  // writes on valid && pass, even while stalled
    localparam integer WRONG_ADDR   = 5;  // writes to the incoming address, not the retiring one
    localparam integer BROAD_BYPASS = 6;  // forwards on any write, whatever the address
    localparam integer KEEP_VALID   = 7;  // reset forgets to drop the pending slot
    localparam logic [ZW-1:0] FAR = '1;   // clear value: maximum depth

    typedef enum logic {
        CLEAR,
        RUN
    } state_t;
    state_t state;

    logic [ZW-1:0] mem [PIXELS];
    logic [AW-1:0] clear_addr, ram_raddr, ram_waddr;
    logic [ZW-1:0] slot_old;
    logic          slot_valid, fire, commit, load, forward;

    // fsm: reset starts a clear, the last address hands over to normal traffic
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= CLEAR;
        end else if (state == CLEAR && clear_addr == PIXELS - 1) begin
            state <= RUN;
        end
    end
    assign clearing = (state == CLEAR);

    // clear pointer: one location per cycle
    always_ff @(posedge clk) begin
        if (rst) begin
            clear_addr <= '0;
        end else if (state == CLEAR) begin
            clear_addr <= clear_addr + 1'b1;
        end
    end

    // The slot is the response: it retires on the handshake and the test uses the latched old depth.
    assign out_valid = !rst && slot_valid;
    assign out_pass  = (BUG == TIE) ? (out_z <= slot_old) : (out_z < slot_old);
    assign fire      = out_valid && out_ready;
    assign commit    = (BUG == STALL_WRITE) ? (out_valid && out_pass) : (fire && out_pass);

    // Pop the FIFO when the slot is empty or its response retires at this edge.
    assign in_ready = !rst && !clearing && (!slot_valid || out_ready);
    assign load     = in_valid && in_ready;

    // RAM ports: clearing owns the write port, otherwise the retiring fragment does.
    assign ram_raddr = (BUG == ALIAS) ? '0 : in_addr;
    assign ram_waddr = clearing ? clear_addr :
                       (BUG == ALIAS) ? '0 :
                       (BUG == WRONG_ADDR) ? in_addr : out_addr;
    assign wr_en   = !rst && (clearing || commit);
    assign wr_addr = ram_waddr;
    assign wr_z    = clearing ? FAR : out_z;

    // Same-address bypass: a load on the edge of a committed write must see the new depth.
    assign forward  = (BUG != STALE) && !clearing && commit &&
                      (BUG == BROAD_BYPASS || ram_waddr == ram_raddr);

    // depth memory: one write port, read-before-write like a block RAM
    always_ff @(posedge clk) begin
        if (wr_en) begin
            mem[ram_waddr] <= wr_z;
        end
    end

    // effective old depth: both versions latch the same value, only the structure differs
    generate
        if (RAM == 0) begin : g_lut
            // Bypass mux in front of the register: the RAM read must be asynchronous, so it maps to LUTs.
            always_ff @(posedge clk) begin
                if (load) begin
                    slot_old <= forward ? out_z : mem[ram_raddr];
                end
            end
        end else begin : g_bram
            // RAM output straight into a register (block RAM), bypass flag and value beside it, mux after.
            logic [ZW-1:0] ram_q, fwd_z;
            logic          fwd;
            always_ff @(posedge clk) begin
                if (load) begin
                    ram_q <= mem[ram_raddr];
                    fwd   <= forward;
                    fwd_z <= out_z;
                end
            end
            assign slot_old = fwd ? fwd_z : ram_q;
        end
    endgenerate

    // slot valid: set on a load, dropped on retirement or reset
    always_ff @(posedge clk) begin
        if (rst) begin
            slot_valid <= (BUG == KEEP_VALID) ? slot_valid : 1'b0;
        end else if (load) begin
            slot_valid <= 1'b1;
        end else if (fire) begin
            slot_valid <= 1'b0;
        end
    end

    // slot payload: latched with the old depth on the same edge, held while stalled
    always_ff @(posedge clk) begin
        if (load) begin
            out_addr <= in_addr;
            out_z    <= in_z;
            out_tag  <= in_tag;
        end
    end

`ifdef FORMAL
    // Formal-only view of the internals so a harness can state proof invariants.
    assign f_old        = slot_old;
    assign f_clear_addr = clear_addr;
    generate
        for (genvar i = 0; i < PIXELS; i++) begin : g_view
            assign f_mem[i*ZW +: ZW] = mem[i];
        end
    endgenerate
`endif
endmodule
