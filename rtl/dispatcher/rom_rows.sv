//  Copyright (C) 2026 Rodimus
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

// ddr_rom ROW_INFL must be at least INFL
module rom_rows #(parameter int N = 4, parameter int INFL = 1)
(
    input  logic             clk,
    input  logic             reset,

    input  logic [N-1:0]     req,
    input  logic [N-1:0][24:0] addr,
    output logic [N-1:0]     gnt,
    output logic [N-1:0]     rdy,
    output logic [63:0]      q,

    output logic             row_req,
    output logic [24:0]      row_addr,
    input  logic [63:0]      row_q,
    input  logic             row_rdy
);

localparam int IW = (N > 1) ? $clog2(N) : 1;
localparam int FW = (INFL > 1) ? $clog2(INFL) : 1;

function automatic logic [N-1:0] onehot(input logic [IW-1:0] i);
    logic [N-1:0] r;
    r = '0;
    r[i] = 1'b1;
    return r;
endfunction

logic [N-1:0]  pend;
logic [IW-1:0] last;
logic [FW:0]   cnt;
logic [IW-1:0] own [0:(1 << FW) - 1];
logic [FW-1:0] wp, rp;

logic          pick_ok;
logic [IW-1:0] pick;
always_comb begin
    pick_ok = 1'b0;
    pick    = '0;
    for (int k = 1; k <= N; k++) begin
        logic [IW:0] c;
        c = {1'b0, last} + k[IW:0];
        if (c >= N[IW:0]) c = c - N[IW:0];
        if (!pick_ok && pend[c[IW-1:0]]) begin
            pick_ok = 1'b1;
            pick    = c[IW-1:0];
        end
    end
end

wire issue = pick_ok && cnt < INFL[FW:0];

always_ff @(posedge clk) begin
    row_req <= 1'b0;
    rdy     <= '0;
    gnt     <= '0;
    if (reset) begin
        pend <= '0;
        cnt  <= '0;
        wp   <= '0;
        rp   <= '0;
        last <= '1;
    end else begin
        if (row_rdy) begin
            rdy[own[rp]] <= 1'b1;
            q            <= row_q;
            rp           <= rp + 1'b1;
        end
        if (issue) begin
            own[wp]   <= pick;
            wp        <= wp + 1'b1;
            last      <= pick;
            gnt[pick] <= 1'b1;
            row_req   <= 1'b1;
            row_addr  <= {addr[pick][24:3], 3'b000};
            pend      <= (pend | req) & ~onehot(pick);
        end else begin
            pend      <= pend | req;
        end
        cnt <= cnt + {{FW{1'b0}}, issue} - {{FW{1'b0}}, row_rdy};
    end
end

endmodule
