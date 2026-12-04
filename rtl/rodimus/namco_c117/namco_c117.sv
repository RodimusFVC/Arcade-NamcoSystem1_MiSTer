// Namco CUS117 (C117): the MMU, interrupt controller and reset generator of Namco System 1.
// Own design, written from the behaviour of MAME's namco_c117_device (src/mame/namco/c117.cpp, BSD-3-Clause,
// copyright-holder Alex W. Jackson) and the board wiring in Namco's SP-315 schematic package (CPU p1).
//
// Two MC6809E CPUs (main, sub) share one bus on alternate half cycles. Each CPU's 64 KB space is eight 8 KB banks; each
// bank maps to any 8 KB page of a 23-bit virtual space (va = {bank register, a[12:0]}). Bank 7 (E000-FFFF) is read-only
// in effect: writes there are C117 registers.
//
// Registers (written by either CPU, each CPU has its own set; A8-A1 ignored unless noted):
//   E000-EFFF  bank b = A11-A9:  A0 = 0 : va bits 22-21 = D1-D0     A0 = 1 : va bits 20-13 = D7-D0
//   F000       SUBRES: main only, D0 = 1 releases the sub / sound / MCU reset (sub_reset = ~D0)
//   F200       watchdog kick: wdog_kick[cpu] strobe (the watchdog itself is board logic)
//   F400       unknown (MAME: no effect)
//   F600       IRQ acknowledge for the writing CPU
//   F800       FIRQ acknowledge for the writing CPU
//   FA00       main only: assert the sub CPU's FIRQ
//   FC00       main only: sub bank 7 = page 0x300 | D7-D0 (va bits 22-21 = 11)
//   FE00       unknown (MAME: no effect)
//   A sub-CPU write to F000 / FA00 / FC00 does nothing.
// Interrupts: a rising edge of vblank sets the main and sub IRQ (MAME does this in namcos1_state::screen_vblank; on the
// board /VBLANK goes into CUS117). A rising edge of firq_in sets the main FIRQ: the board's raster interrupt from CUS116
// (SP-315 CPU p5 / p1). MAME does not wire it, so a board that wants MAME parity ties firq_in low. #unverified: which
// CPU the raster FIRQ reaches and whether it is edge or level is not traced; edge to main is a guess.
//
// Reset: rst = power-up / system reset. Bank registers clear, then main banks 0 and 1 = page 0x180 (RAM), main and sub
// bank 7 = page 0x3FF (PRG7), sub bank 0 = 0x180 (MAME device_reset); SUBRES = 0 (sub_reset high); all interrupt
// latches clear. main_reset follows rst (MAME pulses the main CPU's reset at C117 reset so it fetches its vector
// through the reset bank map).
//
// Timing contract: synchronous to clk. m_va / s_va / m_we / s_we are combinational from the address and the registers.
// m_wr / s_wr are one-clock write strobes (the CPU's write, once per bus cycle). Several events in one clock act in this
// order: main write, sub write, vblank edge, firq_in edge (so an acknowledge in the same clock as a new interrupt
// leaves it set, and a sub FIRQ acknowledge in the same clock as the main's FA00 write leaves it clear). rst wins over
// everything in its clock; the vblank / firq_in edge detectors keep tracking their pins through rst.

module namco_c117 (
    input  logic        clk,
    input  logic        rst,

    input  logic        m_wr,       // main CPU write strobe
    input  logic [15:0] m_a,
    input  logic  [7:0] m_din,
    output logic [22:0] m_va,       // main CPU virtual address
    output logic        m_we,       // main write into the virtual space (m_wr and a < E000)

    input  logic        s_wr,       // sub CPU write strobe
    input  logic [15:0] s_a,
    input  logic  [7:0] s_din,
    output logic [22:0] s_va,
    output logic        s_we,

    input  logic        vblank,     // VBLANK level (active high)
    input  logic        firq_in,    // raster interrupt from CUS116 (active high); tie 0 for MAME parity

    output logic        m_irq,      // interrupt levels, active high (the board inverts for the 6809 pins)
    output logic        m_firq,
    output logic        s_irq,
    output logic        s_firq,
    output logic        main_reset, // = rst
    output logic        sub_reset,  // sub / sound / MCU reset (SUBRES inverted)
    output logic  [1:0] wdog_kick   // one-clock strobes, registered (the clock after the write): [0] main wrote F200, [1] sub; 01 while rst
);

logic [9:0] bank_m [8];             // {va22, va21, va20..va13}
logic [9:0] bank_s [8];
logic       subres;
logic       irq_m, irq_s, firq_m, firq_s;
logic       vb_q, fi_q;

assign m_va = {bank_m[m_a[15:13]], m_a[12:0]};
assign s_va = {bank_s[s_a[15:13]], s_a[12:0]};
assign m_we = m_wr && m_a[15:13] != 3'd7;
assign s_we = s_wr && s_a[15:13] != 3'd7;

assign m_irq      = irq_m;
assign m_firq     = firq_m;
assign s_irq      = irq_s;
assign s_firq     = firq_s;
assign main_reset = rst;
assign sub_reset  = !subres;

wire m_reg = m_wr && m_a[15:13] == 3'd7;       // E000-FFFF
wire s_reg = s_wr && s_a[15:13] == 3'd7;
wire [3:0] m_r = m_a[12:9];
wire [3:0] s_r = s_a[12:9];

// next state: the events of one clock in contract order
logic [9:0] bm [8];
logic [9:0] bs [8];
logic       im, is_, fm, fs, sr;
logic [1:0] kick;

always_comb begin
    for (int i = 0; i < 8; i++) begin
        bm[i] = bank_m[i];
        bs[i] = bank_s[i];
    end
    im = irq_m; is_ = irq_s; fm = firq_m; fs = firq_s; sr = subres;
    kick = 2'b00;

    // 1. main write
    if (m_reg) begin
        if (!m_r[3]) begin
            if (!m_a[0]) bm[m_r[2:0]] = {m_din[1:0], bank_m[m_r[2:0]][7:0]};
            else         bm[m_r[2:0]] = {bank_m[m_r[2:0]][9:8], m_din};
        end else begin
            case (m_r[2:0])
                3'd0: sr = m_din[0];
                3'd1: kick[0] = 1'b1;
                3'd3: im = 1'b0;
                3'd4: fm = 1'b0;
                3'd5: fs = 1'b1;
                3'd6: bs[7] = {2'b11, m_din};
                default: ;
            endcase
        end
    end

    // 2. sub write
    if (s_reg) begin
        if (!s_r[3]) begin
            if (!s_a[0]) bs[s_r[2:0]] = {s_din[1:0], bs[s_r[2:0]][7:0]};
            else         bs[s_r[2:0]] = {bs[s_r[2:0]][9:8], s_din};
        end else begin
            case (s_r[2:0])
                3'd1: kick[1] = 1'b1;
                3'd3: is_ = 1'b0;
                3'd4: fs = 1'b0;
                default: ;
            endcase
        end
    end

    // 3. vblank rising edge
    if (vblank && !vb_q) begin
        im  = 1'b1;
        is_ = 1'b1;
    end

    // 4. raster FIRQ rising edge (#unverified routing, see header)
    if (firq_in && !fi_q) fm = 1'b1;
end

always_ff @(posedge clk) begin
    vb_q <= vblank;
    fi_q <= firq_in;
    if (rst) begin
        for (int i = 0; i < 8; i++) begin
            bank_m[i] <= (i == 0 || i == 1) ? 10'h180 : (i == 7) ? 10'h3FF : 10'h000;
            bank_s[i] <= (i == 0) ? 10'h180 : (i == 7) ? 10'h3FF : 10'h000;
        end
        subres    <= 1'b0;
        irq_m     <= 1'b0;
        irq_s     <= 1'b0;
        firq_m    <= 1'b0;
        firq_s    <= 1'b0;
        wdog_kick <= 2'b01;     // MAME parity: device_reset calls m_watchdog_cb(CLEAR_LINE) = a main kick (data 0)
    end else begin
        for (int i = 0; i < 8; i++) begin
            bank_m[i] <= bm[i];
            bank_s[i] <= bs[i];
        end
        subres    <= sr;
        irq_m     <= im;
        irq_s     <= is_;
        firq_m    <= fm;
        firq_s    <= fs;
        wdog_kick <= kick;
    end
end

endmodule
