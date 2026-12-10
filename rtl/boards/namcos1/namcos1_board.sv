//  Copyright (C) 2026 Rodimus
//  Based on MAME namco/namcos1.cpp, namco/namcos1_m.cpp (Ernesto Corvi, BSD-3-Clause)
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

module namcos1_board
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    output logic        ce_pix,

    input  logic [22:0] hsc_a,
    input  logic  [7:0] hsc_d,
    input  logic        hsc_we,
    output logic  [7:0] hsc_q,
    output logic        hsc_paused,

    input  logic [63:0] in_ports,
    input  logic [15:0] dial,
    output logic        dial_game,      // this game's input board reads the dials (type 1): OSD Dial Speed
    input  logic [31:0] trig,
    input  logic  [7:0] btab [32],

    output chip_pool_pkg::m6809_i_t     m6809_0_i,
    input  chip_pool_pkg::m6809_o_t     m6809_0_o,
    output chip_pool_pkg::m6809_i_t     m6809_1_i,
    input  chip_pool_pkg::m6809_o_t     m6809_1_o,
    output chip_pool_pkg::m6809_i_t     m6809_2_i,
    input  chip_pool_pkg::m6809_o_t     m6809_2_o,
    output chip_pool_pkg::m680x_i_t    hd63701_0_i,
    input  chip_pool_pkg::m680x_o_t    hd63701_0_o,
    output chip_pool_pkg::namco_cus30_i_t cus30_0_i,
    input  chip_pool_pkg::namco_cus30_o_t cus30_0_o,
    output chip_pool_pkg::ym2151_i_t     ym2151_0_i,
    input  chip_pool_pkg::ym2151_o_t     ym2151_0_o,
    output chip_pool_pkg::namco_c116_i_t c116_0_i,
    input  chip_pool_pkg::namco_c116_o_t c116_0_o,
    output chip_pool_pkg::namco_c123_i_t c123_0_i,
    input  chip_pool_pkg::namco_c123_o_t c123_0_o,
    output chip_pool_pkg::namcos1_sprite_i_t spr_0_i,
    input  chip_pool_pkg::namcos1_sprite_o_t spr_0_o,

    output logic        m_wr,
    output logic        s_wr,
    output logic        c117_vblank,
    input  logic [22:0] m_va,
    input  logic [22:0] s_va,
    input  logic        m_we,
    input  logic        s_we,
    input  logic        m_irq,
    input  logic        m_firq,
    input  logic        s_irq,
    input  logic        s_firq,
    input  logic        main_reset,
    input  logic        sub_reset,
    input  logic  [1:0] wdog_kick,

    output logic        wdog_rst,           // watchdog fired: the dispatcher resets the board, C117 and key custom
    output logic        key_rd,
    output logic        key_wr,
    output logic [12:0] key_a,
    output logic  [7:0] key_din,
    input  logic  [7:0] key_dout,
    input  logic        key_busy,

    output logic [11:0] rom0_a,

    output logic  [7:0]       rr_req,
    output logic  [7:0][24:0] rr_addr,
    input  logic  [7:0]       rr_gnt,
    input  logic  [7:0]       rr_rdy,
    input  logic [63:0]       rr_q,

    input  logic        crt_flip,
    input  logic  [3:0] h_adj,
    input  logic  [3:0] v_adj,

    output logic  [7:0] video_r,
    output logic  [7:0] video_g,
    output logic  [7:0] video_b,
    output logic        video_hs,
    output logic        video_vs,
    output logic        video_hblank,
    output logic        video_vblank,

    output logic signed [15:0] audio_l,
    output logic signed [15:0] audio_r,

    output ram_pool_pkg::pram_i_t [9:0] pr_i,
    input  ram_pool_pkg::pram_o_t [9:0] pr_o
);

localparam logic [24:0] IDX_AUDIO = 25'h0040000;
localparam logic [24:0] IDX_VOICE = 25'h0080000;
localparam logic [24:0] IDX_MAIN  = 25'h0400000;

assign rom0_a = '0;

logic [4:0] ph;
logic       run;
logic       tick;
assign run = !pause;

always_ff @(posedge clk) ph <= reset ? 5'd0 : ph + {4'd0, tick};

logic [8:0] hc, vc;
logic       vblank, vblank_q;
assign ce_pix = ph[2:0] == 3'd7 && tick;

always_ff @(posedge clk) begin
    if (reset) begin
        hc <= 9'd0;
        vc <= 9'd240;
    end else if (ce_pix) begin
        if (hc == 9'd383) begin
            hc <= 9'd0;
            vc <= (vc == 9'd263) ? 9'd0 : vc + 9'd1;
        end else hc <= hc + 9'd1;
    end
end

assign vblank       = vc < 9'd16 || vc >= 9'd240;

logic       crt_f;
always_ff @(posedge clk) if (vblank && !vblank_q) crt_f <= crt_flip;

logic [8:0] px_h, px_v;
logic [12:0] pix_a;
logic       pix_shown;
logic       hb_q, vb_q, hs_q, vs_q;
always_ff @(posedge clk) if (ce_pix) begin
    px_h <= crt_f ? 9'd433 - hc : hc;
    px_v <= crt_f ? 9'd255 - vc : vc;
    hb_q <= hc < 9'd73 || hc > 9'd360;
    vb_q <= vblank;
    hs_q <= hc >= 9'd4 && hc < 9'd36;
    vs_q <= vc >= 9'd248 && vc < 9'd251;
end
assign video_hblank = hb_q;
assign video_vblank = vb_q;
assign video_hs     = hs_q;
assign video_vs     = vs_q;
assign video_r      = pix_shown ? c116_0_o.r : 8'd0;
assign video_g      = pix_shown ? c116_0_o.g : 8'd0;
assign video_b      = pix_shown ? c116_0_o.b : 8'd0;

always_ff @(posedge clk) vblank_q <= vblank;
wire vbl_fall = vblank_q && !vblank;

assign c117_vblank = vblank;
wire unused_c117 = ^{m_we, s_we, wdog_kick, key_busy};

typedef enum logic [3:0] { T_NONE, T_ROM, T_WRAM, T_TRI, T_CUS30, T_C123R, T_SPR, T_SCR, T_KEY, T_VRAM, T_C116 } vtgt_t;

function automatic vtgt_t vdec(input logic [22:0] v);
    if (v[22])                           return T_ROM;
    if (v[22:15] == 8'h60)               return T_WRAM;
    if (v[22:12] == 11'h2FF)             return T_TRI;
    if (v[22:12] == 11'h2FE)             return T_CUS30;
    if (v[22:12] == 11'h2FD)             return T_C123R;
    if (v[22:11] == 12'h5F9)             return T_SPR;
    if (v[22:11] == 12'h5F8)             return T_SCR;
    if (v[22:13] == 10'h17C)             return T_KEY;
    if (v[22:15] == 8'h5E)               return T_VRAM;
    if (v[22:15] == 8'h5C)               return T_C116;
    return T_NONE;
endfunction

function automatic logic [24:0] main_rom_addr(input logic [21:0] off, input logic [7:0] code);
    logic [18:0] o;
    logic [18:0] mask;
    o = off[18:0] ^ ((off[21:19] == 3'd7) ? 19'h10000 : 19'h0);
    case (code)
        8'd0:    mask = 19'h0FFFF;
        8'd1:    mask = 19'h1FFFF;
        8'd2:    mask = 19'h3FFFF;
        default: mask = 19'h7FFFF;
    endcase
    return IDX_MAIN + {3'd0, off[21:19], o & mask};
endfunction

localparam logic [4:0] EB_M = 5'd0, EB_S = 5'd16, EB_A = 5'd24;
localparam logic [4:0] SL_M = EB_M + 5'd2, SL_S = EB_S + 5'd2, SL_A = EB_A + 5'd2;

logic rdy_m, rdy_s, rdy_a;
logic fe_m, fe_s, fe_a;
logic [7:0] d_m, d_s, d_a;

wire  want_m = run && ph == EB_M;
wire  want_s = run && ph == EB_S;
wire  want_a = run && ph == EB_A;
assign fe_m = want_m && rdy_m;
assign fe_s = want_s && rdy_s;
assign fe_a = want_a && rdy_a;
wire        fq_m = run && ph == EB_M - 5'd8 && tick;
logic [4:0] eq_m = 5'd31;
logic       e_m_r = 1'b0, q_m_r = 1'b0;
wire        e_m = fe_m ? 1'b0 : (eq_m == 5'd15) ? 1'b1 : e_m_r;
wire        q_m = fq_m ? 1'b0 : (eq_m == 5'd7)  ? 1'b1 : q_m_r;
always_ff @(posedge clk) begin
    e_m_r <= e_m;  q_m_r <= q_m;
    if (fe_m)             eq_m <= 5'd0;
    else if (eq_m != 5'd31) eq_m <= eq_m + 5'd1;
end
wire        fq_s = run && ph == EB_S - 5'd8 && tick;
logic [4:0] eq_s = 5'd31;
logic       e_s_r = 1'b0, q_s_r = 1'b0;
wire        e_s = fe_s ? 1'b0 : (eq_s == 5'd15) ? 1'b1 : e_s_r;
wire        q_s = fq_s ? 1'b0 : (eq_s == 5'd7)  ? 1'b1 : q_s_r;
always_ff @(posedge clk) begin
    e_s_r <= e_s;  q_s_r <= q_s;
    if (fe_s)             eq_s <= 5'd0;
    else if (eq_s != 5'd31) eq_s <= eq_s + 5'd1;
end
wire        fq_a = run && ph == EB_A - 5'd8 && tick;
logic [4:0] eq_a = 5'd31;
logic       e_a_r = 1'b0, q_a_r = 1'b0;
wire        e_a = fe_a ? 1'b0 : (eq_a == 5'd15) ? 1'b1 : e_a_r;
wire        q_a = fq_a ? 1'b0 : (eq_a == 5'd7)  ? 1'b1 : q_a_r;
always_ff @(posedge clk) begin
    e_a_r <= e_a;  q_a_r <= q_a;
    if (fe_a)             eq_a <= 5'd0;
    else if (eq_a != 5'd31) eq_a <= eq_a + 5'd1;
end

always_comb begin
    m6809_0_i         = '0;
    m6809_0_i.reset_n = !main_reset;
    m6809_0_i.halt_n  = 1'b1;
    m6809_0_i.cen4    = 1'b0;
    m6809_0_i.e       = e_m;
    m6809_0_i.q       = q_m;
    m6809_0_i.mrdy    = 1'b1;
    m6809_0_i.dmabreq_n = 1'b1;
    m6809_0_i.irq_n   = !m_irq;
    m6809_0_i.firq_n  = !m_firq;
    m6809_0_i.nmi_n   = 1'b1;
    m6809_0_i.d       = d_m;

    m6809_1_i         = '0;
    m6809_1_i.reset_n = !(sub_reset || reset);
    m6809_1_i.halt_n  = 1'b1;
    m6809_1_i.cen4    = 1'b0;
    m6809_1_i.e       = e_s;
    m6809_1_i.q       = q_s;
    m6809_1_i.mrdy    = 1'b1;
    m6809_1_i.dmabreq_n = 1'b1;
    m6809_1_i.irq_n   = !s_irq;
    m6809_1_i.firq_n  = !s_firq;
    m6809_1_i.nmi_n   = 1'b1;
    m6809_1_i.d       = d_s;
end

logic pend_m, pend_s, pend_a;

logic [3:0]       rc_look, rc_hit;
logic [3:0][7:0]  rc_q;
logic [3:0][24:0] rc_addr;

logic [2:0] snd_bank;
logic       snd_irq;
logic [15:0] sa;
assign sa = m6809_2_o.a;

wire [24:0] snd_rom_a = sa[15:14] == 2'b00 ? IDX_AUDIO + {8'd0, snd_bank, sa[13:0]}
                                           : IDX_AUDIO + {11'd0, sa[13:0]};

always_comb begin
    m6809_2_i         = '0;
    m6809_2_i.reset_n = !(sub_reset || reset);
    m6809_2_i.halt_n  = 1'b1;
    m6809_2_i.cen4    = 1'b0;
    m6809_2_i.e       = e_a;
    m6809_2_i.q       = q_a;
    m6809_2_i.mrdy    = 1'b1;
    m6809_2_i.dmabreq_n = 1'b1;
    m6809_2_i.irq_n   = !snd_irq;
    m6809_2_i.firq_n  = ym2151_0_o.irq_n;
    m6809_2_i.nmi_n   = 1'b1;
    m6809_2_i.d       = d_a;
end

logic own_m, own_s, own_a;
assign own_m = ph >= SL_M && ph <= SL_M + 5'd2;
assign own_s = ph >= SL_S && ph <= SL_S + 5'd2;
assign own_a = ph >= SL_A && ph <= SL_A + 5'd2;

logic [22:0] acc_va;
logic  [7:0] acc_wd;
logic        acc_rw;

vtgt_t tm, ts;
wire m_vw = m6809_0_o.a[15:13] != 3'd7;
wire s_vw = m6809_1_o.a[15:13] != 3'd7;
assign tm = vdec(m_va);
assign ts = vdec(s_va);

typedef enum logic [3:0] { A_NONE, A_ROM, A_YM, A_CUS30, A_TRI, A_RAM, A_BANK, A_ACK, A_WDOG } atgt_t;
function automatic atgt_t adec(input logic [15:0] x, input logic xr);
    if (x[15:14] == 2'b00)                return A_ROM;
    if (x[15:1] == 15'h2000)              return A_YM;
    if (x[15:12] == 4'h5)                 return A_CUS30;
    if (x[15:12] == 4'h7)                 return A_TRI;
    if (x[15:13] == 3'b100)               return A_RAM;
    if (!xr && x[15:1] == 15'h6000)       return A_BANK;
    if (!xr && x == 16'hE000)             return A_ACK;
    if (!xr && x == 16'hD001)             return A_WDOG;
    if (xr && x[15:14] == 2'b11)          return A_ROM;
    return A_NONE;
endfunction
atgt_t ta;
assign ta = adec(sa, m6809_2_o.rw);

logic       c123_cs;

logic        mcu_cen_raw, mcu_wait, mcu_cen;
logic [15:0] ma;
logic        mx_cs, mwr;
logic  [4:0] mcu_bank;
logic        mcu_irq;
logic  [7:0] dac0, dac1, dac_gain;

wire m_q4 = hd63701_0_o.e & ~hd63701_0_o.q;
assign ma          = hd63701_0_o.a;
assign mx_cs       = hd63701_0_o.x_cs & m_q4;
assign mwr         = ~hd63701_0_o.rw & mx_cs;
assign mcu_cen_raw = run && ph[2:0] == 3'd4;

wire        m_in_bank = mx_cs && !mwr && ma >= 16'h4000 && ma < 16'hC000;
wire  [2:0] v_sock    = mcu_bank[4:2];
wire [14:0] v_lo      = ma[14:0] - 15'h4000;
wire [16:0] v_off     = {mcu_bank[1:0], v_lo};
wire [24:0] mcu_rom_a = IDX_VOICE + {5'd0, v_sock, (btab[8 + v_sock] == 8'd0) ? {1'b0, v_off[15:0]} : v_off};
wire        mcu_hit   = rc_hit[3];
assign mcu_wait = m_in_bank && !mcu_hit && !(sub_reset || reset);
assign mcu_cen  = mcu_cen_raw && !mcu_wait;

assign tick = !(run && ((ph == EB_M && !rdy_m) || (ph == EB_S && !rdy_s) || (ph == EB_A && !rdy_a) ||
                        (ph[2:0] == 3'd4 && mcu_wait)));

// MCU accesses at ph[2:0] = 6, never while the cen is held
wire mslot = run && ph[2:0] == 3'd6 && !mcu_wait && tick;

wire m_dsw   = ma[15:2] == 14'h0400;
wire m_ctl0  = ma == 16'h1400;
wire m_ctl1  = ma == 16'h1401;
wire m_tri   = ma[15:11] == 5'b11000;
wire m_nv    = ma[15:11] == 5'b11001;

wire [1:0] ib_type = btab[24][1:0];
assign dial_game = ib_type == 2'd1;
logic [2:0] ib_lines, ib_slot;
logic       ib_strobe;
always_ff @(posedge clk) begin
    if (ce_pix && hc == 9'd0) begin
        ib_lines <= ib_lines + 3'd1;
        if (ib_lines == 3'd7) begin
            ib_strobe <= !ib_strobe;
            if (ib_strobe) ib_slot <= (ib_type == 2'd2 && ib_slot >= 3'd4) ? 3'd0 : ib_slot + 3'd1;
        end
    end
    if (reset) begin
        ib_lines  <= 3'd0;
        ib_slot   <= 3'd0;
        ib_strobe <= 1'b1;
    end
end

wire [7:0] ctl0 = in_ports[7:0];
wire [7:0] ctl1 = in_ports[15:8];
wire [7:0] in0  = in_ports[39:32];
wire [7:0] in1  = in_ports[47:40];
wire [7:0] in2  = in_ports[55:48];
wire [7:0] in3  = in_ports[63:56];

function automatic logic [7:0] press(input logic [2:0] b, input logic [7:0] tg);
    if (tg != 8'd0)  return {2'b01, 6'd63 - tg[7:2]};
    if (b[0])        return 8'h7F;
    if (b[1])        return 8'h48;
    if (b[2])        return 8'h40;
    return 8'h00;
endfunction

logic [7:0] ib_d0, ib_d1;
always_comb begin
    ib_d0 = ctl0;
    ib_d1 = ctl1;
    case (ib_type)
        2'd1: begin
            ib_d0 = {ctl0[7], ib_strobe, 1'b0, ctl0[4], ib_slot[0] ? dial[11:8]  : dial[3:0]};
            ib_d1 = {ctl1[7], 1'b0, ib_slot[0], ctl1[4], ib_slot[0] ? dial[15:12] : dial[7:4]};
        end
        2'd2: begin
            case (ib_slot)
                3'd0:    ib_d0 = press(in0[2:0], trig[15:8]);
                3'd1:    ib_d0 = press(in1[2:0], trig[7:0]);
                3'd2:    ib_d0 = press(in2[2:0], trig[31:24]);
                3'd3:    ib_d0 = press(in3[2:0], trig[23:16]);
                default: ib_d0 = ctl0;
            endcase
            ib_d1 = {ctl1[7], ib_strobe, 1'b0, ib_slot == 3'd3, ctl1[3:0]};
        end
        2'd3: begin
            case (ib_slot)
                3'd0:    begin ib_d0 = {ctl0[7], 2'b00, in0[4:0]}; ib_d1 = {ctl1[7], ib_strobe, in3[2:0], ib_slot}; end
                3'd3:    begin ib_d0 = {ctl0[7], 2'b00, in2[4:0]}; ib_d1 = {ctl1[7], ib_strobe, 3'b011, ib_slot}; end
                3'd4:    begin ib_d0 = {ctl0[7], 2'b00, in1[4:0]}; ib_d1 = {ctl1[7], ib_strobe, 1'b0, in3[4:3], ib_slot}; end
                default: begin ib_d0 = {ctl0[7], 2'b00, 5'h1F};    ib_d1 = {ctl1[7], ib_strobe, 3'b011, ib_slot}; end
            endcase
        end
        default: ;
    endcase
end

function automatic logic [3:0] rev4(input logic [3:0] x);
    return {x[0], x[1], x[2], x[3]};
endfunction

logic [7:0] mcu_xdin;
always_comb begin
    mcu_xdin = 8'h00;
    if (m_in_bank)   mcu_xdin = rc_q[3];
    else if (m_dsw)  mcu_xdin = {4'hF, rev4(ma[1] ? in_ports[23:20] : in_ports[19:16])};
    else if (m_ctl0) mcu_xdin = ib_d0;
    else if (m_ctl1) mcu_xdin = ib_d1;
    else if (m_tri)  mcu_xdin = pr_o[9].b_q;
    else if (m_nv)   mcu_xdin = pr_o[0].a_q;
end

logic [3:0] mcu_rst_h = 4'hF;
always_ff @(posedge clk) mcu_rst_h <= {mcu_rst_h[2:0], sub_reset || reset};
wire        mcu_strap = (sub_reset || reset) || (|mcu_rst_h);
always_comb begin
    hd63701_0_i         = '0;
    hd63701_0_i.reset_n = !(sub_reset || reset);
    hd63701_0_i.halt_n  = 1'b1;
    hd63701_0_i.mr      = 1'b1;
    hd63701_0_i.re      = 1'b1;
    hd63701_0_i.cen4    = mcu_cen;
    hd63701_0_i.irq_n   = !mcu_irq;
    hd63701_0_i.nmi_n   = 1'b1;
    hd63701_0_i.irq2_n  = 1'b1;
    hd63701_0_i.is3_n   = 1'b1;
    hd63701_0_i.d       = mcu_xdin;
    hd63701_0_i.rom_d   = 8'hFF;
    hd63701_0_i.p1_in   = in_ports[31:24];
    hd63701_0_i.p2_in   = mcu_strap ? 8'h1E : 8'h1F;
    hd63701_0_i.p3_in   = 8'hFF;
    hd63701_0_i.p4_in   = 8'hFF;
    hd63701_0_i.p5_in   = 8'hFF;
    hd63701_0_i.p6_in   = 8'hFF;
    hd63701_0_i.p7_in   = 8'hFF;
end
assign dac_gain = {3'd0, (hd63701_0_o.p2_out[4:0] & hd63701_0_o.p2_ddr[4:0]) | ~hd63701_0_o.p2_ddr[4:0]};

logic [23:0] ym_acc;
logic        ym_cen;
wire  [24:0] ym_nx = {1'b0, ym_acc} + 25'd1221780;
assign ym_cen = tick && ym_nx[24];
always_ff @(posedge clk) if (tick) ym_acc <= ym_nx[23:0];

logic ym_cs, ym_wr;
always_comb begin
    ym2151_0_i      = '0;
    ym2151_0_i.rst  = reset;
    ym2151_0_i.ce   = ym_cen;
    ym2151_0_i.cs_n = !ym_cs;
    ym2151_0_i.we_n = !ym_wr;
    ym2151_0_i.rd_n = !(ym_cs && !ym_wr);
    ym2151_0_i.a0   = acc_va[0];
    ym2151_0_i.din  = acc_wd;
    ym2151_0_i.ic_n = 1'b1;
end

logic cus_bcs, cus_scs, cus_rw;
always_comb begin
    cus30_0_i       = '0;
    cus30_0_i.rst   = reset;
    cus30_0_i.cen    = ph == 5'd31 && tick;
    cus30_0_i.stereo = 1'b1;
    cus30_0_i.clk24  = 1'b0;
    cus30_0_i.cs     = cus_bcs || cus_scs;
    cus30_0_i.rnw    = cus_rw;
    cus30_0_i.addr   = acc_va[9:0];
    cus30_0_i.din    = acc_wd;
end

logic [24:0] rom_a_m, rom_a_s, rom_a_a;
assign rom_a_m = main_rom_addr(m_va[21:0], btab[{2'b00, m_va[21:19]}]);
assign rom_a_s = main_rom_addr(s_va[21:0], btab[{2'b00, s_va[21:19]}]);
assign rom_a_a = snd_rom_a;

assign rc_addr[0] = rom_a_m;
assign rc_addr[1] = rom_a_s;
assign rc_addr[2] = rom_a_a;
assign rc_addr[3] = mcu_rom_a;
assign rc_look[0] = tick && ph == SL_M && pend_m && tm == T_ROM && m6809_0_o.rw;
assign rc_look[1] = tick && ph == SL_S && pend_s && ts == T_ROM && m6809_1_o.rw;
assign rc_look[2] = tick && ph == SL_A && pend_a && ta == A_ROM && m6809_2_o.rw;
assign rc_look[3] = m_in_bank && run && ph[2:0] == 3'd6 && tick;

logic [3:0]       l1_req, l1_rdy;
logic [3:0][24:0] l1_addr;
logic [3:0][63:0] l1_q;
genvar gi;
generate
    for (gi = 0; gi < 4; gi = gi + 1) begin : rcache
        rom_cache rc
        (
            .clk(clk), .reset(reset),
            .look(rc_look[gi]), .addr(rc_addr[gi]), .hit(rc_hit[gi]), .q(rc_q[gi]),
            .req(l1_req[gi]), .raddr(l1_addr[gi]), .rdy(l1_rdy[gi]), .rq(l1_q[gi])
        );
        rom_l2 #(.SETS(256)) l2
        (
            .clk(clk), .reset(reset),
            .req(l1_req[gi]), .raddr(l1_addr[gi]), .rdy(l1_rdy[gi]), .rq(l1_q[gi]),
            .dreq(rr_req[gi]), .daddr(rr_addr[gi]), .drdy(rr_rdy[gi]), .dq(rr_q)
        );
    end
endgenerate

logic        at_m, at_s, at_a;
assign at_m = tick && ph == SL_M && pend_m;
assign at_s = tick && ph == SL_S && pend_s;
assign at_a = tick && ph == SL_A && pend_a;

vtgt_t       cur_t;
atgt_t       cur_ta;
logic        cap_m, cap_s, cap_a;
logic [2:0]  rdsel;
localparam logic [2:0] R_ZERO = 3'd0, R_POOL = 3'd1, R_CUS = 3'd2, R_C116 = 3'd3, R_HOLD = 3'd4, R_YM = 3'd5, R_C123 = 3'd6;
logic  [3:0] pool_blk;
logic  [7:0] hold_d;
logic        rom_miss_m, rom_miss_s, rom_miss_a;
logic        kick_a;                        // sound CPU watchdog kick (D001, slot + 1)
// a miss completion can land before the slot capture: the capture must not overwrite it
logic        rom_mc_m, rom_mc_s, rom_mc_a;
logic        c116_wr;
logic  [2:0] at_d;

always_ff @(posedge clk) begin
    m_wr    <= 1'b0;
    c116_wr <= 1'b0;
    s_wr    <= 1'b0;
    key_rd  <= 1'b0;
    key_wr  <= 1'b0;
    ym_cs   <= 1'b0;
    ym_wr   <= 1'b0;
    cus_bcs <= 1'b0;
    cus_scs <= 1'b0;
    kick_a  <= 1'b0;
    c123_cs <= 1'b0;

    if (fe_m) begin pend_m <= 1'b1; rdy_m <= 1'b0; end
    if (fe_s) begin pend_s <= 1'b1; rdy_s <= 1'b0; end
    if (fe_a) begin pend_a <= 1'b1; rdy_a <= 1'b0; end

    if (vbl_fall) begin snd_irq <= 1'b1; mcu_irq <= 1'b1; end

    if (at_m || at_s) begin : ms_slot
        logic [22:0] va;
        logic [7:0]  wd;
        logic        rw, we;
        logic [24:0] ra;
        logic [1:0]  ci;
        vtgt_t       t;
        va = at_m ? m_va : s_va;
        wd = at_m ? m6809_0_o.dout : m6809_1_o.dout;
        rw = at_m ? m6809_0_o.rw : m6809_1_o.rw;
        we = at_m ? m_vw : s_vw;
        ra = at_m ? rom_a_m : rom_a_s;
        ci = at_m ? 2'd0 : 2'd1;
        t  = at_m ? tm : ts;
        acc_va <= va;
        acc_wd <= wd;
        acc_rw <= rw;
        cur_t  <= t;
        cus_rw <= rw;
        if (at_m) begin pend_m <= 1'b0; m_wr <= !rw; rom_miss_m <= 1'b0; rom_mc_m <= 1'b0; end
        else      begin pend_s <= 1'b0; s_wr <= !rw; rom_miss_s <= 1'b0; rom_mc_s <= 1'b0; end
        rdsel    <= R_ZERO;
        pool_blk <= 4'd15;
        c116_wr  <= t == T_C116 && !rw && we;
        case (t)
            T_ROM: if (rw) begin
                if (rc_hit[ci]) begin
                    hold_d <= rc_q[ci];
                    rdsel  <= R_HOLD;
                end else if (at_m) begin rom_miss_m <= 1'b1; rom_mc_m <= 1'b1; end
                else               begin rom_miss_s <= 1'b1; rom_mc_s <= 1'b1; end
            end
            T_WRAM:  begin pool_blk <= 4'd1; rdsel <= R_POOL; end
            T_VRAM:  begin pool_blk <= 4'd2; rdsel <= R_POOL; end
            T_SCR:   begin pool_blk <= 4'd7; rdsel <= R_POOL; end
            T_SPR:   begin pool_blk <= 4'd8; rdsel <= R_POOL; end
            T_TRI:   begin pool_blk <= 4'd9; rdsel <= R_POOL; end
            T_CUS30: begin cus_bcs <= 1'b1; rdsel <= R_CUS; end
            T_C116:  rdsel <= R_C116;
            T_KEY:   begin
                key_a   <= va[12:0];
                key_din <= wd;
                key_rd  <= rw;
                key_wr  <= !rw && we;
                rdsel   <= R_HOLD;
            end
            T_C123R: begin c123_cs <= !rw ? we : 1'b1; rdsel <= R_C123; end
            default: ;
        endcase
    end

    if (at_a) begin
        acc_va   <= {7'd0, sa};
        acc_wd   <= m6809_2_o.dout;
        acc_rw   <= m6809_2_o.rw;
        cur_ta   <= ta;
        cus_rw   <= m6809_2_o.rw;
        pend_a   <= 1'b0;
        rdsel    <= R_ZERO;
        pool_blk <= 4'd15;
        rom_miss_a <= 1'b0;
        rom_mc_a   <= 1'b0;
        case (ta)
            A_ROM: if (m6809_2_o.rw) begin
                if (rc_hit[2]) begin
                    hold_d <= rc_q[2];
                    rdsel  <= R_HOLD;
                end else begin rom_miss_a <= 1'b1; rom_mc_a <= 1'b1; end
            end
            A_YM:    begin ym_cs <= 1'b1; ym_wr <= !m6809_2_o.rw; rdsel <= R_YM; end
            A_CUS30: begin cus_scs <= 1'b1; rdsel <= R_CUS; end
            A_TRI:   begin pool_blk <= 4'd9; rdsel <= R_POOL; end
            A_RAM:   begin pool_blk <= 4'd6; rdsel <= R_POOL; end
            A_BANK:  snd_bank <= m6809_2_o.dout[6:4];
            A_ACK:   snd_irq <= 1'b0;
            A_WDOG:  kick_a <= 1'b1;
            default: ;
        endcase
    end

    if (key_rd) hold_d <= key_dout;

    at_d  <= {at_a, at_s, at_m};
    cap_m <= at_d[0];
    cap_s <= at_d[1];
    cap_a <= at_d[2];
    if (cap_m || cap_s || cap_a) begin : capture
        logic [7:0] cv;
        case (rdsel)
            R_POOL:  cv = pr_o[pool_blk].a_q;
            R_CUS:   cv = cus30_0_o.dout;
            R_C116:  cv = c116_0_o.dout;
            R_HOLD:  cv = hold_d;
            R_YM:    cv = ym2151_0_o.dout;
            R_C123:  cv = c123_0_o.dout;
            default: cv = 8'h00;
        endcase
        if (cap_m && !rom_mc_m) begin d_m <= cv; rdy_m <= 1'b1; end
        if (cap_s && !rom_mc_s) begin d_s <= cv; rdy_s <= 1'b1; end
        if (cap_a && !rom_mc_a) begin d_a <= cv; rdy_a <= 1'b1; end
    end

    if (rom_miss_m && rc_hit[0]) begin d_m <= rc_q[0]; rdy_m <= 1'b1; rom_miss_m <= 1'b0; end
    if (rom_miss_s && rc_hit[1]) begin d_s <= rc_q[1]; rdy_s <= 1'b1; rom_miss_s <= 1'b0; end
    if (rom_miss_a && rc_hit[2]) begin d_a <= rc_q[2]; rdy_a <= 1'b1; rom_miss_a <= 1'b0; end

    if (mslot && mx_cs && mwr) begin
        if (ma == 16'hD000) dac0 <= hd63701_0_o.dout;
        if (ma == 16'hD400) dac1 <= hd63701_0_o.dout;
        if (ma == 16'hD800) begin
            case (hd63701_0_o.dout[7:2])
                6'b111110: mcu_bank <= {3'd0, ~hd63701_0_o.dout[1], hd63701_0_o.dout[0]};
                6'b111101: mcu_bank <= {3'd1, hd63701_0_o.dout[1:0]};
                6'b111011: mcu_bank <= {3'd2, hd63701_0_o.dout[1:0]};
                6'b110111: mcu_bank <= {3'd3, hd63701_0_o.dout[1:0]};
                6'b101111: mcu_bank <= {3'd4, hd63701_0_o.dout[1:0]};
                6'b011111: mcu_bank <= {3'd5, hd63701_0_o.dout[1:0]};
                default:   mcu_bank <= {3'd0, hd63701_0_o.dout[1:0]};
            endcase
        end
    end
    if (mslot && m_q4 && hd63701_0_o.vma && !hd63701_0_o.rw && ma == 16'hF000) mcu_irq <= 1'b0;

    if (reset) begin
        pend_m   <= 1'b0;
        pend_s   <= 1'b0;
        pend_a   <= 1'b0;
        rdy_m    <= 1'b1;
        rdy_s    <= 1'b1;
        rdy_a    <= 1'b1;
        snd_bank <= 3'd0;
        snd_irq  <= 1'b0;
        mcu_irq  <= 1'b0;
        mcu_bank <= 5'd0;
        dac0     <= 8'h80;
        dac1     <= 8'h80;
        cap_m    <= 1'b0;
        at_d     <= 3'd0;
        cap_s    <= 1'b0;
        cap_a    <= 1'b0;
        rom_miss_m <= 1'b0;
        rom_miss_s <= 1'b0;
        rom_miss_a <= 1'b0;
        rom_mc_m   <= 1'b0;
        rom_mc_s   <= 1'b0;
        rom_mc_a   <= 1'b0;
    end
    // a CPU reset drops its in-flight ROM miss (else the row never matches and board time stops)
    if (main_reset) begin
        rom_miss_m <= 1'b0;
        rom_mc_m   <= 1'b0;
        rdy_m      <= 1'b1;
    end
    if (sub_reset) begin
        snd_irq <= 1'b0;
        mcu_irq <= 1'b0;
        rom_miss_s <= 1'b0;
        rom_mc_s   <= 1'b0;
        rdy_s      <= 1'b1;
        rom_miss_a <= 1'b0;
        rom_mc_a   <= 1'b0;
        rdy_a      <= 1'b1;
    end
end

wire unused_slot = ^{acc_rw, cur_t, cur_ta, dac_gain[7:5], dac_gain[1], h_adj, v_adj};

// one per CPU (inside CUS117 for main / sub, counting VBLANK; sound = D001): a CPU that stops kicking for WD_FRAMES
// resets the board. WD_FRAMES = 180 is a guess (#unverified): the count is inside the customs, not on the schematics.
// A CPU held in reset keeps its count at 0.
localparam logic [7:0] WD_FRAMES = 8'd180;
logic [7:0] wd_m, wd_s, wd_a;
always_ff @(posedge clk) begin
    wdog_rst <= 1'b0;
    if (wdog_kick[0] || main_reset)          wd_m <= 8'd0; else if ((vblank && !vblank_q) && run) wd_m <= wd_m + 8'd1;
    if (wdog_kick[1] || sub_reset || reset)  wd_s <= 8'd0; else if ((vblank && !vblank_q) && run) wd_s <= wd_s + 8'd1;
    if (kick_a || sub_reset || reset)        wd_a <= 8'd0; else if ((vblank && !vblank_q) && run) wd_a <= wd_a + 8'd1;
    if (wd_m == WD_FRAMES || wd_s == WD_FRAMES || wd_a == WD_FRAMES) begin
        wdog_rst <= 1'b1;
        wd_m <= 8'd0;
        wd_s <= 8'd0;
        wd_a <= 8'd0;
    end
    if (reset) begin wd_m <= 8'd0; wd_s <= 8'd0; wd_a <= 8'd0; end
end

logic  [5:0] hsc_cnt;
always_ff @(posedge clk) begin
    if (run || reset) hsc_cnt <= 6'd0;
    else if (hsc_cnt != 6'h3F) hsc_cnt <= hsc_cnt + 6'd1;
end
// gen_mra's hiscore ACCESS_PAUSEPAD (0x80) must exceed this 64-clock settle: hiscore.v does not wait for paused
assign hsc_paused = hsc_cnt == 6'h3F;

logic [3:0] hsc_blk;
always_comb begin
    case (vdec(hsc_a))
        T_WRAM:  hsc_blk = 4'd1;
        T_VRAM:  hsc_blk = 4'd2;
        T_SCR:   hsc_blk = 4'd7;
        T_SPR:   hsc_blk = 4'd8;
        T_TRI:   hsc_blk = 4'd9;
        default: hsc_blk = 4'd15;
    endcase
end
logic [3:0] hsc_blk_q;
always_ff @(posedge clk) hsc_blk_q <= hsc_blk;
assign hsc_q = hsc_blk_q == 4'd15 ? 8'd0 : pr_o[hsc_blk_q].a_q;

logic wr_now;
always_ff @(posedge clk) begin
    wr_now <= (at_m && !m6809_0_o.rw && m_vw) || (at_s && !m6809_1_o.rw && s_vw) || (at_a && !m6809_2_o.rw);
end

always_comb begin
    pr_i = '0;
    for (int b = 1; b < 10; b++) begin
        pr_i[b].a_addr = hsc_paused ? {1'b0, hsc_a[14:0]} : {1'b0, acc_va[14:0]};
        pr_i[b].a_d    = hsc_paused ? hsc_d : acc_wd;
        pr_i[b].a_we   = hsc_paused ? hsc_we && {28'd0, hsc_blk} == b : wr_now && {28'd0, pool_blk} == b;
    end
    pr_i[9].b_addr = {5'd0, ma[10:0]};
    pr_i[2].b_addr = {1'b0, c123_0_o.vram_a[14:0]};
    pr_i[8].b_addr = {5'd0, spr_0_o.ram_a};
    pr_i[8].b_d    = spr_0_o.ram_d;
    pr_i[8].b_we   = spr_0_o.ram_we;
    pr_i[9].b_d    = hd63701_0_o.dout;
    pr_i[9].b_we   = mslot && mx_cs && mwr && m_tri;
    pr_i[0].a_addr = {5'd0, ma[10:0]};
    pr_i[0].a_d    = hd63701_0_o.dout;
    pr_i[0].a_we   = mslot && mx_cs && mwr && m_nv;
    for (int b = 3; b < 6; b++) begin
        pr_i[b].a_addr = {3'd0, c116_0_o.cpu_ram_a};
        pr_i[b].a_d    = c116_0_o.cpu_ram_d;
        pr_i[b].a_we   = c116_0_o.cpu_ram_we[b - 3];
        pr_i[b].b_addr = {3'd0, c116_0_o.pix_ram_a};
    end
end
wire unused_pa = ^{own_m, own_s, own_a};

localparam logic [24:0] IDX_CHR  = 25'h0200000;
localparam logic [24:0] IDX_MASK = 25'h0020000;

always_comb begin
    c123_0_i        = '0;
    c123_0_i.rst    = reset;
    c123_0_i.cs     = c123_cs;
    c123_0_i.rnw    = acc_rw;
    c123_0_i.addr   = acc_va[4:0];
    c123_0_i.din    = acc_wd;
    c123_0_i.half3  = 1'b1;
    c123_0_i.flip   = spr_0_o.flip;
    c123_0_i.crt_flip = crt_f;
    c123_0_i.xoffs  = 9'd73;
    c123_0_i.yoffs  = 9'd16;
    c123_0_i.hc     = hc;
    c123_0_i.vc     = vc;
    c123_0_i.ce_pix = ce_pix;
    c123_0_i.vram_q = pr_o[2].b_q;
    c123_0_i.rom_gnt = rr_gnt[4];
    c123_0_i.rom_rdy = rr_rdy[4];
    c123_0_i.rom_q   = rr_q;
end

assign rr_req[4]  = c123_0_o.rom_req;
assign rr_addr[4] = c123_0_o.rom_mask ? IDX_MASK + {8'd0, c123_0_o.rom_code[13:0], 3'b000}
                                      : IDX_CHR  + {5'd0, c123_0_o.rom_code[13:0], c123_0_o.rom_row, 3'b000};
assign rr_req[7:6]  = '0;
assign rr_addr[7:6] = '0;
wire unused_c123 = ^{c123_0_o.rom_code[15:14], c123_0_o.vram_a[15], rr_gnt[3:0], rr_gnt[7:6], rr_rdy[7:6]};

localparam logic [24:0] IDX_SPR = 25'h0300000;

always_comb begin
    spr_0_i           = '0;
    spr_0_i.rst       = reset;
    spr_0_i.crt_flip  = crt_f;
    spr_0_i.xoffs     = 9'd73;
    spr_0_i.yoffs     = 9'd16;
    spr_0_i.hc        = hc;
    spr_0_i.vc        = vc;
    spr_0_i.ce_pix    = ce_pix;
    spr_0_i.vblank    = vblank;
    spr_0_i.cpu_we    = wr_now && pool_blk == 4'd8;
    spr_0_i.cpu_a     = acc_va[10:0];
    spr_0_i.cpu_d     = acc_wd;
    spr_0_i.ram_q     = pr_o[8].b_q;
    spr_0_i.rom_gnt   = rr_gnt[5];
    spr_0_i.rom_rdy   = rr_rdy[5];
    spr_0_i.rom_q     = rr_q;
    spr_0_i.shadow_en = 1'b1;
    spr_0_i.t_opq     = c123_0_o.pix_opq;
    spr_0_i.t_pri     = c123_0_o.pix_pri;
end

assign rr_req[5]  = spr_0_o.rom_req;
assign rr_addr[5] = IDX_SPR + {5'd0, spr_0_o.rom_code, spr_0_o.rom_row[4], spr_0_o.rom_half, spr_0_o.rom_row[3:0], 3'b000};

always_comb begin
    case (spr_0_o.pix_sel)
        2'd1:    pix_a = {2'b00, spr_0_o.pix_pen};
        2'd2:    pix_a = {2'b10, c123_0_o.pix_pen};
        default: pix_a = {2'b01, c123_0_o.pix_pen};
    endcase
end
assign pix_shown = spr_0_o.pix_sel == 2'd1 || c123_0_o.pix_opq;

always_comb begin
    c116_0_i             = '0;
    c116_0_i.rst         = reset;
    c116_0_i.wr          = c116_wr;
    c116_0_i.a           = acc_va[14:0];
    c116_0_i.din         = acc_wd;
    c116_0_i.cpu_ram_q_r = pr_o[3].a_q;
    c116_0_i.cpu_ram_q_g = pr_o[4].a_q;
    c116_0_i.cpu_ram_q_b = pr_o[5].a_q;
    c116_0_i.pix_a       = pix_a;
    c116_0_i.x           = px_h;
    c116_0_i.y           = px_v;
    c116_0_i.pix_q_r     = pr_o[3].b_q;
    c116_0_i.pix_q_g     = pr_o[4].b_q;
    c116_0_i.pix_q_b     = pr_o[5].b_q;
end

wire signed [19:0] ym_l20  = $signed({{4{ym2151_0_o.left[15]}}, ym2151_0_o.left});
wire signed [19:0] ym_r20  = $signed({{4{ym2151_0_o.right[15]}}, ym2151_0_o.right});
wire signed [19:0] cus_l20 = $signed({{7{cus30_0_o.snd_l[12]}}, cus30_0_o.snd_l});
wire signed [19:0] cus_r20 = $signed({{7{cus30_0_o.snd_r[12]}}, cus30_0_o.snd_r});
wire signed  [8:0] d0      = $signed({1'b0, dac0}) - 9'sd128;
wire signed  [8:0] d1      = $signed({1'b0, dac1}) - 9'sd128;
wire signed  [3:0] g0      = $signed({2'b00, dac_gain[2], dac_gain[0]}) + 4'sd1;
wire signed  [3:0] g1      = $signed({2'b00, dac_gain[4], dac_gain[3]}) + 4'sd1;
wire signed [19:0] dac_t0  = d0 * g0;
wire signed [19:0] dac_t1  = d1 * g1;
wire signed [19:0] dacs20  = (dac_t0 + dac_t1) <<< 4;
wire signed [19:0] mix_l   = (ym_l20 >>> 1) + (cus_l20 <<< 4) + dacs20;
wire signed [19:0] mix_r   = (ym_r20 >>> 1) + (cus_r20 <<< 4) + dacs20;

wire signed [15:0] ym_l = ym2151_0_o.left;
wire signed [15:0] cus_l = cus_l20[15:0];
wire signed [15:0] dacs  = dacs20[15:0];

function automatic logic signed [15:0] sat(input logic signed [19:0] x);
    if (x > 20'sd32767)  return 16'sd32767;
    if (x < -20'sd32768) return -16'sd32768;
    return x[15:0];
endfunction

always_ff @(posedge clk) begin
    audio_l <= sat(mix_l);
    audio_r <= sat(mix_r);
end

endmodule
