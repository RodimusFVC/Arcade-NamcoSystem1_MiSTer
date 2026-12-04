//  Copyright (C) 2026 Rodimus
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

module rom_l2 #(parameter int SETS = 256)
(
    input  logic        clk,
    input  logic        reset,

    input  logic        req,
    input  logic [24:0] raddr,
    output logic        rdy,
    output logic [63:0] rq,

    output logic        dreq,
    output logic [24:0] daddr,
    input  logic        drdy,
    input  logic [63:0] dq
);

localparam int IW = $clog2(SETS);
localparam int TW = 22 - IW;
localparam int EW = TW + 1;

logic [63:0]     dmem0 [SETS];
logic [63:0]     dmem1 [SETS];
logic [2*EW:0]   tmem  [SETS];

logic            d0_we, d1_we, t_we;
logic [IW-1:0]   w_a;
logic [2*EW:0]   t_wd;
logic [63:0]     d0_q, d1_q;
logic [2*EW:0]   t_q;

wire [IW-1:0] r_a = raddr[IW+2:3];

always_ff @(posedge clk) begin
    if (d0_we) dmem0[w_a] <= dq;
    d0_q <= dmem0[r_a];
end

always_ff @(posedge clk) begin
    if (d1_we) dmem1[w_a] <= dq;
    d1_q <= dmem1[r_a];
end

always_ff @(posedge clk) begin
    if (t_we) tmem[w_a] <= t_wd;
    t_q <= tmem[r_a];
end

typedef enum logic [1:0] { L_CLR, L_IDLE, L_LOOK, L_MISS } lst_t;
lst_t          st;
logic [21:0]   row;
logic [IW-1:0] ci;
logic          pend;
logic          vw;
logic [2*EW:0] tw;

wire [IW-1:0] row_set = row[IW-1:0];
wire [TW-1:0] row_tag = row[21:IW];
wire [EW-1:0] me      = {1'b1, row_tag};
wire          h0      = t_q[EW-1:0] == me;
wire          h1      = t_q[2*EW-1:EW] == me;

always_comb begin
    d0_we = 1'b0;
    d1_we = 1'b0;
    t_we  = 1'b0;
    w_a   = row_set;
    t_wd  = t_q;
    if (st == L_CLR) begin
        t_we = 1'b1;
        w_a  = ci;
        t_wd = '0;
    end else if (st == L_LOOK && (h0 || h1)) begin
        t_we = 1'b1;
        t_wd = {!h1, t_q[2*EW-1:0]};
    end else if (st == L_MISS && drdy) begin
        d0_we = !vw;
        d1_we = vw;
        t_we  = 1'b1;
        t_wd  = vw ? {1'b0, me, tw[EW-1:0]} : {1'b1, tw[2*EW-1:EW], me};
    end
end

always_ff @(posedge clk) begin
    rdy  <= 1'b0;
    dreq <= 1'b0;
    case (st)
        L_CLR: begin
            ci <= ci + 1'b1;
            if (req) pend <= 1'b1;
            if (ci == {IW{1'b1}}) st <= L_IDLE;
        end
        L_IDLE: if (req || pend) begin
            pend <= 1'b0;
            row  <= raddr[24:3];
            st   <= L_LOOK;
        end
        L_LOOK: begin
            if (h0 || h1) begin
                rdy <= 1'b1;
                rq  <= h1 ? d1_q : d0_q;
                st  <= L_IDLE;
            end else begin
                vw    <= t_q[2*EW];
                tw    <= t_q;
                dreq  <= 1'b1;
                daddr <= {row, 3'b000};
                st    <= L_MISS;
            end
        end
        L_MISS: if (drdy) begin
            rdy <= 1'b1;
            rq  <= dq;
            st  <= L_IDLE;
        end
        default: st <= L_IDLE;
    endcase
    if (reset) begin
        st   <= L_CLR;
        ci   <= '0;
        pend <= 1'b0;
    end
end

endmodule
