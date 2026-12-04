//============================================================================
//
//  namco_c123.sv - Namco C123 tilemap generator: 4 scrolling + 2 fixed layers of 8x8 tiles, rendered ahead of the beam
//  Copyright (C) 2026 Rodimus
//  SPDX-License-Identifier: BSD-3-Clause
//  Based on MAME src/mame/namco/namco_c123tmap.cpp (David Haywood, Phil Stroffolino, BSD-3-Clause),
//  src/mame/namco/namcos1_v.cpp (Ernesto Corvi, BSD-3-Clause), src/emu/tilemap.cpp (Aaron Giles, BSD-3-Clause)
//
//  Registers (8-bit form, 32 bytes):
//    0x00-0x0F  layer 0-3 scroll: +0 / +1 = X bits 15-8 / 7-0, +2 / +3 = Y bits 15-8 / 7-0
//    0x10-0x15  layer 0-5: bits 2-0 priority, bit 3 = layer off        0x18-0x1D  layer 0-5: bits 2-0 palette bank
//  VRAM (16-bit words, high byte at the even address): layers 0-2 = 64 x 64 tiles at words 0x0000 / 0x1000 / 0x2000,
//  layer 3 = 64 x 64 at 0x3000 (half3: 64 x 32), layers 4 / 5 = 36 x 28 fixed at 0x4008 / 0x4408 (half3: 0x3808 /
//  0x3C08); tile index = row x width + column.
//  Visible pixel (x 0-287, line 0-223) of a scrolling layer n reads tilemap point
//    X = x + scrollX + 44 + {4, 2, 1, 0}[n] (mod 512),  Y = line + scrollY + 24 (mod 512; half3 layer 3: mod 256);
//  a fixed layer reads (x, line). flip: a scrolling layer reads (~X, ~Y) within the map, a fixed layer
//  (287 - x, 223 - line); the tile's pixels land mirrored. crt_flip (latched at the frame start) mirrors the output on
//  top of that: the pixel shown at (x, line) is the one the unmirrored picture has at (287 - x, 223 - line). A tile pixel is drawn where its mask bit is 1 (mask byte = one tile row, bit 7 =
//  pixel 0); pen = palette bank x 256 + the 8-bit character pixel. Layers are drawn in priority order 0-7, layers of
//  equal priority in index order; a later opaque pixel replaces an earlier one. The result per pixel: opaque flag,
//  priority of the drawn layer, pen.
//
//  Engine: lines are rendered up to NL - 1 lines ahead of the line on screen (the frame starts NL lines before the
//  first visible line) into NL line buffers (8 banks, x mod 8,
//  so a tile's 8 pixels are written in one clock). Each entry carries the frame bit and line it was drawn for: a pixel
//  counts only when that matches the line being shown, so nothing needs clearing. Per tile: two VRAM byte reads, then
//  the tile's 8-byte mask from a cache (one entry per layer and tile column, refilled when the column's tile word
//  changes); a mask row of 0 skips the tile, otherwise its character row is requested (on a cache miss right after the
//  mask, without waiting for it). ROM answers come back in request order and are matched to a queue of QD tile records
//  (at most 2 x QD reads outstanding).
//
//============================================================================

module namco_c123 #(parameter int NL = 4,          // line buffers (power of 2, 2-8)
                    parameter int QD = 16)         // tile records in flight (power of 2): the ROM path should allow as many reads
(
    input  logic                          clk,
    input  chip_pool_pkg::namco_c123_i_t  i,
    output chip_pool_pkg::namco_c123_o_t  o
);

localparam int SW = $clog2(NL);                 // line-buffer slot bits
localparam logic [8:0] NL9 = NL[8:0];

/////////////////////////////  registers  /////////////////////////////

logic [7:0] ctrl [32];
logic [7:0] dout_q;

always_ff @(posedge clk) begin
    if (i.cs && !i.rnw) ctrl[i.addr] <= i.din;
    dout_q <= ctrl[i.addr];
    if (i.rst) for (int k = 0; k < 32; k++) ctrl[k] <= 8'd0;
end

assign o.dout = dout_q;

/////////////////////////////  raster bookkeeping  /////////////////////////////

wire [8:0] xr  = i.hc - i.xoffs;                // x / line of the raster position (valid inside the window)
wire [8:0] lr  = i.vc - i.yoffs;
wire       vis = xr < 9'd288 && lr < 9'd224;

logic       frame;                              // flips at every frame start
logic [8:0] dline;                              // lines fully shown in this frame
logic [8:0] rline;                              // next line to render
logic       crt_f;                              // crt_flip of this frame
wire  [8:0] xm  = crt_f ? 9'd287 - xr : xr;     // picture x shown at this raster x

/////////////////////////////  line buffers  /////////////////////////////

// entry: {frame, line[7:0], pri[2:0], bank[2:0], pixel[7:0]} = 23 bits; address {slot, x[8:3]}
logic [22:0] lb [8][2**(SW+6)];
logic  [7:0]       lb_we;
logic  [SW+5:0]    lb_wa [8];
logic [22:0]       lb_wd [8];
logic  [SW+5:0]    lb_ra;
logic [22:0]       lb_q [8];

always_ff @(posedge clk) begin
    for (int b = 0; b < 8; b++) begin
        if (lb_we[b]) lb[b][lb_wa[b]] <= lb_wd[b];
        lb_q[b] <= lb[b][lb_ra];
    end
end

// scanout: read at a visible ce_pix, compare the tag next clock, output registered (valid two clocks after ce_pix)
logic       so_v;
logic [2:0] so_b;
logic [8:0] so_l;
logic       pix_opq;
logic [2:0] pix_pri;
logic [10:0] pix_pen;

assign lb_ra = {lr[SW-1:0], xm[8:3]};

always_ff @(posedge clk) begin
    so_v <= i.ce_pix && vis;
    so_b <= xm[2:0];
    so_l <= lr;
    if (so_v) begin
        pix_opq <= lb_q[so_b][22] == frame && lb_q[so_b][21:14] == so_l[7:0];
        pix_pri <= lb_q[so_b][13:11];
        pix_pen <= lb_q[so_b][10:0];
    end
end

assign o.pix_opq = pix_opq;
assign o.pix_pri = pix_pri;
assign o.pix_pen = pix_pen;

/////////////////////////////  mask cache  /////////////////////////////

// 256 entries {valid, tag[15:0], mask[63:0]}; index = layer x 40 + tile column slot (0-36)
logic [80:0] mc [256];
logic  [7:0] mc_ra, mc_wa;
logic        mc_we;
logic [80:0] mc_wd, mc_q;

always_ff @(posedge clk) begin
    if (mc_we) mc[mc_wa] <= mc_wd;
    mc_q <= mc[mc_ra];
end

/////////////////////////////  tile record queue (ROM answers in order)  /////////////////////////////

localparam int QW = $clog2(QD);
localparam logic [QW:0] QLIM = QD[QW:0] - 1'b1;
typedef struct packed {
    logic        need_mask;                     // a mask answer comes first
    logic        fl;                            // flipped: tile pixel p lands at xs + 7 - p
    logic  [2:0] fine;                          // tile row
    logic  [7:0] mrow;                          // mask row (filled by the mask answer on a miss)
    logic  [9:0] xs;                            // screen x of tile pixel 0 (signed)
    logic  [2:0] pri;
    logic  [2:0] bank;
    logic  [8:0] line;
    logic        frm;
    logic  [7:0] cidx;
    logic [15:0] code;
} rec_t;

rec_t        q [QD];
logic [QW-1:0] q_wp, q_rp;
logic [QW:0]   q_n;
logic        got_mask;

/////////////////////////////  renderer  /////////////////////////////

typedef enum logic [3:0] { S_CLEAR, S_IDLE, S_SEL, S_LSTART, S_T0, S_T1, S_T2, S_T3, S_DEC, S_REQM, S_WAITM, S_REQC, S_WAITC } st_t;
st_t         st;
logic  [7:0] clr_a;
logic  [3:0] rp;                                // priority being drawn (8 = line done)
logic  [2:0] rl;                                // layer
logic  [5:0] tk;                                // tile slot along the line
logic  [5:0] ntile;
logic [15:0] wbase;                             // VRAM word of (row, column 0)
logic  [5:0] c0;                                // first tile column (scrolling layers)
logic  [2:0] fx, fine;
logic        fl;                            // this line is drawn flipped
logic        fixed_l;
logic [15:0] code;
logic [15:0] word_a;
logic        q_push;
rec_t        q_in;
logic [15:0] vram_a_q;
logic        rom_req_q, rom_mask_q;
logic [15:0] rom_code_q;
logic  [2:0] rom_row_q;

assign o.vram_a   = vram_a_q;
assign o.rom_req  = rom_req_q;
assign o.rom_mask = rom_mask_q;
assign o.rom_code = rom_code_q;
assign o.rom_row  = rom_row_q;

wire [8:0] rl_line = crt_f ? 9'd223 - rline : rline;   // picture line drawn into raster line rline
wire       lay_on  = !ctrl[5'h10 + {2'b00, rl}][3] && ctrl[5'h10 + {2'b00, rl}][2:0] == rp[2:0];

// layer start values
function automatic logic [8:0] adj_of(input logic [2:0] n);
    case (n)
        3'd0: return 9'd48;
        3'd1: return 9'd46;
        3'd2: return 9'd45;
        default: return 9'd44;
    endcase
endfunction

wire [15:0] sxw = {ctrl[{1'b0, rl[1:0], 2'b00}], ctrl[{1'b0, rl[1:0], 2'b01}]};
wire [15:0] syw = {ctrl[{1'b0, rl[1:0], 2'b10}], ctrl[{1'b0, rl[1:0], 2'b11}]};
wire  [8:0] tx0 = i.flip ? ~(sxw[8:0] + adj_of(rl)) : sxw[8:0] + adj_of(rl);   // map X of screen x 0
wire  [8:0] ty0 = i.flip ? ~(syw[8:0] + rl_line + 9'd24) : syw[8:0] + rl_line + 9'd24;
wire        half_l3 = i.half3 && rl == 3'd3;
wire  [5:0] trow = half_l3 ? {1'b0, ty0[7:3]} : ty0[8:3];
wire  [7:0] fline = i.flip ? 8'd223 - rl_line[7:0] : rl_line[7:0];
wire  [4:0] frow = fline[7:3];                  // fixed layers: 0-27
wire [15:0] fbase = rl == 3'd4 ? (i.half3 ? 16'h3808 : 16'h4008) : (i.half3 ? 16'h3C08 : 16'h4408);
wire [15:0] fword = fbase + {6'd0, frow, 5'd0} + {9'd0, frow, 2'd0};   // row x 36 = x 32 + x 4
wire [15:0] sword = {2'b00, rl[1:0], 12'd0} + {4'd0, trow, 6'd0};   // layer n at word n x 0x1000

wire [5:0] col    = fl ? c0 - tk : c0 + tk;
wire [7:0] cidx_w = {rl, 5'd0} + {2'b00, rl, 3'd0} + {2'b00, tk};          // layer x 40 + slot

always_comb begin
    word_a = fixed_l ? wbase + (fl ? {10'd0, 6'd35 - tk} : {10'd0, tk}) : wbase + {10'd0, col};
end

// screen x of the tile's leftmost pixel: flipped, map pixel 7 of the tile is the leftmost
wire signed [9:0] xs_w = fl ? $signed({1'b0, tk, 3'b000}) + $signed({7'd0, fx}) - 10'sd7
                             : $signed({1'b0, tk, 3'b000}) - $signed({7'd0, fx});

always_ff @(posedge clk) begin
    rom_req_q <= 1'b0;
    q_push    <= 1'b0;

    case (st)
        S_CLEAR: begin                          // cache write: the answer block below
            clr_a <= clr_a + 8'd1;
            if (clr_a == 8'hFF) st <= S_IDLE;
        end
        S_IDLE: if (rline < 9'd224 && rline < dline + NL9) begin
            rp <= 4'd0;
            rl <= 3'd0;
            st <= S_SEL;
        end
        S_SEL: begin
            if (rp == 4'd8) begin
                rline <= rline + 9'd1;
                st    <= S_IDLE;
            end else if (lay_on) begin
                st <= S_LSTART;
            end else if (rl == 3'd5) begin
                rl <= 3'd0;
                rp <= rp + 4'd1;
            end else rl <= rl + 3'd1;
        end
        S_LSTART: begin
            fixed_l <= rl[2];
            fl      <= i.flip;
            tk      <= 6'd0;
            if (rl[2]) begin
                wbase <= fword;
                c0    <= 6'd0;
                fx    <= i.flip ? 3'd7 : 3'd0;   // flipped: tile k's map pixel 7 sits at screen x 8k
                fine  <= fline[2:0];
                ntile <= 6'd36;
            end else begin
                wbase <= sword;
                c0    <= tx0[8:3];
                fx    <= tx0[2:0];
                fine  <= ty0[2:0];
                ntile <= 6'd37;
            end
            st <= S_T0;
        end
        S_T0: begin                             // high byte address; cache read
            vram_a_q <= {word_a[14:0], 1'b0};
            mc_ra    <= cidx_w;
            st       <= S_T1;
        end
        S_T1: begin
            vram_a_q <= {word_a[14:0], 1'b1};
            st       <= S_T2;
        end
        S_T2: begin
            code[15:8] <= i.vram_q;
            st         <= S_T3;
        end
        S_T3: begin
            code[7:0] <= i.vram_q;
            st        <= S_DEC;
        end
        S_DEC: begin
            q_in.need_mask <= !(mc_q[80] && mc_q[79:64] == code);
            q_in.fl        <= fl;
            q_in.fine      <= fine;
            q_in.mrow      <= mc_q[{1'b0, fine, 3'b000} +: 8];
            q_in.xs        <= xs_w;
            q_in.pri       <= rp[2:0];
            q_in.bank      <= ctrl[5'h18 + {2'b00, rl}][2:0];
            q_in.line      <= rline;
            q_in.frm       <= frame;
            q_in.cidx      <= cidx_w;
            q_in.code      <= code;
            if (mc_q[80] && mc_q[79:64] == code && mc_q[{1'b0, fine, 3'b000} +: 8] == 8'd0) begin
                // cached and transparent in this row: next tile
                if (tk == ntile - 6'd1) begin
                    if (rl == 3'd5) begin rl <= 3'd0; rp <= rp + 4'd1; end else rl <= rl + 3'd1;
                    st <= S_SEL;
                end else begin
                    tk <= tk + 6'd1;
                    st <= S_T0;
                end
            end else if (q_n < QLIM) begin
                q_push <= 1'b1;
                st     <= (mc_q[80] && mc_q[79:64] == code) ? S_REQC : S_REQM;
            end
            // queue full: stay and decide again
        end
        S_REQM: begin
            rom_req_q  <= 1'b1;
            rom_mask_q <= 1'b1;
            rom_code_q <= code;
            rom_row_q  <= fine;
            st         <= S_WAITM;
        end
        S_WAITM: if (i.rom_gnt) st <= S_REQC;
        S_REQC: begin
            rom_req_q  <= 1'b1;
            rom_mask_q <= 1'b0;
            rom_code_q <= code;
            rom_row_q  <= fine;
            st         <= S_WAITC;
        end
        S_WAITC: if (i.rom_gnt) begin
            if (tk == ntile - 6'd1) begin
                if (rl == 3'd5) begin rl <= 3'd0; rp <= rp + 4'd1; end else rl <= rl + 3'd1;
                st <= S_SEL;
            end else begin
                tk <= tk + 6'd1;
                st <= S_T0;
            end
        end
        default: st <= S_IDLE;
    endcase

    // frame start NL lines before the first visible line: every line, the first ones included, is rendered NL
    // lines ahead of the beam (registers / VRAM written in VBLANK reach the whole frame)
    if (i.ce_pix && i.hc == i.xoffs && lr == 9'd0 - NL9) begin
        frame <= !frame;
        crt_f <= i.crt_flip;
        rline <= 9'd0;
        dline <= 9'd0;
        if (st != S_CLEAR) st <= S_IDLE;
    end else if (i.ce_pix && vis && xr == 9'd287) begin
        dline <= lr + 9'd1;
    end

    if (i.rst) begin
        st    <= S_CLEAR;
        clr_a <= 8'd0;
        frame <= 1'b0;
        crt_f <= 1'b0;
        rline <= 9'd224;                        // nothing to render until the first frame start
        dline <= 9'd0;
    end
end

/////////////////////////////  ROM answers  /////////////////////////////

rec_t h;
assign h = q[q_rp];

always_ff @(posedge clk) begin
    logic pop;
    pop   = 1'b0;
    lb_we <= 8'd0;
    mc_we <= 1'b0;
    if (st == S_CLEAR) begin
        mc_we <= 1'b1;
        mc_wa <= clr_a;
        mc_wd <= 81'd0;
    end

    if (i.rom_rdy) begin
        if (h.need_mask && !got_mask) begin
            if (st != S_CLEAR) begin
                mc_wa <= h.cidx;
                mc_wd <= {1'b1, h.code, i.rom_q};
                mc_we <= 1'b1;
            end
            q[q_rp].mrow <= i.rom_q[{h.fine, 3'b000} +: 8];
            got_mask   <= 1'b1;
        end else begin
            for (int b = 0; b < 8; b++) begin : wr_bank
                logic [2:0] kp;                 // screen offset in the tile of bank b
                logic [2:0] tp;                 // tile pixel shown there
                logic signed [9:0] x;
                kp = b[2:0] - h.xs[2:0];
                tp = h.fl ? 3'd7 - kp : kp;
                x = h.xs + $signed({7'd0, kp});
                lb_wa[b] <= {h.line[SW-1:0], x[8:3]};
                lb_wd[b] <= {h.frm, h.line[7:0], h.pri, h.bank, i.rom_q[{tp, 3'b000} +: 8]};
                lb_we[b] <= x >= 10'sd0 && x < 10'sd288 && h.mrow[3'd7 - tp] && h.frm == frame && h.line >= dline;
            end
            got_mask <= 1'b0;
            pop       = 1'b1;
        end
    end

    if (q_push) begin
        q[q_wp] <= q_in;
        q_wp    <= q_wp + 1'b1;
    end
    if (pop) q_rp <= q_rp + 1'b1;
    q_n <= q_n + {{QW{1'b0}}, q_push} - {{QW{1'b0}}, pop};

    if (i.rst) begin
        q_wp     <= '0;
        q_rp     <= '0;
        q_n      <= '0;
        got_mask <= 1'b0;
    end
end

// scroll bits above 8 wrap away (512-pixel maps)
wire unused_ok = ^{so_l[8], word_a[15], sxw[15:9], syw[15:9]};

endmodule
