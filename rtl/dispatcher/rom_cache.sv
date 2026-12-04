//  Copyright (C) 2026 Rodimus
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

module rom_cache
(
    input  logic        clk,
    input  logic        reset,

    input  logic        look,
    input  logic [24:0] addr,
    output logic        hit,
    output logic  [7:0] q,

    output logic        req,
    output logic [24:0] raddr,
    input  logic        rdy,
    input  logic [63:0] rq
);

logic  [3:0]       val;
logic  [3:0][21:0] tag;
logic  [3:0][63:0] dat;
logic  [3:0][1:0]  age;

logic        busy;
logic [21:0] ot;
logic        want;
logic [21:0] wt;
logic        pf;
logic [21:0] pt;

wire [21:0] at = addr[24:3];

logic [3:0] hv;
logic [1:0] hi;
always_comb begin
    hi = 2'd0;
    for (int i = 0; i < 4; i++) begin
        hv[i] = val[i] && tag[i] == at;
        if (hv[i]) hi = i[1:0];
    end
end
assign hit = |hv;
assign q   = dat[hi][{addr[2:0], 3'b000} +: 8];

function automatic logic have(input logic [21:0] t);
    logic h;
    h = busy && ot == t;
    for (int i = 0; i < 4; i++) if (val[i] && tag[i] == t) h = 1'b1;
    return h;
endfunction

// hit touch, then fill touch, on one age vector (victim chosen after the hit): a just-looked-up row is never evicted
function automatic logic [3:0][1:0] touched(input logic [3:0][1:0] a, input logic [1:0] e);
    logic [3:0][1:0] r;
    for (int i = 0; i < 4; i++)
        if (i[1:0] == e)      r[i] = 2'd0;
        else if (a[i] < a[e]) r[i] = a[i] + 2'd1;
        else                  r[i] = a[i];
    return r;
endfunction

logic             look_hit, fill;
assign look_hit = look && hit;
assign fill     = busy && rdy;
logic [3:0][1:0]  age_h;
logic [1:0]       vic;
always_comb begin
    age_h = look_hit ? touched(age, hi) : age;
    vic = 2'd0;
    for (int i = 3; i >= 0; i--) if (age_h[i] == 2'd3) vic = i[1:0];
    for (int i = 3; i >= 0; i--) if (!val[i]) vic = i[1:0];
end

always_ff @(posedge clk) begin
    req <= 1'b0;
    if (reset) begin
        val  <= '0;
        busy <= 1'b0;
        want <= 1'b0;
        pf   <= 1'b0;
        for (int i = 0; i < 4; i++) age[i] <= i[1:0];
    end else begin
        age <= fill ? touched(age_h, vic) : age_h;
        if (look) begin
            if (!hit && !(busy && ot == at)) begin want <= 1'b1; wt <= at; end
            if (!have(at + 22'd1)) begin pf <= 1'b1; pt <= at + 22'd1; end
        end

        if (fill) begin
            busy      <= 1'b0;
            val[vic]  <= 1'b1;
            tag[vic]  <= ot;
            dat[vic]  <= rq;
            if (want && wt == ot) want <= 1'b0;
        end else if (!busy) begin
            if (want && !have(wt)) begin
                busy  <= 1'b1;
                ot    <= wt;
                req   <= 1'b1;
                raddr <= {wt, 3'b000};
            end else if (pf && !want) begin
                pf <= 1'b0;
                if (!have(pt)) begin
                    busy  <= 1'b1;
                    ot    <= pt;
                    req   <= 1'b1;
                    raddr <= {pt, 3'b000};
                end
            end
        end
    end
end

endmodule
