//  Copyright (C) 2026 Rodimus

module namcosystem1_dispatcher
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    input  logic  [7:0] variant,
    input  logic  [7:0] core_byte,
    input  logic  [7:0] game_flags2,
    output logic        ce_pix,

    input  logic [63:0] in_ports,
    input  logic [15:0] dial,
    output logic        dial_game,
    input  logic [31:0] trig,

    input  logic [24:0] ioctl_addr,
    input  logic  [7:0] ioctl_dout,
    input  logic        ioctl_wr0,

    output logic        row_req,
    output logic [24:0] row_addr,
    input  logic [63:0] row_q,
    input  logic        row_rdy,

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

    input  logic        ioctl_wr4,
    input  logic [10:0] nv_addr,
    output logic  [7:0] nv_q,

    input  logic [22:0] hs_a,
    input  logic  [7:0] hs_d,
    input  logic        hs_we,
    output logic  [7:0] hs_q,
    output logic        hs_paused
);

wire is_tc   = variant == 8'd0;
wire is_ns1  = variant == 8'd1;
wire is_ns86 = variant == 8'd2;
wire rot180  = game_flags2[0];

/////////////////////////////  Shared CPU / sound chip pool  /////////////////////////////

//   m6809_0   MC6809E main CPU       users: namcos1 main (1.536 MHz), namcos86 cpu1
//   m6809_1   MC6809E sub CPU        users: namcos1 sub, namcos86 cpu2
//   m6809_2   MC6809E sound CPU      users: namcos1 audiocpu
//   hd63701_0  HD63701V0 MCU          users: namcos1 MCU (6.144 MHz, coin / DIPs / DACs / NVRAM), namcos86 MCU (sound)
//   cus30_0    Namco CUS30 WSG        users: namcos1 (12 kHz stereo), namcos86 (24 kHz mono)
//   ym2151_0   YM2151 3.579545 MHz    users: namcos1 (stereo), namcos86 (right channel only)
//   c116_0     Namco CUS116 palette   users: namcos1 (palette RAMs = RAM pool blocks 3 / 4 / 5, mapped by the board)
//   c123_0     Namco C123 tilemaps    users: namcos1 (VRAM = RAM pool block 2 port B, characters / mask = DDR3)
//   spr_0      Namco S1 sprites       users: namcos1 (sprite RAM = RAM pool block 8 port B, elements = DDR3),
//                                            namcos86 (sprite RAM = block 4 port B)
//   cus4x_0/1  Namco CUS42 + CUS43    users: namcos86 x 2 (VRAM = RAM pool blocks 1 / 2 port B, tiles = DDR3)
//   63701X PCM (namcos86 genpeitd / rthunder / wndrmomo): board logic, rtl/boards/namcos86/namcos86_63701x.sv

chip_pool_pkg::m6809_i_t  m6809_0_i, m6809_1_i, m6809_2_i;
chip_pool_pkg::m6809_o_t  m6809_0_o, m6809_1_o, m6809_2_o;
chip_pool_pkg::m680x_i_t hd63701_0_i;
chip_pool_pkg::m680x_o_t hd63701_0_o;
chip_pool_pkg::namco_cus30_i_t cus30_0_i;
chip_pool_pkg::namco_cus30_o_t cus30_0_o;
chip_pool_pkg::ym2151_i_t  ym2151_0_i;
chip_pool_pkg::ym2151_o_t  ym2151_0_o;
chip_pool_pkg::namco_c116_i_t c116_0_i;
chip_pool_pkg::namco_c116_o_t c116_0_o;
chip_pool_pkg::namco_c123_i_t c123_0_i;
chip_pool_pkg::namco_c123_o_t c123_0_o;
chip_pool_pkg::namcos1_sprite_i_t spr_0_i;
chip_pool_pkg::namcos1_sprite_o_t spr_0_o;
chip_pool_pkg::namco_cus4xtmap_i_t cus4x_0_i, cus4x_1_i;
chip_pool_pkg::namco_cus4xtmap_o_t cus4x_0_o, cus4x_1_o;

localparam int MCU_ROMW = 12;
logic [MCU_ROMW-1:0] mcu_rom_a;
logic  [7:0] rom0_d;

chip_pool_pkg::m6809_i_t m6809_i [3];
chip_pool_pkg::m6809_o_t m6809_o [3];
assign m6809_i[0] = m6809_0_i;  assign m6809_i[1] = m6809_1_i;  assign m6809_i[2] = m6809_2_i;
assign m6809_0_o = m6809_o[0];  assign m6809_1_o = m6809_o[1];  assign m6809_2_o = m6809_o[2];
genvar gc;
generate
    for (gc = 0; gc < 3; gc = gc + 1) begin : g_m6809
        m6809sv #(.MODEL("MC6809E")) m6809
        (
            .clk(clk), .cen4(1'b0), .e_in(m6809_i[gc].e), .q_in(m6809_i[gc].q), .reset_n(m6809_i[gc].reset_n),
            .halt_n(m6809_i[gc].halt_n), .nmi_n(m6809_i[gc].nmi_n), .firq_n(m6809_i[gc].firq_n), .irq_n(m6809_i[gc].irq_n),
            .mrdy(1'b1), .dmabreq_n(1'b1), .tsc(1'b0), .d(m6809_i[gc].d),
            .a(m6809_o[gc].a), .dout(m6809_o[gc].dout), .rw(m6809_o[gc].rw), .ba(m6809_o[gc].ba), .bs(m6809_o[gc].bs),
            .e(m6809_o[gc].e), .q(m6809_o[gc].q), .lic(m6809_o[gc].lic), .avma(m6809_o[gc].avma),
            .busy(m6809_o[gc].busy), .drive(m6809_o[gc].drive)
        );
    end
endgenerate

logic  [7:0] mcu_dout_raw;
logic [13:0] mcu_rom_a14;
assign mcu_rom_a = mcu_rom_a14[MCU_ROMW-1:0];
m6800sv #(.MODEL("HD63701V0")) hd63701_0
(
    .clk(clk), .cen4(hd63701_0_i.cen4), .reset_n(hd63701_0_i.reset_n), .halt_n(hd63701_0_i.halt_n), .mr(hd63701_0_i.mr),
    .re(hd63701_0_i.re), .irq_n(hd63701_0_i.irq_n), .nmi_n(hd63701_0_i.nmi_n), .d(hd63701_0_i.d),
    .a(hd63701_0_o.a), .dout(mcu_dout_raw), .rw(hd63701_0_o.rw), .vma(hd63701_0_o.vma), .ba(hd63701_0_o.ba),
    .e(hd63701_0_o.e), .q(hd63701_0_o.q), .x_cs(hd63701_0_o.x_cs), .rom_a(mcu_rom_a14), .rom_d(rom0_d),
    .p1_in(hd63701_0_i.p1_in), .p2_in(hd63701_0_i.p2_in[4:0]), .p3_in(hd63701_0_i.p3_in), .p4_in(hd63701_0_i.p4_in),
    .is3_n(hd63701_0_i.is3_n), .p1_out(hd63701_0_o.p1_out), .p1_ddr(hd63701_0_o.p1_ddr),
    .p2_out(hd63701_0_o.p2_out[4:0]), .p2_ddr(hd63701_0_o.p2_ddr[4:0]), .p3_out(hd63701_0_o.p3_out),
    .p3_ddr(hd63701_0_o.p3_ddr), .p4_out(hd63701_0_o.p4_out), .p4_ddr(hd63701_0_o.p4_ddr), .os3_n(hd63701_0_o.os3_n),
    .mode()
);
assign hd63701_0_o.dout = (hd63701_0_o.a == 16'hC000) ? 8'hA6 : mcu_dout_raw;
assign hd63701_0_o.rom_a = mcu_rom_a14;
assign hd63701_0_o.p2_out[7:5] = 3'b000;  assign hd63701_0_o.p2_ddr[7:5] = 3'b000;
assign hd63701_0_o.p5_out = 8'h00;  assign hd63701_0_o.p6_out = 8'h00;  assign hd63701_0_o.p7_out = 8'h00;
assign hd63701_0_o.p5_ddr = 8'h00;  assign hd63701_0_o.p6_ddr = 8'h00;  assign hd63701_0_o.p7_ddr = 8'h00;

namco_cus30 cus30_0 (.clk(clk), .i(cus30_0_i), .o(cus30_0_o));

namco_c116 c116_0
(
    .clk(clk), .rst(c116_0_i.rst),
    .wr(c116_0_i.wr), .a(c116_0_i.a), .din(c116_0_i.din), .dout(c116_0_o.dout),
    .cpu_ram_a(c116_0_o.cpu_ram_a), .cpu_ram_d(c116_0_o.cpu_ram_d), .cpu_ram_we(c116_0_o.cpu_ram_we),
    .cpu_ram_q_r(c116_0_i.cpu_ram_q_r), .cpu_ram_q_g(c116_0_i.cpu_ram_q_g), .cpu_ram_q_b(c116_0_i.cpu_ram_q_b),
    .pix_a(c116_0_i.pix_a), .x(c116_0_i.x), .y(c116_0_i.y), .pix_ram_a(c116_0_o.pix_ram_a),
    .pix_q_r(c116_0_i.pix_q_r), .pix_q_g(c116_0_i.pix_q_g), .pix_q_b(c116_0_i.pix_q_b),
    .r(c116_0_o.r), .g(c116_0_o.g), .b(c116_0_o.b), .irq_line(c116_0_o.irq_line)
);

namco_c123 c123_0 (.clk(clk), .i(c123_0_i), .o(c123_0_o));
namcos1_sprite spr_0 (.clk(clk), .i(spr_0_i), .o(spr_0_o));
namco_cus4xtmap cus4x_0 (.clk(clk), .i(cus4x_0_i), .o(cus4x_0_o));
namco_cus4xtmap cus4x_1 (.clk(clk), .i(cus4x_1_i), .o(cus4x_1_o));

ym2151sv_fleet ym2151_0 (.clk(clk), .i(ym2151_0_i), .o(ym2151_0_o));

/////////////////////////////  Shared ROM blocks  /////////////////////////////

//   rom0  index 0 0x000000  4K    mcu: HD63701 internal ROM (both boards); test card pattern
//   rom1  index 0 0x002000  8K    proms: namcos86 palette / colour tables / tile decoder
//   everything else (gen_mra.py ROM_OFFCHIP; C123 characters + mask, sprites, programs, voice): DDR3 through the top
//   level's ddr_rom, read by the boards' rom_rows clients

localparam int ROM0_AW = 12;
localparam int ROM1_AW = 13;

logic [ROM0_AW-1:0] tc_rom_a, rom0_a;
logic [ROM1_AW-1:0] ns86_rom1_a, rom1_a;
logic  [7:0] rom1_d;

assign rom0_a = is_tc ? tc_rom_a : mcu_rom_a;
assign rom1_a = is_ns86 ? ns86_rom1_a : '0;

dpram_dc #(.widthad_a(ROM0_AW)) rom0
(
    .clock_a(clk), .address_a(ioctl_addr[ROM0_AW-1:0]), .data_a(ioctl_dout), .wren_a(ioctl_wr0 && ioctl_addr[24:ROM0_AW] == '0),
    .q_a(),
    .clock_b(clk), .address_b(rom0_a), .data_b(8'd0), .wren_b(1'b0),
    .q_b(rom0_d)
);

dpram_dc #(.widthad_a(ROM1_AW)) rom1
(
    .clock_a(clk), .address_a(ioctl_addr[ROM1_AW-1:0]), .data_a(ioctl_dout), .wren_a(ioctl_wr0 && ioctl_addr[24:ROM1_AW] == 12'd1),
    .q_a(),
    .clock_b(clk), .address_b(rom1_a), .data_b(8'd0), .wren_b(1'b0),
    .q_b(rom1_d)
);

/////////////////////////////  Shared RAM pool  /////////////////////////////

//   block   size  namcos1                               namcos86                         test card
//   0       8K    NVRAM 2K (MCU 0xC800; B = NVRAM save)  shared RAM 6K                    2K
//   1       32K   main RAM 32K (0x300000)                tile VRAM 0 8K (CUS42 #0)        -
//   2       32K   C123 video RAM 32K                     tile VRAM 1 8K (CUS42 #1)        -
//   3       8K    C116 palette R 8K                      MCU RAM 3K (0x1400)              -
//   4       8K    C116 palette G 8K                      sprite RAM 2K                    -
//   5       8K    C116 palette B 8K                      -                                -
//   6       8K    sound RAM 8K (0x8000)                  -                                -
//   7       2K    scratchpad 2K (0x2FC000)               -                                -
//   8       2K    sprite RAM 2K (0x2FC800)               -                                -
//   9       2K    tri-port RAM 2K (main / sub / sound / MCU, arbitrated in the board)  -  -
//   all 8 bits wide; no private board RAM (chip-internal RAM: CUS30 1K, HD63701 128 bytes, sprite line buffers, inside
//   the chip models); hiscore = the boards' port A while paused
localparam int RAM_BLOCKS = 10;

ram_pool_pkg::pram_i_t [0:0]            tc_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] tc_pool_i, ns1_pr_i, ns86_pr_i, pool_i;
ram_pool_pkg::pram_o_t [RAM_BLOCKS-1:0] pool_o;

always_comb begin
    tc_pool_i    = '0;
    tc_pool_i[0] = tc_pr_i[0];
end

assign pool_i = is_tc ? tc_pool_i : is_ns1 ? ns1_pr_i : is_ns86 ? ns86_pr_i : '0;

//   1. index 0: bytes 0x1000-0x17FF (the set's default "nvram" region, mmaze / mmaze2; zeros for every other set = the
//      blank battery RAM) are written into block 0 bytes 0x000-0x7FF. Index 0 comes before index 1 sets the variant, so this
//      does not depend on the board.
//   2. index 4 (namcos1 save file: bytes 0x000-0x7FF NVRAM, then the hiscore ranges for hiscore.v): its NVRAM bytes
//      are written over it. MiSTer sends index 4 after the ROMs, so a saved image always wins over the ROM set's default.
//   3. otherwise: nvram.v reads the block back (nv_addr) for the save when the OSD opens.
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] pool_m;
wire nv_dl = ioctl_wr0 && ioctl_addr[24:11] == 14'd2;    // not variant-gated: index 1 (variant) downloads after index 0
wire nv_wr4 = is_ns1 && ioctl_wr4 && ioctl_addr[24:11] == 14'd0;
always_comb begin
    pool_m           = pool_i;
    pool_m[0].b_addr = (nv_dl || nv_wr4) ? {5'd0, ioctl_addr[10:0]} : {5'd0, nv_addr};
    pool_m[0].b_d    = ioctl_dout;
    pool_m[0].b_we   = nv_dl || nv_wr4;
end
assign nv_q = pool_o[0].b_q;

function automatic int ram_aw(input int n);
    case (n)
        0:                ram_aw = 13;
        1, 2:             ram_aw = 15;
        3, 4, 5, 6:       ram_aw = 13;
        default:          ram_aw = 11;   // 7, 8, 9
    endcase
endfunction

genvar pn;
generate
    for (pn = 0; pn < RAM_BLOCKS; pn = pn + 1) begin : rpool
        localparam int AW = ram_aw(pn);
        dpram_dc #(.widthad_a(AW)) ram
        (
            .clock_a(clk), .address_a(pool_m[pn].a_addr[AW-1:0]), .data_a(pool_m[pn].a_d), .wren_a(pool_m[pn].a_we),
            .q_a(pool_o[pn].a_q),
            .clock_b(clk), .address_b(pool_m[pn].b_addr[AW-1:0]), .data_b(pool_m[pn].b_d), .wren_b(pool_m[pn].b_we),
            .q_b(pool_o[pn].b_q)
        );
    end
endgenerate

/////////////////////////////  Boards  /////////////////////////////

chip_pool_pkg::m6809_i_t  ns1_m6809_0_i, ns1_m6809_1_i, ns1_m6809_2_i;
chip_pool_pkg::m680x_i_t ns1_hd63701_0_i;
chip_pool_pkg::namco_cus30_i_t ns1_cus30_0_i;
chip_pool_pkg::ym2151_i_t  ns1_ym2151_0_i;
chip_pool_pkg::namco_c116_i_t ns1_c116_0_i;
chip_pool_pkg::namco_c123_i_t ns1_c123_0_i;
chip_pool_pkg::namcos1_sprite_i_t ns1_spr_0_i;
logic        ns1_ce, ns1_hs, ns1_vs, ns1_hb, ns1_vb;
logic  [7:0] ns1_r, ns1_g, ns1_b;
logic signed [15:0] ns1_audio_l, ns1_audio_r;

chip_pool_pkg::m6809_i_t  ns86_m6809_0_i, ns86_m6809_1_i;
chip_pool_pkg::m680x_i_t ns86_hd63701_0_i;
chip_pool_pkg::namco_cus30_i_t ns86_cus30_0_i;
chip_pool_pkg::ym2151_i_t  ns86_ym2151_0_i;
chip_pool_pkg::namco_cus4xtmap_i_t ns86_cus4x_0_i, ns86_cus4x_1_i;
chip_pool_pkg::namcos1_sprite_i_t ns86_spr_0_i;
logic        ns86_ce, ns86_hs, ns86_vs, ns86_hb, ns86_vb;
logic  [7:0] ns86_r, ns86_g, ns86_b;
logic signed [15:0] ns86_audio_l, ns86_audio_r;

chip_pool_pkg::m6809_i_t  m6809_idle;
chip_pool_pkg::m680x_i_t hd63701_idle;
chip_pool_pkg::namco_cus30_i_t cus30_idle;
chip_pool_pkg::ym2151_i_t  ym2151_idle;
chip_pool_pkg::namco_c116_i_t c116_idle;
chip_pool_pkg::namco_c123_i_t c123_idle;
chip_pool_pkg::namcos1_sprite_i_t spr_idle;
chip_pool_pkg::namco_cus4xtmap_i_t cus4x_idle;

always_comb begin
    m6809_idle          = '0;
    m6809_idle.halt_n   = 1'b1;
    m6809_idle.irq_n    = 1'b1;
    m6809_idle.firq_n   = 1'b1;
    m6809_idle.nmi_n    = 1'b1;
    hd63701_idle         = '0;
    cus30_idle           = '0;
    cus30_idle.rst       = 1'b1;
    cus30_idle.rnw       = 1'b1;
    ym2151_idle          = '0;
    ym2151_idle.rst      = 1'b1;
    ym2151_idle.cs_n     = 1'b1;
    ym2151_idle.we_n     = 1'b1;
    ym2151_idle.rd_n     = 1'b1;
    ym2151_idle.ic_n     = 1'b1;
    c116_idle            = '0;
    c116_idle.rst        = 1'b1;
    c123_idle            = '0;
    c123_idle.rst        = 1'b1;
    c123_idle.rnw        = 1'b1;
    spr_idle             = '0;
    spr_idle.rst         = 1'b1;
    cus4x_idle           = '0;
    cus4x_idle.rst       = 1'b1;
end

logic [7:0] btab [32];
always_ff @(posedge clk) if (ioctl_wr0 && ioctl_addr[24:5] == 20'h000C0) btab[ioctl_addr[4:0]] <= ioctl_dout;

logic [7:0] tap [32];
always_ff @(posedge clk) if (ioctl_wr0 && ioctl_addr[24:5] == 20'h001A0) tap[ioctl_addr[4:0]] <= ioctl_dout;

logic  [7:0]       ns1_rr_req, ns86_rr_req, rr_req, rr_rdy, rr_gnt;
logic  [7:0][24:0] ns1_rr_addr, ns86_rr_addr, rr_addr;
logic [63:0]       rr_q;

assign rr_req  = is_ns1 ? ns1_rr_req  : is_ns86 ? ns86_rr_req  : '0;
assign rr_addr = is_ns1 ? ns1_rr_addr : is_ns86 ? ns86_rr_addr : '0;

localparam int ROW_INFL = 16;
rom_rows #(.N(8), .INFL(ROW_INFL)) rom_rows
(
    .clk(clk), .reset(reset), .req(rr_req), .addr(rr_addr), .gnt(rr_gnt), .rdy(rr_rdy), .q(rr_q),
    .row_req(row_req), .row_addr(row_addr), .row_q(row_q), .row_rdy(row_rdy)
);

logic        ns1_m_wr, ns1_s_wr, ns1_vblank, ns1_m_we, ns1_s_we;
logic [22:0] ns1_m_va, ns1_s_va;
logic        ns1_m_irq, ns1_m_firq, ns1_s_irq, ns1_s_firq, ns1_main_reset, ns1_sub_reset;
logic  [1:0] ns1_wdog;
// watchdog reset (a board's wdog_rst): the on-board RESET net held 1024 clocks; RAM, NVRAM, hiscore untouched
logic        ns1_wd, ns86_wd;
logic  [9:0] wd_hold = 10'd0;
always_ff @(posedge clk) begin
    if (reset)                                          wd_hold <= 10'd0;
    else if ((is_ns1 && ns1_wd) || (is_ns86 && ns86_wd)) wd_hold <= 10'h3FF;
    else if (wd_hold != 10'd0)                          wd_hold <= wd_hold - 10'd1;
end
wire brd_reset = reset || wd_hold != 10'd0;
logic        ns1_key_rd, ns1_key_wr, ns1_key_busy;
logic [12:0] ns1_key_a;
logic  [7:0] ns1_key_din, ns1_key_dout;

namco_c117 c117
(
    .clk(clk), .rst(brd_reset | ~is_ns1),
    .m_wr(ns1_m_wr), .m_a(m6809_0_o.a), .m_din(m6809_0_o.dout), .m_va(ns1_m_va), .m_we(ns1_m_we),
    .s_wr(ns1_s_wr), .s_a(m6809_1_o.a), .s_din(m6809_1_o.dout), .s_va(ns1_s_va), .s_we(ns1_s_we),
    .vblank(ns1_vblank), .firq_in(1'b0),
    .m_irq(ns1_m_irq), .m_firq(ns1_m_firq), .s_irq(ns1_s_irq), .s_firq(ns1_s_firq),
    .main_reset(ns1_main_reset), .sub_reset(ns1_sub_reset), .wdog_kick(ns1_wdog)
);

namco_s1_key key
(
    .clk(clk), .rst(brd_reset | ~is_ns1),
    .cfg_type(btab[16][1:0]), .cfg_id(btab[17]),
    .cfg_reg(btab[18][3:0]), .cfg_rng(btab[19][3:0]), .cfg_swap4_arg(btab[20][3:0]),
    .cfg_swap4(btab[21][3:0]), .cfg_bottom4(btab[22][3:0]), .cfg_top4(btab[23][3:0]),
    .rd(ns1_key_rd), .wr(ns1_key_wr), .a(ns1_key_a), .din(ns1_key_din), .dout(ns1_key_dout), .busy(ns1_key_busy)
);

logic [11:0] ns1_rom0_a;
logic [7:0] ns1_hs_q;
logic       ns1_hs_paused;
namcos1_board namcos1
(
    .clk(clk),
    .reset(brd_reset | ~is_ns1),
    .wdog_rst(ns1_wd),
    .pause(pause),
    .hsc_a(hs_a), .hsc_d(hs_d), .hsc_we(hs_we & is_ns1), .hsc_q(ns1_hs_q), .hsc_paused(ns1_hs_paused),
    .ce_pix(ns1_ce),
    .in_ports(in_ports),
    .dial(dial),
    .dial_game(dial_game),
    .trig(trig),
    .btab(btab),
    .m6809_0_i(ns1_m6809_0_i), .m6809_0_o(m6809_0_o),
    .m6809_1_i(ns1_m6809_1_i), .m6809_1_o(m6809_1_o),
    .m6809_2_i(ns1_m6809_2_i), .m6809_2_o(m6809_2_o),
    .hd63701_0_i(ns1_hd63701_0_i), .hd63701_0_o(hd63701_0_o),
    .cus30_0_i(ns1_cus30_0_i), .cus30_0_o(cus30_0_o),
    .ym2151_0_i(ns1_ym2151_0_i), .ym2151_0_o(ym2151_0_o),
    .c116_0_i(ns1_c116_0_i), .c116_0_o(c116_0_o),
    .c123_0_i(ns1_c123_0_i), .c123_0_o(c123_0_o),
    .spr_0_i(ns1_spr_0_i), .spr_0_o(spr_0_o),
    .m_wr(ns1_m_wr), .s_wr(ns1_s_wr), .c117_vblank(ns1_vblank), .m_va(ns1_m_va), .s_va(ns1_s_va),
    .m_we(ns1_m_we), .s_we(ns1_s_we), .m_irq(ns1_m_irq), .m_firq(ns1_m_firq), .s_irq(ns1_s_irq), .s_firq(ns1_s_firq),
    .main_reset(ns1_main_reset), .sub_reset(ns1_sub_reset), .wdog_kick(ns1_wdog),
    .key_rd(ns1_key_rd), .key_wr(ns1_key_wr), .key_a(ns1_key_a), .key_din(ns1_key_din), .key_dout(ns1_key_dout),
    .key_busy(ns1_key_busy),
    .rom0_a(ns1_rom0_a),
    .rr_req(ns1_rr_req), .rr_addr(ns1_rr_addr), .rr_gnt(rr_gnt & {8{is_ns1}}), .rr_rdy(rr_rdy & {8{is_ns1}}), .rr_q(rr_q),
    .crt_flip(crt_flip ^ rot180), .h_adj(h_adj), .v_adj(v_adj),
    .video_r(ns1_r), .video_g(ns1_g), .video_b(ns1_b),
    .video_hs(ns1_hs), .video_vs(ns1_vs), .video_hblank(ns1_hb), .video_vblank(ns1_vb),
    .audio_l(ns1_audio_l), .audio_r(ns1_audio_r),
    .pr_i(ns1_pr_i), .pr_o(pool_o)
);
wire unused_ns1_rom0 = ^ns1_rom0_a;

logic [7:0] ns86_hs_q;
logic       ns86_hs_paused;
assign hs_q      = is_ns86 ? ns86_hs_q : is_ns1 ? ns1_hs_q : 8'd0;
assign hs_paused = (is_ns86 && ns86_hs_paused) || (is_ns1 && ns1_hs_paused);
namcos86_board namcos86
(
    .clk(clk),
    .reset(brd_reset | ~is_ns86),
    .wdog_rst(ns86_wd),
    .pause(pause),
    .ce_pix(ns86_ce),
    .hsc_a(hs_a[15:0]), .hsc_d(hs_d), .hsc_we(hs_we & is_ns86), .hsc_q(ns86_hs_q), .hsc_paused(ns86_hs_paused),
    .in_ports(in_ports),
    .btab(btab),
    .m6809_0_i(ns86_m6809_0_i), .m6809_0_o(m6809_0_o),
    .m6809_1_i(ns86_m6809_1_i), .m6809_1_o(m6809_1_o),
    .hd63701_0_i(ns86_hd63701_0_i), .hd63701_0_o(hd63701_0_o),
    .cus30_0_i(ns86_cus30_0_i), .cus30_0_o(cus30_0_o),
    .ym2151_0_i(ns86_ym2151_0_i), .ym2151_0_o(ym2151_0_o),
    .cus4x_0_i(ns86_cus4x_0_i), .cus4x_0_o(cus4x_0_o),
    .cus4x_1_i(ns86_cus4x_1_i), .cus4x_1_o(cus4x_1_o),
    .spr_0_i(ns86_spr_0_i), .spr_0_o(spr_0_o),
    .tap(tap), .rom1_a(ns86_rom1_a), .rom1_d(rom1_d),
    .rr_req(ns86_rr_req), .rr_addr(ns86_rr_addr), .rr_gnt(rr_gnt & {8{is_ns86}}), .rr_rdy(rr_rdy & {8{is_ns86}}), .rr_q(rr_q),
    .crt_flip(crt_flip ^ rot180), .h_adj(h_adj), .v_adj(v_adj),
    .video_r(ns86_r), .video_g(ns86_g), .video_b(ns86_b),
    .video_hs(ns86_hs), .video_vs(ns86_vs), .video_hblank(ns86_hb), .video_vblank(ns86_vb),
    .audio_l(ns86_audio_l), .audio_r(ns86_audio_r),
    .pr_i(ns86_pr_i), .pr_o(pool_o)
);

assign m6809_0_i  = is_ns1 ? ns1_m6809_0_i  : is_ns86 ? ns86_m6809_0_i  : m6809_idle;
assign m6809_1_i  = is_ns1 ? ns1_m6809_1_i  : is_ns86 ? ns86_m6809_1_i  : m6809_idle;
assign m6809_2_i  = is_ns1 ? ns1_m6809_2_i  : m6809_idle;
assign hd63701_0_i = is_ns1 ? ns1_hd63701_0_i : is_ns86 ? ns86_hd63701_0_i : hd63701_idle;
assign cus30_0_i   = is_ns1 ? ns1_cus30_0_i   : is_ns86 ? ns86_cus30_0_i   : cus30_idle;
assign ym2151_0_i    = is_ns1 ? ns1_ym2151_0_i    : is_ns86 ? ns86_ym2151_0_i    : ym2151_idle;
assign c116_0_i    = is_ns1 ? ns1_c116_0_i    : c116_idle;
assign c123_0_i    = is_ns1 ? ns1_c123_0_i    : c123_idle;
assign spr_0_i     = is_ns1 ? ns1_spr_0_i     : is_ns86 ? ns86_spr_0_i : spr_idle;
assign cus4x_0_i   = is_ns86 ? ns86_cus4x_0_i : cus4x_idle;
assign cus4x_1_i   = is_ns86 ? ns86_cus4x_1_i : cus4x_idle;

logic        tc_ce, tc_hs, tc_vs, tc_hb, tc_vb;
logic  [7:0] tc_r, tc_g, tc_b, tc_hs_d;
logic signed [15:0] tc_audio;

testcard_board testcard
(
    .clk(clk),
    .reset(reset | ~is_tc),
    .pause(pause),
    .ce_pix(tc_ce),
    .in_ports(in_ports[47:0]),
    .rom_a(tc_rom_a),
    .rom_d(rom0_d),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(tc_r),
    .video_g(tc_g),
    .video_b(tc_b),
    .video_hs(tc_hs),
    .video_vs(tc_vs),
    .video_hblank(tc_hb),
    .video_vblank(tc_vb),
    .audio(tc_audio),
    .hs_address(16'd0),
    .hs_data_in(8'd0),
    .hs_data_out(tc_hs_d),
    .hs_write(1'b0),
    .pr_i(tc_pr_i),
    .pr_o(pool_o[0:0])
);

assign ce_pix       = is_tc ? tc_ce    : is_ns1 ? ns1_ce      : is_ns86 ? ns86_ce      : 1'b0;
assign video_r      = is_tc ? tc_r     : is_ns1 ? ns1_r       : is_ns86 ? ns86_r       : 8'd0;
assign video_g      = is_tc ? tc_g     : is_ns1 ? ns1_g       : is_ns86 ? ns86_g       : 8'd0;
assign video_b      = is_tc ? tc_b     : is_ns1 ? ns1_b       : is_ns86 ? ns86_b       : 8'd0;
assign video_hs     = is_tc ? tc_hs    : is_ns1 ? ns1_hs      : is_ns86 ? ns86_hs      : 1'b0;
assign video_vs     = is_tc ? tc_vs    : is_ns1 ? ns1_vs      : is_ns86 ? ns86_vs      : 1'b0;
assign video_hblank = is_tc ? tc_hb    : is_ns1 ? ns1_hb      : is_ns86 ? ns86_hb      : 1'b1;
assign video_vblank = is_tc ? tc_vb    : is_ns1 ? ns1_vb      : is_ns86 ? ns86_vb      : 1'b1;
assign audio_l      = is_tc ? tc_audio : is_ns1 ? ns1_audio_l : is_ns86 ? ns86_audio_l : 16'sd0;
assign audio_r      = is_tc ? tc_audio : is_ns1 ? ns1_audio_r : is_ns86 ? ns86_audio_r : 16'sd0;
wire unused_tc_hs = ^tc_hs_d;

endmodule
