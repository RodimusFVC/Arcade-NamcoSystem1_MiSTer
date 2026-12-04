// Namco System 1 key customs (protection), all three types in one module, selected at run time (per-game MRA config):
//   type 1 = CUS136 / CUS143 / CUS144, type 2 = CUS151-CUS155, type 3 = CUS181-CUS185 / CUS308-CUS311, 0 = no key chip.
// Own design, written from the behaviour of MAME's namcos1_state::key_type1/2/3_r/_w (src/mame/namco/namcos1_m.cpp,
// BSD-3-Clause, copyright-holder Ernesto Corvi). Mapped at 2F8000-2F9FFF of the System 1 virtual space (a = offset).
//
//   type 1: write a < 4: key[a]. read a = 0: n % d, 1: (n / d) >> 8, 2: (n / d) & FF, 3: id, else 0, where
//           d = key[0], n = {key[1], key[2]}; d = 0 gives quotient FFFF, remainder 0.
//   type 2: write a < 5: key[a]; a write to 3 divides n = {high, key[2], key[3]} by d = {key[0], key[1]} (d = 0:
//           quotient FFFF, remainder 0) and then sets high = {key[2], key[3]}. ANY read clears high.
//           read a = 0 / 1: remainder 15-8 / 7-0, 2 / 3: quotient 15-8 / 7-0, 4: id, else 0.
//   type 3: write: key[a[6:4]]. read, op = a[6:4], first match wins: op = REG: id; op = RNG: random byte;
//           op = SWAP4: key[ARG] nibbles swapped; op = BOTTOM4: {a[3:0], key[ARG][3:0]}; op = TOP4: {a[3:0], key[ARG][7:4]};
//           else 0. A parameter of 4'hF = not present on this chip (MAME: -1).
//   The id is MAME's key_id truncated to 8 bits (CUS308-311 ids are 308-311: the chip returns the low byte).
//
// Differences from MAME, both outside its observable behaviour on the games' access patterns:
//   - Division takes time: the quotient / remainder are valid 16 clocks after the write that starts it (type 1:
//     any key write; type 2: the write to 3); busy is high meanwhile. At 49.152 MHz a 6809 bus cycle is 32 clocks, so a
//     read in the next CPU cycle already sees the result. MAME divides instantly.
//   - RNG: MAME returns machine().rand(); the real chip's value is unknown. Here: a free-running 16-bit LFSR's low byte.
//
// Timing contract (synchronous to clk): dout is combinational from a, the config and the state (no side effects).
// rd / wr are one-clock strobes (once per CPU access); effects are visible after the edge. rd before wr in one clock.
// rst = MAME machine_reset: keys, quotient, remainder and high cleared (type 1 results follow the cleared keys).
// The config inputs must be stable while the game runs (set from the MRA before reset is released).

module namco_s1_key (
    input  logic        clk,
    input  logic        rst,

    input  logic  [1:0] cfg_type,           // 0 none, 1, 2, 3
    input  logic  [7:0] cfg_id,
    input  logic  [3:0] cfg_reg,            // type 3 parameters, 4'hF = none
    input  logic  [3:0] cfg_rng,
    input  logic  [3:0] cfg_swap4_arg,      // 0-7 (bit 3 unused: MAME's -1 only appears when no op reads key[ARG])
    input  logic  [3:0] cfg_swap4,
    input  logic  [3:0] cfg_bottom4,
    input  logic  [3:0] cfg_top4,

    input  logic        rd,
    input  logic        wr,
    input  logic [12:0] a,
    input  logic  [7:0] din,
    output logic  [7:0] dout,
    output logic        busy
);

logic  [7:0] key [8];
logic [15:0] quo, rem_q;                    // results (type 1: of the last division; type 2: MAME's quotient / reminder)
logic [15:0] high;
logic [15:0] lfsr;

// ---- sequential divider: 32 / 16, two quotient bits per clock, 16 clocks ----
logic [31:0] dv_n;                          // numerator, shifted left as quotient bits come in
logic [15:0] dv_d;
logic [16:0] dv_r;
logic  [4:0] dv_cnt;                        // remaining double-steps
logic        dv_run;

// one restoring-division step: returns {quotient bit, new partial remainder}
function automatic logic [17:0] dstep(input logic [16:0] r, input logic b, input logic [15:0] d);
    logic [17:0] t;
    logic [16:0] u;
    t = {r, b};
    u = t[16:0] - {1'b0, d};                // when t >= d the difference is < d, so 17 bits hold it exactly
    if (t >= {2'b00, d}) return {1'b1, u};
    return {1'b0, t[16:0]};
endfunction

// ---- reads ----
wire [2:0] op = a[6:4];
function automatic logic hit(input logic [3:0] p, input logic [2:0] o);
    return p != 4'hF && p[2:0] == o;
endfunction
wire [7:0] karg = key[cfg_swap4_arg[2:0]];
wire       unused_ok = cfg_swap4_arg[3];
wire       t1_dz = (key[0] == 8'h00);

always_comb begin
    dout = 8'h00;
    case (cfg_type)
        2'd1: begin
            if      (a == 13'd0) dout = t1_dz ? 8'h00 : rem_q[7:0];
            else if (a == 13'd1) dout = t1_dz ? 8'hFF : quo[15:8];
            else if (a == 13'd2) dout = t1_dz ? 8'hFF : quo[7:0];
            else if (a == 13'd3) dout = cfg_id;
        end
        2'd2: begin
            if      (a == 13'd0) dout = rem_q[15:8];
            else if (a == 13'd1) dout = rem_q[7:0];
            else if (a == 13'd2) dout = quo[15:8];
            else if (a == 13'd3) dout = quo[7:0];
            else if (a == 13'd4) dout = cfg_id;
        end
        2'd3: begin
            if      (hit(cfg_reg, op))     dout = cfg_id;
            else if (hit(cfg_rng, op))     dout = lfsr[7:0];
            else if (hit(cfg_swap4, op))   dout = {karg[3:0], karg[7:4]};
            else if (hit(cfg_bottom4, op)) dout = {a[3:0], karg[3:0]};
            else if (hit(cfg_top4, op))    dout = {a[3:0], karg[7:4]};
        end
        default: ;
    endcase
end

assign busy = dv_run;

// ---- state ----
always_ff @(posedge clk) begin
    lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
    if (lfsr == 16'h0000) lfsr <= 16'hACE1;

    if (rst) begin
        for (int i = 0; i < 8; i++) key[i] <= 8'h00;
        quo    <= 16'h0000;
        rem_q  <= 16'h0000;
        high   <= 16'h0000;
        dv_run <= 1'b0;
        dv_cnt <= 5'd0;
    end else begin
        // divider steps
        if (dv_run) begin : step
            logic [17:0] s1, s2;
            logic [16:0] r2;
            logic q1, q2;
            s1 = dstep(dv_r, dv_n[31], dv_d);
            s2 = dstep(s1[16:0], dv_n[30], dv_d);
            q1 = s1[17]; q2 = s2[17]; r2 = s2[16:0];
            dv_r <= r2;
            dv_n <= {dv_n[29:0], q1, q2};
            dv_cnt <= dv_cnt - 5'd1;
            if (dv_cnt == 5'd1) begin
                dv_run <= 1'b0;
                quo    <= {dv_n[13:0], q1, q2};
                rem_q  <= r2[15:0];
            end
        end

        if (rd && cfg_type == 2'd2) high <= 16'h0000;

        if (wr) begin
            case (cfg_type)
                2'd1: if (a < 13'd4) begin
                    key[{1'b0, a[1:0]}] <= din;
                    // restart the division on the new keys (d = 0 is answered without it)
                    dv_n   <= {16'h0000, (a == 13'd1) ? din : key[1], (a == 13'd2) ? din : key[2]};
                    dv_d   <= {8'h00, (a == 13'd0) ? din : key[0]};
                    dv_r   <= 17'd0;
                    dv_cnt <= 5'd16;
                    dv_run <= ((a == 13'd0) ? din : key[0]) != 8'h00;
                end
                2'd2: if (a < 13'd5) begin
                    key[a[2:0]] <= din;
                    if (a == 13'd3) begin
                        if ({key[0], key[1]} == 16'h0000) begin
                            quo    <= 16'hFFFF;
                            rem_q  <= 16'h0000;
                            dv_run <= 1'b0;
                        end else begin
                            dv_n   <= {(rd ? 16'h0000 : high), key[2], din};
                            dv_d   <= {key[0], key[1]};
                            dv_r   <= 17'd0;
                            dv_cnt <= 5'd16;
                            dv_run <= 1'b1;
                        end
                        high <= {key[2], din};
                    end
                end
                2'd3: key[op] <= din;
                default: ;
            endcase
        end
    end
end

endmodule
