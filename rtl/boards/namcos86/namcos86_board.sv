//  Copyright (C) 2026 Rodimus
//  Based on MAME namco/namcos86.cpp (Nicola Salmoria, BSD-3-Clause)
//  Redistribution and use in source and synthesized forms, with or without modification, are permitted
//  provided that the above copyright notice is retained. THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY.

module namcos86_board
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    output logic        ce_pix,

    input  logic [15:0] hsc_a,
    input  logic  [7:0] hsc_d,
    input  logic        hsc_we,
    output logic  [7:0] hsc_q,
    output logic        hsc_paused,
    output logic        wdog_rst,           // watchdog fired: the dispatcher resets the board

    input  logic [63:0] in_ports,
    input  logic  [7:0] btab [32],

    output chip_pool_pkg::m6809_i_t     m6809_0_i,
    input  chip_pool_pkg::m6809_o_t     m6809_0_o,
    output chip_pool_pkg::m6809_i_t     m6809_1_i,
    input  chip_pool_pkg::m6809_o_t     m6809_1_o,
    output chip_pool_pkg::m680x_i_t    hd63701_0_i,
    input  chip_pool_pkg::m680x_o_t    hd63701_0_o,
    output chip_pool_pkg::namco_cus30_i_t cus30_0_i,
    input  chip_pool_pkg::namco_cus30_o_t cus30_0_o,
    output chip_pool_pkg::ym2151_i_t     ym2151_0_i,
    input  chip_pool_pkg::ym2151_o_t     ym2151_0_o,
    output chip_pool_pkg::namco_cus4xtmap_i_t cus4x_0_i,
    input  chip_pool_pkg::namco_cus4xtmap_o_t cus4x_0_o,
    output chip_pool_pkg::namco_cus4xtmap_i_t cus4x_1_i,
    input  chip_pool_pkg::namco_cus4xtmap_o_t cus4x_1_o,
    output chip_pool_pkg::namcos1_sprite_i_t spr_0_i,
    input  chip_pool_pkg::namcos1_sprite_o_t spr_0_o,

    input  logic  [7:0] tap [32],
    output logic [12:0] rom1_a,
    input  logic  [7:0] rom1_d,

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

localparam logic [24:0] IDX_CPU1   = 25'h0040000;
localparam logic [24:0] IDX_CPU2   = 25'h0050000;
localparam logic [24:0] IDX_MCUSUB = 25'h0060000;
localparam logic [24:0] IDX_BANKED = 25'h00C0000;

localparam logic [2:0] MC_HOPMAPPY = 3'd0, MC_ROISHTAR = 3'd1, MC_GENPEITD = 3'd2, MC_RTHUNDER = 3'd3, MC_WNDRMOMO = 3'd4;
wire [2:0] mach    = btab[0][2:0];
wire       has_ext = btab[1][0];

logic [4:0] ph;
logic       run;
logic       tick;
assign run = !pause;

always_ff @(posedge clk) ph <= ph + {4'd0, tick};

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

assign vblank = vc < 9'd16 || vc >= 9'd240;
always_ff @(posedge clk) vblank_q <= vblank;
wire vbl_rise = vblank && !vblank_q;

logic hb_q, vb_q, hs_q, vs_q;
always_ff @(posedge clk) if (ce_pix) begin
    hb_q <= hc < 9'd67 || hc > 9'd354;
    vb_q <= vblank;
    hs_q <= hc >= 9'd4 && hc < 9'd36;
    vs_q <= vc >= 9'd248 && vc < 9'd251;
end
assign video_hblank = hb_q;
assign video_vblank = vb_q;
assign video_hs     = hs_q;
assign video_vs     = vs_q;
logic crt_f;
always_ff @(posedge clk) if (vbl_rise) crt_f <= crt_flip;
logic [7:0] rgb_r, rgb_g, rgb_b;
assign video_r      = rgb_r;
assign video_g      = rgb_g;
assign video_b      = rgb_b;
wire unused_video = ^{h_adj, v_adj};

localparam logic [4:0] EB_M = 5'd0, EB_S = 5'd16;
localparam logic [4:0] SL_M = EB_M + 5'd2, SL_S = EB_S + 5'd2;

logic rdy_m, rdy_s;
logic fe_m, fe_s;
logic [7:0] d_m, d_s;
logic irq_m, irq_s;

wire  want_m = run && ph == EB_M;
wire  want_s = run && ph == EB_S;
assign fe_m = want_m && rdy_m;
assign fe_s = want_s && rdy_s;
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

always_comb begin
    m6809_0_i         = '0;
    m6809_0_i.reset_n = !reset;
    m6809_0_i.halt_n  = 1'b1;
    m6809_0_i.cen4    = 1'b0;
    m6809_0_i.e       = e_m;
    m6809_0_i.q       = q_m;
    m6809_0_i.mrdy    = 1'b1;
    m6809_0_i.dmabreq_n = 1'b1;
    m6809_0_i.irq_n   = !irq_m;
    m6809_0_i.firq_n  = 1'b1;
    m6809_0_i.nmi_n   = 1'b1;
    m6809_0_i.d       = d_m;

    m6809_1_i         = '0;
    m6809_1_i.reset_n = !reset;
    m6809_1_i.halt_n  = 1'b1;
    m6809_1_i.cen4    = 1'b0;
    m6809_1_i.e       = e_s;
    m6809_1_i.q       = q_s;
    m6809_1_i.mrdy    = 1'b1;
    m6809_1_i.dmabreq_n = 1'b1;
    m6809_1_i.irq_n   = !irq_s;
    m6809_1_i.firq_n  = 1'b1;
    m6809_1_i.nmi_n   = 1'b1;
    m6809_1_i.d       = d_s;
end

logic pend_m, pend_s;

logic [2:0]       rc_look, rc_hit;
logic [2:0][7:0]  rc_q;
logic [2:0][24:0] rc_addr;

typedef enum logic [3:0] { T_NONE, T_ROM, T_VR0, T_VR1, T_SH, T_SPR, T_CUS30, T_WDOG, T_ACK, T_TBANK, T_LAT0, T_LAT1,
                           T_BACK, T_X115, T_BANK2 } tgt_t;

logic [15:0] ma_m, ma_s;
assign ma_m = m6809_0_o.a;
assign ma_s = m6809_1_o.a;

function automatic tgt_t dec_main(input logic [15:0] a, input logic r);
    if (a[15:13] == 3'b000)                      return T_VR0;
    if (a[15:13] == 3'b001)                      return T_VR1;
    if (a[15:10] == 6'b010000)                   return T_CUS30;
    if (a < 16'h5800 && a[15:14] == 2'b01)       return T_SH;
    if (a[15:11] == 5'b01011)                    return T_SPR;
    if (r)                                       return (a[15:13] == 3'b011 || a[15]) ? T_ROM : T_NONE;
    if (a[15:13] == 3'b011)                      return T_X115;
    if (a[15:10] == 6'b100000)                   return T_WDOG;
    if (a[15:10] == 6'b100001)                   return T_ACK;
    if (a[15:11] == 5'b10001)                    return T_TBANK;
    if (a[15:10] == 6'b100100)                   return T_LAT0;
    if (a[15:10] == 6'b100101)                   return T_LAT1;
    if (a[15:10] == 6'b101000)                   return T_BACK;
    return T_NONE;
endfunction

function automatic tgt_t dec_sub(input logic [15:0] a, input logic r, input logic [2:0] m);
    case (m)
        MC_ROISHTAR: begin
            if (a < 16'h1800)                    return T_SH;
            if (a[15:11] == 5'b00011)            return T_SPR;
            if (a[15:13] == 3'b010)              return T_VR1;
            if (a[15:13] == 3'b011)              return T_VR0;
            if (r)                               return a[15] ? T_ROM : T_NONE;
            if (a == 16'hA000)                   return T_WDOG;
            if (a == 16'hB000)                   return T_ACK;
        end
        MC_GENPEITD: begin
            if (a[15:13] == 3'b000)              return T_VR0;
            if (a[15:13] == 3'b001)              return T_VR1;
            if (a < 16'h5800 && a[15:14] == 2'b01) return T_SH;
            if (a[15:11] == 5'b01011)            return T_SPR;
            if (r)                               return a[15] ? T_ROM : T_NONE;
            if (a == 16'h8800)                   return T_ACK;
            if (a == 16'hB000)                   return T_WDOG;
        end
        MC_RTHUNDER: begin
            if (a < 16'h1800)                    return T_SH;
            if (a[15:11] == 5'b00011)            return T_SPR;
            if (a[15:13] == 3'b001)              return T_VR0;
            if (a[15:13] == 3'b010)              return T_VR1;
            if (r)                               return (a[15:13] == 3'b011 || a[15]) ? T_ROM : T_NONE;
            if (a == 16'h8000)                   return T_WDOG;
            if (a == 16'h8800)                   return T_ACK;
            if (a == 16'hD803)                   return T_BANK2;
        end
        MC_WNDRMOMO: begin
            if (a >= 16'h2000 && a < 16'h3800)   return T_SH;
            if (a[15:11] == 5'b00111)            return T_SPR;
            if (a[15:13] == 3'b010)              return T_VR0;
            if (a[15:13] == 3'b011)              return T_VR1;
            if (r)                               return a[15] ? T_ROM : T_NONE;
            if (a == 16'hC000)                   return T_WDOG;
            if (a == 16'hC800)                   return T_ACK;
        end
        default: begin
            if (r)                               return a[15] ? T_ROM : T_NONE;
            if (a == 16'h9000)                   return T_WDOG;
            if (a == 16'h9400)                   return T_ACK;
        end
    endcase
    return T_NONE;
endfunction

logic [1:0] bank1;
logic [4:0] bank1x;
logic [1:0] bank2;
logic       tilebank;
logic [7:0] backcolor;
logic       t0_cs, t1_cs;
logic       kick_m, kick_s;                 // watchdog kicks (slot + 1)
logic       x_wr;

wire [24:0] rom_a_m = ma_m[15] ? IDX_CPU1 + {9'd0, ma_m}
                    : has_ext  ? IDX_BANKED + {7'd0, bank1x, ma_m[12:0]}
                               : IDX_CPU1 + {10'd0, bank1, ma_m[12:0]};
wire [24:0] rom_a_s = ma_s[15] ? IDX_CPU2 + {9'd0, ma_s}
                               : IDX_CPU2 + {10'd0, bank2, ma_s[12:0]};

tgt_t tm, ts;
assign tm = dec_main(ma_m, m6809_0_o.rw);
assign ts = dec_sub(ma_s, m6809_1_o.rw, mach);

logic        mcu_wait, mcu_cen;
logic [15:0] ma;
logic        mx_cs, mwr;
logic        mcu_irq;
logic  [7:0] mcu_rd;

wire m_q4 = hd63701_0_o.e & ~hd63701_0_o.q;
assign ma  = hd63701_0_o.a;
assign mx_cs = hd63701_0_o.x_cs & m_q4;
assign mwr = ~hd63701_0_o.rw & mx_cs;

logic [15:0] io_base;
always_comb begin
    case (mach)
        MC_ROISHTAR: io_base = 16'h6000;
        MC_GENPEITD: io_base = 16'h2800;
        MC_WNDRMOMO: io_base = 16'h3800;
        default:     io_base = 16'h2000;
    endcase
end

wire        m_cus  = ma[15:10] == 6'b000100;
wire        m_ram  = ma[15:12] == 4'h1 && !m_cus;
wire        m_ym   = ma[15:1] == io_base[15:1];
wire        m_in0  = ma == io_base + 16'h0020;
wire        m_in1  = ma == io_base + 16'h0021;
wire        m_dsw0 = ma == io_base + 16'h0030;
wire        m_dsw1 = ma == io_base + 16'h0031;
logic       m_rom;
logic [14:0] m_rom_off;
always_comb begin
    m_rom     = 1'b0;
    m_rom_off = 15'd0;
    case (mach)
        MC_HOPMAPPY: if (ma[15:14] == 2'b10) begin m_rom = 1'b1; m_rom_off = {1'b0, ma[13:0]}; end
        MC_ROISHTAR: begin
            if (ma[15:13] == 3'b001) begin m_rom = 1'b1; m_rom_off = {2'b00, ma[12:0]} + 15'h2000; end
            if (ma[15:14] == 2'b10)  begin m_rom = 1'b1; m_rom_off = {1'b0, ma[13:0]} + 15'h4000; end
        end
        default: if (ma >= 16'h4000 && ma < 16'hC000) begin m_rom = 1'b1; m_rom_off = ma[14:0] - 15'h4000; end
    endcase
end

wire        m_rd_ext = mx_cs && !mwr && m_rom;
wire [24:0] mcu_rom_a = IDX_MCUSUB + {10'd0, m_rom_off};
assign mcu_wait = m_rd_ext && !rc_hit[2] && !reset;
assign mcu_cen  = run && ph[2:0] == 3'd4 && !mcu_wait;

assign tick = !(run && ((ph == EB_M && !rdy_m) || (ph == EB_S && !rdy_s) || (ph[2:0] == 3'd4 && mcu_wait)));

wire mslot = run && ph[2:0] == 3'd6 && !mcu_wait && tick;

wire [7:0] dswa = in_ports[31:24];
wire [7:0] dswb = in_ports[39:32];
wire [7:0] dsw0 = {dswa[6], dswa[4], dswa[2], dswa[0], dswb[6], dswb[4], dswb[2], dswb[0]};
wire [7:0] dsw1 = {dswa[7], dswa[5], dswa[3], dswa[1], dswb[7], dswb[5], dswb[3], dswb[1]};

logic [7:0] mcu_xdin;
always_comb begin
    mcu_xdin = 8'hFF;
    if (m_rd_ext)         mcu_xdin = rc_q[2];
    else if (m_ram)       mcu_xdin = pr_o[3].a_q;
    else if (m_cus || m_ym) mcu_xdin = mcu_rd;
    else if (m_in0)       mcu_xdin = in_ports[7:0];
    else if (m_in1)       mcu_xdin = in_ports[15:8];
    else if (m_dsw0)      mcu_xdin = dsw0;
    else if (m_dsw1)      mcu_xdin = dsw1;
end

logic [3:0] mcu_rst_h = 4'hF;
always_ff @(posedge clk) mcu_rst_h <= {mcu_rst_h[2:0], reset};
wire        mcu_strap = (reset) || (|mcu_rst_h);
always_comb begin
    hd63701_0_i         = '0;
    hd63701_0_i.reset_n = !reset;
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
    hd63701_0_i.p1_in   = in_ports[23:16];
    hd63701_0_i.p2_in   = mcu_strap ? 8'h1E : 8'h1F;
    hd63701_0_i.p3_in   = 8'hFF;
    hd63701_0_i.p4_in   = 8'hFF;
    hd63701_0_i.p5_in   = 8'hFF;
    hd63701_0_i.p6_in   = 8'hFF;
    hd63701_0_i.p7_in   = 8'hFF;
end
wire unused_mcu_out = ^{hd63701_0_o.ba, hd63701_0_o.p1_out, hd63701_0_o.p2_out, hd63701_0_o.p3_out, hd63701_0_o.p4_out};

logic [23:0] ym_acc;
wire  [24:0] ym_nx = {1'b0, ym_acc} + 25'd1221780;
always_ff @(posedge clk) if (tick) ym_acc <= ym_nx[23:0];

logic        mc_cus, mc_ym, mc_rw, mc_cap_c, mc_cap_y;
logic [15:0] mc_a;
logic  [7:0] mc_d;
logic        cus_bcs, cus_rw;

always_comb begin
    ym2151_0_i      = '0;
    ym2151_0_i.rst  = reset;
    ym2151_0_i.ce   = tick && ym_nx[24];
    ym2151_0_i.cs_n = !mc_ym;
    ym2151_0_i.we_n = !(mc_ym && !mc_rw);
    ym2151_0_i.rd_n = !(mc_ym && mc_rw);
    ym2151_0_i.a0   = mc_a[0];
    ym2151_0_i.din  = mc_d;
    ym2151_0_i.ic_n = 1'b1;
end

logic [22:0] acc_va;
logic  [7:0] acc_wd;
logic        acc_rw;

always_comb begin
    cus30_0_i        = '0;
    cus30_0_i.rst    = reset;
    cus30_0_i.cen    = ph == 5'd31 && tick;
    cus30_0_i.stereo = 1'b0;
    cus30_0_i.clk24  = 1'b1;
    cus30_0_i.cs     = cus_bcs || mc_cus;    // never in the same clock: main slot ph 3, MCU ph[2:0] = 7
    cus30_0_i.rnw    = mc_cus ? mc_rw : cus_rw;
    cus30_0_i.addr   = mc_cus ? mc_a[9:0] : acc_va[9:0];
    cus30_0_i.din    = mc_cus ? mc_d : acc_wd;
end

always_ff @(posedge clk) begin
    mc_cus   <= 1'b0;
    mc_ym    <= 1'b0;
    mc_cap_c <= mc_cus && mc_rw;
    mc_cap_y <= mc_ym && mc_rw;
    if (mslot && mx_cs && (m_cus || m_ym)) begin
        mc_cus <= m_cus;
        mc_ym  <= m_ym;
        mc_rw  <= !mwr;
        mc_a   <= ma;
        mc_d   <= hd63701_0_o.dout;
    end
    if (mc_cap_c) mcu_rd <= cus30_0_o.dout;
    if (mc_cap_y) mcu_rd <= ym2151_0_o.dout;
    if (reset) begin
        mc_cus   <= 1'b0;
        mc_ym    <= 1'b0;
        mc_cap_c <= 1'b0;
        mc_cap_y <= 1'b0;
    end
end

always_ff @(posedge clk) begin
    if (vbl_rise) mcu_irq <= 1'b1;
    else if (mslot && ma == 16'hFFF8) mcu_irq <= 1'b0;
    if (reset) mcu_irq <= 1'b0;
end

assign rc_addr[0] = rom_a_m;
assign rc_addr[1] = rom_a_s;
assign rc_addr[2] = mcu_rom_a;
assign rc_look[0] = tick && ph == SL_M && pend_m && tm == T_ROM;
assign rc_look[1] = tick && ph == SL_S && pend_s && ts == T_ROM;
assign rc_look[2] = m_rd_ext && run && ph[2:0] == 3'd6 && tick;

logic [2:0]       l1_req, l1_rdy;
logic [2:0][24:0] l1_addr;
logic [2:0][63:0] l1_q;
genvar gi;
generate
    for (gi = 0; gi < 3; gi = gi + 1) begin : rcache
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
assign rr_req[7]  = 1'b0;
assign rr_addr[7] = '0;
wire unused_rr = ^{rr_gnt[2:0], rr_gnt[7], rr_rdy[7]};

logic        at_m, at_s;
assign at_m = tick && ph == SL_M && pend_m;
assign at_s = tick && ph == SL_S && pend_s;

logic        cap_m, cap_s;
logic [1:0]  rdsel;
localparam logic [1:0] R_ZERO = 2'd0, R_POOL = 2'd1, R_CUS = 2'd2, R_HOLD = 2'd3;
logic  [3:0] pool_blk;
logic [14:0] pool_a;
logic  [7:0] hold_d;
logic        rom_miss_m, rom_miss_s, rom_mc_m, rom_mc_s;
logic  [1:0] at_d;
logic        wr_now;

always_ff @(posedge clk) begin
    cus_bcs <= 1'b0;
    wr_now  <= 1'b0;
    t0_cs   <= 1'b0;
    kick_m  <= 1'b0;
    kick_s  <= 1'b0;
    t1_cs   <= 1'b0;
    x_wr    <= 1'b0;

    if (fe_m) begin pend_m <= 1'b1; rdy_m <= 1'b0; end
    if (fe_s) begin pend_s <= 1'b1; rdy_s <= 1'b0; end

    if (vbl_rise) begin irq_m <= 1'b1; irq_s <= 1'b1; end

    if (at_m || at_s) begin : ms_slot
        logic [15:0] ca;
        logic  [7:0] wd;
        logic        rw;
        tgt_t        t;
        ca  = at_m ? ma_m : ma_s;
        wd = at_m ? m6809_0_o.dout : m6809_1_o.dout;
        rw = at_m ? m6809_0_o.rw : m6809_1_o.rw;
        t  = at_m ? tm : ts;
        acc_va <= {7'd0, ca};
        acc_wd <= wd;
        acc_rw <= rw;
        cus_rw <= rw;
        if (at_m) begin pend_m <= 1'b0; rom_miss_m <= 1'b0; rom_mc_m <= 1'b0; end
        else      begin pend_s <= 1'b0; rom_miss_s <= 1'b0; rom_mc_s <= 1'b0; end
        rdsel    <= R_ZERO;
        pool_blk <= 4'd15;
        case (t)
            T_ROM: begin
                if (rc_hit[at_m ? 0 : 1]) begin
                    hold_d <= rc_q[at_m ? 0 : 1];
                    rdsel  <= R_HOLD;
                end else if (at_m) begin rom_miss_m <= 1'b1; rom_mc_m <= 1'b1; end
                else               begin rom_miss_s <= 1'b1; rom_mc_s <= 1'b1; end
            end
            T_VR0:   begin pool_blk <= 4'd1; pool_a <= {2'b00, ca[12:0]}; rdsel <= R_POOL; wr_now <= !rw; end
            T_VR1:   begin pool_blk <= 4'd2; pool_a <= {2'b00, ca[12:0]}; rdsel <= R_POOL; wr_now <= !rw; end
            T_SH:    begin pool_blk <= 4'd0; pool_a <= {2'b00, ca[12:0]}; rdsel <= R_POOL; wr_now <= !rw; end
            T_SPR:   begin pool_blk <= 4'd4; pool_a <= {4'd0, ca[10:0]}; rdsel <= R_POOL; wr_now <= !rw; end
            T_CUS30: begin cus_bcs <= 1'b1; rdsel <= R_CUS; end
            T_ACK:   if (at_m) irq_m <= 1'b0; else irq_s <= 1'b0;
            T_TBANK: tilebank <= ca[10];
            T_LAT0:  begin
                t0_cs <= 1'b1;
                if (ca[1:0] == 2'b11) bank1 <= wd[1:0];
            end
            T_LAT1:  t1_cs <= 1'b1;
            T_X115:  begin
                if (has_ext && ca[12:9] == 4'd4) bank1x <= wd[4:0];
                x_wr <= has_ext && ca[12:11] == 2'b00;
            end
            T_BACK:  backcolor <= wd;
            T_BANK2: bank2 <= wd[1:0];
            T_WDOG:  if (!rw) begin if (at_m) kick_m <= 1'b1; else kick_s <= 1'b1; end
            default: ;
        endcase
    end

    at_d  <= {at_s, at_m};
    cap_m <= at_d[0];
    cap_s <= at_d[1];
    if (cap_m || cap_s) begin : capture
        logic [7:0] cv;
        case (rdsel)
            R_POOL:  cv = pr_o[pool_blk].a_q;
            R_CUS:   cv = cus30_0_o.dout;
            R_HOLD:  cv = hold_d;
            default: cv = 8'h00;
        endcase
        if (cap_m && !rom_mc_m) begin d_m <= cv; rdy_m <= 1'b1; end
        if (cap_s && !rom_mc_s) begin d_s <= cv; rdy_s <= 1'b1; end
    end

    if (rom_miss_m && rc_hit[0]) begin d_m <= rc_q[0]; rdy_m <= 1'b1; rom_miss_m <= 1'b0; end
    if (rom_miss_s && rc_hit[1]) begin d_s <= rc_q[1]; rdy_s <= 1'b1; rom_miss_s <= 1'b0; end

    if (reset) begin
        pend_m     <= 1'b0;
        pend_s     <= 1'b0;
        rdy_m      <= 1'b1;
        rdy_s      <= 1'b1;
        irq_m      <= 1'b0;
        irq_s      <= 1'b0;
        cap_m      <= 1'b0;
        cap_s      <= 1'b0;
        at_d       <= 2'd0;
        rom_miss_m <= 1'b0;
        rom_miss_s <= 1'b0;
        rom_mc_m   <= 1'b0;
        rom_mc_s   <= 1'b0;
        bank1      <= 2'd0;
        bank1x     <= 5'd0;
        bank2      <= 2'd0;
        tilebank   <= 1'b0;
        backcolor  <= 8'd0;
    end
end
wire unused_slot = ^{acc_rw};

localparam logic [24:0] IDX_TILES0 = 25'h0080000;
localparam logic [24:0] IDX_TILES1 = 25'h00A0000;
localparam logic [24:0] IDX_SPR    = 25'h0300000;

logic  [1:0]       tf_gnt, tf_rdy;
logic  [1:0][23:0] tf_q;

always_comb begin
    cus4x_0_i          = '0;
    cus4x_0_i.rst      = reset;
    cus4x_0_i.cs       = t0_cs;
    cus4x_0_i.addr     = acc_va[2:0];
    cus4x_0_i.din      = acc_wd;
    cus4x_0_i.flip     = spr_0_o.flip;
    cus4x_0_i.crt_flip = crt_f;
    cus4x_0_i.sx_n     = 9'd20;
    cus4x_0_i.sx_f     = 9'd20;
    cus4x_0_i.sy_n     = 8'd25;
    cus4x_0_i.sy_f     = 8'd25;
    cus4x_0_i.xoffs    = 9'd67;
    cus4x_0_i.yoffs    = 9'd16;
    cus4x_0_i.hc       = hc;
    cus4x_0_i.vc       = vc;
    cus4x_0_i.ce_pix   = ce_pix;
    cus4x_0_i.vram_q   = pr_o[1].b_q;
    cus4x_0_i.rom_gnt  = tf_gnt[0];
    cus4x_0_i.rom_rdy  = tf_rdy[0];
    cus4x_0_i.rom_q    = tf_q[0];

    cus4x_1_i          = cus4x_0_i;
    cus4x_1_i.cs       = t1_cs;
    cus4x_1_i.sx_n     = 9'd21;
    cus4x_1_i.sx_f     = 9'd21;
    cus4x_1_i.vram_q   = pr_o[2].b_q;
    cus4x_1_i.rom_gnt  = tf_gnt[1];
    cus4x_1_i.rom_rdy  = tf_rdy[1];
    cus4x_1_i.rom_q    = tf_q[1];
end

wire   [1:0][1:0]  tf_pc = {btab[3][1:0], btab[2][1:0]};

genvar tu;
generate
    for (tu = 0; tu < 2; tu = tu + 1) begin : tfu
        wire        c_req   = tu == 0 ? cus4x_0_o.rom_req   : cus4x_1_o.rom_req;
        wire        c_layer = tu == 0 ? cus4x_0_o.rom_layer : cus4x_1_o.rom_layer;
        wire  [9:0] c_code  = tu == 0 ? cus4x_0_o.rom_code  : cus4x_1_o.rom_code;
        wire  [2:0] c_row   = tu == 0 ? cus4x_0_o.rom_row   : cus4x_1_o.rom_row;
        wire  [7:0] pa      = tu == 0 ? tap[{c_layer, c_code[9:8], 2'b00}] : tap[{c_layer, 2'b00, c_code[9:8]}];
        wire [11:0] tnum    = tu == 0 ? {tilebank, pa[3:1], c_code[7:0]} : {1'b0, pa[7:5], c_code[7:0]};
        wire [11:0] tmask   = 12'h3FF | (12'h3FF << tf_pc[tu]);
        wire [24:0] base    = tu == 0 ? IDX_TILES0 : IDX_TILES1;
        wire [16:0] psize   = 17'h02000 << tf_pc[tu];

        logic [14:0] fq [4];
        logic  [1:0] fq_wp, fq_rp;
        logic  [2:0] fq_n;
        logic        c_pend, gnt_q;
        logic        second;
        logic        issuing, rr_req_q;
        logic [24:0] rr_a_q;
        logic  [2:0] iq [8];
        logic  [2:0] iq_wp, iq_rp;
        logic        got;
        logic  [7:0] lo_b, hi_b;
        logic        rdy_q;
        logic [23:0] q_q;

        wire [14:0] head = fq[fq_rp];
        wire [2:0]  arow = iq[iq_rp];
        wire [7:0]  b0   = rr_q[{arow[1:0], 1'b0, 3'b000} +: 8];
        wire [7:0]  b1   = rr_q[{arow[1:0], 1'b1, 3'b000} +: 8];
        wire [7:0]  mono = ~rr_q[{arow, 3'b000} +: 8];

        always_ff @(posedge clk) begin
            gnt_q    <= 1'b0;
            rr_req_q <= 1'b0;
            rdy_q    <= 1'b0;
            if (c_req) c_pend <= 1'b1;
            if ((c_req || c_pend) && fq_n < 3'd4 && !gnt_q) begin
                fq[fq_wp] <= {tnum & tmask, c_row};
                fq_wp     <= fq_wp + 2'd1;
                c_pend    <= 1'b0;
                gnt_q     <= 1'b1;
            end
            if (!issuing && fq_n != 3'd0) begin
                issuing   <= 1'b1;
                second    <= 1'b0;
                rr_req_q  <= 1'b1;
                rr_a_q    <= base + {9'd0, head[14:3], head[2], 3'b000};
                iq[iq_wp] <= head[2:0];
                iq_wp     <= iq_wp + 3'd1;
            end else if (issuing && rr_gnt[3 + tu]) begin
                if (second) begin
                    issuing <= 1'b0;
                    fq_rp   <= fq_rp + 2'd1;
                end else begin
                    second   <= 1'b1;
                    rr_req_q <= 1'b1;
                    rr_a_q   <= base + {7'd0, psize, 1'b0} + {10'd0, head[14:3], 3'b000};
                end
            end
            if (rr_rdy[3 + tu]) begin
                got <= !got;
                if (!got) begin
                    lo_b <= b0;
                    hi_b <= b1;
                end else begin
                    for (int p = 0; p < 4; p++) begin
                        q_q[3*p      +: 3] <= {mono[7 - p], lo_b[7 - p], lo_b[3 - p]};
                        q_q[3*p + 12 +: 3] <= {mono[3 - p], hi_b[7 - p], hi_b[3 - p]};
                    end
                    rdy_q <= 1'b1;
                    iq_rp <= iq_rp + 3'd1;
                end
            end
            fq_n <= fq_n + {2'd0, (c_req || c_pend) && fq_n < 3'd4 && !gnt_q} -
                           {2'd0, issuing && rr_gnt[3 + tu] && second};
            if (reset) begin
                fq_wp <= '0; fq_rp <= '0; fq_n <= '0; c_pend <= 1'b0; issuing <= 1'b0;
                iq_wp <= '0; iq_rp <= '0; got <= 1'b0;
            end
        end
        assign tf_gnt[tu]       = gnt_q;
        assign tf_rdy[tu]       = rdy_q;
        assign tf_q[tu]         = q_q;
        assign rr_req[3 + tu]   = rr_req_q;
        assign rr_addr[3 + tu]  = rr_a_q;
    end
endgenerate

logic       mix_v;
logic [2:0] mix_pri;
logic [7:0] mix_col;
logic [2:0] mix_pen;
always_comb begin
    logic [3:0] lv;
    logic [2:0] lp [4];
    logic [7:0] lc [4];
    logic [2:0] ln [4];
    lv = {cus4x_1_o.pix1_v && cus4x_1_o.pix1_pen != 3'd7, cus4x_1_o.pix0_v && cus4x_1_o.pix0_pen != 3'd7,
          cus4x_0_o.pix1_v && cus4x_0_o.pix1_pen != 3'd7, cus4x_0_o.pix0_v && cus4x_0_o.pix0_pen != 3'd7};
    lp[0] = cus4x_0_o.pix0_pri; lc[0] = cus4x_0_o.pix0_col; ln[0] = cus4x_0_o.pix0_pen;
    lp[1] = cus4x_0_o.pix1_pri; lc[1] = cus4x_0_o.pix1_col; ln[1] = cus4x_0_o.pix1_pen;
    lp[2] = cus4x_1_o.pix0_pri; lc[2] = cus4x_1_o.pix0_col; ln[2] = cus4x_1_o.pix0_pen;
    lp[3] = cus4x_1_o.pix1_pri; lc[3] = cus4x_1_o.pix1_col; ln[3] = cus4x_1_o.pix1_pen;
    mix_v = 1'b0; mix_pri = 3'd0; mix_col = 8'd0; mix_pen = 3'd0;
    for (int n = 3; n >= 0; n--)
        if (lv[n] && (!mix_v || lp[n] >= mix_pri)) begin
            mix_v = 1'b1; mix_pri = lp[n]; mix_col = lc[n]; mix_pen = ln[n];
        end
end

wire [1:0]  spr_bc = btab[4][1:0];
wire [10:0] spr_el = ({8'd0, spr_0_o.rom_code[10:8]} << (6 + spr_bc)) |
                     ({3'd0, spr_0_o.rom_code[7:0]} & ((11'd64 << spr_bc) - 11'd1));

always_comb begin
    spr_0_i           = '0;
    spr_0_i.rst       = reset;
    spr_0_i.crt_flip  = crt_f;
    spr_0_i.xoffs     = 9'd67;
    spr_0_i.yoffs     = 9'd16;
    spr_0_i.hc        = hc;
    spr_0_i.vc        = vc;
    spr_0_i.ce_pix    = ce_pix;
    spr_0_i.vblank    = vblank;
    spr_0_i.cpu_we    = wr_now && pool_blk == 4'd4;
    spr_0_i.cpu_a     = pool_a[10:0];
    spr_0_i.cpu_d     = acc_wd;
    spr_0_i.ram_q     = pr_o[4].b_q;
    spr_0_i.rom_gnt   = rr_gnt[5];
    spr_0_i.rom_rdy   = rr_rdy[5];
    spr_0_i.rom_q     = rr_q;
    spr_0_i.shadow_en = 1'b0;
    spr_0_i.t_opq     = mix_v;
    spr_0_i.t_pri     = mix_pri;
end
assign rr_req[5]  = spr_0_o.rom_req;
assign rr_addr[5] = IDX_SPR + {5'd0, spr_el, spr_0_o.rom_row[4], spr_0_o.rom_half, spr_0_o.rom_row[3:0], 3'b000};

function automatic logic [7:0] res4(input logic [3:0] v);
    case (v)
        4'd0: return 8'd0;    4'd1: return 8'd14;   4'd2: return 8'd31;   4'd3: return 8'd46;
        4'd4: return 8'd67;   4'd5: return 8'd81;   4'd6: return 8'd98;   4'd7: return 8'd112;
        4'd8: return 8'd143;  4'd9: return 8'd157;  4'd10: return 8'd174; 4'd11: return 8'd188;
        4'd12: return 8'd209; 4'd13: return 8'd224; 4'd14: return 8'd241; default: return 8'd255;
    endcase
endfunction

logic [5:0] ps;
logic       spr_px;
logic [8:0] pal_i;
logic [7:0] rg_q;
always_ff @(posedge clk) begin
    ps <= {ps[4:0], ce_pix};
    if (ps[1]) spr_px <= spr_0_o.pix_sel == 2'd1;
    if (ps[2]) pal_i  <= {spr_px, rom1_d};
    if (ps[3]) rg_q   <= rom1_d;
    if (ps[4]) begin
        rgb_r <= res4(rg_q[3:0]);
        rgb_g <= res4(rg_q[7:4]);
        rgb_b <= res4(rom1_d[3:0]);
    end
end
always_comb begin
    rom1_a = 13'd0;
    if (ps[1])      rom1_a = spr_0_o.pix_sel == 2'd1 ? 13'h0C00 + {2'b00, spr_0_o.pix_pen}
                           : mix_v                    ? 13'h0400 + {2'b00, mix_col, mix_pen}
                                                      : 13'h0400 + {2'b00, backcolor, 3'd7};
    else if (ps[2]) rom1_a = {4'd0, spr_px, rom1_d};
    else if (ps[3]) rom1_a = 13'h0200 + {4'd0, pal_i};
end

localparam logic [24:0] IDX_N2 = 25'h0100000;
logic [12:0] x_cnt;
always_ff @(posedge clk) begin
    if (tick) x_cnt <= x_cnt + 13'd1;
    if (reset) x_cnt <= 13'd0;
end
logic signed [15:0] x_v0, x_v1;
logic [18:0] x_ra;
namcos86_63701x n63701x
(
    .clk(clk), .reset(reset || !has_ext), .tick(tick && x_cnt == 13'h1FFF),
    .wr(x_wr), .a(acc_va[10:9]), .d(acc_wd),
    .rom_req(rr_req[6]), .rom_a(x_ra), .rom_gnt(rr_gnt[6]), .rom_rdy(rr_rdy[6]), .rom_q(rr_q),
    .voice0(x_v0), .voice1(x_v1)
);
assign rr_addr[6] = IDX_N2 + {6'd0, x_ra[18:3], 3'b000};

// one per CPU (inside CUS47 / CUS41, counting VBLANK): a CPU that stops kicking for WD_FRAMES resets the board.
// WD_FRAMES = 180 is a guess (#unverified): the count is inside the customs, not on the schematics.
localparam logic [7:0] WD_FRAMES = 8'd180;
logic [7:0] wd_m, wd_s;
always_ff @(posedge clk) begin
    wdog_rst <= 1'b0;
    if (kick_m) wd_m <= 8'd0; else if (vbl_rise && run) wd_m <= wd_m + 8'd1;
    if (kick_s) wd_s <= 8'd0; else if (vbl_rise && run) wd_s <= wd_s + 8'd1;
    if (wd_m == WD_FRAMES || wd_s == WD_FRAMES) begin
        wdog_rst <= 1'b1;
        wd_m <= 8'd0;
        wd_s <= 8'd0;
    end
    if (reset) begin wd_m <= 8'd0; wd_s <= 8'd0; end
end

logic  [5:0] hsc_cnt;
always_ff @(posedge clk) begin
    if (run || reset) hsc_cnt <= 6'd0;
    else if (hsc_cnt != 6'h3F) hsc_cnt <= hsc_cnt + 6'd1;
end
// gen_mra's hiscore ACCESS_PAUSEPAD (0x80) must exceed this 64-clock settle: hiscore.v does not wait for paused
assign hsc_paused = hsc_cnt == 6'h3F;

logic  [3:0] hsc_blk;
logic [14:0] hsc_pa;
always_comb begin
    hsc_blk = 4'd15;
    hsc_pa  = {2'b00, hsc_a[12:0]};
    case (dec_main(hsc_a, !hsc_we))
        T_VR0:   hsc_blk = 4'd1;
        T_VR1:   hsc_blk = 4'd2;
        T_SH:    hsc_blk = 4'd0;
        T_SPR:   begin hsc_blk = 4'd4; hsc_pa = {4'd0, hsc_a[10:0]}; end
        default: ;
    endcase
end
logic [3:0] hsc_blk_q;
always_ff @(posedge clk) hsc_blk_q <= hsc_blk;
assign hsc_q = hsc_blk_q == 4'd15 ? 8'd0 : pr_o[hsc_blk_q[2:0]].a_q;

always_comb begin
    pr_i = '0;
    for (int b = 0; b < 5; b++) begin
        if (b != 3) begin
            pr_i[b].a_addr = hsc_paused ? {1'b0, hsc_pa} : {1'b0, pool_a};
            pr_i[b].a_d    = hsc_paused ? hsc_d : acc_wd;
            pr_i[b].a_we   = hsc_paused ? hsc_we && {28'd0, hsc_blk} == b : wr_now && {28'd0, pool_blk} == b;
        end
    end
    pr_i[3].a_addr = {4'd0, ma[11:0]};
    pr_i[3].a_d    = hd63701_0_o.dout;
    pr_i[3].a_we   = mslot && mx_cs && mwr && m_ram;
    pr_i[1].b_addr = {3'd0, cus4x_0_o.vram_a};
    pr_i[2].b_addr = {3'd0, cus4x_1_o.vram_a};
    pr_i[4].b_addr = {5'd0, spr_0_o.ram_a};
    pr_i[4].b_d    = spr_0_o.ram_d;
    pr_i[4].b_we   = spr_0_o.ram_we;
end

wire signed [19:0] ym_r20  = $signed({{4{ym2151_0_o.right[15]}}, ym2151_0_o.right});
wire signed [19:0] cus_20  = $signed({{7{cus30_0_o.snd_l[12]}}, cus30_0_o.snd_l});
wire signed [26:0] ym_m    = ym_r20 * $signed(27'sd77);
wire signed [19:0] v0_20   = $signed({{4{x_v0[15]}}, x_v0});
wire signed [19:0] v1_20   = $signed({{4{x_v1[15]}}, x_v1});
wire signed [19:0] mix     = ym_m[26:7] + (cus_20 <<< 4) + v0_20 + v1_20;
wire unused_snd = ^{ym2151_0_o.left, cus30_0_o.snd_r, ym_m[6:0]};

function automatic logic signed [15:0] sat(input logic signed [19:0] x);
    if (x > 20'sd32767)  return 16'sd32767;
    if (x < -20'sd32768) return -16'sd32768;
    return x[15:0];
endfunction

always_ff @(posedge clk) begin
    audio_l <= sat(mix);
    audio_r <= sat(mix);
end

endmodule
