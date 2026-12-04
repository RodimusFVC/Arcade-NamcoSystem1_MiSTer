//============================================================================
//
//  namco_cus30.sv - Namco CUS30 waveform sound generator: 8 voices, per-voice noise, stereo / mono
//  Copyright (C) 2026 Rodimus
//  SPDX-License-Identifier: BSD-3-Clause
//  Based on MAME src/devices/sound/namco.cpp (Nicola Salmoria, Aaron Giles, BSD-3-Clause)
//
//  Memory (CPU bus, 1 KB): 000-0FF wave RAM (16 waveforms x 32 4-bit steps, high nibble first, value - 8),
//  100-13F voice registers (8 bytes per voice v), 140-3FF RAM. Registers, stored in the RAM and decoded on write:
//    +0 left volume (bits 3-0)   +1 waveform (bits 7-4), frequency 19-16 (bits 3-0)   +2 / +3 frequency 15-8 / 7-0
//    +4 right volume (bits 3-0); bit 7 = noise switch of voice v + 1 (voice 7: voice 0)
//  The 64 register bytes have their own store (cleared by rst; the wave RAM keeps its contents). Reading +5 returns the
//  voice's waveform step (phase bits); other register addresses read back the last write; the rest reads the RAM.
//
//  One output sample per 8 cen (one voice per cen; at least 4 clocks between cen). Per voice and sample:
//    wave voice:  out += (step - 8) x volume for each volume that is set (right only when stereo), then the 24-bit
//                 phase advances by the frequency if a volume is set (mono: the left volume); phase bits 23-19
//                 (clk24: 22-18) pick the step.
//    noise voice: if either volume is set: out += +/-7 x (volume >> 1) by the noise state; the noise generator steps
//                 once every HOLD + 1 samples (HOLD 8, clk24 4): a 12-bit counter gains (frequency 7-0) x 16 and each
//                 carry clocks the 17-bit LFSR (state flips when seed bits 1-0 differ; seed bit 0 set: seed ^= 0x28000;
//                 seed >>= 1). The phase does not advance.
//  snd_l / snd_r = the sums (signed, one step = 1/1024 of full scale), updated with a one-clock sample pulse.
//
//============================================================================

module namco_cus30
(
    input  logic                           clk,
    input  chip_pool_pkg::namco_cus30_i_t  i,
    output chip_pool_pkg::namco_cus30_o_t  o
);

/////////////////////////////  memory and registers  /////////////////////////////

logic [7:0] ram [0:1023];
logic [7:0] ram_q, wave_q;
logic [7:0] wave_a;

logic  [3:0] lv [8], rv [8], wsel [8];
logic [19:0] freq [8];
logic  [7:0] nsw;
logic [23:0] cnt [8];

wire       wr    = i.cs && !i.rnw;
wire       is_rg = i.addr[9:6] == 4'b0100;
wire [2:0] rch   = i.addr[5:3];

function automatic logic [4:0] step_of(input logic [5:0] h, input logic s24);   // h = phase bits 23-18
    return s24 ? h[4:0] : h[5:1];
endfunction

logic [7:0] rg [64];
logic       pos_sel, rg_sel;
logic [4:0] pos_q;
logic [7:0] rg_q;

always_ff @(posedge clk) begin
    if (wr) ram[i.addr] <= i.din;
    ram_q   <= ram[i.addr];
    wave_q  <= ram[{2'b00, wave_a}];
    pos_sel <= is_rg && i.addr[2:0] == 3'd5;
    rg_sel  <= is_rg;
    rg_q    <= rg[i.addr[5:0]];
    pos_q   <= step_of(cnt[rch][23:18], i.clk24);
end

logic              smp;
logic signed [12:0] out_l, out_r;

assign o.dout   = pos_sel ? {3'b000, pos_q} : rg_sel ? rg_q : ram_q;
assign o.sample = smp;
assign o.snd_l  = out_l;
assign o.snd_r  = out_r;

/////////////////////////////  voice sequencer  /////////////////////////////

logic  [2:0] v;                             // voice of the current / next step
logic  [1:0] st;                            // 0 idle, 1 wave address out, 2 wave data in
logic signed [12:0] acc_l, acc_r;
logic [16:0] seed [8];
logic  [7:0] nst;
logic [11:0] ncnt [8];
logic  [3:0] hold [8];

wire        k24  = i.clk24;
wire  [4:0] stp  = step_of(cnt[v][23:18], k24);
wire  [3:0] nib  = stp[0] ? wave_q[3:0] : wave_q[7:4];
wire signed [4:0] w = $signed({1'b0, nib}) - 5'sd8;
wire        lon  = lv[v] != 4'd0;
wire        ron  = rv[v] != 4'd0;
wire signed [9:0] wl = w * $signed({1'b0, lv[v]});
wire signed [9:0] wrr = w * $signed({1'b0, rv[v]});
wire signed [7:0] nl = $signed({1'b0, lv[v][3:1]}) * 8'sd7;
wire signed [7:0] nr = $signed({1'b0, rv[v][3:1]}) * 8'sd7;
wire [12:0] nsum = {1'b0, ncnt[v]} + {1'b0, freq[v][7:0], 4'b0000};

always_ff @(posedge clk) begin
    smp <= 1'b0;

    // registers: stored, and decoded on write
    if (wr && is_rg) rg[i.addr[5:0]] <= i.din;
    if (wr && is_rg) case (i.addr[2:0])
        3'd0: lv[rch] <= i.din[3:0];
        3'd1: begin wsel[rch] <= i.din[7:4]; freq[rch][19:16] <= i.din[3:0]; end
        3'd2: freq[rch][15:8] <= i.din;
        3'd3: freq[rch][7:0]  <= i.din;
        3'd4: begin rv[rch] <= i.din[3:0]; nsw[rch + 3'd1] <= i.din[7]; end
        default: ;
    endcase

    case (st)
        2'd0: if (i.cen) begin
            wave_a <= {wsel[v], stp[4:1]};
            st     <= 2'd1;
        end
        2'd1: st <= 2'd2;                   // wave_q follows wave_a
        default: begin : voice_step
            logic signed [12:0] nxl, nxr;
            nxl = acc_l;
            nxr = acc_r;
            if (nsw[v]) begin
                if (lon || ron) begin
                    nxl = nst[v] ? acc_l + {{5{nl[7]}}, nl} : acc_l - {{5{nl[7]}}, nl};
                    if (i.stereo) nxr = nst[v] ? acc_r + {{5{nr[7]}}, nr} : acc_r - {{5{nr[7]}}, nr};
                    if (hold[v] != 4'd0) hold[v] <= hold[v] - 4'd1;
                    else begin
                        hold[v] <= k24 ? 4'd4 : 4'd8;
                        ncnt[v] <= nsum[11:0];
                        if (nsum[12]) begin
                            if (seed[v][1] ^ seed[v][0]) nst[v] <= !nst[v];
                            seed[v] <= seed[v][0] ? ({1'b0, seed[v][16:1]} ^ 17'h14000) : {1'b0, seed[v][16:1]};
                        end
                    end
                end
            end else begin
                if (lon) nxl = acc_l + {{3{wl[9]}}, wl};
                if (ron && i.stereo) nxr = acc_r + {{3{wrr[9]}}, wrr};
                if (lon || (ron && i.stereo)) cnt[v] <= cnt[v] + {4'd0, freq[v]};
            end
            if (v == 3'd7) begin
                out_l    <= nxl;
                out_r    <= nxr;          // mono: nothing reaches acc_r
                smp      <= 1'b1;
                acc_l    <= 13'sd0;
                acc_r    <= 13'sd0;
            end else begin
                acc_l <= nxl;
                acc_r <= nxr;
            end
            v  <= v + 3'd1;
            st <= 2'd0;
        end
    endcase

    if (i.rst) begin
        for (int k = 0; k < 8; k++) begin
            lv[k] <= 4'd0;  rv[k] <= 4'd0;  wsel[k] <= 4'd0;  freq[k] <= 20'd0;  cnt[k] <= 24'd0;
            seed[k] <= 17'd1;  ncnt[k] <= 12'd0;  hold[k] <= 4'd0;
        end
        for (int k = 0; k < 64; k++) rg[k] <= 8'd0;
        nsw     <= 8'd0;
        nst     <= 8'd0;
        v       <= 3'd0;
        st      <= 2'd0;
        acc_l   <= 13'sd0;
        acc_r   <= 13'sd0;
        out_l   <= 13'sd0;
        out_r   <= 13'sd0;
    end
end

endmodule
