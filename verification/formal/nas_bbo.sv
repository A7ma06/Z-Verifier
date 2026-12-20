// Check the running extrema after each slot so a wrong intermediate value
// cannot be hidden by a better price later in the scan.
module nas_bbo #(parameter integer DEPTH = 16) (input logic clk);
    (* anyseq *) logic rst, start, valid, side;
    (* anyseq *) logic [31:0] price;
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
            if (phase == 1) begin
                empty_start: assert(!bid_valid && !ask_valid && bid == 0 && ask == '1);
            end
            if (phase > 1) begin
                // A winning quote must be one of the two candidates and at
                // least as competitive as either. A miss leaves it unchanged.
                if ($past(valid && side)) begin
                    bid_set: assert(bid_valid);
                    bid_member: assert(bid == $past(bid) || bid == $past(price));
                    bid_max: assert(bid >= $past(bid) && bid >= $past(price));
                end else begin
                    bid_hold: assert({bid_valid,bid} == $past({bid_valid,bid}));
                end
                if ($past(valid && !side)) begin
                    ask_set: assert(ask_valid);
                    ask_member: assert(ask == $past(ask) || ask == $past(price));
                    ask_min: assert(ask <= $past(ask) && ask <= $past(price));
                end else begin
                    ask_hold: assert({ask_valid,ask} == $past({ask_valid,ask}));
                end
            end
            two_sides: cover(done && bid_valid && ask_valid);
            empty_scan: cover(done && !bid_valid && !ask_valid);
        end
        if (rst || phase == DEPTH+1) phase <= 0;
        else if (phase == 0) phase <= start;
        else phase <= phase + 1'b1;
    end
endmodule
