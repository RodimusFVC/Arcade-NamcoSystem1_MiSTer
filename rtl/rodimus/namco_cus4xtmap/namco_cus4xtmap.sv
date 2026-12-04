//============================================================================
//
//  namco_cus4xtmap.sv - Namco CUS42 + CUS43 tilemap pair: 2 scrolling layers of 8x8 tiles, rendered ahead of the beam
//  Copyright (C) 2026 Rodimus
//  SPDX-License-Identifier: BSD-3-Clause
//  Based on MAME src/mame/namco/namco_cus4xtmap.cpp (Manuel Abadia, Nicola Salmoria, BSD-3-Clause),
//  src/mame/namco/namcos86_v.cpp (Nicola Salmoria, BSD-3-Clause), src/emu/tilemap.cpp (Aaron Giles, BSD-3-Clause)
//
//  Registers (write only): addr[2] = layer, addr[1:0] = 0: X scroll bits 15-8 (bits 11-9 = the layer's priority),
//  1: X scroll bits 7-0, 2: Y scroll.
//  VRAM (8 KB): layer n = 64 x 32 tiles at byte n x 0x1000, tile index = row x 64 + column, 2 bytes per tile: code
//  bits 7-0, then the attribute (colour; bits 1-0 = code bits 9-8).
//  Visible pixel (x 0-287, line 0-223) of layer n reads map point
//    X = x + scrollX + sx - 2n (mod 512),  Y = line + scrollY + sy (mod 256)
//  with sx / sy = sx_n / sy_n, or when flipped (~X, ~Y) with sx_f / sy_f: the tile's pixels land mirrored. crt_flip
//  (latched at the frame start) mirrors the output on top of that: the pixel shown at (x, line) is the one the
//  unmirrored picture has at (287 - x, 223 - line). Every pixel is kept (pen 7 included); per layer and pixel the
//  output is {rendered, priority = X scroll bits 11-9, colour = attribute, pen}.
//
//  Engine: lines are rendered up to NL - 1 lines ahead of the line on screen (the frame starts NL lines before the
//  first visible line) into NL line buffers per layer (8 banks, x mod 8, so a tile's 8 pixels are written in one
//  clock). Each entry carries the frame bit and line it was drawn for: a pixel counts only when that matches the line
//  being shown, so nothing needs clearing. Per tile: two VRAM byte reads, then its pen row is requested. ROM answers
//  come back in request order and are matched to a queue of QD tile records.
//
//============================================================================

module namco_cus4xtmap #(parameter int NL = 4,     // line buffers per layer (power of 2, 2-8)
                         parameter int QD = 16)    // tile records in flight (power of 2): the ROM path should allow as many reads
(
    input  logic                              clk,
    input  chip_pool_pkg::namco_cus4xtmap_i_t i,
    output chip_pool_pkg::namco_cus4xtmap_o_t o
);

localparam int SW = $clog2(NL);                 // line-buffer slot bits
localparam logic [8:0] NL9 = NL[8:0];

/////////////////////////////  registers  /////////////////////////////

logic [7:0] xh [2];                             // X scroll high (priority, bit 8)
logic [7:0] xl [2];                             // X scroll low
logic [7:0] yr [2];                             // Y scroll

always_ff @(posedge clk) begin
    if (i.cs) begin
        case (i.addr[1:0])
            2'd0:    xh[i.addr[2]] <= i.din;
            2'd1:    xl[i.addr[2]] <= i.din;
            2'd2:    yr[i.addr[2]] <= i.din;
            default: ;
        endcase
    end
    if (i.rst) begin
        for (int k = 0; k < 2; k++) begin
            xh[k] <= 8'd0;
            xl[k] <= 8'd0;
            yr[k] <= 8'd0;
        end
    end
end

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

// entry: {frame, line[7:0], pri[2:0], colour[7:0], pen[2:0]} = 23 bits; address {slot, x[8:3]}; one set per layer
logic [22:0] lb0 [8][2**(SW+6)];
logic [22:0] lb1 [8][2**(SW+6)];
logic  [7:0]       lb_we0, lb_we1;
logic  [SW+5:0]    lb_wa [8];
logic [22:0]       lb_wd [8];
logic  [SW+5:0]    lb_ra;
logic [22:0]       lb_q0 [8];
logic [22:0]       lb_q1 [8];

always_ff @(posedge clk) begin
    for (int b = 0; b < 8; b++) begin
        if (lb_we0[b]) lb0[b][lb_wa[b]] <= lb_wd[b];
        lb_q0[b] <= lb0[b][lb_ra];
    end
end

always_ff @(posedge clk) begin
    for (int b = 0; b < 8; b++) begin
        if (lb_we1[b]) lb1[b][lb_wa[b]] <= lb_wd[b];
        lb_q1[b] <= lb1[b][lb_ra];
    end
end

// scanout: read at a visible ce_pix, compare the tag next clock, output registered (valid two clocks after ce_pix)
logic       so_v;
logic [2:0] so_b;
logic [8:0] so_l;
logic       p0_v, p1_v;
logic [2:0] p0_pri, p1_pri, p0_pen, p1_pen;
logic [7:0] p0_col, p1_col;

assign lb_ra = {lr[SW-1:0], xm[8:3]};

always_ff @(posedge clk) begin
    so_v <= i.ce_pix && vis;
    so_b <= xm[2:0];
    so_l <= lr;
    if (so_v) begin
        p0_v   <= lb_q0[so_b][22] == frame && lb_q0[so_b][21:14] == so_l[7:0];
        p0_pri <= lb_q0[so_b][13:11];
        p0_col <= lb_q0[so_b][10:3];
        p0_pen <= lb_q0[so_b][2:0];
        p1_v   <= lb_q1[so_b][22] == frame && lb_q1[so_b][21:14] == so_l[7:0];
        p1_pri <= lb_q1[so_b][13:11];
        p1_col <= lb_q1[so_b][10:3];
        p1_pen <= lb_q1[so_b][2:0];
    end
end

assign o.pix0_v   = p0_v;
assign o.pix0_pri = p0_pri;
assign o.pix0_col = p0_col;
assign o.pix0_pen = p0_pen;
assign o.pix1_v   = p1_v;
assign o.pix1_pri = p1_pri;
assign o.pix1_col = p1_col;
assign o.pix1_pen = p1_pen;

/////////////////////////////  tile record queue (ROM answers in order)  /////////////////////////////

localparam int QW = $clog2(QD);
localparam logic [QW:0] QLIM = QD[QW:0] - 1'b1;
typedef struct packed {
    logic        fl;                            // flipped: tile pixel p lands at xs + 7 - p
    logic  [9:0] xs;                            // screen x of tile pixel 0 (signed)
    logic        layer;
    logic  [2:0] pri;
    logic  [7:0] col;
    logic  [8:0] line;
    logic        frm;
} rec_t;

rec_t          q [QD];
logic [QW-1:0] q_wp, q_rp;
logic [QW:0]   q_n;

/////////////////////////////  renderer  /////////////////////////////

typedef enum logic [3:0] { S_IDLE, S_LSTART, S_T0, S_T1, S_T2, S_T3, S_DEC, S_REQ, S_WAIT } st_t;
st_t         st;
logic        rl;                                // layer
logic  [5:0] tk;                                // tile slot along the line (0-36)
logic  [4:0] trow;
logic  [5:0] c0;                                // first tile column
logic  [2:0] fx, fine;
logic        fl;                                // this line is drawn flipped
logic  [2:0] lpri;
logic  [7:0] lo, attr;
logic        q_push;
rec_t        q_in;
logic [12:0] vram_a_q;
logic        rom_req_q, rom_layer_q;
logic  [9:0] rom_code_q;
logic  [2:0] rom_row_q;

assign o.vram_a    = vram_a_q;
assign o.rom_req   = rom_req_q;
assign o.rom_layer = rom_layer_q;
assign o.rom_code  = rom_code_q;
assign o.rom_row   = rom_row_q;

wire [8:0] rl_line = crt_f ? 9'd223 - rline : rline;   // picture line drawn into raster line rline

// map X / Y of visible pixel 0 / this line for layer rl
wire [15:0] sxw  = {xh[rl], xl[rl]};
wire  [8:0] xadd = (i.flip ? i.sx_f : i.sx_n) - (rl ? 9'd2 : 9'd0);
wire  [8:0] xsum = sxw[8:0] + xadd;
wire  [8:0] tx0  = i.flip ? ~xsum : xsum;
wire  [7:0] ysum = yr[rl] + rl_line[7:0] + (i.flip ? i.sy_f : i.sy_n);
wire  [7:0] ty0  = i.flip ? ~ysum : ysum;

wire [5:0] col = fl ? c0 - tk : c0 + tk;

// screen x of the tile's leftmost pixel: flipped, map pixel 7 of the tile is the leftmost
wire signed [9:0] xs_w = fl ? $signed({1'b0, tk, 3'b000}) + $signed({7'd0, fx}) - 10'sd7
                             : $signed({1'b0, tk, 3'b000}) - $signed({7'd0, fx});

always_ff @(posedge clk) begin
    rom_req_q <= 1'b0;
    q_push    <= 1'b0;

    case (st)
        S_IDLE: if (rline < 9'd224 && rline < dline + NL9) begin
            rl <= 1'b0;
            st <= S_LSTART;
        end
        S_LSTART: begin
            fl   <= i.flip;
            tk   <= 6'd0;
            c0   <= tx0[8:3];
            fx   <= tx0[2:0];
            trow <= ty0[7:3];
            fine <= ty0[2:0];
            lpri <= xh[rl][3:1];
            st   <= S_T0;
        end
        S_T0: begin                             // code byte address
            vram_a_q <= {rl, trow, col, 1'b0};
            st       <= S_T1;
        end
        S_T1: begin                             // attribute byte address
            vram_a_q <= {rl, trow, col, 1'b1};
            st       <= S_T2;
        end
        S_T2: begin
            lo <= i.vram_q;
            st <= S_T3;
        end
        S_T3: begin
            attr <= i.vram_q;
            st   <= S_DEC;
        end
        S_DEC: begin
            q_in.fl    <= fl;
            q_in.xs    <= xs_w;
            q_in.layer <= rl;
            q_in.pri   <= lpri;
            q_in.col   <= attr;
            q_in.line  <= rline;
            q_in.frm   <= frame;
            if (q_n < QLIM) begin
                q_push <= 1'b1;
                st     <= S_REQ;
            end
            // queue full: stay and decide again
        end
        S_REQ: begin
            rom_req_q   <= 1'b1;
            rom_layer_q <= rl;
            rom_code_q  <= {attr[1:0], lo};
            rom_row_q   <= fine;
            st          <= S_WAIT;
        end
        S_WAIT: if (i.rom_gnt) begin
            if (tk == 6'd36) begin
                if (rl) begin
                    rline <= rline + 9'd1;
                    st    <= S_IDLE;
                end else begin
                    rl <= 1'b1;
                    st <= S_LSTART;
                end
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
        st    <= S_IDLE;
    end else if (i.ce_pix && vis && xr == 9'd287) begin
        dline <= lr + 9'd1;
    end

    if (i.rst) begin
        st    <= S_IDLE;
        frame <= 1'b0;
        crt_f <= 1'b0;
        rline <= 9'd224;                        // nothing to render until the first frame start
        dline <= 9'd0;
    end
end

/////////////////////////////  ROM answers  /////////////////////////////

function automatic logic [2:0] pen_of(input logic [23:0] r, input logic [2:0] p);
    case (p)
        3'd0:    return r[2:0];
        3'd1:    return r[5:3];
        3'd2:    return r[8:6];
        3'd3:    return r[11:9];
        3'd4:    return r[14:12];
        3'd5:    return r[17:15];
        3'd6:    return r[20:18];
        default: return r[23:21];
    endcase
endfunction

rec_t h;
assign h = q[q_rp];

always_ff @(posedge clk) begin
    logic pop;
    pop    = 1'b0;
    lb_we0 <= 8'd0;
    lb_we1 <= 8'd0;

    if (i.rom_rdy) begin
        for (int b = 0; b < 8; b++) begin : wr_bank
            logic [2:0] kp;                     // screen offset in the tile of bank b
            logic [2:0] tp;                     // tile pixel shown there
            logic signed [9:0] x;
            logic we;
            kp = b[2:0] - h.xs[2:0];
            tp = h.fl ? 3'd7 - kp : kp;
            x  = h.xs + $signed({7'd0, kp});
            we = x >= 10'sd0 && x < 10'sd288 && h.frm == frame && h.line >= dline;
            lb_wa[b]  <= {h.line[SW-1:0], x[8:3]};
            lb_wd[b]  <= {h.frm, h.line[7:0], h.pri, h.col, pen_of(i.rom_q, tp)};
            lb_we0[b] <= we && !h.layer;
            lb_we1[b] <= we && h.layer;
        end
        pop = 1'b1;
    end

    if (q_push) begin
        q[q_wp] <= q_in;
        q_wp    <= q_wp + 1'b1;
    end
    if (pop) q_rp <= q_rp + 1'b1;
    q_n <= q_n + {{QW{1'b0}}, q_push} - {{QW{1'b0}}, pop};

    if (i.rst) begin
        q_wp <= '0;
        q_rp <= '0;
        q_n  <= '0;
    end
end

// scroll bits above 8 wrap away (512-pixel maps); X scroll high bits 7-4 unused
wire unused_ok = ^{so_l[8], sxw[15:9], rl_line[8]};

endmodule
