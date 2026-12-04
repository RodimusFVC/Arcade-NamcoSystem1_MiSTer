// Namco CUS116 (C116): palette RAM interface, visibility window (clip to black) and registers, as used on Namco System 1.
// Own design, written from the behaviour of MAME's namco_c116_device (src/mame/namco/namco_c116.cpp, BSD-3-Clause,
// copyright-holder Alex W. Jackson) and the System 1 window arithmetic in namcos1_state::screen_update
// (src/mame/namco/namcos1_v.cpp, copyright-holder Ernesto Corvi); board wiring from Namco's SP-315 schematics (CPU p5).
//
// The three palette RAMs (R, G, B; 8 KB each) are OUTSIDE the chip, as on the board (three 6264s): the chip drives a
// CPU-side port and a pixel-side port per RAM, so they map onto two-port RAM blocks (port A = CPU, port B = pixel).
//
// CPU map (offset a = 15 bits; COLCS window 2E0000-2E7FFF of the System 1 virtual space):
//   a[12:11] = 0 / 1 / 2 : R / G / B RAM, RAM address = {a[14:13], a[10:0]}
//   a[12:11] = 3         : registers, reg = a[3:1], a[0] = 0 : bits 15-8, a[0] = 1 : bits 7-0 (mirrored every 16 bytes)
//   reg 0 / 1 = left / right window, 2 / 3 = top / bottom window, 4 = ? (raster H?), 5 = raster IRQ line, 6 / 7 = ?
// Window: a pixel at (x, y) is shown when  reg0 - 1 <= x <= reg1 - 2  and  reg2 - 0x11 <= y <= reg3 - 0x12  (signed),
// x / y in MAME's System 1 bitmap coordinates (visible area x 73-360, y 16-239); otherwise the output is black.
// The raster IRQ (C116 /FIRQ to CUS117 on the board) is not modelled: MAME has none on System 1; reg 5 is an output
// (irq_line) so a board can add it once its timing is traced.
//
// Timing contract (synchronous to clk):
//   CPU: cpu_ram_a / cpu_ram_d / cpu_ram_we are combinational from the address / data / wr strobe (one-clock write
//   strobe). dout is combinational: the register byte for a register address, else cpu_ram_q of the addressed RAM, which
//   the board's RAM returns one clock after the address (hold the address 2 clocks before sampling dout).
//   Pixel: clock t: pix_a, x, y in; pix_ram_a = pix_a (combinational). The RAM returns pix_q at t+1. r / g / b are
//   registered at the end of t+1 (valid from t+2): the RAM bytes, or 0 outside the window (window tested on the
//   t values of x / y, against the registers as they were at t).
//   rst clears the registers (MAME device_start); the RAMs are not the chip's.

module namco_c116 (
    input  logic        clk,
    input  logic        rst,

    // CPU
    input  logic        wr,             // one-clock write strobe (chip selected)
    input  logic [14:0] a,
    input  logic  [7:0] din,
    output logic  [7:0] dout,
    output logic [12:0] cpu_ram_a,      // to all three RAMs' CPU port
    output logic  [7:0] cpu_ram_d,
    output logic  [2:0] cpu_ram_we,     // {B, G, R}
    input  logic  [7:0] cpu_ram_q_r,
    input  logic  [7:0] cpu_ram_q_g,
    input  logic  [7:0] cpu_ram_q_b,

    // pixel
    input  logic [12:0] pix_a,          // palette index from the mixer (C120)
    input  logic  [8:0] x,              // MAME bitmap coordinates of that pixel
    input  logic  [8:0] y,
    output logic [12:0] pix_ram_a,      // to all three RAMs' pixel port
    input  logic  [7:0] pix_q_r,
    input  logic  [7:0] pix_q_g,
    input  logic  [7:0] pix_q_b,
    output logic  [7:0] r,
    output logic  [7:0] g,
    output logic  [7:0] b,

    output logic  [7:0] irq_line        // reg 5 bits 7-0 (raster IRQ scanline; not acted on here)
);

logic [15:0] regs [8];

wire        is_reg = (a[12:11] == 2'd3);
wire  [2:0] reg_n  = a[3:1];

assign cpu_ram_a  = {a[14:13], a[10:0]};
assign cpu_ram_d  = din;
assign cpu_ram_we = (wr && !is_reg) ? (3'b001 << a[12:11]) : 3'b000;

always_comb begin
    case (a[12:11])
        2'd0: dout = cpu_ram_q_r;
        2'd1: dout = cpu_ram_q_g;
        2'd2: dout = cpu_ram_q_b;
        default: dout = a[0] ? regs[reg_n][7:0] : regs[reg_n][15:8];
    endcase
end

assign irq_line  = regs[5][7:0];
assign pix_ram_a = pix_a;

// window test (17-bit signed, as MAME's int arithmetic on the 16-bit registers)
wire signed [17:0] sx = {9'd0, x};
wire signed [17:0] sy = {9'd0, y};
wire signed [17:0] wl = {2'b00, regs[0]} - 18'sd1;
wire signed [17:0] wrt = {2'b00, regs[1]} - 18'sd2;
wire signed [17:0] wt = {2'b00, regs[2]} - 18'sd17;
wire signed [17:0] wb = {2'b00, regs[3]} - 18'sd18;
wire        in_win = (sx >= wl) && (sx <= wrt) && (sy >= wt) && (sy <= wb);
logic       in_win_q;

always_ff @(posedge clk) begin
    in_win_q <= in_win;
    r <= in_win_q ? pix_q_r : 8'h00;
    g <= in_win_q ? pix_q_g : 8'h00;
    b <= in_win_q ? pix_q_b : 8'h00;
    if (rst) begin
        for (int i = 0; i < 8; i++) regs[i] <= 16'h0000;
    end else if (wr && is_reg) begin
        if (a[0]) regs[reg_n][7:0]  <= din;
        else      regs[reg_n][15:8] <= din;
    end
end

endmodule
