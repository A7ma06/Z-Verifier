// An arbitrary price threshold checks both extrema without duplicating the scan.
module nas_bbo #(parameter integer DEPTH = 16) (input logic clk);
    (* anyseq *) logic rst, start, valid, side;
    (* anyseq *) logic [31:0] price;
    (* anyconst *) logic [31:0] threshold;
    wire [$clog2(DEPTH)-1:0] addr;
    wire [31:0] bid, ask;
    wire bid_valid, ask_valid, done;

    bbo_engine #(.DEPTH(DEPTH)) dut (
        .clk(clk), .rst(rst), .start(start), .read_price(price),
        .read_valid(valid), .read_side(side), .scan_addr(addr),
        .best_bid(bid), .best_ask(ask), .best_bid_valid(bid_valid),
        .best_ask_valid(ask_valid), .done(done)
    );

    logic seen = 0;
    logic [$clog2(DEPTH+2)-1:0] phase;
    logic has_bid, has_ask, high_bid, low_ask;

    // Phase 0 accepts a request, phases 1..DEPTH sample one entry each.
    always @(posedge clk) begin
        if (!seen) begin
            initial_reset: assume(rst);
        end
        seen <= 1;
        if (seen) begin
            completion: assert(done == (phase == DEPTH+1));
            if (phase > 0 && phase <= DEPTH) begin
                scan_order: assert(addr == phase - 1);
            end
            if (phase == DEPTH+1) begin
                presence: assert({bid_valid,ask_valid} == {has_bid,has_ask});
                max_bid: assert(!has_bid || ((bid >= threshold) == high_bid));
                min_ask: assert(!has_ask || ((ask <= threshold) == low_ask));
                two_sides: cover(has_bid && has_ask);
                empty: cover(!has_bid && !has_ask);
            end
        end
        if (rst || phase == 0) begin
            phase <= !rst && start;
            has_bid <= 0;
            has_ask <= 0;
            high_bid <= 0;
            low_ask <= 0;
        end else if (phase == DEPTH+1) begin
            phase <= 0;
        end else begin
            phase <= phase + 1'b1;
            if (valid && side) begin
                has_bid <= 1;
                high_bid <= high_bid || price >= threshold;
            end
            if (valid && !side) begin
                has_ask <= 1;
                low_ask <= low_ask || price <= threshold;
            end
        end
    end
endmodule
