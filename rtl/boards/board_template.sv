//============================================================================
//  board_template.sv - NamcoSystem1 board template (NOT in files.qip, never compiled).
//  Copyright (C) 2026 Rodimus
//
//  Boards never instantiate a CPU, sound chip, ROM store or board RAM. Drive the pool ports. Copy this file to start a board.
//  Pools: rtl/namcosystem1_dispatcher.sv (chip_pool_pkg slots, Shared ROM blocks, Shared RAM pool rpool).
//  Boards go in rtl/boards/<board>/ (namcos1, namcos86); replace the board's tie-off in the dispatcher.
//  Pool slots: m6809_0 main, m6809_1 sub, m6809_2 sound (namcos1 only), hd63701_0 MCU, cus30_0, ym2151_0.
//  ROM blocks: rom0 mcu 4K, rom1 proms 8K (namcos86), rom2 C123 mask 128K (namcos1); the DDR3 store (ROM_OFFCHIP)
//  ports join here once the owner has decided the BRAM / DDR3 split.
//  RAM blocks 0-11: the block map above the dispatcher's rpool (namcos86 uses 0-6).
//  CRT Flip is mandatory: crt_flip mirrors the picture 180 degrees inside the board (HDMI follows).
//============================================================================

module board_template
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    output logic        ce_pix,

    input  logic [63:0] in_ports,

    output chip_pool_pkg::m6809_i_t  m6809_0_i,
    input  chip_pool_pkg::m6809_o_t  m6809_0_o,
    output chip_pool_pkg::m6809_i_t  m6809_1_i,
    input  chip_pool_pkg::m6809_o_t  m6809_1_o,
    output chip_pool_pkg::m6809_i_t  m6809_2_i,
    input  chip_pool_pkg::m6809_o_t  m6809_2_o,
    output chip_pool_pkg::m680x_i_t hd63701_0_i,
    input  chip_pool_pkg::m680x_o_t hd63701_0_o,
    output chip_pool_pkg::cus30_i_t   cus30_0_i,
    input  chip_pool_pkg::cus30_o_t   cus30_0_o,
    output chip_pool_pkg::ym2151_i_t  ym2151_0_i,
    input  chip_pool_pkg::ym2151_o_t  ym2151_0_o,

    output logic [11:0] rom0_a,
    input  logic  [7:0] rom0_d,
    output logic [12:0] rom1_a,
    input  logic  [7:0] rom1_d,
    output logic [16:0] rom2_a,
    input  logic  [7:0] rom2_d,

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

    input  logic [15:0] hs_address,
    input  logic  [7:0] hs_data_in,
    output logic  [7:0] hs_data_out,
    input  logic        hs_write,

    output ram_pool_pkg::pram_i_t [9:0] pr_i,
    input  ram_pool_pkg::pram_o_t [9:0] pr_o
);

assign ce_pix       = 1'b0;
assign m6809_0_i   = '0;
assign m6809_1_i   = '0;
assign m6809_2_i   = '0;
assign hd63701_0_i  = '0;
assign cus30_0_i    = '0;
assign ym2151_0_i   = '0;
assign rom0_a       = '0;
assign rom1_a       = '0;
assign rom2_a       = '0;
assign video_r      = 8'd0;
assign video_g      = 8'd0;
assign video_b      = 8'd0;
assign video_hs     = 1'b0;
assign video_vs     = 1'b0;
assign video_hblank = 1'b1;
assign video_vblank = 1'b1;
assign audio_l      = 16'sd0;
assign audio_r      = 16'sd0;
assign hs_data_out  = 8'd0;
assign pr_i         = '0;

endmodule
