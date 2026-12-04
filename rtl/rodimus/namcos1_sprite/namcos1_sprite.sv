//============================================================================
//
//  namcos1_sprite.sv - Namco System 1 sprite generator: 127 sprites of 4 / 8 / 16 / 32 pixels (4 bpp), shadow sprites,
//  priority against the tile layers, drawn one line ahead of the beam
//  Copyright (C) 2026 Rodimus
//  SPDX-License-Identifier: BSD-3-Clause
//  Based on MAME src/mame/namco/namcos1_sprite.cpp (Manuel Abadia, Nicola Salmoria, Ernesto Corvi, BSD-3-Clause),
//  src/mame/namco/namcos1_v.cpp (Ernesto Corvi, BSD-3-Clause), src/emu/drawgfx.cpp (Nicola Salmoria, Aaron Giles,
//  BSD-3-Clause)
//
//  Sprite RAM (2 KB): entry n (0-126) at 16n; bytes 4-9 are written by the CPU and copied to 10-15 at the start of
//  VBLANK when 0x7F2 was written since the last copy (all 128 entries, 0x7F0 included). The sprite is drawn from 10-15:
//    10  bits 7-6 X size (16, 8, 32, 4), 5 X flip, 4-3 X offset in the 32 x 32 element, 2-0 element bank
//    11  element (low 8 bits)        12  bits 7-1 colour, 0 X bit 8        13  X bits 7-0
//    14  bits 7-5 priority, 4-3 Y offset in the element, 2-1 Y size (16, 8, 32, 4), 0 Y flip        15  Y
//  0x7F4 bit 0 / 0x7F5 = X offset (9 bits), 0x7F7 = Y offset, 0x7F6 bit 0 = screen flip.
//  Position (bitmap coordinates, visible x xoffs.. +287, line yoffs.. +223):
//    sx = byte13 + 256 x X8 + Xoffset, sy = -byte15 - sizey - Yoffset; flipped: sx = -sx - sizex, sy = -sy - sizey and
//    both sprite flips invert; then sy + 1 (one line late). Drawn at x = sx mod 512, line = ((sy + 16) mod 256) - 16,
//    from the element's (Xoffset, Yoffset) corner, sizex x sizey pixels, mirrored inside that window by the flips.
//  crt_flip (latched at the frame start) mirrors the output: the pixel shown at (x, line) of the visible area is the one
//  the unmirrored picture has at (287 - x, 223 - line); the tile pixel given with it must be mirrored the same way.
//  Pixel 15 is transparent. Colour 0x7F with shadow_en: pixels 0-14 shadow the picture below (the board's shadow rule)
//  instead of drawing. Order and priority, as the reference draws them (entries 126 down to 0 over the finished tile
//  picture, each pixel tested against a priority map that starts as the tile pixel's priority, 0 where no tile):
//    a sprite pixel of priority p over a tile pixel of priority t shows only if t <= p; the first sprite pixel at a
//    position (shown or not) closes it to every later sprite pixel; a shadow pixel (if t <= its p) shadows the tile
//    pixel and closes the position to later shadows, not to a later normal sprite.
//  Per pixel that leaves: the first normal sprite pixel (pen, priority) and, before it, whether any shadow pixel came and
//  the highest priority among those. Output: the sprite pen if that pixel exists and t <= its priority, else the shadowed
//  tile pixel if a shadow came with t <= its highest priority, else the tile pixel.
//
//  Engine: 2 line buffers (line parity) of 8 banks (x mod 8), entry = {N, pn, S, smax, pen} = 19 bits. A line starts
//  once its buffer has been shown (line - 2 out of the visible area): clear the buffer, read the offsets, then entries
//  126 down to 0: bytes 14 / 15 (Y test), for a sprite on the line bytes 10-13, then one 8-byte ROM row per 16-pixel
//  element half (32-pixel sprites: two). Rows come back in request order into a queue of QD records; each record is
//  drawn in up to two rounds of 8 pixels (read, then write, all 8 banks at once).
//
//============================================================================

module namcos1_sprite #(parameter int QD = 16)     // ROM rows in flight (power of 2): the ROM path should allow as many reads
(
    input  logic                              clk,
    input  chip_pool_pkg::namcos1_sprite_i_t  i,
    output chip_pool_pkg::namcos1_sprite_o_t  o
);

localparam int QW = $clog2(QD);

function automatic logic [5:0] size_of(input logic [1:0] s);
    case (s)
        2'd0:    size_of = 6'd16;
        2'd1:    size_of = 6'd8;
        2'd2:    size_of = 6'd32;
        default: size_of = 6'd4;
    endcase
endfunction

/////////////////////////////  line buffers  /////////////////////////////

// entry {N, pn[2:0], S, smax[2:0], pen[10:0]}: N = a normal sprite pixel is here (pen / priority pn), S = a shadow pixel
// came before it (smax = its highest priority). Address {line parity, x[8:3]}.
logic [7:0][6:0]  lba_a;                        // render port (read, then write)
logic [7:0]       lba_we;
logic [7:0][18:0] lba_d;
logic [7:0][18:0] lba_q;
logic [6:0]       lbb_a;                        // scanout port
logic [7:0][18:0] lbb_q;

genvar gb;
generate
    for (gb = 0; gb < 8; gb = gb + 1) begin : bank
        logic [18:0] mem [128];
        logic [18:0] qa, qb;
        always_ff @(posedge clk) begin
            if (lba_we[gb]) mem[lba_a[gb]] <= lba_d[gb];
            qa <= mem[lba_a[gb]];
        end
        always_ff @(posedge clk) qb <= mem[lbb_a];
        assign lba_q[gb] = qa;
        assign lbb_q[gb] = qb;
    end
endgenerate

/////////////////////////////  scanout + mix  /////////////////////////////

wire [8:0] xr  = i.hc - i.xoffs;
wire [8:0] lr  = i.vc - i.yoffs;
wire       vis = xr < 9'd288 && lr < 9'd224;

logic      crt_f;                               // crt_flip of this frame
wire [8:0] xm  = crt_f ? 9'd287 - xr : xr;      // picture x shown at this raster x

assign lbb_a = {i.vc[0], xm[8:3]};

logic        so_v;
logic  [2:0] so_b;
logic [18:0] sp;                                // the entry of the pixel on show (from two clocks after its ce_pix)

always_ff @(posedge clk) begin
    so_v <= i.ce_pix && vis;
    so_b <= xm[2:0];
    if (so_v) sp <= lbb_q[so_b];
end

wire [2:0] tpri   = i.t_opq ? i.t_pri : 3'd0;   // priority map: the tile pixel's priority, 0 where none
wire       spr_on = sp[18] && tpri <= sp[17:15];
wire       shd_on = sp[14] && tpri <= sp[13:11];

assign o.pix_sel = spr_on ? 2'd1 : shd_on ? 2'd2 : 2'd0;
assign o.pix_pen = sp[10:0];

/////////////////////////////  record queue  /////////////////////////////

typedef struct packed {
    logic               par;                    // line parity (buffer)
    logic signed [10:0] xs0;                    // x (from xoffs) of row pixel 0
    logic               fl;                     // flipped: row pixel k at xs0 - k (else xs0 + k)
    logic        [3:0]  klo, khi;               // row pixels inside the sprite's window (klo 0 or 8: the first round)
    logic        [6:0]  color;
    logic               shadow;
    logic        [2:0]  pri;
} rec_t;

rec_t        q_rec [QD];
logic [63:0] q_dat [QD];
logic [QW-1:0] q_wp, q_ap, q_rp;
logic [QW:0]   q_n;                             // pushed, not drawn
logic [QW:0]   q_got;                           // answered, not drawn

/////////////////////////////  main state  /////////////////////////////

typedef enum logic [4:0] {
    S_IDLE, S_CLR, S_CX0, S_CX1, S_CX2, S_CX3, S_CX4,
    S_A14, S_A15, S_G14, S_G15, S_A11, S_A12, S_A13, S_G12, S_G13,
    S_RQ0, S_W0, S_RQ1, S_W1, S_NEXT, S_DONE,
    S_CP0, S_CP1, S_CP2, S_CP3
} st_t;

st_t         st;
logic  [8:0] rline;                             // next line to draw (bitmap line)
logic  [8:0] rl;                                // line being drawn
logic  [5:0] clr_a;
logic  [6:0] ent;                               // entry being looked at
logic        x8;
logic  [8:0] s_xo;                              // sprite X offset (0x7F4 bit 0, 0x7F5)
logic  [7:0] s_yo;                              // sprite Y offset (0x7F7)
logic  [7:0] b10, b11, b12, b14;
logic  [4:0] srcy;                              // element line
logic        flip, copy_req, vb_q, vb_pend;
logic  [6:0] cp_e;
logic  [2:0] cp_j;
logic [10:0] ram_a_q;
logic        ram_we_q;
logic  [7:0] ram_d_q;
logic        rom_req_q;
logic [10:0] rom_code_q;
logic  [4:0] rom_row_q;
logic        rom_half_q;
rec_t        r0, r1;                            // the sprite's records (r1: second half of a 32-pixel sprite)
logic        r0_on, r1_on;
logic        q_push;
rec_t        q_in;

assign o.ram_a    = ram_a_q;
assign o.ram_we   = ram_we_q;
assign o.ram_d    = ram_d_q;
assign o.rom_req  = rom_req_q;
assign o.rom_code = rom_code_q;
assign o.rom_row  = rom_row_q;
assign o.rom_half = rom_half_q;
assign o.flip     = flip;

wire [10:0] ebase = {ent, 4'b0000};

// Y test (state S_G15: byte 14 in b14, byte 15 on ram_q)
wire [5:0] szy   = size_of(b14[2:1]);
wire [7:0] yp    = flip ? i.ram_q + s_yo + 8'd17 : 8'd17 - i.ram_q - {2'b00, szy} - s_yo;   // (sy + 16) mod 256
wire [8:0] rl_v  = crt_f ? i.yoffs + i.yoffs + 9'd223 - rl : rl;                        // picture line drawn into rl
wire signed [9:0] rr = $signed({1'b0, rl_v}) + 10'sd16 - $signed({2'b00, yp});          // line - top
wire       on_y  = rr >= 10'sd0 && rr < $signed({4'd0, szy});
wire       fy    = b14[0] ^ flip;
wire [4:0] ty    = {b14[4:3], 3'b000} & ~(szy[4:0] - 5'd1);
wire [4:0] ry    = fy ? szy[4:0] - 5'd1 - rr[4:0] : rr[4:0];

// X (state S_G13: bytes 10-12 in b10-b12, byte 13 on ram_q)
wire [5:0] szx   = size_of(b10[7:6]);
wire [4:0] tx    = {b10[4:3], 3'b000} & ~(szx[4:0] - 5'd1);
wire       fxe   = b10[5] ^ flip;
wire [9:0] sx0   = {2'b00, i.ram_q} + {1'b0, b12[0], 8'd0} + {1'b0, s_xo};
wire [9:0] sx1   = flip ? 10'd0 - sx0 - {4'd0, szx} : sx0;
wire signed [10:0] xsp = $signed({2'b00, sx1[8:0]}) - $signed({2'b00, i.xoffs});          // sprite x from xoffs
wire       wide  = szx[5];                       // 32 pixels: both element halves
wire [3:0] klo_n = wide ? 4'd0 : {tx[3], 3'b000};
wire [3:0] khi_n = wide ? 4'd15 : {tx[3], 3'b000} + szx[3:0] - 4'd1;
wire       h_n   = wide ? 1'b0 : tx[4];          // half of the first (or only) record
wire       shd_n = i.shadow_en && b12[7:1] == 7'h7F;

// x of row pixel 0 of element half h
function automatic logic signed [10:0] xs0_of(input logic hh);
    logic signed [10:0] t16;
    t16 = hh ? 11'sd16 : 11'sd0;
    if (fxe) xs0_of = xsp + $signed({6'd0, tx}) + $signed({5'd0, szx}) - 11'sd1 - t16;
    else     xs0_of = xsp - $signed({6'd0, tx}) + t16;
endfunction

// any of a record's pixels inside 0-287
function automatic logic on_x(input logic signed [10:0] b, input logic fl, input logic [3:0] lo, input logic [3:0] hi);
    logic signed [10:0] xa, xb;
    xa = fl ? b - $signed({7'd0, hi}) : b + $signed({7'd0, lo});
    xb = fl ? b - $signed({7'd0, lo}) : b + $signed({7'd0, hi});
    on_x = xb >= 11'sd0 && xa < 11'sd288;
endfunction

wire signed [10:0] xs0_a = xs0_of(h_n);
wire signed [10:0] xs0_b = xs0_of(1'b1);

// raster: the buffer of line rline is free once line rline - 2 has been shown
wire [9:0] vc2   = {1'b0, i.vc} + 10'd2;
wire       buf_free = vc2 > {1'b0, rline} || (vc2 == {1'b0, rline} && xr >= 9'd288 && i.hc >= i.xoffs);
wire       too_late = i.vc > rline || (i.vc == rline && i.hc >= i.xoffs);
wire       in_frame = rline - i.yoffs < 9'd224;

/////////////////////////////  drawer  /////////////////////////////

typedef enum logic [1:0] { D_IDLE, D_RD, D_WR } dst_t;
dst_t  d_st;
logic  d_r;                                     // round: row pixels 0-7 / 8-15
rec_t  h;
logic [63:0] hd;
assign h  = q_rec[q_rp];
assign hd = q_dat[q_rp];
wire   d_last = d_r || h.khi < 4'd8;            // last round of the head record

// per bank: the row pixel landing there this round, its x and the new entry
logic [7:0][3:0]  bk_k;
logic [7:0][8:0]  bk_x;
logic [7:0]       bk_ok;
logic [7:0][18:0] bk_new;

always_comb begin
    for (int b = 0; b < 8; b++) begin : pix
        logic signed [10:0] xr0, xb;
        logic [2:0]  kk;
        logic [3:0]  k;
        logic [7:0]  byt;
        logic [3:0]  nib;
        logic [18:0] old;
        xr0 = h.fl ? h.xs0 - (d_r ? 11'sd8 : 11'sd0) : h.xs0 + (d_r ? 11'sd8 : 11'sd0);
        kk  = h.fl ? xr0[2:0] - b[2:0] : b[2:0] - xr0[2:0];
        xb  = h.fl ? xr0 - $signed({8'd0, kk}) : xr0 + $signed({8'd0, kk});
        k   = {d_r, kk};
        byt = hd[{k[3:1], 3'b000} +: 8];
        nib = k[0] ? byt[3:0] : byt[7:4];
        old = lba_q[b];
        bk_k[b]  = k;
        bk_x[b]  = xb[8:0];
        bk_ok[b] = k <= h.khi && xb >= 11'sd0 && xb < 11'sd288 && nib != 4'hF && !old[18];
        if (!h.shadow) bk_new[b] = {1'b1, h.pri, old[14:11], h.color, nib};
        else           bk_new[b] = {1'b0, old[17:15], 1'b1, (old[14] && old[13:11] > h.pri) ? old[13:11] : h.pri, old[10:0]};
    end
end

// render port: the clear, or the drawer (read in D_RD, write in D_WR, same address)
always_comb begin
    for (int b = 0; b < 8; b++) begin
        if (st == S_CLR) begin
            lba_a[b]  = {rl[0], clr_a};
            lba_we[b] = 1'b1;
            lba_d[b]  = 19'd0;
        end else begin
            lba_a[b]  = {h.par, bk_x[b][8:3]};
            lba_we[b] = d_st == D_WR && bk_ok[b];
            lba_d[b]  = bk_new[b];
        end
    end
end

wire d_pop = d_st == D_WR && d_last;

always_ff @(posedge clk) begin
    vb_q      <= i.vblank;
    ram_we_q  <= 1'b0;
    rom_req_q <= 1'b0;
    q_push    <= 1'b0;

    case (st)
        S_IDLE: begin
            if (vb_pend && copy_req) begin
                vb_pend  <= 1'b0;
                copy_req <= 1'b0;
                cp_e     <= 7'd0;
                cp_j     <= 3'd0;
                st       <= S_CP0;
            end else if (in_frame && too_late) begin
                rline <= rline + 9'd1;           // late: skip the line
            end else if (in_frame && buf_free) begin
                rl    <= rline;
                clr_a <= 6'd0;
                st    <= S_CLR;
            end
            if (vb_pend && !copy_req) vb_pend <= 1'b0;
        end
        S_CLR: begin
            clr_a <= clr_a + 6'd1;
            if (clr_a == 6'd35) st <= S_CX0;
        end
        S_CX0: begin ram_a_q <= 11'h7F4; st <= S_CX1; end
        S_CX1: begin ram_a_q <= 11'h7F5; st <= S_CX2; end
        S_CX2: begin ram_a_q <= 11'h7F7; x8 <= i.ram_q[0]; st <= S_CX3; end
        S_CX3: begin s_xo <= {x8, i.ram_q}; st <= S_CX4; end
        S_CX4: begin s_yo <= i.ram_q; ent <= 7'd126; st <= S_A14; end
        S_A14: begin ram_a_q <= ebase + 11'd14; st <= S_A15; end
        S_A15: begin ram_a_q <= ebase + 11'd15; st <= S_G14; end
        S_G14: begin b14 <= i.ram_q; st <= S_G15; end
        S_G15: begin
            ram_a_q <= ebase + 11'd10;
            srcy    <= ty + ry;
            st      <= on_y ? S_A11 : S_NEXT;
        end
        S_A11: begin ram_a_q <= ebase + 11'd11; st <= S_A12; end
        S_A12: begin ram_a_q <= ebase + 11'd12; b10 <= i.ram_q; st <= S_A13; end
        S_A13: begin ram_a_q <= ebase + 11'd13; b11 <= i.ram_q; st <= S_G12; end
        S_G12: begin b12 <= i.ram_q; st <= S_G13; end
        S_G13: begin
            r0.par   <= rl[0];   r0.xs0 <= xs0_a; r0.fl <= fxe; r0.klo <= klo_n; r0.khi <= khi_n;
            r0.color <= b12[7:1]; r0.shadow <= shd_n; r0.pri <= b14[7:5];
            r1.par   <= rl[0];   r1.xs0 <= xs0_b; r1.fl <= fxe; r1.klo <= 4'd0;  r1.khi <= 4'd15;
            r1.color <= b12[7:1]; r1.shadow <= shd_n; r1.pri <= b14[7:5];
            r0_on    <= on_x(xs0_a, fxe, klo_n, khi_n);
            r1_on    <= wide && on_x(xs0_b, fxe, 4'd0, 4'd15);
            rom_code_q <= {b10[2:0], b11};
            rom_row_q  <= srcy;
            st       <= S_RQ0;
        end
        S_RQ0: begin
            if (!r0_on) st <= S_RQ1;
            else if (q_n < QD[QW:0] - {{QW{1'b0}}, q_push}) begin
                q_in       <= r0;
                q_push     <= 1'b1;
                rom_req_q  <= 1'b1;
                rom_half_q <= h_n;
                st         <= S_W0;
            end
        end
        S_W0: if (i.rom_gnt) st <= S_RQ1;
        S_RQ1: begin
            if (!r1_on) st <= S_NEXT;
            else if (q_n < QD[QW:0] - {{QW{1'b0}}, q_push}) begin
                q_in       <= r1;
                q_push     <= 1'b1;
                rom_req_q  <= 1'b1;
                rom_half_q <= 1'b1;
                st         <= S_W1;
            end
        end
        S_W1: if (i.rom_gnt) st <= S_NEXT;
        S_NEXT: begin
            ent <= ent - 7'd1;
            st  <= ent == 7'd0 ? S_DONE : S_A14;
        end
        S_DONE: begin
            if (q_n == '0 && !q_push && d_st == D_IDLE) begin
                rline <= rl + 9'd1;
                st    <= S_IDLE;
            end
        end
        // VBLANK copy: bytes 4-9 -> 10-15 of every entry (read, wait, write)
        S_CP0: begin ram_a_q <= {cp_e, 4'b0000} + 11'd4 + {8'd0, cp_j}; st <= S_CP1; end
        S_CP1: st <= S_CP2;
        S_CP2: begin
            ram_a_q  <= {cp_e, 4'b0000} + 11'd10 + {8'd0, cp_j};
            ram_d_q  <= i.ram_q;
            ram_we_q <= 1'b1;
            st       <= S_CP3;
        end
        S_CP3: begin
            if (cp_j == 3'd5) begin
                cp_j <= 3'd0;
                cp_e <= cp_e + 7'd1;
                st   <= cp_e == 7'd127 ? S_IDLE : S_CP0;
            end else begin
                cp_j <= cp_j + 3'd1;
                st   <= S_CP0;
            end
        end
        default: st <= S_IDLE;
    endcase

    // drawer
    case (d_st)
        D_IDLE: if (q_got != '0) begin
            d_r  <= h.klo >= 4'd8;
            d_st <= D_RD;
        end
        D_RD: d_st <= D_WR;
        D_WR: begin
            if (d_last) d_st <= D_IDLE;
            else begin d_r <= 1'b1; d_st <= D_RD; end
        end
        default: d_st <= D_IDLE;
    endcase

    if (i.rom_rdy) begin
        q_dat[q_ap] <= i.rom_q;
        q_ap        <= q_ap + 1'b1;
    end
    if (q_push) begin
        q_rec[q_wp] <= q_in;
        q_wp        <= q_wp + 1'b1;
    end
    if (d_pop) q_rp <= q_rp + 1'b1;
    q_n   <= q_n + {{QW{1'b0}}, q_push} - {{QW{1'b0}}, d_pop};
    q_got <= q_got + {{QW{1'b0}}, i.rom_rdy} - {{QW{1'b0}}, d_pop};

    // CPU writes: copy request, screen flip; VBLANK start
    if (i.vblank && !vb_q) vb_pend <= 1'b1;
    if (i.cpu_we && i.cpu_a == 11'h7F2) copy_req <= 1'b1;
    if (i.cpu_we && i.cpu_a == 11'h7F6) flip <= i.cpu_d[0];

    // frame start
    if (i.ce_pix && i.vc == 9'd0 && i.hc == 9'd0) begin
        rline <= i.yoffs;
        crt_f <= i.crt_flip;
    end

    if (i.rst) begin
        st       <= S_IDLE;
        d_st     <= D_IDLE;
        rline    <= 9'h1FF;
        flip     <= 1'b0;
        crt_f    <= 1'b0;
        copy_req <= 1'b0;
        vb_pend  <= 1'b0;
        q_wp     <= '0;
        q_ap     <= '0;
        q_rp     <= '0;
        q_n      <= '0;
        q_got    <= '0;
    end
end

wire unused_ok = ^{bk_k, xs0_b[10], sx1[9], rr[9:5]};

endmodule
