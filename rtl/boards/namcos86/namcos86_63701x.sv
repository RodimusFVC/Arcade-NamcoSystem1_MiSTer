//  Copyright (C) 2026 Rodimus
//  Based on MAME devices/sound/n63701x.cpp (Nicola Salmoria, BSD-3-Clause)
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

module namcos86_63701x
(
    input  logic               clk,
    input  logic               reset,
    input  logic               tick,

    input  logic               wr,
    input  logic         [1:0] a,
    input  logic         [7:0] d,

    output logic               rom_req,
    output logic        [18:0] rom_a,         // byte address in the 512K sample ROM (the row = rom_a[18:3])
    input  logic               rom_gnt,
    input  logic               rom_rdy,
    input  logic        [63:0] rom_q,

    output logic signed [15:0] voice0,
    output logic signed [15:0] voice1
);

logic  [7:0] sel [2];
logic  [1:0] vol [2];
logic        playing [2];
logic [15:0] pos [2];
logic  [2:0] blk [2];
logic  [7:0] sil [2];
logic        start [2];
logic  [1:0] st_vol [2];
logic  [2:0] st_blk [2];
logic  [4:0] st_num [2];
logic  [1:0] st_seq [2];
logic  [1:0] rd_seq;
wire         play_wr = wr && !a[0] && sel[a[1]][4:0] != 5'd0;

logic        rd_go, rd_busy, rd_done;
logic [18:0] rd_a;
logic  [7:0] rd_q;
logic        rd_wait;
always_ff @(posedge clk) begin
    rom_req <= 1'b0;
    rd_done <= 1'b0;
    if (rd_go && !rd_busy) begin
        rd_busy <= 1'b1;
        rom_a   <= rd_a;
        rom_req <= 1'b1;
        rd_wait <= 1'b1;
    end else if (rd_busy && rom_rdy) begin
        rd_q    <= rom_q[{rom_a[2:0], 3'b000} +: 8];
        rd_busy <= 1'b0;
        rd_done <= 1'b1;
    end
    if (rom_gnt) rd_wait <= 1'b0;
    if (reset) begin
        rd_busy <= 1'b0;
        rd_wait <= 1'b0;
    end
end

typedef enum logic [3:0] { Q_IDLE, Q_TAB0, Q_TAB1, Q_VOICE, Q_BYTE, Q_SIL, Q_NEXT } q_t;
q_t          qs;
logic        qv;
logic        tick_pend;
logic        in_tick;
logic  [7:0] tab_hi;
logic signed [15:0] out [2];

function automatic logic signed [15:0] scaled(input logic [7:0] b, input logic [1:0] v);
    logic signed [8:0]  s;
    logic signed [9:0]  m;
/* verilator lint_off UNUSED */
    logic signed [18:0] pr;
/* verilator lint_on UNUSED */
    s = $signed({1'b0, b}) - 9'sd128;
    case (v)
        2'd0:    m = 10'sd26;
        2'd1:    m = 10'sd84;
        2'd2:    m = 10'sd200;
        default: m = 10'sd258;
    endcase
    pr = s * m;
    return pr[15:0];
endfunction

always_ff @(posedge clk) begin
    rd_go <= 1'b0;
    if (tick) tick_pend <= 1'b1;

    if (wr) begin
        if (a[0]) sel[a[1]] <= d;
        else if (sel[a[1]][4:0] != 5'd0) begin
            start[a[1]]  <= 1'b1;
            st_vol[a[1]] <= d[7:6];
            st_blk[a[1]] <= sel[a[1]][7:5];
            st_num[a[1]] <= sel[a[1]][4:0];
            st_seq[a[1]] <= st_seq[a[1]] + 2'd1;
        end
    end

    case (qs)
        Q_IDLE: begin
            if (tick_pend) begin
                tick_pend <= 1'b0;
                in_tick   <= 1'b1;
                qv        <= 1'b0;
                qs        <= Q_VOICE;
            end else if (start[0] || start[1]) begin
                qv      <= start[0] ? 1'b0 : 1'b1;
                rd_seq  <= st_seq[start[0] ? 0 : 1];
                in_tick <= 1'b0;
                rd_a    <= {st_blk[start[0] ? 0 : 1], 16'd0} + {13'd0, st_num[start[0] ? 0 : 1], 1'b0} - 19'd2;
                rd_go   <= 1'b1;
                qs      <= Q_TAB0;
            end
        end
        Q_TAB0: if (rd_done) begin
            tab_hi <= rd_q;
            rd_a   <= rd_a + 19'd1;
            rd_go  <= 1'b1;
            qs     <= Q_TAB1;
        end
        Q_TAB1: if (rd_done && (rd_seq != st_seq[qv] || (play_wr && a[1] == qv))) begin
            qs <= Q_IDLE;
        end else if (rd_done) begin
            playing[qv] <= 1'b1;
            blk[qv]     <= st_blk[qv];
            pos[qv]     <= {tab_hi, rd_q};
            vol[qv]     <= st_vol[qv];
            sil[qv]     <= 8'd0;
            start[qv]   <= 1'b0;
            qs          <= Q_IDLE;
        end
        Q_VOICE: begin
            if (!playing[qv]) begin
                out[qv] <= 16'sd0;
                qs      <= Q_NEXT;
            end else if (sil[qv] != 8'd0) begin
                sil[qv] <= sil[qv] - 8'd1;
                out[qv] <= 16'sd0;
                qs      <= Q_NEXT;
            end else begin
                rd_a  <= {blk[qv], pos[qv]};
                rd_go <= 1'b1;
                pos[qv] <= pos[qv] + 16'd1;
                qs    <= Q_BYTE;
            end
        end
        Q_BYTE: if (rd_done) begin
            if (rd_q == 8'hFF) begin
                playing[qv] <= 1'b0;
                out[qv]     <= 16'sd0;
                qs          <= Q_NEXT;
            end else if (rd_q == 8'h00) begin
                out[qv] <= 16'sd0;
                rd_a    <= {blk[qv], pos[qv]};
                rd_go   <= 1'b1;
                pos[qv] <= pos[qv] + 16'd1;
                qs      <= Q_SIL;
            end else begin
                out[qv] <= scaled(rd_q, vol[qv]);
                qs      <= Q_NEXT;
            end
        end
        Q_SIL: if (rd_done) begin
            sil[qv] <= rd_q;
            qs      <= Q_NEXT;
        end
        Q_NEXT: begin
            if (qv == 1'b0) begin
                qv <= 1'b1;
                qs <= Q_VOICE;
            end else begin
                voice0  <= out[0];
                voice1  <= out[1];
                in_tick <= 1'b0;
                qs      <= Q_IDLE;
            end
        end
        default: qs <= Q_IDLE;
    endcase

    if (reset) begin
        qs        <= Q_IDLE;
        tick_pend <= 1'b0;
        in_tick   <= 1'b0;
        voice0    <= 16'sd0;
        voice1    <= 16'sd0;
        for (int i = 0; i < 2; i++) begin
            sel[i]     <= 8'd0;
            playing[i] <= 1'b0;
            start[i]   <= 1'b0;
            st_seq[i]  <= 2'd0;
            sil[i]     <= 8'd0;
            out[i]     <= 16'sd0;
        end
    end
end

wire unused_ok = ^{rd_wait, in_tick};

endmodule
